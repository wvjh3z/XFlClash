/// API / 订阅 endpoint 竞速 + 被动健康检查 + 地区感知（R15.C / B4 / 决策 #10 / D10 / v0.2 R4.9）。
///
/// **What**：维护「当前 api/subscription endpoint」内存状态（不持久化 R15.C.16），失败立即切换 /
/// 网络变化重选 / 30 分钟切换 ≥5 次重新完整竞速 / onResume 异步竞速。
///
/// **竞速**：并发 GET `/guest/comm/config`，第一个 2xx 胜出（R15.C.15/19）。
/// **failOver 串行化锁（B4）**：单 Completer 队列，避免多并发失败抖动到不同 endpoint。
/// **决策 #10**：切换瞬间在途请求仅重试本次失败请求（SDK 无 CancelToken）。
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
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;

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

  void _observePanel(bool reachable) {
    if (!_disposed) _panel.value = (reachable: reachable, at: _now());
  }
  final OnEndpointSwitch? onApiSwitch;
  final OnEndpointSwitch? onSubscriptionSwitch;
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
    _apiGeneration++;
    _panel.value = null;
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
    if (_nodeProbeGeneration == _apiGeneration) _apiGeneration++;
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
  String? _currentSub;

  Completer<void>? _apiInitialization;
  bool _apiStartupActive = false;

  /// Hold early update checks until an API probe succeeds or startup finishes.
  void beginApiInitialization() {
    _apiStartupActive = true;
    _apiInitialization ??= Completer<void>();
  }

  void finishApiInitialization() {
    _apiStartupActive = false;
    _releaseApiWaiters();
  }

  void _releaseApiWaiters() {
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
  List<BootstrapEndpoint> _subEndpoints = const [];

  /// 30 分钟滚动窗口内的切换时间戳（R15.C.19）。
  final List<DateTime> _switchTimes = [];

  /// 累计完整竞速次数（DD-23 `endpoint.race_attempts` tag，W5.7）。
  int _raceAttempts = 0;

  /// failOver 串行化锁（B4）：进行中的 failOver 未完成时复用同一 Future。
  Future<void>? _inFlightFailOver;

  /// R4.2：订阅 failOver 串行化锁（与 API failOver 独立，互不阻塞）。
  Future<void>? _inFlightSubFailOver;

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
    _replaceApiCandidates(api);
    _subEndpoints = List.unmodifiable(sub);
    _currentSub = null;
    _subGeneration++;
  }

  int _subGeneration = 0;
  int _apiGeneration = 0;
  bool _disposed = false;

  List<BootstrapEndpoint> subscriptionEndpoints() {
    final seen = <String>{};
    final entries = _subEndpoints
        .where((e) => e.url.isNotEmpty && seen.add(e.url))
        .toList();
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

  /// Bind preference bookkeeping to the network on which a download began.
  /// Valid downloaded data may still be saved after this recorder expires.
  void Function(String) captureSubscriptionWinnerRecorder() {
    final generation = _networkGeneration;
    return (host) {
      if (!_disposed && generation == _networkGeneration) {
        rememberSubscriptionWinner(host);
      }
    };
  }

  /// Actual download success is bookkeeping only, never a new sync trigger.
  void rememberSubscriptionWinner(String host) {
    if (!_disposed && _subEndpoints.any((e) => e.url == host)) {
      _subGeneration++;
      _currentSub = host;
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
    _apiGeneration++;
    _panel.value = null;
    _subGeneration++;
    _currentSub = null;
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
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (_disposed || !current()) return null;
    if (_apiEndpoints.isEmpty) return false;
    // Only a still-owned round blocks duplicates. An abandoned page/input or
    // changed network must not hold up a new user request until its timeout.
    if (_manualRound?.valid() ?? false) return null;
    final token = Object();
    final generation = ++_apiGeneration;
    final responses = _sdkResponses;
    final switches = _sdkSwitches;
    final network = _networkGeneration;
    final candidates = List<BootstrapEndpoint>.of(_apiEndpoints);
    bool valid() =>
        !_disposed &&
        current() &&
        generation == _apiGeneration &&
        switches == _sdkSwitches &&
        network == _networkGeneration;
    _manualRound = (token: token, valid: valid);
    try {
      final winner = await _race(
        _orderByRegion(candidates).toSet().toList(),
      ).timeout(timeout);
      if (!valid()) return null;
      if (winner == null) {
        if (responses != _sdkResponses) return null;
        _observePanel(false);
        return false;
      }
      armExplicitRecovery();
      onManualApiReachable?.call(winner);
      _currentApi = winner;
      _observePanel(true);
      onApiSwitch?.call(winner);
      _verifiedNetwork();
      _releaseApiWaiters();
      return true;
    } on TimeoutException {
      if (!valid() || responses != _sdkResponses) return null;
      _observePanel(false);
      return false;
    } catch (_) {
      return valid() && responses == _sdkResponses ? false : null;
    } finally {
      // A superseded round may finish after its replacement has started.
      if (identical(_manualRound?.token, token)) _manualRound = null;
    }
  }

  /// API endpoint 完整竞速（R15.C.15/19 + R4.9 地区感知）：按 VPN 状态分档竞速。
  Future<void> raceApi(List<BootstrapEndpoint> apiEndpoints) async {
    if (_disposed) return;
    _replaceApiCandidates(apiEndpoints);
    if (apiEndpoints.isEmpty) {
      _releaseApiWaiters();
      return;
    }
    final generation = ++_apiGeneration;
    final responses = _sdkResponses;
    final switches = _sdkSwitches;
    // DD-23：累计竞速次数 tag（W5.7 / 5.7.2 endpoint.race_attempts）。
    final verifyWindow = _armedNetwork == _networkGeneration && _publishedWindow != _verificationWindow;
    _raceAttempts++;
    SentryBootstrap.tagEndpoint(raceAttempts: _raceAttempts);
    final eligible = apiEndpoints
        .where((e) => verifyWindow || (apiEndpointAvailable?.call(e.url) ?? true))
        .toList();
    final winner = await _raceRegionAware(eligible);
    if (_disposed ||
        generation != _apiGeneration ||
        (!verifyWindow && switches != _sdkSwitches) ||
        (!verifyWindow && winner != null && !(apiEndpointAvailable?.call(winner) ?? true))) {
      return;
    }
    // Cooling candidates were not tested. A partial failure is not an outage.
    if (winner != null || (responses == _sdkResponses && eligible.length == apiEndpoints.length &&
        eligible.any((e) => e.url.isNotEmpty))) {
      _observePanel(winner != null);
    }
    if (verifyWindow && winner != null) onManualApiReachable?.call(winner);
    if (winner != null && winner != _currentApi && switches == _sdkSwitches) {
      final previouslySelected = _currentApi != null;
      _currentApi = winner;
      onApiSwitch?.call(winner);
      if (previouslySelected) _recordSwitch(alreadyRaced: true);
    }
    if (_currentApi != null) _releaseApiWaiters();
    if (winner != null) _verifiedNetwork();
  }

  /// Subscription endpoint 竞速（R15.C.23 + R4.9 地区感知）。
  Future<void> raceSubscription(List<BootstrapEndpoint> subEndpoints) async {
    if (subEndpoints.isEmpty) return;
    _subEndpoints = List.unmodifiable(subEndpoints);
    if (!_subEndpoints.any((e) => e.url == _currentSub)) _currentSub = null;
    final generation = ++_subGeneration;
    final winner = await _raceRegionAware(subEndpoints);
    if (!_disposed && generation == _subGeneration && winner != null) {
      _currentSub = winner;
      onSubscriptionSwitch?.call(winner);
      onSubscriptionAvailable?.call();
    }
  }

  /// 当前 API endpoint 失败 → 切下一个可达者（B4 串行化锁）。
  Future<void> failOverApi() async {
    // B4：进行中的 failOver 未完成 → 复用同一 Future（避免并发抖动）。
    final inFlight = _inFlightFailOver;
    if (inFlight != null) return inFlight;
    final future = _doFailOverApi();
    _inFlightFailOver = future;
    try {
      await future;
    } finally {
      _inFlightFailOver = null;
    }
  }

  Future<void> _doFailOverApi() async {
    if (_disposed || _apiEndpoints.isEmpty) return;
    final generation = _networkGeneration;
    final apiGeneration = _apiGeneration;
    final switches = _sdkSwitches;
    // 按 R4.9 档位顺序找第一个可达者（排除当前）；找不到则完整重竞速。
    final ordered = _orderByRegion(_apiEndpoints)
        .where(
          (u) => u != _currentApi && (apiEndpointAvailable?.call(u) ?? true),
        )
        .toList();
    for (final u in ordered) {
      final reachable = await _probe(u);
      if (_disposed ||
          generation != _networkGeneration ||
          apiGeneration != _apiGeneration ||
          switches != _sdkSwitches) {
        return;
      }
      if (reachable) {
        _observePanel(true);
        _switchApiTo(u);
        return;
      }
    }
    // 全不可达 → 完整重竞速兜底。
    await raceApi(_apiEndpoints);
  }

  /// R4.2：订阅 endpoint failOver —— 当前订阅 host 拉取失败后切到下一个可达者（B4 同款串行化锁）。
  ///
  /// 与 [failOverApi] 对称（API 链路 v0.1 已有，订阅链路 v0.2 R4.2 补齐）。调用时机：
  /// [EncryptedSubscriptionService] 拉订阅串行试穿整个候选列表仍失败后，让控制器探测切换，
  /// **更新首发地址**，下次刷新直接从新的好地址开始（避免每次都从挂掉的旧首发重试）。
  Future<void> failOverSubscription() async {
    final inFlight = _inFlightSubFailOver;
    if (inFlight != null) return inFlight;
    final future = _doFailOverSubscription();
    _inFlightSubFailOver = future;
    try {
      await future;
    } finally {
      _inFlightSubFailOver = null;
    }
  }

  Future<void> _doFailOverSubscription() async {
    if (_disposed || _subEndpoints.isEmpty) return;
    final generation = _networkGeneration;
    final ordered = _orderByRegion(
      _subEndpoints,
    ).where((u) => u != _currentSub).toList();
    for (final u in ordered) {
      final reachable = await _probe(u);
      if (_disposed || generation != _networkGeneration) return;
      if (reachable) {
        _currentSub = u;
        onSubscriptionSwitch?.call(u);
        _recordSwitch();
        return;
      }
    }
    // 全不可达 → 完整重竞速兜底。
    await raceSubscription(_subEndpoints);
  }

  void _replaceApiCandidates(List<BootstrapEndpoint> next) {
    final changed =
        next.length != _apiEndpoints.length ||
        Iterable<int>.generate(next.length).any(
          (i) =>
              next[i].url != _apiEndpoints[i].url ||
              next[i].region != _apiEndpoints[i].region,
        );
    _apiEndpoints = List.unmodifiable(next);
    if (!changed) return;
    _apiRevision++;
    _apiGeneration++;
    _panel.value = null;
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
    // A real SDK response supersedes a failure warning, but does not prove
    // that the guest-config endpoint was probed successfully.
    _sdkResponses++;
    if (_panel.value?.reachable == false) _panel.value = null;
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
    _currentApi = endpoint;
    if (origin != null) {
      origin._revision = _apiRevision;
      origin._base = endpoint;
    }
    onApiSwitch?.call(endpoint);
    _releaseApiWaiters();
    _recordSwitch();
  }

  /// 记录切换 + 30min 窗口内 ≥5 次则重新完整竞速（R15.C.19）。
  void _recordSwitch({bool alreadyRaced = false}) {
    final now = _now();
    _switchTimes.add(now);
    _switchTimes.removeWhere((t) => now.difference(t) > kEndpointRaceWindow);
    if (_switchTimes.length >= kEndpointReraceThreshold) {
      _switchTimes.clear();
      // 异步重竞速（不阻塞当前切换）。
      if (!alreadyRaced) unawaited(raceApi(_apiEndpoints));
    }
  }

  /// onResume / 网络变化触发后台竞速（R15.C.20/21，不阻塞 UI）。
  void refreshRaceInBackground() {
    if (_disposed) return;
    if (_apiEndpoints.isNotEmpty) unawaited(raceApi(_apiEndpoints));
    if (_subEndpoints.isNotEmpty) unawaited(raceSubscription(_subEndpoints));
  }

  /// R4.9 地区感知竞速：
  /// - VPN 未开 → 全部 endpoint 平等并发竞速（纯比速度）。
  /// - VPN 已开 → 先竞「海外档」；海外全挂 → 退「国内+未知档」兜底。
  Future<String?> _raceRegionAware(List<BootstrapEndpoint> endpoints) async {
    final urls = endpoints
        .map((e) => e.url)
        .where((u) => u.isNotEmpty)
        .toList();
    if (urls.isEmpty) return null;

    if (!_vpnActive) {
      // 平等竞速。
      return _race(urls);
    }

    // VPN 开：海外优先。
    final overseas = endpoints
        .where((e) => e.region == BootstrapRegion.overseas && e.url.isNotEmpty)
        .map((e) => e.url)
        .toList();
    final rest = endpoints
        .where((e) => e.region != BootstrapRegion.overseas && e.url.isNotEmpty)
        .map((e) => e.url)
        .toList();

    if (overseas.isNotEmpty) {
      final w = await _race(overseas);
      if (w != null) return w; // 海外有可达 → 用海外。
    }
    // 海外全挂（或无海外档）→ 退国内+未知兜底。
    // With only overseas candidates the first round already tried them all.
    return _race(rest);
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
  Future<String?> _race(List<String> endpoints) async {
    if (endpoints.isEmpty) return null;
    final completer = Completer<String?>();
    var pending = endpoints.length;
    for (final e in endpoints) {
      unawaited(
        _probe(e)
            .then((ok) {
              if (ok && !completer.isCompleted) {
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
    _panel.dispose();
    _networkGeneration++;
    _ownedProbeDio?.close(force: true);
    _ownedProbeDio = null;
    _apiGeneration++;
    finishApiInitialization();
    _subGeneration++;
    _switchTimes.clear();
  }
}
