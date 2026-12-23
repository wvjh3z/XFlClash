/// API / 订阅 endpoint 竞速 + 被动健康检查 + 地区感知（R15.C / B4 / 决策 #10 / D10 / v0.2 R4.9）。
///
/// **What**：维护「当前 api/subscription endpoint」内存状态（不持久化 R15.C.16），失败立即切换 /
/// 网络变化重选 / 30 分钟切换 ≥5 次重新完整竞速 / onResume 异步竞速。
///
/// **竞速**：并发 GET `/guest/comm/config`，首个通过状态和配置结构检查的候选胜出。
/// **failOver 串行化锁（B4）**：同一有效轮次复用 Future，换网后允许发起新轮。
/// **决策 #10**：请求级换址由 SDK 按操作策略与取消预算控制。
/// **D10 null 兜底**：竞速前 current 为 null → 调用方回退 endpoints.first。
///
/// **🔵 v0.2 R4.9 地区感知**：endpoint 带 `region`（overseas/cn/unknown）。竞速按 VPN 开关状态
/// 分档（[vpnActive]）：
/// - **VPN 未开**：全部 endpoint 平等竞速（纯比速度）。
/// - **VPN 已开**：先在「海外档」竞速；海外全不可达 → 退「国内+未知档」兜底（保命不卡死）。
/// VPN 开关切换 → 调 [setVpnActive] 触发重竞速（用新档位重选）。
///
/// 永不抛（Property 1）：竞速 / 切换失败保持当前值。注入 dio 工厂便于测试。
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier, VoidCallback, listEquals;

import '../config/bootstrap_constants.dart';
import 'xboard_release_dio.dart';
import '../models/bootstrap_payload.dart';
import 'sentry_bootstrap.dart';

/// 竞速探针：给定 endpoint url 返回是否 2xx 可达（默认 GET /guest/comm/config）。
typedef EndpointProbe = Future<bool> Function(String endpoint);

/// endpoint 切换回调（hook 到 XBoardSDK.switchBaseUrl + apiEndpointProvider）。
typedef OnEndpointSwitch = void Function(String endpoint);

/// Guest-config observations only. An API selection may survive a failed probe.
typedef PanelCheck = ({bool reachable, DateTime at});

/// A request may adopt the SDK winner it selected itself, but never a switch
/// from another request, a probe or a previous network/candidate generation.
class ApiReadOrigin {
  ApiReadOrigin._(this._race)
      : _revision = _race._apiRevision,
        _base = _race._currentApi;

  final EndpointRaceController _race;
  int _revision;
  String? _base;
  bool _claimed = false;
  String? get base => _base;
  bool get current => !_race._disposed && _revision == _race._apiRevision;

  // ApiRecovery calls onSuccess in the async context of the initiating GET.
  // Only bind the GET itself, never a caller's other concurrent requests.
  Future<T> track<T>(Future<T> Function() read) =>
      runZoned(read, zoneValues: {_race._readOriginKey: this});
}

class EndpointRaceController {
  EndpointRaceController({
    EndpointProbe? probe,
    this.applyApi,
    this.onApiSwitch,
    this.onSubscriptionSwitch,
    this.onSubscriptionAvailable,
    this.onVerifiedNetwork,
    Dio? dio,
    bool vpnActive = false,
  }) : _vpnActive = vpnActive,
       _now = DateTime.now {
    final transport = probe == null ? (dio ?? _defaultProbeDio()) : null;
    _ownedProbeDio = probe == null && dio == null ? transport : null;
    _probe = probe ?? _defaultProbe(transport!);
  }

  late final EndpointProbe _probe;
  Dio? _ownedProbeDio;
  int _networkGeneration = 0;
  int get networkGeneration => _networkGeneration;
  final _panel = ValueNotifier<PanelCheck?>(null);
  ValueListenable<PanelCheck?> get panelCheck => _panel;
  int _sdkResponses = 0;
  // SDK selection supersedes pending address changes, not a guest probe's
  // ability to verify the current network. Only a new probe/context does that.
  int _sdkSwitches = 0;

  // Keep the first observation available to support, but wait for a second
  // failed round before warning the user. Timers belong to the controller so
  // rebuilding the header cannot restart the retry budget.
  static const panelLifetime = Duration(minutes: 5);
  static const _retrySeconds = [5, 30, 60, 120];
  static const _cooldownTick = Duration(seconds: 5);
  static const _maxCooldownTicks = 12;
  int _panelFailures = 0;
  int _scheduledProbes = 0;
  int _cooldownTicks = 0;
  Set<String>? _waitingForCooldown;
  int _visibleHeaders = 0;
  bool _panelForeground = true;
  int? _activePanelGeneration;
  Timer? _panelTimer;
  bool _retryPending = false;
  ({int generation, bool panelOnly, Future<void> work, Map<String, Future<bool>> probes})? _panelRace;

  bool get showPanelWarning => _panelFailures >= 2;

  VoidCallback watchPanelRecovery() {
    _visibleHeaders++;
    _schedulePanelRetry();
    return () {
      if (--_visibleHeaders == 0) _pausePanelRetry();
    };
  }

  // A paused app may not render another frame to detach its header.
  void setPanelForeground(bool foreground) {
    if (_disposed || foreground == _panelForeground) return;
    _panelForeground = foreground;
    if (foreground) {
      _schedulePanelRetry();
    } else {
      _pausePanelRetry();
    }
  }

  void _pausePanelRetry() {
    _cancelPanelTimer();
    final running = _panelRace;
    if (!_disposed && running != null && running.panelOnly &&
        running.generation == _apiGeneration && _panelFailures > 0) {
      // Discard the response and prevent a deferred regional tier from starting.
      _invalidateApiProbe();
      _retryPending = true;
    }
  }

  void _cancelPanelTimer() {
    _panelTimer?.cancel();
    _panelTimer = null;
  }

  void _clearPanel() {
    _cancelPanelTimer();
    _panelFailures = 0;
    _scheduledProbes = 0;
    _cooldownTicks = 0;
    _waitingForCooldown = null;
    _retryPending = false;
    _panel.value = null;
  }

  void _observePanel(bool reachable, {bool manual = false, bool timed = false}) {
    if (_disposed) return;
    final now = _now();
    final previous = _panel.value;
    // The initial connectivity notification can run another full race just
    // 300 ms after startup. Its success is useful; its failure is not yet a
    // separate confirmation. Keep the original deadline and diagnostic time.
    if (!reachable && !manual && !timed && _panelFailures == 1 &&
        previous != null && now.difference(previous.at) < Duration(seconds: _retrySeconds.first)) {
      return;
    }
    _cancelPanelTimer();
    _cooldownTicks = 0;
    _waitingForCooldown = null;
    if (reachable || previous == null ||
        now.difference(previous.at) >= panelLifetime) {
      _panelFailures = 0;
      _scheduledProbes = 0;
    }
    if (!reachable) {
      _panelFailures++;
      if (manual && _panelFailures == 1) _panelFailures = 2;
    }
    _retryPending = !reachable && _panelFailures <= _retrySeconds.length;
    _panel.value = (reachable: reachable, at: now);
    _schedulePanelRetry();
  }

  void _schedulePanelRetry() {
    if (_disposed || !_retryPending || _scheduledProbes >= _retrySeconds.length ||
        !_panelForeground || _visibleHeaders == 0 ||
        _panelTimer != null || _activePanelGeneration == _apiGeneration) {
      return;
    }
    if (_waitingForCooldown != null && _cooldownTicks >= _maxCooldownTicks) return;
    final delay = _waitingForCooldown != null
        ? _cooldownTick
        : Duration(seconds: _retrySeconds[_panelFailures - 1]);
    final age = _now().difference(_panel.value!.at);
    if (age.isNegative || age + delay >= panelLifetime) return;
    _panelTimer = Timer(delay, () {
      _panelTimer = null;
      if (_disposed || !_panelForeground || _visibleHeaders == 0 || !_retryPending ||
          _activePanelGeneration == _apiGeneration) {
        return;
      }
      // Check local health only. After a partial attempt wait for the omitted
      // origins too, instead of polling the same eligible peer every 5 s.
      final waiting = _waitingForCooldown;
      if (waiting != null) _cooldownTicks++;
      final candidates = waiting ?? _apiEndpoints.map((e) => e.url).toSet();
      if (candidates.every((url) => !(apiEndpointAvailable?.call(url) ?? true))) {
        _waitingForCooldown = candidates;
        _schedulePanelRetry();
        return;
      }
      _waitingForCooldown = null;
      // Keep the schedule pending until a verdict replaces it. A manual
      // takeover can be cancelled while the header is hidden. Dispatch still
      // costs a round and the active generation prevents a duplicate timer.
      _scheduledProbes++;
      unawaited(_raceApi(_apiEndpoints, panelOnly: true));
    });
  }

  Future<void> retryPanel({required bool Function() current, required Future<void> cancelled}) async {
    final running = _panelRace;
    if (running != null && running.generation == _apiGeneration) {
      if (_apiEndpoints.every((e) => running.probes.containsKey(e.url))) {
        await Future.any([running.work, cancelled]);
        return;
      }
      // Take ownership before starting missing URLs. The old regional race
      // can no longer dispatch its next tier or publish a competing result.
      await _recheckApi(current: current, cancelled: cancelled, shared: running.probes);
      return;
    }
    await recheckApi(current: current, cancelled: cancelled);
  }

  void _beginPanelRound(int generation) {
    if (_panelFailures != 1) _cancelPanelTimer();
    _activePanelGeneration = generation;
  }

  void _endPanelRound(int generation) {
    if (_activePanelGeneration != generation) return;
    _activePanelGeneration = null;
    _schedulePanelRetry();
  }
  final OnEndpointSwitch? onApiSwitch;
  /// Synchronously apply and verify the SDK base before publishing a selection.
  final bool Function(String)? applyApi;
  final OnEndpointSwitch? onSubscriptionSwitch;
  /// Clears the published preference without treating a reset as a winner.
  void Function()? onSubscriptionReset;
  final void Function()? onSubscriptionAvailable;
  final void Function()? onVerifiedNetwork;
  int _verificationWindow = 0, _publishedWindow = 0;
  int? _armedNetwork;
  Timer? _nodeRace;
  int? _nodeProbeGeneration;

  /// Unlike a physical network reset, this only supersedes API probes.
  /// The SDK and its in-flight business requests keep their working base.
  void confirmedNodeChanged() {
    if (_disposed || !_vpnActive || _apiEndpoints.isEmpty) return;
    _nodeRace?.cancel();
    _invalidateApiProbe();
    _clearPanel();
    final generation = _nodeProbeGeneration = _apiGeneration;
    _nodeRace = Timer(const Duration(milliseconds: 300), () async {
      if (_disposed || generation != _apiGeneration || !_vpnActive) return;
      armExplicitRecovery();
      _nodeProbeGeneration = generation + 1;
      try {
        await raceApi(_apiEndpoints);
      } finally {
        if (_nodeProbeGeneration == generation + 1) _nodeProbeGeneration = null;
      }
    });
  }

  void forgetNodeChange() {
    _nodeRace?.cancel();
    _nodeRace = null;
    if (_nodeProbeGeneration == _apiGeneration) _invalidateApiProbe();
    _nodeProbeGeneration = null;
  }

  /// A burst of physical/VPN events shares the debounced verification window.
  void armNetworkRecovery() {
    if (_armedNetwork != _networkGeneration) armExplicitRecovery();
  }

  /// An explicit guest-config recheck or a genuine foreground transition can
  /// verify recovery even where the OS only reports Wi-Fi -> Wi-Fi.
  void armExplicitRecovery() {
    if (_armedNetwork == _networkGeneration && _verificationWindow != _publishedWindow) return;
    _armedNetwork = _networkGeneration;
    _verificationWindow++;
  }

  void _verifiedNetwork() {
    SentryBootstrap.tagConnectivity(online: true);
    if (_armedNetwork != _networkGeneration || _publishedWindow == _verificationWindow) return;
    _publishedWindow = _verificationWindow;
    onVerifiedNetwork?.call();
  }

  /// 可注入的时钟（测试用），默认 wall clock。
  DateTime Function() _now;

  /// VPN 当前是否开启（R4.9；由 xboard_module listen isStartProvider 注入）。
  bool _vpnActive;

  final _readOriginKey = Object();
  int _apiRevision = 0;
  ApiReadOrigin captureApiRead() => ApiReadOrigin._(this);

  String? _selectedApi;
  String? get _currentApi => _selectedApi;
  set _currentApi(String? value) {
    if (_selectedApi != value) _apiRevision++;
    _selectedApi = value;
  }
  // Guest config only hints at reachability. A subscription that actually
  // passed download, validation and application owns the preference.
  String? _probedSub;
  String? _verifiedSub;
  String? get _currentSub => _verifiedSub ?? _probedSub;

  Completer<void>? _apiInitialization;
  bool _apiStartupActive = false;
  // The pending first probe may move from bootstrap to a manual check and
  // back. Only its latest generation can finish the readiness gate.
  int? _firstApiGeneration;
  Timer? _firstApiHandoff;
  bool _firstApiRecheck = false;

  bool get _hasFirstApiProbe =>
      _currentApi == null &&
      ((_apiStartupActive && _apiNeedsStartupProbe) ||
          _firstApiGeneration == _apiGeneration);

  // Invalidate the previous result immediately, but retain the readiness
  // gate across the observer's debounce or the gap before a new pool races.
  void _invalidateApiProbe() {
    final transfer = _currentApi == null && _firstApiGeneration == _apiGeneration;
    _apiGeneration++;
    if (!transfer) return;
    if (_apiEndpoints.isEmpty) {
      _releaseApiWaiters();
      return;
    }
    _firstApiGeneration = _apiGeneration;
    // Offline networks may never start another round. Bound the handoff,
    // not the next probe, and do not extend it on repeated invalidations.
    _firstApiHandoff ??= Timer(kBootstrapPerMirrorTimeout, () {
      _firstApiHandoff = null;
      final pending = _firstApiGeneration;
      if (pending != null) _finishFirstApiProbe(pending);
    });
  }

  void _claimFirstApiProbe(int generation) {
    _firstApiHandoff?.cancel();
    _firstApiHandoff = null;
    _firstApiGeneration = generation;
  }

  void _finishFirstApiProbe(int generation) {
    if (_firstApiGeneration != generation) return;
    _firstApiGeneration = null;
    _firstApiRecheck = false;
    if (!_apiStartupActive) _releaseApiWaiters();
  }

  /// Hold early update checks until an API probe succeeds or startup finishes.
  void beginApiInitialization() {
    _apiStartupActive = true;
    _apiInitialization ??= Completer<void>();
  }

  void finishApiInitialization() {
    _apiStartupActive = false;
    if (!_disposed && _hasFirstApiProbe) return;
    _releaseApiWaiters();
  }

  /// Session shutdown must not turn a cancelled page check into a new probe.
  void cancelInitialApiProbe() {
    if (_disposed || !_hasFirstApiProbe) return;
    _firstApiGeneration = null;
    _apiGeneration++;
    _apiNeedsStartupProbe = _apiEndpoints.isNotEmpty;
    _releaseApiWaiters();
  }

  void _releaseApiWaiters() {
    _firstApiHandoff?.cancel();
    _firstApiHandoff = null;
    _firstApiGeneration = null;
    _firstApiRecheck = false;
    final pending = _apiInitialization;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  bool get apiInitializationPending => _apiStartupActive;

  Future<bool> waitForApiReady() async {
    if (!_disposed && _currentApi == null) {
      await _apiInitialization?.future;
    }
    return !_disposed && _currentApi != null;
  }

  bool isApiReadyFor(String? baseUrl) =>
      !_disposed &&
      _currentApi != null &&
      baseUrl != null &&
      BootstrapPayload.normalizeEndpoint(baseUrl) ==
          BootstrapPayload.normalizeEndpoint(_currentApi!);

  /// 完整 endpoint 列表（含 region，failOver / 重竞速复用）。
  List<BootstrapEndpoint> _apiEndpoints = const [];
  List<BootstrapEndpoint> get apiCandidates => List.unmodifiable(_apiEndpoints);
  bool isApiCandidate(String base) {
    final normalized = BootstrapPayload.normalizeEndpoint(base);
    return !_disposed && _apiEndpoints.any((e) => e.url == normalized);
  }
  // Keep the configured pool for downloads: only a genuinely empty pool
  // permits fallback to the original subscription URL.
  List<BootstrapEndpoint> _subEndpoints = const [];
  List<BootstrapEndpoint> _subProbeEndpoints = const [];

  /// Each pool has its own rolling switch window, even for identical URLs.
  final List<DateTime> _apiSwitchTimes = [];
  final List<DateTime> _subSwitchTimes = [];

  /// 累计完整竞速次数（DD-23 `endpoint.race_attempts` tag，W5.7）。
  int _raceAttempts = 0;

  /// Only share work within the probe generation and SDK selection that started it.
  ({int generation, int switches, Future<void> work})? _inFlightFailOver;

  /// R4.2：订阅 failOver 串行化锁（与 API failOver 独立，互不阻塞）。
  ({int generation, Future<void> work})? _inFlightSubFailOver;

  /// 当前 api endpoint（D10：null = 未竞速胜出，调用方回退 endpoints.first）。
  String? get currentApiEndpoint => _currentApi;

  /// 当前 subscription endpoint（D10 同上）。
  String? get currentSubscriptionEndpoint => _currentSub;

  /// Legacy string view. Production uses typed endpoints to retain region tiers.
  List<String> subscriptionCandidates() {
    return subscriptionEndpoints().map((e) => e.url).toList();
  }

  /// Seed synchronously before authentication triggers or API winner callbacks.
  void seedEndpoints(List<BootstrapEndpoint> api, List<BootstrapEndpoint> sub) {
    if (_disposed) return;
    _replaceApiCandidates(api);
    _replaceSubscriptionCandidates(sub);
  }

  // A bootstrap config can arrive while either pool already has a live race.
  // Only a new candidate set needs an initial probe of its own.
  bool _apiNeedsStartupProbe = false;
  bool _subNeedsStartupProbe = false;
  int _subGeneration = 0;
  int _subscriptionPoolRevision = 0;

  // Resolve duplicate region labels once, consistently for guest probes,
  // SDK requests, manual failover and subscription downloads.
  static List<BootstrapEndpoint> _unique(List<BootstrapEndpoint> input) {
    final seen = <String>{};
    return List.unmodifiable(input.map((e) => e.normalized()).where(
      (e) => e.url.isNotEmpty && seen.add(e.url),
    ));
  }

  void _replaceSubscriptionCandidates(List<BootstrapEndpoint> input) {
    final next = _unique(input);
    if (listEquals(_subEndpoints, next)) return;
    _subEndpoints = next;
    _subProbeEndpoints = next
        .where((entry) => BootstrapPayload.isApiBase(entry.url))
        .toList(growable: false);
    _subGeneration++;
    _subscriptionPoolRevision++;
    _subNeedsStartupProbe = _subProbeEndpoints.isNotEmpty;
    _resetSubscriptionPreference();
  }

  void _resetSubscriptionPreference() {
    _verifiedSub = null;
    _probedSub = null;
    _subSwitchTimes.clear();
    onSubscriptionReset?.call();
  }
  int _apiGeneration = 0;
  bool _disposed = false;

  List<BootstrapEndpoint> subscriptionEndpoints() {
    final entries = _subEndpoints.toList();
    final winner = entries.where((e) => e.url == _currentSub).firstOrNull;
    if (winner != null) {
      entries.remove(winner);
      entries.insert(0, winner);
    }
    // Actual downloader partitions these typed candidates, so a domestic winner
    // cannot accidentally jump ahead of the overseas tier on the next request.
    if (!_vpnActive) return entries;
    return [
      ...entries.where((e) => e.region == BootstrapRegion.overseas),
      ...entries.where((e) => e.region != BootstrapRegion.overseas),
    ];
  }

  /// Bind preference bookkeeping to the network and pool where a download began.
  /// Valid downloaded data may still be saved after this recorder expires.
  void Function(String) captureSubscriptionWinnerRecorder() {
    final generation = _networkGeneration;
    final poolRevision = _subscriptionPoolRevision;
    return (host) {
      if (!_disposed && generation == _networkGeneration &&
          poolRevision == _subscriptionPoolRevision) {
        rememberSubscriptionWinner(host);
      }
    };
  }

  /// Actual download success is bookkeeping only, never a new sync trigger.
  void rememberSubscriptionWinner(String host) {
    if (!_disposed && _subProbeEndpoints.any((e) => e.url == host)) {
      _subNeedsStartupProbe = false;
      _subGeneration++;
      _verifiedSub = host;
      onSubscriptionSwitch?.call(host);
    }
  }

  /// 当前 VPN 状态（测试 / 调试可读）。
  bool get vpnActive => _vpnActive;

  /// 测试注入时钟。
  // ignore: use_setters_to_change_properties
  void debugSetClock(DateTime Function() clock) => _now = clock;

  /// Business TLS policy, inherited proxy routing and no pooled CONNECT reuse.
  static Dio _defaultProbeDio() {
    final dio = buildReleasedIsolatedDio(timeout: kBootstrapPerMirrorTimeout);
    dio.options.responseType = ResponseType.json;
    return dio;
  }

  static EndpointProbe _defaultProbe(Dio dio) => (endpoint) async {
    try {
      final resp = await dio
          .getUri<Object?>(
            Uri.parse('$endpoint/api/v1/guest/comm/config'),
            options: Options(followRedirects: false),
          )
          .timeout(kBootstrapPerMirrorTimeout);
      final code = resp.statusCode ?? 0;
      if (code < 200 || code >= 300) return false;
      Object? data = resp.data;
      if (data is String) {
        try {
          data = jsonDecode(data);
        } catch (_) {
          return false;
        }
      }
      return data is Map &&
          data['data'] is Map &&
          (!data.containsKey('success') || data['success'] == true) &&
          (!data.containsKey('status') || data['status'] == 'success');
    } catch (_) {
      return false;
    }
  };

  /// VPN 开关状态变化（R4.9）：更新状态 + 用新档位重新竞速 api/sub（不阻塞调用方）。
  void setVpnActive(bool active, {bool rerace = true}) {
    if (_disposed || active == _vpnActive) return;
    networkChanged(vpnActive: active, rerace: rerace);
  }

  /// Invalidate old probes immediately, before a caller's debounce expires.
  /// Keep the last API for existing requests; only a successful probe replaces it.
  void networkChanged({bool? vpnActive, bool rerace = true}) {
    if (_disposed) return;
    forgetNodeChange();
    if (vpnActive != null) _vpnActive = vpnActive;
    _networkGeneration++;
    _apiRevision++;
    _invalidateApiProbe();
    _clearPanel();
    _subGeneration++;
    _resetSubscriptionPreference();
    _apiSwitchTimes.clear();
    resetApiEndpointHealth?.call();
    if (rerace) {
      armNetworkRecovery();
      refreshRaceInBackground();
    }
  }

  ({Object token, bool Function() valid})? _manualRound;
  void Function(String)? onManualApiReachable;

  /// User initiated guest-config probes may revalidate cooling origins.
  /// Never clear route quarantine or submit credentials. Late results cannot switch API.
  Future<bool?> recheckApi({
    required bool Function() current,
    Future<void>? cancelled,
    Duration timeout = const Duration(seconds: 10),
  }) => _recheckApi(current: current, cancelled: cancelled, timeout: timeout);

  Future<bool?> _recheckApi({
    required bool Function() current,
    Future<void>? cancelled,
    Duration timeout = const Duration(seconds: 10),
    Map<String, Future<bool>>? shared,
  }) async {
    if (_disposed || !current()) return null;
    if (_apiEndpoints.isEmpty) return false;
    // Only a still-owned round blocks duplicates. An abandoned page/input or
    // changed network must not hold up a new user request until its timeout.
    if (_manualRound?.valid() ?? false) return null;
    final inheritedFirst = _hasFirstApiProbe;
    _apiNeedsStartupProbe = false;
    final token = Object();
    final generation = ++_apiGeneration;
    _beginPanelRound(generation);
    if (inheritedFirst) _claimFirstApiProbe(generation);
    final responses = _sdkResponses;
    final switches = _sdkSwitches;
    final network = _networkGeneration;
    final candidates = List<BootstrapEndpoint>.of(_apiEndpoints);
    var abandoned = false;
    bool ownsRound() =>
        !_disposed &&
        generation == _apiGeneration &&
        switches == _sdkSwitches &&
        network == _networkGeneration;
    bool valid() {
      if (!ownsRound() || abandoned) return false;
      if (!current()) abandoned = true;
      return !abandoned;
    }
    _manualRound = (token: token, valid: valid);
    try {
      final probe = _race(_orderByRegion(candidates), shared: shared);
      final winner = await (cancelled == null
          ? probe
          : Future.any<String?>([
              probe,
              cancelled.then<String?>((_) {
                abandoned = true;
                return null;
              }),
            ])).timeout(timeout);
      if (!valid()) return null;
      if (winner == null) {
        if (responses != _sdkResponses) return null;
        _observePanel(false, manual: true);
        return false;
      }
      if (!(applyApi?.call(winner) ?? true)) return false;
      armExplicitRecovery();
      onManualApiReachable?.call(winner);
      final changed = _currentApi != null && _currentApi != winner;
      _currentApi = winner;
      _observePanel(true);
      onApiSwitch?.call(winner);
      if (changed) _recordApiSwitch(alreadyRaced: true);
      _verifiedNetwork();
      _releaseApiWaiters();
      return true;
    } on TimeoutException {
      if (!valid() || responses != _sdkResponses) return null;
      _observePanel(false, manual: true);
      return false;
    } catch (_) {
      return valid() && responses == _sdkResponses ? false : null;
    } finally {
      // A superseded round may finish after its replacement has started.
      if (identical(_manualRound?.token, token)) {
        _manualRound = null;
        if (inheritedFirst && abandoned && ownsRound() && _currentApi == null) {
          // Use a fresh, page-independent guest probe. Never reuse the
          // abandoned result, replay credentials or restart subscriptions.
          _firstApiRecheck = true;
          unawaited(_raceApi(_apiEndpoints));
        }
      }
      _finishFirstApiProbe(generation);
      _endPanelRound(generation);
    }
  }

  /// API endpoint 完整竞速（R15.C.15/19 + R4.9 地区感知）：按 VPN 状态分档竞速。
  Future<void> raceApi(List<BootstrapEndpoint> apiEndpoints) =>
      _raceApi(apiEndpoints);

  /// Bootstrap cancellation affects only its own probes. A new network round
  /// or a real subscription download can supersede them independently.
  Future<void> raceStartup({
    required bool Function() current,
    required bool parallel,
  }) async {
    if (_disposed || !current()) return;
    final probeApi = _apiNeedsStartupProbe;
    final probeSub = _subNeedsStartupProbe;
    // Reserve the deferred subscription probe now so a duplicate bootstrap
    // cannot start it while this round is waiting for its API.
    _subNeedsStartupProbe = false;
    final subGeneration = _subGeneration;
    final api = probeApi ? _raceApi(_apiEndpoints, owner: current) : null;
    if (parallel) {
      await Future.wait([
        ?api,
        if (probeSub) _raceSubscription(_subEndpoints, owner: current),
      ]);
      return;
    }
    if (api != null) await api;
    if (!probeSub || _disposed || subGeneration != _subGeneration) return;
    if (!current()) {
      _subNeedsStartupProbe = true;
      return;
    }
    await _raceSubscription(_subEndpoints, owner: current);
  }

  Future<void> _raceApi(List<BootstrapEndpoint> apiEndpoints, {
    bool fallback = false,
    bool panelOnly = false,
    bool Function()? owner,
  }) async {
    if (_disposed || !(owner?.call() ?? true)) return;
    _replaceApiCandidates(apiEndpoints);
    final first = _hasFirstApiProbe || (owner != null && _currentApi == null);
    _apiNeedsStartupProbe = false;
    if (_apiEndpoints.isEmpty) {
      _releaseApiWaiters();
      return;
    }
    final generation = ++_apiGeneration;
    _beginPanelRound(generation);
    if (first) _claimFirstApiProbe(generation);
    try {
      final probes = <String, Future<bool>>{};
      final work = _runApiRace(
        generation, fallback: fallback, owner: owner, panelOnly: panelOnly, probes: probes,
      );
      _panelRace = (generation: generation, panelOnly: panelOnly, work: work, probes: probes);
      await work;
    } finally {
      if (_panelRace?.generation == generation) _panelRace = null;
      _finishFirstApiProbe(generation);
      _endPanelRound(generation);
    }
  }

  Future<void> _runApiRace(
    int generation, {
    required bool fallback,
    required bool panelOnly,
    required Map<String, Future<bool>> probes,
    required bool Function()? owner,
  }) async {
    final responses = _sdkResponses;
    final switches = _sdkSwitches;
    // The full race is a continuation of this failover, not a new caller.
    final flight = _inFlightFailOver;
    if (fallback && flight != null && flight.generation == generation - 1 &&
        flight.switches == switches) {
      _inFlightFailOver = (generation: generation, switches: switches, work: flight.work);
    }
    final verifyWindow = !panelOnly && _armedNetwork == _networkGeneration &&
        _publishedWindow != _verificationWindow;
    // A login can quarantine every origin before the manual check is
    // cancelled. Permit one guest-only revalidation in that case, without
    // opening a network recovery window or replaying a business request.
    final verifyCooling = verifyWindow ||
        (_firstApiRecheck && _firstApiGeneration == generation &&
            _apiEndpoints.every((e) => !(apiEndpointAvailable?.call(e.url) ?? true)));
    _raceAttempts++;
    SentryBootstrap.tagEndpoint(raceAttempts: _raceAttempts);
    final skippedCooling = <String>{};
    bool eligible(String url) {
      if (verifyCooling || (apiEndpointAvailable?.call(url) ?? true)) return true;
      skippedCooling.add(url);
      return false;
    }
    final winner = await _raceRegionAware(
      _apiEndpoints,
      shared: probes,
      current: () => !_disposed && generation == _apiGeneration &&
          (!panelOnly || responses == _sdkResponses) &&
          (owner?.call() ?? true) &&
          (verifyWindow || switches == _sdkSwitches),
      eligible: eligible,
    );
    if (_disposed || generation != _apiGeneration || (panelOnly && responses != _sdkResponses)) return;
    if (!(owner?.call() ?? true)) {
      _apiNeedsStartupProbe = true;
      return;
    }
    if ((!verifyWindow && switches != _sdkSwitches) ||
        (!verifyCooling && winner != null && !(apiEndpointAvailable?.call(winner) ?? true))) {
      return;
    }
    final switching = winner != null && winner != _currentApi && switches == _sdkSwitches;
    if (switching && !(applyApi?.call(winner) ?? true)) return;
    // Cooling candidates were not tested. A partial failure is not an outage.
    if (winner != null || (responses == _sdkResponses && skippedCooling.isEmpty &&
        _apiEndpoints.isNotEmpty)) {
      _observePanel(winner != null, timed: panelOnly);
    } else if (panelOnly && skippedCooling.isNotEmpty && _panelFailures > 0) {
      _waitingForCooldown = skippedCooling;
      _retryPending = true;
    }
    // A probe that predates an SDK switch can still verify connectivity,
    // but cannot clear a quarantine established by that newer request.
    if (verifyCooling && winner != null &&
        (switches == _sdkSwitches || (apiEndpointAvailable?.call(winner) ?? true))) {
      onManualApiReachable?.call(winner);
    }
    if (switching) {
      final previouslySelected = _currentApi != null;
      _currentApi = winner;
      onApiSwitch?.call(winner);
      if (previouslySelected) _recordApiSwitch(alreadyRaced: true);
    }
    if (_currentApi != null) _releaseApiWaiters();
    if (winner != null && !panelOnly) _verifiedNetwork();
  }

  /// Subscription endpoint 竞速（R15.C.23 + R4.9 地区感知）。
  Future<void> raceSubscription(List<BootstrapEndpoint> subEndpoints) =>
      _raceSubscription(subEndpoints);

  Future<void> _raceSubscription(List<BootstrapEndpoint> subEndpoints, {
    bool fallback = false,
    bool Function()? owner,
  }) async {
    if (_disposed || !(owner?.call() ?? true)) return;
    _replaceSubscriptionCandidates(subEndpoints);
    _subNeedsStartupProbe = false;
    final generation = ++_subGeneration;
    final flight = _inFlightSubFailOver;
    if (fallback && flight != null && flight.generation == generation - 1) {
      _inFlightSubFailOver = (generation: generation, work: flight.work);
    }
    final winner = await _raceRegionAware(
      _subProbeEndpoints,
      current: () => !_disposed && generation == _subGeneration && (owner?.call() ?? true),
    );
    if (_disposed || generation != _subGeneration) return;
    if (!(owner?.call() ?? true)) {
      _subNeedsStartupProbe = true;
      return;
    }
    if (winner != null) {
      _recordSubscriptionProbe(winner, alreadyRaced: true);
      // This can accelerate an existing retry, never start a fresh download.
      onSubscriptionAvailable?.call();
    }
  }

  /// 当前 API endpoint 失败 → 切下一个可达者（B4 串行化锁）。
  Future<void> failOverApi() async {
    final inFlight = _inFlightFailOver;
    if (inFlight != null && inFlight.generation == _apiGeneration &&
        inFlight.switches == _sdkSwitches) {
      return inFlight.work;
    }
    final future = _doFailOverApi();
    _inFlightFailOver = (generation: _apiGeneration, switches: _sdkSwitches, work: future);
    try {
      await future;
    } finally {
      if (identical(_inFlightFailOver?.work, future)) _inFlightFailOver = null;
    }
  }

  Future<void> _doFailOverApi() async {
    if (_disposed || _apiEndpoints.isEmpty) return;
    _apiNeedsStartupProbe = false;
    final generation = _networkGeneration;
    final apiGeneration = _apiGeneration;
    final switches = _sdkSwitches;
    // 按 R4.9 档位顺序找第一个可达者（排除当前）；找不到则完整重竞速。
    final ordered = _orderByRegion(_apiEndpoints).where((u) => u != _currentApi);
    for (final u in ordered) {
      if (!(apiEndpointAvailable?.call(u) ?? true)) continue;
      final reachable = await _probe(u);
      if (_disposed ||
          generation != _networkGeneration ||
          apiGeneration != _apiGeneration ||
          switches != _sdkSwitches) {
        return;
      }
      if (reachable && (apiEndpointAvailable?.call(u) ?? true)) {
        if (!(applyApi?.call(u) ?? true)) continue;
        _observePanel(true);
        _switchApiTo(u);
        return;
      }
    }
    // 全不可达 → 完整重竞速兜底。
    await _raceApi(_apiEndpoints, fallback: true);
  }

  /// R4.2：订阅 endpoint failOver —— 当前订阅 host 拉取失败后切到下一个可达者（B4 同款串行化锁）。
  ///
  /// 兼容入口；正式下载链通过 captureSubscriptionWinnerRecorder 记住实际赢家。
  Future<void> failOverSubscription() async {
    final inFlight = _inFlightSubFailOver;
    if (inFlight != null && inFlight.generation == _subGeneration) {
      return inFlight.work;
    }
    final future = _doFailOverSubscription();
    _inFlightSubFailOver = (generation: _subGeneration, work: future);
    try {
      await future;
    } finally {
      if (identical(_inFlightSubFailOver?.work, future)) _inFlightSubFailOver = null;
    }
  }

  Future<void> _doFailOverSubscription() async {
    if (_disposed || _subProbeEndpoints.isEmpty) return;
    _subNeedsStartupProbe = false;
    // Network changes, pool replacement and successful downloads all
    // invalidate this round, even if the physical interface stayed the same.
    final generation = ++_subGeneration;
    final ordered = _orderByRegion(
      _subProbeEndpoints,
    ).where((u) => u != _currentSub).toList();
    for (final u in ordered) {
      final reachable = await _probe(u);
      if (_disposed || generation != _subGeneration) return;
      if (reachable) {
        _recordSubscriptionProbe(u, alreadyRaced: false);
        return;
      }
    }
    // 全不可达 → 完整重竞速兜底。
    await _raceSubscription(_subEndpoints, fallback: true);
  }

  void _replaceApiCandidates(List<BootstrapEndpoint> input) {
    final next = _unique(input)
        .where((e) => BootstrapPayload.isApiBase(e.url))
        .toList(growable: false);
    if (listEquals(_apiEndpoints, next)) return;
    _apiEndpoints = next;
    _apiNeedsStartupProbe = next.isNotEmpty;
    _apiSwitchTimes.clear();
    _apiRevision++;
    _invalidateApiProbe();
    _clearPanel();
    if (!_apiEndpoints.any((e) => e.url == _currentApi)) _currentApi = null;
    onApiCandidatesChanged?.call();
  }

  /// Shared SDK recovery uses this ordering without probing or changing a
  /// global endpoint before the business request has actually succeeded.
  List<String> recoveryCandidates() => _orderByRegion(_apiEndpoints);
  bool Function(String)? apiEndpointAvailable;
  void Function()? resetApiEndpointHealth;
  void Function()? onApiCandidatesChanged;
  void acceptRecoveredApi(String endpoint) {
    if (_disposed || !_apiEndpoints.any((e) => e.url == endpoint)) return;
    if (endpoint != _currentApi && !(applyApi?.call(endpoint) ?? true)) return;
    // A real SDK response supersedes a failure warning, but does not prove
    // that the guest-config endpoint was probed successfully.
    _sdkResponses++;
    if (_panel.value?.reachable == false) _clearPanel();
    final origin = Zone.current[_readOriginKey] as ApiReadOrigin?;
    // A listener triggered by onApiSwitch may start another SDK read in the
    // same zone. Only the first onSuccess belongs to the tracked request.
    ApiReadOrigin? owner;
    if (origin != null && !origin._claimed && origin.current) {
      origin._claimed = true;
      owner = origin;
    }
    if (endpoint == _currentApi) return;
    _sdkSwitches++;
    _switchApiTo(endpoint, origin: owner);
  }

  void _switchApiTo(String endpoint, {ApiReadOrigin? origin}) {
    if (_disposed) return;
    final changed = _currentApi != null && _currentApi != endpoint;
    _currentApi = endpoint;
    if (origin != null) {
      origin._revision = _apiRevision;
      origin._base = endpoint;
    }
    onApiSwitch?.call(endpoint);
    _releaseApiWaiters();
    if (changed) _recordApiSwitch();
  }

  void _recordSubscriptionProbe(String endpoint, {required bool alreadyRaced}) {
    if (_verifiedSub != null || _probedSub == endpoint) return;
    final firstProbe = _probedSub == null;
    _probedSub = endpoint;
    onSubscriptionSwitch?.call(endpoint);
    if (firstProbe) return;
    if (_reachedSwitchThreshold(_subSwitchTimes) && !alreadyRaced) {
      unawaited(raceSubscription(_subEndpoints));
    }
  }

  void _recordApiSwitch({bool alreadyRaced = false}) {
    if (_reachedSwitchThreshold(_apiSwitchTimes) && !alreadyRaced) {
      unawaited(raceApi(_apiEndpoints));
    }
  }

  /// 30min 窗口内 ≥5 次则只重新探测该池（R15.C.19）。
  bool _reachedSwitchThreshold(List<DateTime> times) {
    final now = _now();
    times.add(now);
    times.removeWhere((t) => now.difference(t) > kEndpointRaceWindow);
    if (times.length < kEndpointReraceThreshold) return false;
    times.clear();
    return true;
  }

  /// onResume / 网络变化触发后台竞速（R15.C.20/21，不阻塞 UI）。
  void refreshRaceInBackground() {
    if (_disposed) return;
    if (_apiEndpoints.isNotEmpty) unawaited(raceApi(_apiEndpoints));
    if (_subProbeEndpoints.isNotEmpty) unawaited(raceSubscription(_subEndpoints));
  }

  /// R4.9 地区感知竞速：
  /// - VPN 未开 → 全部 endpoint 平等并发竞速（纯比速度）。
  /// - VPN 已开 → 先竞「海外档」；海外全挂 → 退「国内+未知档」兜底。
  Future<String?> _raceRegionAware(
    List<BootstrapEndpoint> endpoints, {
    required bool Function() current,
    bool Function(String)? eligible,
    Map<String, Future<bool>>? shared,
  }) async {
    if (endpoints.isEmpty) return null;

    if (!_vpnActive) {
      // 平等竞速。
      return _race(endpoints.map((e) => e.url).toList(), eligible: eligible, shared: shared);
    }

    // VPN 开：海外优先。
    final overseas = endpoints
        .where((e) => e.region == BootstrapRegion.overseas)
        .map((e) => e.url)
        .toList();
    final rest = endpoints
        .where((e) => e.region != BootstrapRegion.overseas)
        .map((e) => e.url)
        .toList();

    if (overseas.isNotEmpty) {
      final w = await _race(overseas, eligible: eligible, shared: shared);
      if (w != null) return w; // 海外有可达 → 用海外。
      // The next tier has not been dispatched yet. Do not start it from
      // a retired configuration or a previous network.
      if (!current()) return null;
    }
    // 海外全挂（或无海外档）→ 退国内+未知兜底。
    // With only overseas candidates the first round already tried them all.
    return _race(rest, eligible: eligible, shared: shared);
  }

  /// 按 R4.9 档位排序（VPN 开：海外在前；VPN 关：保持原序）—— failOver 顺序用。
  List<String> _orderByRegion(List<BootstrapEndpoint> endpoints) {
    final valid = endpoints.where((e) => e.url.isNotEmpty).toList();
    if (!_vpnActive) return valid.map((e) => e.url).toList();
    final overseas = valid
        .where((e) => e.region == BootstrapRegion.overseas)
        .map((e) => e.url);
    final rest = valid
        .where((e) => e.region != BootstrapRegion.overseas)
        .map((e) => e.url);
    return [...overseas, ...rest];
  }

  /// 并发探测，返回第一个 2xx 胜出者（无可达返 null）。
  Future<String?> _race(List<String> endpoints, {
    bool Function(String)? eligible,
    Map<String, Future<bool>>? shared,
  }) async {
    final candidates = eligible == null ? endpoints : endpoints.where(eligible).toList();
    if (candidates.isEmpty) return null;
    final completer = Completer<String?>();
    var pending = candidates.length;
    for (final e in candidates) {
      unawaited(
        (shared == null ? _probe(e) : shared.putIfAbsent(e, () => _probe(e)))
            .then((ok) {
              // A business request can quarantine an origin while its
              // guest probe is in flight. Keep waiting for other candidates.
              if (!completer.isCompleted && (eligible?.call(e) ?? true) && ok) {
                completer.complete(e);
              } else {
                pending--;
                if (pending == 0 && !completer.isCompleted) {
                  completer.complete(null);
                }
              }
            })
            .catchError((_) {
              pending--;
              if (pending == 0 && !completer.isCompleted) {
                completer.complete(null);
              }
            }),
      );
    }
    return completer.future;
  }

  void dispose() {
    if (_disposed) return;
    forgetNodeChange();
    _disposed = true;
    _cancelPanelTimer();
    _panel.dispose();
    _networkGeneration++;
    _ownedProbeDio?.close(force: true);
    _ownedProbeDio = null;
    _apiGeneration++;
    finishApiInitialization();
    _subGeneration++;
    _apiSwitchTimes.clear();
    _subSwitchTimes.clear();
  }
}
