/// Xboard 模块入口（conventions §1.1 / §1.4 / design「lib/xboard/ 目录结构」）。
///
/// **启动入口**：main 在 Rust/globalState 之前调 initializeMonitoringEarly，读取偏好并
/// 初始化主进程监测；HttpOverrides 后、runApp 前调 bootstrap(container)，隔离故障 DD-2.bis。
///
/// **职责**：
/// - `initializeMonitoringEarly(config)`：先读取设备上报选择，再安装一次主进程 Sentry。
/// - `bootstrap(container)`：同步阶段（DD-17 render-first，本地业务配置）—— 加载 flavor /
///   复用早期 Sentry / 本地 fallback 解密 / SDK initialize / 写基础设施 provider；
///   异步阶段（runApp 后）—— 远端 Bootstrap 拉取 + endpoint 竞速（W5）。
/// - `dispose()`：释放长生命周期资源（observer / timer / 订阅 / race controller，DD-19）。
///
/// **生命周期归属（DD-19）**：FlClash 根 ProviderContainer 全 App 不 dispose；bootstrap 是
/// runApp 前 fire-and-forget，不挂 widget 生命周期，故本模块持有并负责 dispose 自起资源。
library;

import 'dart:async';
import 'package:dio/dio.dart' show CancelToken;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart'
    show SdkLogger, TokenStorage, XBoardSDK;
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/config.dart'
    show patchClashConfigProvider, appSettingProvider;
import '../providers/app.dart' show initProvider;
import '../enum/enum.dart' show GeneralOverrideKey;
import 'config/xboard_config.dart';
import 'l10n/content_language.dart';
import 'models/bootstrap_payload.dart';
import 'providers/auth_state_provider.dart';
import 'providers/catalog_read_cache.dart' show shopPanelScopeProvider;
import 'providers/network_recovery_provider.dart';
import 'providers/sentry_reporting_preference_provider.dart';
import 'providers/xboard_providers.dart';
import 'sdk/secure_storage_token_storage.dart';
import 'services/bootstrap_decryptor.dart';
import 'services/bootstrap_fetcher.dart';
import 'services/bootstrap_local_loader.dart';
import 'services/endpoint_race_controller.dart';
import 'services/sentry_bootstrap.dart';
import 'services/sentry_reporting_preference.dart';
import 'services/crisp_support_service.dart';
import 'services/subscription_triggers.dart';
import 'services/xb_geo_update_service.dart';
import 'services/xb_update_service.dart';
import 'services/xboard_lifecycle_observer.dart';
import 'services/xboard_network_observer.dart';
import 'shell/adapters/xb_confirmed_route.dart';
import 'services/xboard_release_dio.dart' show XboardReleaseHttp;
import 'widgets/xboard_consent_dialog.dart' show kXbConsentKey;

/// 「首次安装默认开 IPv6」已应用标记（seam #7）。存在 = 已应用过默认，之后尊重用户开关。
const String kXbIpv6DefaultAppliedKey = 'xb_ipv6_default_applied_v1';

class XboardModule {
  XboardModule._();

  /// Runs after the desktop WebView title-bar subprocess short circuit, before
  /// Rust/core or global state initialization. No ProviderContainer is needed.
  static Future<void> initializeMonitoringEarly({
    required XboardConfig config,
  }) async {
    XboardConfig.bind(config);
    await _initializeMonitoring(
      config,
      readEnabled: SentryReportingPreferenceStore().readEnabled,
      sharePreferenceWithSettings: true,
    );
  }

  static Future<void> _initializeMonitoring(
    XboardConfig config, {
    required Future<bool> Function() readEnabled,
    bool sharePreferenceWithSettings = false,
  }) async {
    SentryBootstrap.tagFlavor(config.flavorId);
    SentryBootstrap.tagBootstrap(stage: 'early_startup');
    try {
      const productVersion = String.fromEnvironment(
        'XB_PRODUCT_VERSION',
        defaultValue: '0.0.0',
      );
      const buildNumber = String.fromEnvironment(
        'XB_BUILD_NUMBER',
        defaultValue: '0',
      );
      await SentryBootstrap.installForApplicationStartup(
        dsn: config.sentryDsn.isEmpty ? null : config.sentryDsn,
        release: '${config.flavorId}@$productVersion+$buildNumber',
        environment: config.flavorId,
        readEnabled: readEnabled,
        sharePreferenceWithSettings: sharePreferenceWithSettings,
      );
    } catch (error, stackTrace) {
      // Monitoring itself is optional; keep the existing application startup.
      _reportSwallowed('Sentry early startup failed', error, stackTrace);
    }
  }

  /// Report an outer startup catch while retaining the existing fallback UI.
  static void captureStartupFailure(
    String where,
    Object error,
    StackTrace stackTrace,
  ) => SentryBootstrap.captureException(
    error,
    stackTrace: stackTrace,
    where: where,
  );

  /// 自起 lifecycle observer（DD-19，dispose 时摘除）。
  static XboardLifecycleObserver? _lifecycleObserver;

  /// 自起 endpoint 竞速控制器（DD-19）。
  static EndpointRaceController? _raceController;

  /// seam #7 「首次默认开 IPv6」的 initProvider 监听句柄（dispose 时关）。
  static ProviderSubscription<bool>? _initListener;

  /// Brand network/routing observer; closed before the race controller.
  static XboardNetworkObserver? _networkObserver;
  static ProviderSubscription<XbConfirmedRoute?>? _nodeRoute;

  /// R4.6 step2b-fix：authState 监听句柄（登录/冷启动跃迁 → 订阅同步，dispose 时关）。
  /// **始终存活**（住 module，不依赖任何 UI 页面构建）—— 根治「不进我的服务页订阅不触发」。
  static ProviderSubscription<AuthState>? _authStateListener;
  static AuthStateNotifier? _sessionNotifier;

  /// #1：attach 完成后重链 `FlutterError.onError` 到 Sentry 的 initProvider 监听句柄（dispose 时关）。
  static ProviderSubscription<bool>? _sentryRechainListener;

  /// 同步阶段 loadLocal() 解出的本地 payload（异步阶段远端失败时的竞速候选）。
  static BootstrapPayload? _localPayload;

  /// 异步阶段 single-flight 守卫（避免重复 fire）。
  static bool _asyncStarted = false;
  static bool _bootBusy = false, _bootFailed = false;
  static int _bootRetries = 0;
  static CancelToken? _bootCancel;
  static Stopwatch? _lastBootRetry;

  static void _retryBoot(ProviderContainer container) {
    if (!_bootFailed || _bootBusy || _bootRetries >= 3 ||
        (_lastBootRetry?.elapsed ?? const Duration(minutes: 1)) < const Duration(seconds: 10)) {
      return;
    }
    _bootRetries++;
    _lastBootRetry = Stopwatch()..start();
    _asyncStarted = false;
    unawaited(bootstrapAsync(container));
  }

  /// 同步阶段启动（接缝点 #1 调用点，DD-17 render-first，零网络）。
  ///
  /// **绝不抛**：所有内部异常在此全捕获（DD-2 / NFR-7）。接缝点 #1 外层再包一层兜底
  /// （DD-2.bis），双重防御保证 Xboard 故障绝不波及 FlClash 启动。
  ///
  /// [tokenStorage] 注入：测试传 fake（W0.3）；生产 W3.1 完成 `SecureStorageTokenStorage`
  /// 后由调用方注入。W1 阶段 null 时走 SDK 自带（`useMemoryStorage` 走测试路径）。
  ///
  /// [sdk] 注入：测试传 fake `XBoardSDK`（W0.3）；生产默认 `XBoardSDK.instance`。
  ///
  /// [config] 注入：生产由接缝点 #1 传 `XboardConfig.fromEnvironment()`（dart-define 编译期值，
  /// W8.5）；测试不传（沿用测试前 `XboardConfig.bind(...)` 设的实例 / 占位默认）。非 null 时
  /// step1 `XboardConfig.bind(config)`。
  static Future<void> bootstrap(
    ProviderContainer container, {
    TokenStorage? tokenStorage,
    XBoardSDK? sdk,
    XboardConfig? config,
    @visibleForTesting EndpointProbe? debugProbe,
  }) async {
    try {
      await _bootstrapSyncPhase(
        container,
        tokenStorage: tokenStorage,
        sdk: sdk,
        config: config,
        debugProbe: debugProbe,
      );
    } catch (e, s) {
      // DD-2：同步阶段任何异常全吞 —— bootstrapReady 保持 false，UI gate 登录禁用 + banner。
      // W8.3 SentryBootstrap 完成后此处尽力上报。
      _reportSwallowed('bootstrap swallowed', e, s);
    }
  }

  /// 异步阶段（接缝点 #1.bis 调用点，runApp **后** fire-and-forget，R15.B/C/H）。
  ///
  /// **DD-17 render-first**：本方法绝不在 runApp 前 await——首屏立即用同步阶段的本地/出厂
  /// endpoint 渲染；远端 Bootstrap + endpoint 竞速 + 热替换全在后台跑，拉到更优 endpoint 后
  /// 通过 `EndpointRaceController.onApiSwitch` → `switchBaseUrl` 热替换（已加载 UI 不重建）。
  ///
  /// **编排**（永不抛，DD-2 / Property 1）：
  ///   1. 远端拉取 `fetchRemote(bootstrapUrls)`（串行 + 30s 预算；沿既有证书放行策略）；
  ///   2. 成功 → 写缓存密文（DD-22 / R15.D.25）+ 用远端 payload 竞速；
  ///      失败 → 退回同步阶段本地 payload（`_localPayload`）竞速；二者皆无 → 不竞速（沿用出厂）；
  ///   3. `raceApi` + `raceSubscription` → 最快可达者经 `onApiSwitch` 回调热替换 SDK baseUrl。
  ///
  /// `bootstrap()` 完成（SDK initialized + race controller 就绪）后由接缝点 #1 调用。
  static Future<void> bootstrapAsync(ProviderContainer container) async {
    if (_asyncStarted) return; // single-flight
    _asyncStarted = true;
    if (defaultTargetPlatform == TargetPlatform.windows) {
      SentryBootstrap.considerWindowsLaunch(
        silent: container.read(appSettingProvider).silentLaunch,
        firstGuest: container.read(firstLaunchProvider),
        authenticated: container.read(authStateProvider) == AuthState.authenticated,
      );
    }
    _bootBusy = true;
    final race = _raceController;
    final owner = _bootCancel = CancelToken();
    try {
      await _bootstrapAsyncPhase(container, owner);
    } catch (e, s) {
      if (identical(owner, _bootCancel) && !owner.isCancelled) _bootFailed = true;
      // DD-2：异步阶段任何异常全吞——失败沿用同步阶段 endpoint，绝不波及已渲染 UI。
      _reportSwallowed('bootstrapAsync swallowed', e, s);
    } finally {
      if (identical(owner, _bootCancel)) {
        _bootCancel = null;
        _bootBusy = false;
      }
      if (!owner.isCancelled) owner.cancel('Bootstrap round complete');
      race?.finishApiInitialization();
    }
  }

  static Future<void> _bootstrapAsyncPhase(ProviderContainer container, CancelToken owner) async {
    final config = XboardConfig.current;
    final race = _raceController;
    // Start once now: check() waits for a probed API. Early resumed joins it.
    unawaited(XbUpdateService.autoCheck(container));
    if (race == null) {
      // 同步阶段 race controller 未就绪（如 bootstrap 失败）→ 无法竞速，沿用出厂 endpoint。
      debugPrint('[XboardModule] async: race controller 未就绪，跳过竞速');
      return;
    }

    SentryBootstrap.tagBootstrap(stage: 'async_start');

    // 1. 远端拉取（仅在有镜像可用时）。镜像列表 = R4.7 缓存的 next_bootstrap_urls（优先）
    //    + 编译期 flavor bootstrapUrls（兜底），去重。即便编译期地址全挂，只要上次拉到过
    //    next_bootstrap_urls 就能滚动到新地址（地址自举，根治「所有 bootstrapUrls 全挂」死锁）。
    BootstrapPayload? payload;
    final decryptor = BootstrapDecryptor(aesKey: config.bootstrapAesKeyBytes);
    final loader = BootstrapLocalLoader(decryptor: decryptor);
    final cachedNext = await loader.readNextBootstrapUrls();
    final mirrors = _mergeMirrors(cachedNext, config.bootstrapUrls);
    if (mirrors.isNotEmpty) {
      final fetcher = BootstrapFetcher(decryptor: decryptor);
      final result = await fetcher.fetchRemote(mirrors, owner: owner);
      if (owner.isCancelled || !identical(race, _raceController)) return;
      _bootFailed = !result.isSuccess;
      if (result.isSuccess) {
        payload = result.payload;
        // 2. 写缓存密文（下次冷启同步阶段 loadLocal 命中，DD-22 / R15.D.25）。
        final env = result.winnerEnvelope;
        if (env != null) await loader.writeCache(env);
        if (owner.isCancelled || !identical(race, _raceController)) return;
        // R4.7：写 next_bootstrap_urls 缓存（地址自举滚动；payload 已 normalized）。
        await loader.writeNextBootstrapUrls(
          payload?.nextBootstrapUrls ?? const [],
        );
      }
    }

    // 远端失败 → 退回同步阶段本地 payload（cache / fallback 解出的，R15.B 三级降级）。
    if (owner.isCancelled || !identical(race, _raceController)) return;
    if (payload == null || !payload.isValid) {
      // Re-probe the current allowlist. Never reinsert a withdrawn local or
      // factory endpoint simply because a later remote fetch failed.
      await Future.wait([race.raceApi(race.apiCandidates), race.raceSubscription(race.subscriptionEndpoints())]);
      return;
    }

    // 3. endpoint 竞速 → 最快可达者经 onApiSwitch 回调热替换 SDK baseUrl + 写 provider。
    race.seedEndpoints(payload.apiEndpoints, payload.subscriptionEndpoints);
    await race.raceApi(payload.apiEndpoints);
    await race.raceSubscription(payload.subscriptionEndpoints);

    SentryBootstrap.tagBootstrap(stage: 'async_done');
  }

  /// 「永不抛」层统一吞咽收口（§11 / #2 监测）：本地 debugPrint + Sentry 上报。
  ///
  /// 原各 `catch (e,s) { debugPrint(...) }` 只打本地日志 → 线上静默失败盲飞（bootstrap 初始化
  /// 失败 / 本地解密失败 / token 存储降级 / 接线失败等无人知晓）。统一改走本方法：吞之前
  /// `SentryBootstrap.captureException`（dsn 空 → no-op，不影响 dev/test）。[where] 标识吞咽点
  /// （Sentry tag `swallowed.where` 聚合）。本方法**自身永不抛**（上报失败不二次中断 bootstrap）。
  static void _reportSwallowed(String where, Object error, StackTrace stack) {
    debugPrint('[XboardModule] $where: $error\n$stack');
    try {
      SentryBootstrap.captureException(error, stackTrace: stack, where: where);
    } catch (_) {
      // 上报本身失败（Sentry 未就绪等）→ 静默，不让监测代码反噬 bootstrap。
    }
  }

  /// R4.6 step2a：合并镜像列表 —— 缓存的 next_bootstrap_urls 优先，编译期 flavor bootstrapUrls 兜底，去重保序。
  static List<String> _mergeMirrors(List<String> cached, List<String> flavor) {
    final seen = <String>{};
    final merged = <String>[];
    for (final u in [...cached, ...flavor]) {
      final t = u.trim();
      if (t.isEmpty || !seen.add(t)) continue;
      merged.add(t);
    }
    return merged;
  }

  /// R4.6 step2a：解析生产 TokenStorage。
  /// - 显式注入（测试 fake / 调用方传）→ 原样用。
  /// - 测试环境（kIsTest）→ null（step4 走 useMemoryStorage）。
  /// - 生产 → 按品牌隔离的恢复存储（系统安全存储 + AES-GCM回退）。
  /// 配置无效仍注入拒绝写入的存储，避免SDK默认明文SharedPreferences。
  /// 临时原生/Prefs故障由同一实例在后续操作重试，不替换SDK/provider引用。
  static Future<TokenStorage?> _resolveTokenStorage(
    TokenStorage? injected,
    XboardConfig config,
  ) async {
    if (injected != null) return injected;
    if (config.kIsTest) return null;
    final keyBytes = config.bootstrapAesKeyBytes;
    if (keyBytes == null || keyBytes.length != 32) {
      debugPrint('[XboardModule] no AES key → persistent login unavailable');
      return const UnavailableTokenStorage();
    }
    try {
      return await SecureStorageTokenStorage.create(
        fallbackAesKey: Uint8List.fromList(keyBytes),
        namespace: config.flavorId,
        onDegraded: () => debugPrint(
          '[XboardModule] secure_storage 不可用 → 降级 AES-SharedPrefs（ζ1）',
        ),
      );
    } catch (e, s) {
      _reportSwallowed('token storage create failed', e, s);
      return const UnavailableTokenStorage();
    }
  }

  /// 同步阶段 step 0-8（design §I / L168-247）。
  static Future<void> _bootstrapSyncPhase(
    ProviderContainer container, {
    required TokenStorage? tokenStorage,
    required XBoardSDK? sdk,
    XboardConfig? config,
    EndpointProbe? debugProbe,
  }) async {
    // step 1（前移）：加载 flavor 配置。生产由接缝点 #1 传 XboardConfig.fromEnvironment()
    // （dart-define 编译期值，W8.5）→ 此处 bind；测试不传 config，沿用测试前 bind 的实例。
    // 前移到 step 0 之前：tokenStorage 解析（生产 SecureStorage）需要 config 的 AES key + kIsTest。
    if (config != null) {
      XboardConfig.bind(config);
    }
    final activeConfig = XboardConfig.current;

    // Main normally completed this before Rust/globalState. The single-flight
    // path also supports independent module entry without reinitializing an
    // already running native SDK or clearing a pending restart requirement.
    await _initializeMonitoring(
      activeConfig,
      readEnabled: () async => (await container.read(
        sentryReportingPreferenceProvider.future,
      )).enabled,
    );
    if (SentryBootstrap.restartRequired) {
      container.invalidate(sentryReportingPreferenceProvider);
    }
    unawaited(container.read(sentryReportingPreferenceProvider.future).then<void>((_) {}, onError: (Object _, StackTrace _) {
      debugPrint(
        '[XboardModule] reporting preference unavailable; reporting disabled',
      );
    }));

    // R4.6 step2a：解析 TokenStorage。
    // - 显式注入（测试 fake / 调用方传）→ 用注入的。
    // - 测试环境（kIsTest）→ null（step4 走 useMemoryStorage，SDK 自带）。
    // - 生产 → 同一按品牌隔离的恢复存储，安全存储故障可转AES回退。
    final resolvedTokenStorage = await _resolveTokenStorage(
      tokenStorage,
      activeConfig,
    );

    // step 0：firstLaunch 检测（合规 § F / § J）。
    // 「首次进入 Xboard 模块」= 无鉴权 token **且** 无 consent 记录（xb_consent_v1）。
    if (resolvedTokenStorage != null) {
      try {
        final hasToken = (await resolvedTokenStorage.readToken()) != null;
        final prefs = await SharedPreferences.getInstance();
        final hasConsent = prefs.containsKey(kXbConsentKey);
        if (!hasToken && !hasConsent) {
          container.read(firstLaunchProvider.notifier).set(true);
        }
      } catch (e, s) {
        // 检测失败不阻塞 bootstrap（DD-2）；保守视为非首次（不弹首次离线页）。
        _reportSwallowed('firstLaunch detect failed', e, s);
      }
    }

    // DD-23：flavor.id + bootstrap 起始阶段 tag（W5.7 / λ-4）。
    SentryBootstrap.tagFlavor(activeConfig.flavorId);
    SentryBootstrap.tagBootstrap(stage: 'sync_start');

    // step 3：BootstrapLocalLoader.loadLocal()（W5.6 真实 AES-256-GCM 解密，零网络）。
    //   优先级：本地缓存密文 → 出厂 fallback 资产 → null（双双损坏走 config 出厂 endpoint 兜底）。
    //   解出的 payload 暂存（_localPayload），异步阶段远端拉取失败时作竞速候选。
    final decryptor = BootstrapDecryptor(
      aesKey: activeConfig.bootstrapAesKeyBytes,
    );
    String apiEndpoint = activeConfig.devApiEndpoint;
    String subscriptionEndpoint = activeConfig.devSubscriptionEndpoint;
    try {
      final local = await BootstrapLocalLoader(
        decryptor: decryptor,
      ).loadLocal();
      final payload = local.payload;
      if (payload != null && payload.isValid) {
        _localPayload = payload;
        apiEndpoint = payload.apiUrls.first;
        subscriptionEndpoint = payload.subscriptionUrls.first;
      }
    } catch (e, s) {
      // 本地加载失败不阻塞（DD-2 / Property 1）；沿用 config 出厂 endpoint。
      _reportSwallowed('loadLocal failed', e, s);
    }

    // step 4：SDK initialize（用本地 endpoint 作初始 baseUrl，远端拉到后 W5 热替换）。
    // 统一放行策略 SSoT（XboardReleaseHttp）：UA 伪装 + 证书全放行，与 release dio
    // （config.json / 加密订阅 / 更新下载）共同继承全局代理。证书全放行按既有决策（见
    // SECURITY.md）——裸 IP API endpoint 必需；UA 伪装躲 GFW 浅层检测（订阅协议已与 UA 解耦）。
    // 超时显式 5s（SDK 默认 30s 偏长——域名被墙时单请求最坏 30s×3 重试 + failover 太久）。
    final instance = sdk ?? XBoardSDK.instance;
    await instance.initialize(
      apiEndpoint,
      panelType: 'xboard',
      customStorage:
          resolvedTokenStorage, // 生产 SecureStorage / 测试 fake；null → SDK 自带
      useMemoryStorage: resolvedTokenStorage == null && activeConfig.kIsTest,
      httpConfig: XboardReleaseHttp.sdkHttpConfig(timeoutSeconds: 5),
      enableLogging: activeConfig.debug,
    );

    // step 5：SdkLogger.onLog 桥接 → SentryBootstrap.captureFromSdk（R10 / NFR-7）。
    //   SDK warning/error/fatal 经此进 Sentry（debug/info 丢弃减噪）；dsn 空时 captureFromSdk no-op。
    //   level.name（'warning'/'error'/...）翻译成 String，避免 SDK LogLevel 类型穿透到 Sentry 层。
    //   永不抛：钩子内异常 SDK 侧已兜底（SdkLogger._emit try/catch）。
    try {
      SdkLogger.onLog = (level, message, [error, stackTrace]) {
        SentryBootstrap.captureFromSdk(
          level.name,
          message,
          error: error,
          stackTrace: stackTrace,
        );
      };
      SdkLogger.onBusinessRejection = (rejection) {
        SentryBootstrap.recordBusinessRejection(
          category: rejection.category,
          method: rejection.method,
          path: rejection.path,
          statusCode: rejection.statusCode,
          message: rejection.message,
          response: rejection.response,
        );
      };
    } catch (e, s) {
      _reportSwallowed('SdkLogger.onLog wire failed', e, s);
    }

    //
    // W3.10：Content-Language 一次性默认 header 注入（DD-4 / F398 / F399）。
    // SDK 不主动发 Content-Language；反腐层在此（SDK initialize 后 + 首个 API 调用前）
    // 写 dio 默认 header（一次性，非 per-call）。
    // formA：固定中文 —— 与 _applyForcedLocale（强制 zh_CN UI）+ 知识库 SDK 硬编码
    // language=zh-CN 对齐，避免非中文系统设备上后端按系统语言返回英文/空内容（套餐 content /
    // 公告 / 报错文案不显示）。非 formA（FlClash 兜底）保持按系统 locale 映射。
    try {
      final backendLocale = activeConfig.formA
          ? mapToBackendLocale('zh-CN')
          : mapToBackendLocale(
              PlatformDispatcher.instance.locale.toLanguageTag(),
            );
      // design L484 授权反腐层注入 Content-Language；SDK 无 default-headers 公共 API，
      // dio getter 是唯一注入点，受控例外。
      // ignore: deprecated_member_use
      instance.httpService.dio.options.headers[kContentLanguageHeader] =
          backendLocale;
    } catch (e, s) {
      // 注入失败不阻塞 bootstrap（DD-2 全捕获）；后端 fallback 默认 zh-CN。
      _reportSwallowed('Content-Language inject failed', e, s);
    }

    // step 6：写运行期值（DD-18，非 override）。fallback 兜底即 bootstrapReady=true。
    container.read(apiEndpointProvider.notifier).set(apiEndpoint);
    container
        .read(subscriptionEndpointProvider.notifier)
        .set(subscriptionEndpoint);
    container.read(xboardSdkProvider.notifier).set(instance);
    _sessionNotifier = container.read(authStateProvider.notifier);
    _sessionNotifier!.bindSdkSessions(instance);
    container.read(bootstrapReadyProvider.notifier).set(true);

    // R4.6 step2a：注入 TokenStorage（订阅服务 provider 据此取 userIdHash）+ 冷启动登录态恢复。
    if (resolvedTokenStorage != null) {
      container
          .read(injectedTokenStorageProvider.notifier)
          .set(resolvedTokenStorage);
      // 冷启动登录态恢复（v0.1 欠账补齐）：有持久化 token → 标记 authenticated，
      // 驱动 T2「已登录冷启动」自动同步订阅（接线层 listen authState 触发）。永不抛。
      try {
        final hasToken = (await resolvedTokenStorage.readToken()) != null;
        if (hasToken) {
          await container
              .read(authStateProvider.notifier)
              .completeAuthentication();
        }
      } catch (e, s) {
        _reportSwallowed('auth restore failed', e, s);
      }
    }

    // step 7：XboardLifecycleObserver（W5.3）—— 自挂 observer + endpoint 竞速控制器。
    // 各子步骤独立 try/catch：一个失败（如 test 无 WidgetsBinding）不阻断其余（含 seam #7）。
    try {
      var verifiedRoute = 0;
      _raceController = EndpointRaceController(
        probe: debugProbe, // 生产 null → 默认真实 Dio 探针；测试注入 fake。
        onApiSwitch: (ep) {
          try {
            instance.switchBaseUrl(ep);
          } catch (_) {}
          container.read(apiEndpointProvider.notifier).set(ep);
          SentryBootstrap.tagEndpoint(current: ep); // DD-23 endpoint.current
          XbUpdateService.onApiAvailable(container);
          // Switching base alone is not a reason to repeat account/subscription reads.
        },
        onVerifiedNetwork: () {
          final route = _raceController!.networkGeneration;
          container.read(networkRecoveryProvider.notifier).publish(routeChanged: route != verifiedRoute);
          verifiedRoute = route;
          SubscriptionTriggers.onVerifiedNetwork(container);
        },
        onSubscriptionAvailable: () {
          if (container.read(authStateProvider) == AuthState.authenticated) {
            container.read(subscriptionServiceProvider).recoverPending();
          }
        },
        onSubscriptionSwitch: (ep) =>
            container.read(subscriptionEndpointProvider.notifier).set(ep),
      );
      final recoveryRace = _raceController!;
      instance.httpService.configureEndpointRecovery(
        candidates: recoveryRace.recoveryCandidates,
        onSuccess: recoveryRace.acceptRecoveredApi,
      );
      recoveryRace.onManualApiReachable =
          instance.httpService.confirmEndpointReachable;
      recoveryRace.apiEndpointAvailable =
          instance.httpService.isEndpointAvailable;
      recoveryRace.resetApiEndpointHealth =
          instance.httpService.resetEndpointHealth;
      recoveryRace.onApiCandidatesChanged = () {
        instance.httpService.endpointCandidatesChanged();
        container.invalidate(shopPanelScopeProvider);
      };
      _raceController!.beginApiInitialization();
      _raceController!.seedEndpoints(
        _localPayload?.apiEndpoints ?? _factorySeed(activeConfig.devApiEndpoint),
        _localPayload?.subscriptionEndpoints ?? _factorySeed(activeConfig.devSubscriptionEndpoint),
      );
      _lifecycleObserver = XboardLifecycleObserver(
        raceController: _raceController!,
        onRecoverPending: () {
          _retryBoot(container);
          if (container.read(authStateProvider) == AuthState.authenticated) {
            container.read(subscriptionServiceProvider).recoverPending();
          }
        },
        // Android/Windows 全局前台刷新：登录 gate + 24h 节流，不依赖 Tab 构建。
        onForegroundRefresh: () => SubscriptionTriggers.onResume(container),
        // 各平台回前台检查更新，独立于账号刷新和移动端 Timer，成功后 24h 节流。
        onForegroundUpdateCheck: () {
          // ignore: discarded_futures
          XbUpdateService.autoCheckThrottled(container);
        },
      )..attach();

      // R4.6 step2a：注入 race controller（订阅服务 provider 据此取 subscriptionCandidates）。
      container
          .read(injectedRaceControllerProvider.notifier)
          .set(_raceController!);

      // R4.6 step2b-fix：监听 authState（T1 登录跃迁 / T2 冷启动恢复）→ 订阅同步。
      // **关键**：触发接线住 module（始终存活），不再依赖「我的服务」页构建——根治
      // 「登录后不进我的服务页 → 订阅不导入」的 bug。
      // 时序：step6 的冷启动 completeAuthentication 已先于此发生 → listen 捕获不到那次跃迁，
      // 故注册后**立即补查一次**（已 authenticated 就 fire onAuthenticated，覆盖 T2）；
      // listen 负责后续 T1 登录跃迁。
      try {
        _authStateListener = container.listen<AuthState>(authStateProvider, (
          prev,
          next,
        ) {
          if (prev != AuthState.authenticated &&
              next == AuthState.authenticated) {
            SubscriptionTriggers.onAuthenticated(container);
            // 登录（游客→登录）：清掉之前的匿名/旧 Crisp 会话——否则游客在 chatbox
            // 手动填的邮箱 A 会残留，B 登录后开客服可能仍归到 A（身份串号，D9）。
            // 注：冷启动恢复登录态的 completeAuthentication 在本监听注册之前发生（step6<step7），
            // 故此分支只在「真实游客→登录」动作触发，不会每次冷启动误清已登录用户历史。
            // ignore: discarded_futures
            CrispSupportService.reset();
          }
          // 登出（含 token 失效自动登出）→ 清 Crisp 本地会话，避免下个用户/游客
          // 残留上一账号的身份与会话数据（换号 / 退出客服信息不清问题，D9）。
          if (prev == AuthState.authenticated &&
              next != AuthState.authenticated) {
            if (_bootBusy) {
              _bootFailed = true;
              _bootCancel?.cancel('Session ended');
            }
            // ignore: discarded_futures
            CrispSupportService.reset();
          }
        });
        // T2 冷启动补查（step6 已 completeAuthentication，listen 错过该次跃迁）。
        final authNow = container.read(authStateProvider);
        if (authNow == AuthState.authenticated) {
          SubscriptionTriggers.onAuthenticated(container);
        }
      } catch (e, s) {
        _reportSwallowed('auth-state wire failed', e, s);
      }

      // Observe effective proxy state (running and not suspended), plus physical
      // network changes. Invalidations are immediate; probes coalesce for 300ms.
      try {
        _networkObserver = XboardNetworkObserver(
          container,
          _raceController!,
          onProbeRound: () => _retryBoot(container),
          onEffectiveVpnChanged: (prev, next) {
            // VPN 连上跃迁（false→true）→ 触发更新检查（解决冷启动域名被墙检测失败，
            // 连上 VPN 后出口可达再查；24h 节流内部判定，fire-and-forget 不阻塞）。
            if (prev != true && next) {
              // ignore: discarded_futures
              XbUpdateService.autoCheckThrottled(container);
              // 连上 VPN：延迟一会儿（待网络稳定）再查 geo 库是否需更新（≥7 天才更）；
              // 到点复核仍连着才拉。
              XbGeoUpdateService.onConnected(
                () => _raceController?.vpnActive == true,
              );
            } else if (prev == true && !next) {
              // 断开 VPN：取消尚未到点的 geo 延迟检查。
              XbGeoUpdateService.onDisconnected();
            }
          },
        );
      } catch (e, s) {
        _reportSwallowed('vpn-state wire failed', e, s);
      }
      if (activeConfig.formA) {
        _nodeRoute = listenConfirmedNodeChanges(container,
          onChange: recoveryRace.confirmedNodeChanged,
          onReset: recoveryRace.forgetNodeChange,
        );
      }
    } catch (e, s) {
      _reportSwallowed('lifecycle observer wire failed', e, s);
    }

    // seam #7（W5.5）：等 initProvider==true（globalState.attach 完成）后应用「首次安装默认开 IPv6」。
    try {
      _wireDefaultIpv6(container);
    } catch (e, s) {
      _reportSwallowed('default-ipv6 wire failed', e, s);
    }

    // #1（监测）：attach 完成后重链 FlutterError.onError 到 Sentry —— FlClash _initApp（attach，
    // runApp 后）硬设 handler 会覆盖 SentryFlutter 集成装的，故 attach 后补回。
    try {
      _wireSentryRechain(container);
    } catch (e, s) {
      _reportSwallowed('sentry-rechain wire failed', e, s);
    }

    // formA 强制界面语言为简体中文（用户 2026-06-20）。与 seam #7 同类——经现有 provider 运行时
    // 写入，无上游代码文件改动、非接缝点。语言入口已在设置页隐藏，故每次启动强制统一 zh_CN。
    try {
      _applyForcedLocale(container);
    } catch (e, s) {
      _reportSwallowed('forced-locale wire failed', e, s);
    }

    // DD-23：bootstrap 同步阶段完成 tag（W5.7）。
    SentryBootstrap.tagBootstrap(stage: 'sync_done');

    // Connectivity is subscribed by the brand observer through the shared provider.
  }

  /// formA 强制界面语言为简体中文（用户 2026-06-20 决策：默认简中 + 隐藏语言设置）。
  ///
  /// 与 seam #7 同类——经现有 [appSettingProvider] 运行时写入，**无上游代码文件改动、非接缝点**。
  /// **强制**（每次启动覆盖，区别于 ipv6 的「首次一次性」）：语言入口已在设置页隐藏、用户无法更改，
  /// 故每次拉起统一为 `zh_CN`（[AppLocalizations] supportedLocales 含 `Locale('zh','CN')`，
  /// `getLocaleForString('zh_CN')` 精确命中，不会 fallback 到系统语言/英文）。
  static void _applyForcedLocale(ProviderContainer container) {
    if (!XboardConfig.current.formA) return;
    final cur = container.read(appSettingProvider).locale;
    if (cur == 'zh_CN') return; // 已是简中 → 不重复写。
    container
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(locale: 'zh_CN'));
  }

  /// seam #7 「首次安装默认开 IPv6」（用户 2026-06-09 决策：全新安装默认开 + 尊重用户后续修改）。
  ///
  /// FlClash `PatchClashConfig.ipv6` 默认 false（上游，不可改）。本逻辑在**首次启动**（无
  /// [kXbIpv6DefaultAppliedKey] 标记）时把 ipv6 设为 true 并落标记；之后**永不再覆盖**——用户
  /// 在设置里关掉/开启都被尊重（标记已在，跳过）。
  ///
  /// 监听 `initProvider`，==true（globalState.attach 完成）后执行（patchClashConfig 此刻已就绪）。
  static void _wireDefaultIpv6(ProviderContainer container) {
    Future<void> applyOnce() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getBool(kXbIpv6DefaultAppliedKey) == true) {
          return; // 已应用过 → 尊重用户。
        }
        container
            .read(patchClashConfigProvider.notifier)
            .update(
              (s) => s.copyWith(
                ipv6: true,
                generalOverrideKeys: {
                  ...s.generalOverrideKeys,
                  GeneralOverrideKey.ipv6,
                },
              ),
            );
        await prefs.setBool(kXbIpv6DefaultAppliedKey, true);
      } catch (e, s) {
        _reportSwallowed('default-ipv6 apply failed', e, s);
      }
    }

    // 已就绪则立即应用；否则监听首次 true。
    if (container.read(initProvider)) {
      // ignore: discarded_futures
      applyOnce();
    } else {
      _initListener = container.listen<bool>(initProvider, (prev, next) {
        if (next) {
          // ignore: discarded_futures
          applyOnce();
          _initListener?.close();
          _initListener = null;
        }
      });
    }
  }

  /// #1（监测）：initProvider==true 时幂等兜底检查 `FlutterError.onError` 链。
  ///
  /// v0.9.1 在 main 早期监测之前设置底座 handler，bootstrap.attach 不再覆盖。
  /// 本监听确认 SDK handler 仍在位；没有后续覆盖时不新增捕获 wrapper。
  /// 一次性（首次 initProvider==true 后关监听）；dsn 空时 rechain 内部 no-op。
  static void _wireSentryRechain(ProviderContainer container) {
    if (container.read(initProvider)) {
      SentryBootstrap.rechainFlutterError();
      return;
    }
    _sentryRechainListener = container.listen<bool>(initProvider, (prev, next) {
      if (next) {
        SentryBootstrap.rechainFlutterError();
        _sentryRechainListener?.close();
        _sentryRechainListener = null;
      }
    });
  }

  /// 释放模块自起的长生命周期资源（DD-19 顺序：摘 observer → 关监听 → race dispose）。
  static Future<void> dispose() async {
    _bootCancel?.cancel('Module disposed');
    _bootCancel = null;
    SubscriptionTriggers.resetResumeThrottle();
    // 1. 先摘 observer（停止接收 lifecycle 事件，避免 race 已 dispose 后还触发竞速）。
    _lifecycleObserver?.dispose();
    _lifecycleObserver = null;
    // 2. 关 seam #7 initProvider 监听 + R4.9 VPN 状态监听 + R4.6 authState 监听。
    _initListener?.close();
    _initListener = null;
    _nodeRoute?.close();
    _nodeRoute = null;
    _networkObserver?.dispose();
    _networkObserver = null;
    _authStateListener?.close();
    _authStateListener = null;
    _sessionNotifier?.unbindSdkSessions();
    _sessionNotifier = null;
    _sentryRechainListener?.close();
    _sentryRechainListener = null;
    // 3. dispose endpoint 竞速控制器（最后，前面已无人触发它）。
    _raceController?.dispose();
    _raceController = null;
    // 4. 重置异步阶段状态（允许下次 bootstrap 重新跑；测试 teardown 复用）。
    _asyncStarted = false;
    _bootBusy = _bootFailed = false;
    _bootRetries = 0;
    _lastBootRetry = null;
    _localPayload = null;
  }

  static List<BootstrapEndpoint> _factorySeed(String base) {
    final uri = Uri.tryParse(base.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty || uri.userInfo.isNotEmpty) return const [];
    return [BootstrapEndpoint(url: BootstrapPayload.normalizeEndpoint(base))];
  }
}
