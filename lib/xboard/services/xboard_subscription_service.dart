/// R7/R4.6 订阅自动同步（数据一致性总章 § A / B5 single-flight / v0.2 R4 文件化加密订阅）。
///
/// **v0.2 R4 重构**（取代 v0.1 的「复用 FlClash `Profile.update` 拉 URL」D62 方案）：SDK 自拉
/// 加密订阅密文 → 解密 → 明文 ClashMeta YAML 字节 → 写 **file 型 profile** 喂 FlClash core。
/// 链路：`getSubscribeUrl()`（拿带 token 的原订阅 URL）→ [EncryptedSubscriptionService.fetchWithFailOver]
/// （按地区分组限并发下载 + 解密）→ [ProfileSyncPort.putFileProfile]
/// （品牌暂存写入器复用底座校验，保存文件后申请 core 应用）。
///
/// **不再调 checkLogin**（用户 2026-06-03 决策）：加密订阅 API 已完全绕过 IpAuth（后端插件坐实），
/// checkLogin 的「绑出口 IP」对订阅链路失去意义 → 移除，省一次请求 + 一个 IP 名额。
///
/// **触发点**（§ A，由 R4.6 接线层驱动）：T1 登录成功（force）/ T2 已登录冷启动 / T3 订单完成
/// （force）/ T4 主动刷新（force）/ T5 endpoint 切换 —— **文件化模型下 T5 等价再 sync 一次**
/// （file profile 无 url，无需重拼，直接从新竞速候选重拉重写文件），不再有独立 refreshUrl 路径。
///
/// **single-flight（B5）**：进行中复用同一 in-flight Future；force=true 在当前完成后补一次
/// （普通 force 上限 1，多个合并）。T3 到账后必须有一次新的元数据请求。**永不抛**（Property 1）。
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' show TokenStorage;

import '../data/xboard_database.dart';
import '../models/bootstrap_payload.dart';
import '../models/xb_domain_error.dart';
import '../models/xb_result.dart';
import '../sdk/xboard_service.dart';
import '../storage/profile_mutation_queue.dart';
import '../storage/profile_storage_failure.dart' show profileStorageFull;
import '../util/pii_mask.dart';
import 'encrypted_subscription_service.dart';
import 'profile_sync_port.dart';
import 'sentry_bootstrap.dart';

/// R7 同步结果（供 UI/调用方判定，error 静默不抛）。
///
/// 套餐限制由加密订阅端点决定；本地存储失败不改变已确认的套餐状态。
/// 40304→[subscriptionExpired]、40305→[noSubscription]、40307→[trafficExhausted]、
/// 明确 40301/40302/40303→[authExpired]；裸 HTTP 拒绝不认定 API 会话失效。
enum XbSyncOutcome {
  ok,
  noSubscription,
  subscriptionExpired,
  trafficExhausted,
  authExpired,
  waitingForCore,
  coreUnavailable,
  confirmationPending,
  refreshQueued,
  storageFull,
  failed,
  skipped,
}

/// 订阅 endpoint 竞速候选 host 列表的提供者（解耦 [EndpointRaceController]，决策 #14 风格）。
/// 返回已排序去重的 host 串（首发在前 + 地区序替补，R4.2 `subscriptionCandidates()`）；
/// 空列表 → [EncryptedSubscriptionService] 退回原 URL host 兜底。
typedef SubscriptionCandidatesProvider = List<String> Function();

enum _ForcedRefresh { none, queued, preparing, running }

/// A storage read failed twice without establishing ownership or logout.
final class _IdentityUnavailable implements Exception {
  const _IdentityUnavailable();
}

typedef _WrittenProfile = ({String owner, int revision, int id, String? winnerHost,
  bool vpnActive, void Function(String)? recordWinner});

final class _ValidationCandidate {
  const _ValidationCandidate({required this.owner, required this.revision,
    required this.bytes, required this.winnerHost, required this.vpnActive,
    required this.recordWinner});
  final String owner;
  final int revision;
  final Uint8List bytes;
  final String? winnerHost;
  final bool vpnActive;
  final void Function(String)? recordWinner;
}

enum LoginProfileKind { unconfirmed, manual, subscription }

class XboardSubscriptionService {
  XboardSubscriptionService({
    required XboardService service,
    required EncryptedSubscriptionService encrypted,
    required ProfileSyncPort profilePort,
    required XboardDatabase db,
    required TokenStorage tokenStorage,
    SubscriptionCandidatesProvider? subscriptionCandidates,
    List<BootstrapEndpoint> Function()? subscriptionEndpoints,
    bool Function()? vpnActive,
    bool Function()? startupCoreReady,
    Future<void> Function()? waitForFirstFrame,
    bool Function()? validationCoreReady,
    Duration candidateRetention = const Duration(minutes: 2),
    Duration startupProbeBudget = const Duration(milliseconds: 500),
    List<Duration> retryDelays = const [
      Duration(seconds: 3),
      Duration(seconds: 10),
    ],
    void Function(String winnerHost)? onWinnerHost,
    void Function(String)? Function()? captureWinnerRecorder,
    int Function()? sessionRevision,
    void Function(XbSyncOutcome outcome, int revision)? onOutcome,
    void Function()? onStarted,
    void Function()? onApplying,
    String flavorId = 'default',
  }) : _service = service,
       _encrypted = encrypted,
       _port = profilePort,
       _db = db,
       _tokenStorage = tokenStorage,
       _candidates = subscriptionCandidates ?? (() => const <String>[]),
       _endpoints = subscriptionEndpoints,
       _vpnActive = vpnActive ?? (() => false),
       _startupCoreReady = startupCoreReady,
       _waitForFirstFrame = waitForFirstFrame,
       _validationCoreReady = validationCoreReady,
       _candidateRetention = candidateRetention,
       _startupProbeBudget = startupProbeBudget,
       _retryDelays = List.unmodifiable(retryDelays),
       _onWinnerHost = onWinnerHost,
       _captureWinnerRecorder = captureWinnerRecorder,
       _sessionRevision = sessionRevision ?? (() => 0),
       _onOutcome = onOutcome,
       _onStarted = onStarted,
       _onApplying = onApplying,
       _flavorId = flavorId;

  final XboardService _service;
  final bool Function()? _startupCoreReady;
  final Future<void> Function()? _waitForFirstFrame;
  bool _startupReleased = false;
  bool get _canValidateAtStartup => _startupCoreReady?.call() != false;
  ({String owner, int revision, bool force})? _startupRequest;
  final bool Function()? _validationCoreReady;
  final Duration _candidateRetention;
  final Duration _startupProbeBudget;
  bool _startupProbeInProgress = false;
  bool _waitingForCleanup = false;
  ({int revision, bool force})? _afterCleanup;
  final EncryptedSubscriptionService _encrypted;
  final ProfileSyncPort _port;
  final XboardDatabase _db;
  final TokenStorage _tokenStorage;
  final SubscriptionCandidatesProvider _candidates;

  /// 成功拉取后回调命中的订阅 host（R4.6 接线层可据此更新竞速 current sub，下次从好地址起）。
  final void Function(String winnerHost)? _onWinnerHost;
  final void Function(String)? Function()? _captureWinnerRecorder;
  final String _flavorId;
  final int Function() _sessionRevision;
  final void Function(XbSyncOutcome outcome, int revision)? _onOutcome;
  final void Function()? _onStarted;
  final void Function()? _onApplying;

  void _notifyProgress(void Function()? notify) {
    try {
      notify?.call();
    } catch (_) {
      // UI feedback must not interrupt a shared sync or profile write.
    }
  }

  final List<BootstrapEndpoint> Function()? _endpoints;
  final bool Function() _vpnActive;
  final List<Duration> _retryDelays;
  Timer? _retryTimer;
  String? _retryOwner;
  int? _retryRevision;
  int _retryGeneration = 0;
  int _retryAttempt = 0;
  bool _retryable = false;
  bool _transportFailure = false;
  int? _failedNetworkRevision;
  int _recoveryEpoch = 0;

  /// A verified API on a new network may renew a spent backoff budget, but
  /// only for this session's last transport failure, never a business denial.
  Future<void> recoverNetwork(int epoch) async {
    if (_disposed || epoch <= _recoveryEpoch) return;
    _recoveryEpoch = epoch;
    final revision = _sessionRevision();
    final pending = _inFlight;
    if (pending != null) await pending.future;
    if (!_isCurrent(revision) || _recoveryEpoch != epoch ||
        _failedNetworkRevision != revision || _inFlight != null) {
      return;
    }
    await sync(force: false);
  }
  bool _disposed = false;
  CancelToken? _downloadCancel;
  String _stage = 'idle';
  _ValidationCandidate? _candidate;
  // Keep only the session identity if a deferred candidate expires before
  // Windows IPC becomes ready. Never retain its decrypted bytes past expiry.
  ({String owner, int revision})? _deferredCoreRead;
  Timer? _candidateExpiry;
  _WrittenProfile? _pendingConfirmation;
  bool _retriedIdentity = false;

  void _clearCandidate() {
    _candidateExpiry?.cancel();
    _candidateExpiry = null;
    _candidate = null;
  }

  Future<void> onCoreReady() async {
    if (_disposed || !_canValidateAtStartup) return;
    final pending = _inFlight;
    if (pending != null) await pending.future;
    // Both readiness callbacks read the provider Ref, which may have been
    // disposed while this notification waited for the previous flight.
    if (_disposed || _inFlight != null || !_canValidateAtStartup) return;
    final startup = _startupRequest;
    if (startup != null) {
      if (!_isCurrent(startup.revision)) {
        _startupRequest = null;
        return;
      }
      await sync(force: startup.force);
      return;
    }
    final candidate = _candidate;
    if (candidate != null && _isCurrent(candidate.revision) && _inFlight == null) {
      await _sync(isRetry: true, validation: candidate);
    }
    // Retention may expire while the replay is waiting for the token or
    // mutation queue. This ready notification still owns the chance to retry.
    final deferred = _deferredCoreRead;
    if (deferred != null && _candidate == null && _inFlight == null &&
        _isCurrent(deferred.revision) && _validationCoreReady?.call() != false) {
      await _sync();
    }
  }

  void dispose() {
    _disposed = true;
    _afterCleanup = null;
    _startupRequest = null;
    _pendingConfirmation = null;
    _deferredCoreRead = null;
    _clearCandidate();
    _retryGeneration++;
    _retryTimer?.cancel();
    _retryTimer = null;
    _downloadCancel?.cancel('session ended');
  }

  /// Resume/address availability only accelerates an already scheduled retry.
  void recoverPending() {
    if (_retryTimer?.isActive != true || _inFlight != null) return;
    _retryTimer!.cancel();
    _retryTimer = null;
    unawaited(_runPendingRetry());
  }

  void _scheduleRetry(String ownerHash, int revision) {
    if (!_isCurrent(revision) ||
        !_retryable ||
        _retryAttempt >= _retryDelays.length) {
      return;
    }
    _retryGeneration++;
    _retryOwner = ownerHash;
    _retryRevision = revision;
    final delay = _retryDelays[_retryAttempt++];
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      unawaited(_runPendingRetry());
    });
  }

  Future<void> _runPendingRetry() async {
    final generation = _retryGeneration;
    final owner = _retryOwner;
    final revision = _retryRevision;
    _retryOwner = null;
    _retryRevision = null;
    if (owner == null || revision == null) return;
    bool current() => generation == _retryGeneration && _isCurrent(revision);
    if (!current()) return;
    bool belongs;
    try {
      belongs = await _ownsSession(owner, revision);
    } catch (_) {
      if (!current()) return;
      // Verify the same owner before dispatch. A storage error is not logout.
      try {
        belongs = await _ownsSession(owner, revision);
      } catch (_) {
        if (current()) _scheduleRetry(owner, revision);
        return;
      }
    }
    if (belongs && current()) {
      await _sync(isRetry: true, validation: _candidate, retryOwner: owner);
    }
  }

  Completer<XbSyncOutcome>? _inFlight;
  _ForcedRefresh _forcedRefresh = _ForcedRefresh.none;
  bool _reconciling = false;

  /// 是否正在同步（in-flight）。供 UI 区分「加载中」与「无套餐」（首页连接拦截 1-B：
  /// 已登录但 profile 还没生成时，若正在 sync → 提示「正在准备线路」而非「无可用线路」）。
  bool get isSyncing => _inFlight != null;

  /// θ-8：退出登录期间为 true —— 新 sync 直接 skip（避免删 profile 后 in-flight sync 重建孤儿）。
  bool _loggingOut = false;
  Future<void>? _cleanupFuture;
  String? _cleanupOwnerHash;
  Future<bool>? _deferredSessionCleanup;

  /// Final result if logout returned after stopping, before deleting files.
  Future<bool>? get deferredSessionCleanup => _deferredSessionCleanup;

  /// A request sent before payment may still return the old entitlement.
  /// Reopen only an issued follow-up; a queued/preparing one is fresh enough.
  Future<XbSyncOutcome> syncAfterPayment() {
    if (!_waitingForCleanup && _forcedRefresh == _ForcedRefresh.running) {
      _forcedRefresh = _ForcedRefresh.queued;
    }
    return sync(force: true);
  }

  /// R7 主同步（single-flight + force 队列，§ A）。
  Future<XbSyncOutcome> sync({bool force = false}) {
    if (_disposed || _loggingOut) return Future.value(XbSyncOutcome.skipped);
    if (force && _service is XboardDisplayReads) {
      (_service as XboardDisplayReads).endLoginRead();
    }
    if (_waitingForCleanup) {
      final revision = _sessionRevision();
      if (!_isCurrent(revision)) return Future.value(XbSyncOutcome.skipped);
      final previous = _afterCleanup;
      _afterCleanup = (revision: revision,
          force: force || (previous != null && previous.revision == revision && previous.force));
      return Future.value(XbSyncOutcome.refreshQueued);
    }
    final waiting = _startupRequest;
    if (waiting != null) {
      final revision = _sessionRevision();
      if (!_isCurrent(revision)) return Future.value(XbSyncOutcome.skipped);
      if (waiting.revision == revision) {
        if (!force && !_canValidateAtStartup) {
          return Future.value(XbSyncOutcome.waitingForCore);
        }
        // Explicit refresh must recheck disk: the user may have deleted the
        // profile since the initial probe. Keep the intent until it is served.
        return _sync(force: force || waiting.force, retryOwner: waiting.owner);
      }
      _startupRequest = null;
    }
    final candidate = _candidate;
    if (!force && candidate != null && _isCurrent(candidate.revision)) {
      return _sync(isRetry: true, validation: candidate);
    }
    return _sync(force: force);
  }

  Future<XbSyncOutcome> _sync({
    bool force = false,
    bool isRetry = false,
    _ValidationCandidate? validation,
    String? retryOwner,
  }) async {
    if (_disposed || _loggingOut || _reconciling) {
      return XbSyncOutcome.skipped; // 登出期间不同步（θ-8）。
    }
    final inFlight = _inFlight;
    if (inFlight != null) {
      // One ordinary follow-up per shared flight. Later clicks join it;
      // they must not invalidate the only copy it can validate offline.
      if (force && _forcedRefresh == _ForcedRefresh.none) {
        _clearCandidate();
        _forcedRefresh = _ForcedRefresh.queued;
      }
      return inFlight.future;
    }
    // A timer may already have fired and be awaiting its token read. Cancel
    // that continuation too, even when this flight only validates locally.
    _retryGeneration++;
    _retryTimer?.cancel();
    _retryTimer = null;
    if (!isRetry) {
      _beginFreshRound();
    }
    final revision = _sessionRevision();
    final deferred = _deferredCoreRead;
    final recovering = deferred != null && deferred.revision == revision;
    String? ownerHash;
    final watch = Stopwatch()..start();
    final completer = Completer<XbSyncOutcome>();
    _retriedIdentity = false;
    _inFlight = completer;
    var outcome = XbSyncOutcome.failed;
    try {
      _notifyProgress(_onStarted);
      final pending = _pendingConfirmation;
      if (pending != null) {
        if (!_isCurrent(pending.revision)) {
          _pendingConfirmation = null; // Old-session cleanup owns its index.
          _forcedRefresh = _ForcedRefresh.none;
        } else {
          ownerHash = pending.owner;
          if (_queueBehindCleanup(ownerHash, revision, force)) {
            outcome = XbSyncOutcome.refreshQueued;
            return outcome;
          }
          if (force) _forcedRefresh = _ForcedRefresh.queued;
          _retryable = false;
          _transportFailure = false;
          outcome = await _confirmWrittenProfile(pending);
          _pendingConfirmation = null;
          _deferredCoreRead = null;
          if (outcome != XbSyncOutcome.skipped && _isCurrent(revision) &&
              _forcedRefresh == _ForcedRefresh.queued) {
            // Payment/manual refresh is a new read, not an acknowledgement of
            // the old write. Run it outside the local mutation queue.
            do {
              outcome = await _runFollowUp(pending.owner, revision);
            } while (_forcedRefresh == _ForcedRefresh.queued);
          } else if (outcome == XbSyncOutcome.ok && _isCurrent(revision) &&
              pending.winnerHost != null && pending.vpnActive == _vpnActive()) {
            pending.recordWinner?.call(pending.winnerHost!);
          }
          return outcome;
        }
      }
      final starting = !_startupReleased && _startupCoreReady != null;
      if (starting && _waitForFirstFrame != null) {
        await _waitForFirstFrame();
        if (!_isCurrent(revision)) {
          outcome = XbSyncOutcome.skipped;
          return outcome;
        }
      }
      final token = await _readSyncToken(revision);
      if (!_isCurrent(revision)) {
        outcome = XbSyncOutcome.skipped;
        return outcome;
      }
      if (token == null || token.isEmpty) {
        _startupRequest = null;
        if (recovering) {
          _clearCandidate();
          _deferredCoreRead = null;
        }
        outcome = XbSyncOutcome.skipped;
        return outcome;
      }
      // 在网络请求前捕获归属，不能在 A 下载完成后才读取已属于 B 的 Token。
      ownerHash = userIdHashFromToken(token);
      if (retryOwner != null && retryOwner != ownerHash) {
        _startupRequest = null;
        outcome = XbSyncOutcome.skipped;
        return outcome;
      }
      if (recovering && ownerHash != deferred.owner) {
        _clearCandidate();
        _deferredCoreRead = null;
        outcome = XbSyncOutcome.skipped;
        return outcome;
      }
      if (_queueBehindCleanup(ownerHash, revision, force)) {
        outcome = XbSyncOutcome.refreshQueued;
        return outcome;
      }
      if (starting) {
        if (!_canValidateAtStartup) {
          final hasLocal = await _probeStartupProfile(ownerHash);
          if (!await _ownsSession(ownerHash, revision)) {
            outcome = XbSyncOutcome.skipped;
            return outcome;
          }
          if (hasLocal != false && !_canValidateAtStartup) {
            _startupRequest = (owner: ownerHash, revision: revision,
                force: force || _forcedRefresh == _ForcedRefresh.queued);
            outcome = XbSyncOutcome.waitingForCore;
            return outcome;
          }
        }
        _startupReleased = true;
        _startupRequest = null;
        // No HTTP request has been issued yet; one download serves all queued triggers.
        _forcedRefresh = _ForcedRefresh.none;
      }
      if (validation != null) {
        if (!identical(_candidate, validation) || validation.owner != ownerHash ||
            validation.revision != revision) {
          if (identical(_candidate, validation)) _clearCandidate();
          outcome = XbSyncOutcome.skipped;
        } else {
          outcome = await _applyCandidate(validation, replay: true);
        }
      } else {
        outcome = await _doSync(ownerHash, revision);
      }
      while (_forcedRefresh == _ForcedRefresh.queued && await _ownsSession(ownerHash, revision)) {
        outcome = await _runFollowUp(ownerHash, revision);
      }
      final didFreshRead = validation == null || _forcedRefresh == _ForcedRefresh.running;
      if (recovering && didFreshRead && _isCurrent(revision) &&
          outcome != XbSyncOutcome.coreUnavailable && outcome != XbSyncOutcome.waitingForCore &&
          outcome != XbSyncOutcome.skipped &&
          _deferredCoreRead == deferred) {
        _deferredCoreRead = null;
      }
    } on _IdentityUnavailable {
      // Keep only the owner/revision (and the receipt if already written).
      // A subsequent ready/manual notification can resume; do not spin on storage.
      if (ownerHash != null && _isCurrent(revision)) {
        _deferredCoreRead = (owner: ownerHash, revision: revision);
      }
      _retryable = false;
      _transportFailure = false;
      outcome = _pendingConfirmation == null ? XbSyncOutcome.failed : XbSyncOutcome.confirmationPending;
    } catch (e, s) {
      outcome = profileStorageFull(e) ? XbSyncOutcome.storageFull : XbSyncOutcome.failed;
      // #2 监测：网络/业务失败已在 _doSync 内归一为 outcome（不抛），故能到这里 = 未预期异常
      // （蓝图外的 throw）→ 上报 Sentry。dsn 空 → no-op；Sentry 按 fingerprint 去重不刷屏。
      SentryBootstrap.captureException(
        e,
        stackTrace: s,
        where: 'subscription sync (unexpected)',
      );
    } finally {
      if (_isCurrent(revision)) {
        _failedNetworkRevision = outcome == XbSyncOutcome.failed && _transportFailure ? revision : null;
        try {
          _onOutcome?.call(outcome, revision);
        } catch (_) {
          // A display observer must not change the storage operation's result
          // or prevent the shared in-flight future from completing.
        }
      }
      completer.complete(outcome);
      _inFlight = null;
      // A later receipt confirmation must still serve an unfulfilled refresh.
      if (_pendingConfirmation == null || _forcedRefresh != _ForcedRefresh.queued) {
        _forcedRefresh = _ForcedRefresh.none;
      }
      debugPrint(
        '[Subscription] sync stage=$_stage result=${outcome.name} '
        'ms=${watch.elapsedMilliseconds} retry=$_retryAttempt',
      );
      if ((outcome == XbSyncOutcome.failed ||
          (outcome == XbSyncOutcome.coreUnavailable && _candidate != null)) &&
          ownerHash != null) {
        _scheduleRetry(ownerHash, revision);
      }
    }
    return outcome;
  }

  void _beginFreshRound() {
    _clearCandidate();
    _retryAttempt = 0;
  }

  /// Login can reuse a local profile before the background refresh finishes.
  /// An index reservation alone is not a committed profile.
  Future<LoginProfileKind> loginProfileKind(int revision, int profileId, String sessionOwner) async {
    bool current() => _isCurrent(revision) && _port.selectedProfileId == profileId;
    if (!current()) return LoginProfileKind.unconfirmed;
    final token = await _tokenStorage.readToken();
    if (!current() || token == null || token.isEmpty ||
        userIdHashFromToken(token, length: 64) != sessionOwner) {
      return LoginProfileKind.unconfirmed;
    }
    final written = await _port.hasWrittenProfile(profileId);
    if (!current()) return LoginProfileKind.unconfirmed;
    // An index owned by a different account or brand is never a manual profile.
    final index = (await _db.allRows()).where((row) => row.profileId == profileId).firstOrNull;
    if (!current()) return LoginProfileKind.unconfirmed;
    if (index == null && (written || _port.currentProfileIds().contains(profileId))) {
      return LoginProfileKind.manual;
    }
    return written && index?.flavorId == _flavorId && index?.userIdHash == userIdHashFromToken(token)
        ? LoginProfileKind.subscription
        : LoginProfileKind.unconfirmed;
  }

  /// Unknown is not missing. Let Core readiness (or an explicit refresh)
  /// resume without turning a transient local read error into a lost sync.
  Future<bool?> _probeStartupProfile(String owner) async {
    // File I/O cannot be cancelled by Future.timeout. Do not accumulate extra
    // reads on repeated clicks, or let the expired scan start more file reads.
    if (_startupProbeInProgress) return null;
    _startupProbeInProgress = true;
    final revision = _sessionRevision();
    var expired = false;
    Future<bool?> scan() async {
      try {
        final ids = await _db.findProfileIds(flavorId: _flavorId, userIdHash: owner);
        for (final id in ids) {
          if (expired || !_isCurrent(revision)) return null;
          if (await _port.hasWrittenProfile(id)) return true;
        }
        return false;
      } catch (error, stack) {
        SentryBootstrap.captureException(error, stackTrace: stack, where: 'subscription startup profile lookup');
        return null;
      } finally {
        _startupProbeInProgress = false;
      }
    }
    return scan().timeout(_startupProbeBudget, onTimeout: () {
      expired = true;
      return null;
    });
  }

  Future<XbSyncOutcome> _confirmWrittenProfile(_WrittenProfile pending) =>
      _db.profileMutations.run(_flavorId, pending.owner, () async {
        // Token storage can suspend while the user deletes the profile. Do not
        // carry an existence check or an ownership index across that wait.
        final belongs = await _ownsSession(pending.owner, pending.revision);
        if (!_isCurrent(pending.revision)) return XbSyncOutcome.skipped;
        final ids = await _db.findProfileIds(flavorId: _flavorId, userIdHash: pending.owner);
        if (!_isCurrent(pending.revision)) return XbSyncOutcome.skipped;
        final indexed = ids.contains(pending.id);
        if (!belongs) {
          if (indexed) await _discardProfile(pending.id, pending.owner);
          return XbSyncOutcome.skipped;
        }
        final exists = indexed && await _port.hasWrittenProfile(pending.id);
        if (!_isCurrent(pending.revision)) return XbSyncOutcome.skipped;
        if (!exists) return XbSyncOutcome.failed;
        if (ids.length > 1) {
          _queueDuplicateCleanup(ids, pending.id, pending.owner, pending.revision);
        }
        return XbSyncOutcome.ok;
      });

  Future<XbSyncOutcome> _runFollowUp(String ownerHash, int revision) {
    _forcedRefresh = _ForcedRefresh.preparing;
    _beginFreshRound();
    _notifyProgress(_onStarted);
    return _doSync(ownerHash, revision);
  }

  Future<XbSyncOutcome> _doSync(String ownerHash, int revision) async {
    _retryable = false;
    _transportFailure = false;
    _stage = 'get_url';
    if (!await _ownsSession(ownerHash, revision)) return XbSyncOutcome.skipped;
    if (_forcedRefresh == _ForcedRefresh.preparing ||
        (_retriedIdentity && _forcedRefresh == _ForcedRefresh.queued)) {
      // The fetch is still ahead of us. It serves a click queued during
      // credential recovery, but not one that arrives after we send it.
      _forcedRefresh = _ForcedRefresh.running;
    }
    // 1. 拿订阅 URL（含 token）。失败 → 用 getSubscription 区分无套餐 / 鉴权过期。
    final subUrlResult = await _service.getSubscribeUrl();
    if (!await _ownsSession(ownerHash, revision)) return XbSyncOutcome.skipped;
    if (subUrlResult case XbFailure(:final error)) {
      if (error is XbUnauthorized) return XbSyncOutcome.authExpired;
      if (error is XbNetwork && error.kind == XbNetworkKind.cancelled) {
        return XbSyncOutcome.skipped;
      }
      if (error is XbRateLimit) return XbSyncOutcome.failed;
      _retryable = error is XbNetwork;
      _transportFailure = _retryable;
      // Both SDK methods call getSubscribe. Let the next scheduled URL read
      // recover the download, rather than spending another round on a lookup
      // whose result cannot supply the URL. Keep the final no-plan/auth check.
      if (_retryable && _retryAttempt < _retryDelays.length) {
        return XbSyncOutcome.failed;
      }
      final sub = await _service.getSubscription();
      if (!await _ownsSession(ownerHash, revision)) {
        return XbSyncOutcome.skipped;
      }
      if (sub case XbFailure(:final error)) {
        if (error is XbUnauthorized) return XbSyncOutcome.authExpired;
        if (error is XbNetwork && error.kind == XbNetworkKind.cancelled) {
          return XbSyncOutcome.skipped;
        }
        if (error is XbRateLimit) {
          _retryable = false;
          _transportFailure = false;
        }
        return XbSyncOutcome.failed;
      }
      if (sub case XbSuccess(:final data)) {
        if (data.hasNoPlan) return XbSyncOutcome.noSubscription;
      }
      return XbSyncOutcome.failed;
    }
    final originalUrl = (subUrlResult as XbSuccess<String>).data;

    // 2. 按地区分组限并发下载 + 解密。
    _stage = 'download_decrypt';
    final vpnActive = _vpnActive();
    final recordWinner = _captureWinnerRecorder != null
        ? _captureWinnerRecorder()
        : _onWinnerHost;
    _downloadCancel = CancelToken();
    final endpoints = _endpoints;
    final result = await _encrypted.fetchWithFailOver(
      originalUrl,
      candidateHosts: _candidates(),
      endpoints: endpoints?.call(),
      mayStart: endpoints == null
          ? null
          : (endpoint) => _isCurrent(revision) && endpoints().contains(endpoint),
      vpnActive: vpnActive,
      cancelToken: _downloadCancel,
    );
    if (!await _ownsSession(ownerHash, revision)) return XbSyncOutcome.skipped;
    if (!result.isSuccess) {
      _retryable = result.failure == EncryptedSubscriptionFailure.network;
      _transportFailure = _retryable;
      return _mapFetchFailure(result.failure!);
    }

    return _applyCandidate(_ValidationCandidate(
      bytes: result.yamlBytes!, winnerHost: result.winnerEndpoint ?? _hostOf(result.winnerUrl),
      vpnActive: vpnActive, recordWinner: recordWinner,
      owner: ownerHash, revision: revision,
    ), replay: false);
  }

  Future<XbSyncOutcome> _applyCandidate(_ValidationCandidate candidate, {required bool replay}) async {
    final ownerHash = candidate.owner;
    final revision = candidate.revision;
    bool current() => _isCurrent(revision) && (!replay || identical(_candidate, candidate));
    _retryable = false;
    _transportFailure = false;
    final writeOutcome = await _db.profileMutations.run(
      _flavorId,
      ownerHash,
      () async {
        if (!await _ownsSession(ownerHash, revision) || !current()) {
          return XbSyncOutcome.skipped;
        }
        if (!_canValidateAtStartup || _validationCoreReady?.call() == false) {
          _stage = 'await_core_ready';
          return XbSyncOutcome.coreUnavailable;
        }
        _stage = 'lookup_profile';
        int? reservedId;
        try {
          final ids = await _db.findProfileIds(
            flavorId: _flavorId,
            userIdHash: ownerHash,
          );
          if (!await _ownsSession(ownerHash, revision)) {
            return XbSyncOutcome.skipped;
          }
          final liveIds = _port.currentProfileIds().toSet();
          final selected = _port.selectedProfileId;
          final existingId =
              ids.contains(selected) ? selected : (ids.where(liveIds.contains).firstOrNull ?? ids.firstOrNull);
          if (!await _ownsSession(ownerHash, revision)) {
            return XbSyncOutcome.skipped;
          }
          // Profile lookup and session reads may outlive the connection.
          if (_validationCoreReady?.call() == false) {
            _stage = 'await_core_ready';
            return XbSyncOutcome.coreUnavailable;
          }
          _stage = 'write_apply_profile';
          _notifyProgress(_onApplying);
          final newId = await _port.putFileProfile(
            profileId: existingId,
            recoveryOwner: ReservedProfileOwner(_flavorId, ownerHash, (id) async {
              final stop = _db.profileMutations.stopFor(_flavorId, ownerHash);
              if (stop == null || !(await stop).failures.containsKey(id)) return false;
              final owned = await _db.findProfileIds(
                flavorId: _flavorId,
                userIdHash: ownerHash,
              );
              if (!owned.contains(id)) {
                throw StateError('Profile reservation changed before recovery');
              }
              return true;
            }),
            yamlBytes: candidate.bytes,
            label: '我的套餐',
            // Once the write starts it owns the mutation lane. A forced refresh
            // runs after it; only an actual session end may delete this profile.
            isSessionCurrent: () => _isCurrent(revision),
            beforeWrite: (id) async {
              if (!await _ownsSession(ownerHash, revision)) {
                throw const ProfileSyncCancelled();
              }
              _stage = 'reserve_index';
              await _db.putIndex(
                profileId: id,
                flavorId: _flavorId,
                userIdHash: ownerHash,
              );
              reservedId = id;
              if (!await _ownsSession(ownerHash, revision)) {
                throw const ProfileSyncCancelled();
              }
              _stage = 'write_apply_profile';
            },
          );
          try {
            if (!await _ownsSession(ownerHash, revision)) {
              await _discardProfile(newId, ownerHash);
              return XbSyncOutcome.skipped;
            }
          } on _IdentityUnavailable {
            if (_isCurrent(revision)) {
              _pendingConfirmation = (owner: ownerHash, revision: revision, id: newId,
                winnerHost: candidate.winnerHost, vpnActive: candidate.vpnActive,
                recordWinner: candidate.recordWinner);
              _clearCandidate();
            }
            rethrow;
          }
          if (ids.length > 1) {
            _queueDuplicateCleanup(ids, newId, ownerHash, revision);
          }
        } on _IdentityUnavailable {
          rethrow; // Neither a bad profile nor proof of account change.
        } on ProfileValidationDeferred {
          _stage = 'await_core_ready';
          return XbSyncOutcome.coreUnavailable;
        } on ProfileSyncCancelled {
          if (reservedId != null) await _discardProfile(reservedId!, ownerHash);
          return XbSyncOutcome.skipped;
        } catch (e, s) {
          if (reservedId != null && !await _ownsSession(ownerHash, revision)) {
            await _discardProfile(reservedId!, ownerHash);
            return XbSyncOutcome.skipped;
          }
          _retryable = e is ProfileValidationUnavailable;
          final full = profileStorageFull(e);
          // Reuse the existing finite retry budget and owner/revision guards.
          // Report the real core failure when retries are exhausted; invalid
          // configuration and filesystem errors are never re-downloaded here.
          if (!_retryable || _retryAttempt >= _retryDelays.length) {
            SentryBootstrap.captureException(
              e is ProfileValidationUnavailable ? e.cause : e,
              stackTrace: s,
              where: full ? 'subscription storage full: $_stage' : 'subscription putProfile (validation/persistence)',
            );
          }
          if (full) return XbSyncOutcome.storageFull;
          return _retryable ? XbSyncOutcome.coreUnavailable : XbSyncOutcome.failed;
        }

        return XbSyncOutcome.ok;
      },
    );
    // Expiry may clear the payload while validation is still in flight.
    // Track its outcome independently: only a transient Core failure can
    // authorize a fresh read on a later Windows ready notification.
    final identity = (owner: ownerHash, revision: revision);
    if ((_validationCoreReady != null || _startupCoreReady != null) && _isCurrent(revision)) {
      if (writeOutcome == XbSyncOutcome.coreUnavailable &&
          _forcedRefresh != _ForcedRefresh.queued) {
        _deferredCoreRead = identity;
      } else if (writeOutcome != XbSyncOutcome.skipped &&
          _deferredCoreRead == identity) {
        _deferredCoreRead = null;
      }
    }
    if (writeOutcome == XbSyncOutcome.coreUnavailable && current() &&
        _forcedRefresh != _ForcedRefresh.queued) {
      if (!replay) {
        _candidate = candidate;
        _candidateExpiry = Timer(_candidateRetention, () {
          _retryTimer?.cancel();
          _retryGeneration++;
          _clearCandidate();
        });
      }
    } else if (identical(_candidate, candidate)) {
      _clearCandidate();
    }
    if (!_isCurrent(revision)) return writeOutcome;
    if (writeOutcome == XbSyncOutcome.coreUnavailable && !_canValidateAtStartup) {
      return XbSyncOutcome.waitingForCore;
    }
    if (writeOutcome != XbSyncOutcome.ok) return writeOutcome;

    // 4. 回馈命中 host（接线层可更新竞速 current sub；纯通知，失败无害）。
    final host = candidate.winnerHost;
    if (host != null && candidate.vpnActive == _vpnActive()) candidate.recordWinner?.call(host);
    _stage = 'complete';

    return XbSyncOutcome.ok;
  }

  /// R7.12 退出登录删 profile + 清索引（C7）。
  Future<void> clearForLogout(String userIdHash) async {
    await clearForSessionOwner(userIdHash);
  }

  /// SDK 已清 Token 时仍以认证编排保留的旧归属清理，不读取当前（可能为 B）的 Token。
  /// 在任何 await 前封住服务；不等待慢下载/内核校验，晚到响应由会话 guard 丢弃。
  /// 清理失败保留该条索引并继续其他记录，最后报告失败，便于后续恢复。
  Future<void> clearForSessionOwner(String ownerHash) {
    _loggingOut = true;
    dispose();
    _forcedRefresh = _ForcedRefresh.none;
    if (ownerHash.isEmpty || ownerHash == 'anon') return Future<void>.value();
    // 同一个已经结束的服务只清理一次。重复认证失败/登出通知不能在新会话开始后
    // 再次按 owner 扫描，误删新会话刚创建的 Profile。
    if (_cleanupOwnerHash != null && _cleanupOwnerHash != ownerHash) {
      return Future<void>.error(StateError('Session cleanup owner changed'));
    }
    _cleanupOwnerHash = ownerHash;
    return _cleanupFuture ??= _clearSessionOwner(ownerHash);
  }

  Future<void> _clearSessionOwner(String ownerHash) async {
    final (:stop, :cleanup) = _db.profileMutations.runSessionCleanup(
      _flavorId,
      ownerHash,
      deactivate: () => _deactivateSessionOwner(ownerHash),
      clear: (stops) => _clearSessionOwnerNow(ownerHash, stops),
    );
    if (stop == null) return cleanup;
    // Do not hold logout UI behind an uninterruptible file/core operation.
    // The queued cleanup precedes subsequent same-owner writes, even after the
    // provider is disposed. Its errors are observed and ownership is retained.
    _deferredSessionCleanup = cleanup.then<bool>(
      (_) => true,
      onError: (Object error, StackTrace stack) {
        SentryBootstrap.captureException(
          error,
          stackTrace: stack,
          where: 'subscription deferred session cleanup',
        );
        return false;
      },
    );
    // Preserve logout's immediate stop of the selected owned VPN Profile.
    // Only destructive disk cleanup waits for the persistence lane.
    final failures = (await stop).failures;
    if (failures.isNotEmpty) {
      final (error, stack) = failures.values.first;
      Error.throwWithStackTrace(error, stack);
    }
  }

  Future<ProfileStopResults> _deactivateSessionOwner(String ownerHash) async {
    final ids = await _db.findProfileIds(
      flavorId: _flavorId,
      userIdHash: ownerHash,
    );
    final stops = ProfileStopResults();
    for (final id in ids) {
      try {
        await _port.deactivateProfile(id);
        stops.confirmed.add(id);
      } catch (error, stack) {
        stops.failures[id] = (error, stack);
        SentryBootstrap.captureException(
          error,
          stackTrace: stack,
          where: 'subscription session deactivation',
        );
      }
    }
    return stops;
  }

  ProfileRecoveryOwner _deletionOwner(String owner, int id, ProfileStopResults? stops) =>
      stops?.confirmed.contains(id) == true
          ? DeactivatedProfileOwner(_flavorId, owner, id)
          : ProfileRecoveryOwner(_flavorId, owner);

  Future<void> _clearSessionOwnerNow(String ownerHash, ProfileStopResults stops) async {
    // Re-read inside the lane: a prior write may have reserved another ID.
    final ids = await _db.findProfileIds(
      flavorId: _flavorId,
      userIdHash: ownerHash,
    );
    final failures = stops.failures.keys.toList();
    for (final id in ids) {
      if (stops.failures.containsKey(id)) continue;
      try {
        await _port.deleteProfile(
          id,
          recoveryOwner: _deletionOwner(ownerHash, id, stops),
        );
        await _db.deleteByProfileId(id);
      } catch (e, s) {
        failures.add(id);
        SentryBootstrap.captureException(
          e,
          stackTrace: s,
          where: 'subscription session cleanup',
        );
      }
    }
    if (failures.isNotEmpty) {
      throw StateError('Session Profile cleanup failed for IDs: $failures');
    }
  }

  /// 显式登出的兼容入口，必须仍持有旧 Token。认证失效时使用 clearForSessionOwner，
  /// 因 SDK 此时可能已经删除 Token。立即封住旧服务，不等待在途下载/校验。
  Future<void> clearForCurrentUser() async {
    _loggingOut = true;
    dispose();
    final userIdHash = await _currentUserIdHash();
    await clearForSessionOwner(userIdHash);
  }

  /// Explicit orphan cleanup must retain ownership until file deletion succeeds.
  /// Never race the in-flight reservation/write or scan another account's data.
  Future<void> validateProfileIndex() async {
    if (_inFlight != null || _disposed || _loggingOut || _reconciling) return;
    _reconciling = true;
    try {
      final revision = _sessionRevision();
      final owner = await _currentUserIdHash();
      if (!await _ownsSession(owner, revision)) return;
      await _db.profileMutations.run(_flavorId, owner, () async {
        if (!await _ownsSession(owner, revision)) return;
        final ids = await _db.findProfileIds(
          flavorId: _flavorId,
          userIdHash: owner,
        );
        for (final id in ids) {
          if (!await _ownsSession(owner, revision)) return;
          if (!_port.currentProfileIds().contains(id)) {
            await _port.deleteProfile(
              id,
              recoveryOwner: ProfileRecoveryOwner(_flavorId, owner),
            );
            await _db.deleteByProfileId(id);
          }
        }
      });
    } finally {
      _reconciling = false;
    }
  }

  // ───────── helpers ─────────

  /// 加密订阅拉取失败 → 同步结果（呼应错误透传：业务类各有语义，网络/解密类归 failed）。
  XbSyncOutcome _mapFetchFailure(EncryptedSubscriptionFailure f) => switch (f) {
    EncryptedSubscriptionFailure.unauthorized => XbSyncOutcome.authExpired,
    EncryptedSubscriptionFailure.subscriptionExpired =>
      XbSyncOutcome.subscriptionExpired,
    EncryptedSubscriptionFailure.trafficExhausted =>
      XbSyncOutcome.trafficExhausted,
    EncryptedSubscriptionFailure.noActivePlan => XbSyncOutcome.noSubscription,
    EncryptedSubscriptionFailure.noSubscribeUrl ||
    EncryptedSubscriptionFailure.serverNotConfigured ||
    EncryptedSubscriptionFailure.network ||
    EncryptedSubscriptionFailure.decryptFailed ||
    EncryptedSubscriptionFailure.unknown => XbSyncOutcome.failed,
  };

  /// Only the original-URL fallback lacks a configured mirror.
  String? _hostOf(String? url) {
    if (url == null) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty || !{'http', 'https'}.contains(uri.scheme)) return null;
    return uri.origin;
  }

  Future<String> _currentUserIdHash() async {
    final token = await _tokenStorage.readToken();
    return userIdHashFromToken(token);
  }

  bool _isCurrent(int revision) =>
      !_disposed && !_loggingOut && _sessionRevision() == revision;

  Future<String?> _readSyncToken(int revision) async {
    try {
      return await _tokenStorage.readToken();
    } catch (_) {
      if (!_isCurrent(revision)) return null;
      if (_validationCoreReady == null || _inFlight == null) rethrow;
      if (_retriedIdentity) throw const _IdentityUnavailable();
      _retriedIdentity = true;
      try {
        return await _tokenStorage.readToken();
      } catch (_) {
        if (!_isCurrent(revision)) return null;
        throw const _IdentityUnavailable();
      }
    }
  }

  Future<bool> _ownsSession(String ownerHash, int revision) async {
    if (!_isCurrent(revision)) return false;
    final token = await _readSyncToken(revision);
    return _isCurrent(revision) &&
        token != null &&
        token.isNotEmpty &&
        userIdHashFromToken(token) == ownerHash;
  }

  Future<void> _discardProfile(int profileId, String ownerHash) async {
    final stop = _db.profileMutations.stopFor(_flavorId, ownerHash);
    final stops = stop == null ? null : await stop;
    if (stops?.failures.containsKey(profileId) == true) return;
    // The write or stop may have outlived the reservation, even without logout.
    final owned = await _db.findProfileIds(flavorId: _flavorId, userIdHash: ownerHash);
    if (!owned.contains(profileId)) return;
    // Logout started during the read. Its queued cleanup now owns deletion.
    if (stop == null && _db.profileMutations.stopFor(_flavorId, ownerHash) != null) return;
    await _port.deleteProfile(
      profileId,
      recoveryOwner: _deletionOwner(ownerHash, profileId, stops),
    );
    await _db.deleteByProfileId(profileId);
  }

  /// Enqueue behind the commit without waiting for a destructive operation in
  /// the user-facing flight. Never time out or unlock an outstanding delete.
  void _queueDuplicateCleanup(List<int> ids, int keep, String owner, int revision) {
    if (_waitingForCleanup || _forcedRefresh == _ForcedRefresh.queued) return;
    final cleanup = _db.profileMutations.runCleanup(_flavorId, owner, () async {
      if (!_isCurrent(revision) || !await _port.hasWrittenProfile(keep)) return;
      final owned = await _db.findProfileIds(flavorId: _flavorId, userIdHash: owner);
      if (!owned.contains(keep)) return;
      for (final id in ids) {
        if (id == keep || !owned.contains(id)) continue;
        if (!await _ownsSession(owner, revision) || _port.selectedProfileId != keep) return;
        await _discardProfile(id, owner);
      }
    }).catchError((Object error, StackTrace stack) {
      SentryBootstrap.captureException(error, stackTrace: stack, where: 'subscription duplicate cleanup');
    });
    _watchCleanup(cleanup, owner, revision);
  }

  bool _queueBehindCleanup(String owner, int revision, bool force) {
    final busy = _db.profileMutations.cleanupFor(_flavorId, owner);
    if (busy == null) return false;
    final alreadyForced = _afterCleanup == (revision: revision, force: true);
    _afterCleanup = (revision: revision, force: force || alreadyForced || _forcedRefresh == _ForcedRefresh.queued);
    if (!_waitingForCleanup) _watchCleanup(busy, owner, revision);
    return true;
  }

  void _watchCleanup(Future<void> cleanup, String owner, int revision) {
    _waitingForCleanup = true;
    unawaited(cleanup.then<void>((_) async {
      final flight = _inFlight;
      if (flight != null) await flight.future;
      _waitingForCleanup = false;
      final next = _afterCleanup;
      _afterCleanup = null;
      if (next != null && next.revision == revision && _isCurrent(revision)) {
        await _sync(force: next.force, retryOwner: owner);
      }
    }));
  }
}
