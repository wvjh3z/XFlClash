/// W5 异步阶段单测（XboardModule.bootstrapAsync —— 远端拉取 → 竞速 → 热替换编排）。
///
/// 覆盖（接缝点 #1.bis / R15.B/C/H）：
/// - loadLocal 解出本地缓存 payload → 同步阶段用其 endpoint（替代出厂 stub）；
/// - bootstrapAsync 远端无镜像 → 退回本地 payload 竞速 → onApiSwitch 热替换 apiEndpoint；
/// - 竞速选可达 endpoint（fake probe）→ 写 apiEndpointProvider；
/// - single-flight：重复调 bootstrapAsync 不二次竞速；
/// - 永不抛（race controller 未就绪 / 无 payload 都安全返回）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:fl_clash/providers/state.dart'
    show isStartProvider, suspendProvider;
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import '../_fixtures/fake_connectivity.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart';
import 'package:mocktail/mocktail.dart';
import 'package:flutter_xboard_sdk/src/core/http/http_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fl_clash/xboard/config/bootstrap_constants.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart' as app;
import 'package:fl_clash/xboard/xboard_module.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/services/xb_update_service.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';

import '../_fixtures/fake_token_storage.dart';
import '../_fixtures/fake_xboard_sdk.dart';
import 'services/_bootstrap_crypto_helper.dart';

/// 测试 config：注入已知 AES key（与 crypto helper testAesKey 一致）+ 本地竞速候选。
const _apiA = 'https://api-a.example.com';
const _apiB = 'https://api-b.example.com';
const _subA = 'https://sub-a.example.com';

class _RecoveryHttp extends Mock implements HttpService {}
class _Subscriptions extends Mock implements XboardSubscriptionService {}

class _LocalHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)..findProxy = (uri) {
        if (uri.host != '127.0.0.1') throw StateError('Non-loopback URL');
        return 'DIRECT';
      };
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late FakeXBoardSDK sdk;

  setUpAll(() => registerFallbackValue(_FakeTokenStorageFallback()));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    XbUpdateService.resetThrottle();
    container = ProviderContainer();
    sdk = FakeXBoardSDK();
    final http = _RecoveryHttp();
    when(() => sdk.httpService).thenReturn(http);
    final transport = Dio();
    addTearDown(() => transport.close(force: true));
    // Bootstrap still injects Content-Language through this legacy SDK seam.
    // ignore: deprecated_member_use
    when(() => http.dio).thenReturn(transport);
    when(() => http.isEndpointAvailable(any())).thenReturn(true);
    when(
      () => sdk.initialize(
        any(),
        panelType: any(named: 'panelType'),
        customStorage: any(named: 'customStorage'),
        proxyUrl: any(named: 'proxyUrl'),
        userAgent: any(named: 'userAgent'),
        httpConfig: any(named: 'httpConfig'),
        useMemoryStorage: any(named: 'useMemoryStorage'),
        enableLogging: any(named: 'enableLogging'),
        usePrintLogger: any(named: 'usePrintLogger'),
        allowNonFlclashUa: any(named: 'allowNonFlclashUa'),
      ),
    ).thenAnswer((_) async {});
    String? base;
    when(() => sdk.baseUrl).thenAnswer((_) => base);
    when(() => sdk.switchBaseUrl(any())).thenAnswer((call) {
      base = call.positionalArguments.first as String;
    });
  });

  tearDown(() async {
    await XboardModule.dispose();
    XbUpdateService.resetThrottle();
    container.dispose();
    XboardConfig.resetForTest();
  });

  /// 绑定带已知 AES key + bootstrapUrls 空（异步阶段退回本地 payload）的测试 config。
  void bindTestConfig({
    List<String> bootstrapUrls = const [],
    String factory = 'https://factory.example.com',
    String factorySub = 'https://factory-sub.example.com',
  }) {
    XboardConfig.bind(
      XboardConfig(
        subscribeUserAgent: 'Test/0.1 flclash',
        devApiEndpoint: factory,
        devSubscriptionEndpoint: factorySub,
        debug: false,
        kIsTest: true,
        bootstrapUrls: bootstrapUrls,
        bootstrapAesKeyBytes: testAesKey,
      ),
    );
  }

  /// 在 SharedPreferences 写入合法加密缓存 envelope（loadLocal 命中）。
  Future<void> seedCache({
    List<String> api = const [_apiA, _apiB],
    List<String> sub = const [_subA],
  }) async {
    final env = await validEnvelope(api: api, sub: sub);
    SharedPreferences.setMockInitialValues({
      kBootstrapCacheKey: jsonEncode(env.toJson()),
    });
  }

  test(
    'module wires physical changes and suspended VPN to real race controller',
    () async {
      container.dispose();
      var running = false;
      var suspended = false;
      final hardware = FakeConnectivity();
      addTearDown(hardware.close);
      container = ProviderContainer(
        overrides: [
          xboardConnectivityClientProvider.overrideWithValue(hardware),
          isStartProvider.overrideWith((_) => running),
          suspendProvider.overrideWith((_) => suspended),
        ],
      );
      bindTestConfig();
      await seedCache();
      Completer<void>? next;
      await XboardModule.bootstrap(
        container,
        sdk: sdk,
        tokenStorage: FakeTokenStorage(),
        debugProbe: (_) async {
          if (next != null && !next.isCompleted) {
            next.complete();
          }
          return true;
        },
      );
      await XboardModule.bootstrapAsync(container);
      final race = container.read(injectedRaceControllerProvider)!;
      next = Completer<void>();
      hardware.goMobile();
      await next.future.timeout(const Duration(seconds: 3));
      next = Completer<void>();
      running = true;
      container.invalidate(isStartProvider);
      await next.future.timeout(const Duration(seconds: 3));
      expect(race.vpnActive, isTrue);
      next = Completer<void>();
      suspended = true;
      container.invalidate(suspendProvider);
      await next.future.timeout(const Duration(seconds: 3));
      expect(race.vpnActive, isFalse);
    },
  );

  for (final changeApi in [true, false]) {
    test('remote config probes only the changed pool while the other is running: api=$changeApi', () async {
      container.dispose();
      container = ProviderContainer(overrides: [
        xboardConnectivityProvider.overrideWith((_) => const Stream.empty()),
      ]);
      const subB = 'https://sub-b.example.com';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final env = await validEnvelope(
        api: [changeApi ? _apiB : _apiA],
        sub: [changeApi ? _subA : subB],
      );
      server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(env.toJson()));
        await request.response.close();
      });
      bindTestConfig(bootstrapUrls: ['http://127.0.0.1:${server.port}/config.json']);
      await seedCache(api: [_apiA]);
      final release = Completer<bool>();
      final hits = <String>[];
      await XboardModule.bootstrap(
        container, tokenStorage: FakeTokenStorage(), sdk: sdk,
        debugProbe: (url) {
          hits.add(url);
          return url == _apiA || url == _subA ? release.future : Future.value(true);
        },
      );
      final race = container.read(injectedRaceControllerProvider)!;
      final previous = race.raceStartup(current: () => true, parallel: true);
      try {
        await HttpOverrides.runWithHttpOverrides(
          () => XboardModule.bootstrapAsync(container), _LocalHttp(),
        ).timeout(const Duration(seconds: 4));
        expect(hits, [_apiA, _subA, changeApi ? _apiB : subB]);
      } finally {
        release.complete(true);
        await previous;
      }
      expect(race.currentApiEndpoint, changeApi ? _apiB : _apiA);
      expect(race.currentSubscriptionEndpoint, changeApi ? _subA : subB);
      expect(container.read(apiEndpointProvider), race.currentApiEndpoint);
      expect(container.read(subscriptionEndpointProvider), race.currentSubscriptionEndpoint);
    });
  }

  for (final factorySub in ['http://factory.test', 'https://factory.test/edge#part']) {
    test('ineligible factory subscription is not published: $factorySub', () async {
      bindTestConfig(factorySub: factorySub);
      final hits = <String>[];
      await XboardModule.bootstrap(
        container, tokenStorage: FakeTokenStorage(), sdk: sdk,
        debugProbe: (url) async {
          hits.add(url);
          return true;
        },
      );
      expect(container.read(subscriptionEndpointProvider), isEmpty);
      await XboardModule.bootstrapAsync(container);
      expect(hits, isNot(contains(factorySub)));
      expect(container.read(subscriptionEndpointProvider), isEmpty);
    });
  }

  for (final validPeer in [true, false]) {
    test('invalid cached mirror cannot seed a preference: validPeer=$validPeer', () async {
      bindTestConfig();
      await seedCache(sub: ['$_subA?invalid=1', if (validPeer) '$_subA/']);
      final hits = <String>[];
      await XboardModule.bootstrap(
        container, tokenStorage: FakeTokenStorage(), sdk: sdk,
        debugProbe: (url) async {
          hits.add(url);
          return true;
        },
      );
      expect(container.read(subscriptionEndpointProvider), validPeer ? _subA : '');
      await XboardModule.bootstrapAsync(container);
      expect(hits, isNot(contains('$_subA?invalid=1')));
      expect(container.read(subscriptionEndpointProvider), validPeer ? _subA : '');
    });
  }

  for (final change in ['network', 'VPN', 'replacement', 'empty', 'region']) {
    test('subscription address clears on $change even if new probes fail', () async {
      bindTestConfig();
      await seedCache(api: [_apiA]);
      await XboardModule.bootstrap(
        container, tokenStorage: FakeTokenStorage(), sdk: sdk,
        debugProbe: (_) async => false,
      );
      final race = container.read(injectedRaceControllerProvider)!;
      final api = [const BootstrapEndpoint(url: _apiA)];
      const sub = BootstrapEndpoint(url: _subA);
      final old = race.captureSubscriptionWinnerRecorder();
      old(_subA);
      race.seedEndpoints([const BootstrapEndpoint(url: _apiB)], [sub]);
      expect(container.read(subscriptionEndpointProvider), _subA);
      race.acceptRecoveredApi(_apiB);
      var next = [sub];
      switch (change) {
        case 'network':
          race.networkChanged(rerace: false);
        case 'VPN':
          race.setVpnActive(true, rerace: false);
        case 'replacement':
          next = [const BootstrapEndpoint(url: 'https://new.test/sub')];
        case 'empty':
          next = [];
        case 'region':
          next = [sub.copyWith(region: BootstrapRegion.overseas)];
      }
      race.seedEndpoints(race.apiCandidates, next);
      expect(container.read(subscriptionEndpointProvider), isEmpty);
      await race.raceSubscription(next);
      old(_subA);
      expect(race.currentSubscriptionEndpoint, isNull);
      expect(container.read(subscriptionEndpointProvider), isEmpty);
      expect(container.read(apiEndpointProvider), _apiB);
      expect(race.currentApiEndpoint, _apiB);
      if (next.isNotEmpty) {
        race.rememberSubscriptionWinner(next.first.url);
        expect(container.read(subscriptionEndpointProvider), next.first.url);
        race.seedEndpoints(api, next);
        expect(container.read(subscriptionEndpointProvider), next.first.url);
      }
    });
  }

  for (final throws in [true, false]) {
    test('SDK switch must be confirmed before publishing a winner: throws=$throws', () async {
      bindTestConfig();
      await seedCache();
      var first = true;
      await XboardModule.bootstrap(
        container, tokenStorage: FakeTokenStorage(), sdk: sdk,
        debugProbe: (url) async => url == (first ? _apiA : _apiB),
      );
      final race = container.read(injectedRaceControllerProvider)!;
      await race.raceApi(race.apiCandidates);
      expect(sdk.baseUrl, _apiA);
      first = false;
      when(() => sdk.switchBaseUrl(_apiB)).thenAnswer((_) {
        if (throws) throw StateError('switch refused');
      });
      await race.raceApi(race.apiCandidates);
      expect(container.read(apiEndpointProvider), _apiA);
      expect(race.currentApiEndpoint, _apiA);
      expect(await race.recheckApi(current: () => true), isFalse);
      race.acceptRecoveredApi(_apiB);
      expect(race.isApiReadyFor(_apiB), isFalse);
      expect(sdk.baseUrl, _apiA);
      expect(container.read(apiEndpointProvider), _apiA);
    });
  }

  test('logout during remote API race cannot publish or start subscription probes', () async {
    final subscriptions = _Subscriptions();
    when(() => subscriptions.sync(force: true)).thenAnswer((_) async => XbSyncOutcome.skipped);
    container.dispose();
    container = ProviderContainer(overrides: [
      subscriptionServiceProvider.overrideWithValue(subscriptions),
      xboardConnectivityProvider.overrideWith((_) => const Stream.empty()),
    ]);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final env = await validEnvelope(api: [_apiB], sub: [_subA]);
    server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(env.toJson()));
      await request.response.close();
    });
    bindTestConfig(bootstrapUrls: ['http://127.0.0.1:${server.port}/config.json']);
    final entered = Completer<void>();
    final release = Completer<bool>();
    final hits = <String>[];
    await XboardModule.bootstrap(
      container, tokenStorage: FakeTokenStorage(), sdk: sdk,
      debugProbe: (url) async {
        hits.add(url);
        if (url != _apiB) return false;
        if (!entered.isCompleted) entered.complete();
        return release.future;
      },
    );
    final auth = container.read(app.authStateProvider.notifier);
    auth.markAuthenticated();
    final pending = HttpOverrides.runWithHttpOverrides(
      () => XboardModule.bootstrapAsync(container), _LocalHttp(),
    );
    await entered.future.timeout(const Duration(seconds: 3));
    auth.markUnauthenticated();
    release.complete(true);
    await pending;
    expect(hits, [_apiB]);
    expect(container.read(injectedRaceControllerProvider)!.currentApiEndpoint, isNull);
    expect(container.read(apiEndpointProvider), isNot(_apiB));
  });

  for (final scheme in ['https', 'http']) {
    test('factory $scheme prefix is identical for initial SDK selection and probes', () async {
      final base = '$scheme://factory.example.com:8443/panel/dsapi';
      bindTestConfig(factory: ' $base/// ');
      await XboardModule.bootstrap(
        container,
        tokenStorage: FakeTokenStorage(),
        sdk: sdk,
        debugProbe: (url) async => url == base,
      );
      expect(container.read(apiEndpointProvider), base);
      final race = container.read(injectedRaceControllerProvider)!;
      expect(race.recoveryCandidates(), [base]);
      await XboardModule.bootstrapAsync(container);
      expect(race.currentApiEndpoint, base);
    });
  }

  test('同步阶段 loadLocal 命中缓存 → 用缓存 endpoint（替代出厂 stub）', () async {
    bindTestConfig();
    await seedCache();
    await XboardModule.bootstrap(
      container,
      tokenStorage: FakeTokenStorage(),
      sdk: sdk,
    );
    // step3 解出 payload → step6 写缓存首个 endpoint，而非 config 出厂值。
    expect(container.read(apiEndpointProvider), _apiA);
    expect(container.read(subscriptionEndpointProvider), _subA);
  });

  test('异步阶段：无镜像 → 退回本地 payload 竞速 → 选可达 endpoint 热替换', () async {
    bindTestConfig(); // bootstrapUrls 空 → 走本地 payload
    await seedCache(api: [_apiA, _apiB]);
    // fake probe：只有 _apiB 可达 → 竞速应切到 _apiB。
    await XboardModule.bootstrap(
      container,
      tokenStorage: FakeTokenStorage(),
      sdk: sdk,
      debugProbe: (ep) async => ep == _apiB,
    );
    // 同步阶段先写 _apiA（缓存首项）。
    expect(container.read(apiEndpointProvider), _apiA);

    await XboardModule.bootstrapAsync(container);
    // 竞速后热替换到唯一可达的 _apiB。
    expect(container.read(apiEndpointProvider), _apiB);
    verify(() => sdk.switchBaseUrl(_apiB)).called(greaterThanOrEqualTo(1));
  });

  test('single-flight：重复 bootstrapAsync 不二次竞速', () async {
    bindTestConfig();
    await seedCache(api: [_apiA]);
    var probeCount = 0;
    await XboardModule.bootstrap(
      container,
      tokenStorage: FakeTokenStorage(),
      sdk: sdk,
      debugProbe: (ep) async {
        probeCount++;
        return true;
      },
    );
    await XboardModule.bootstrapAsync(container);
    final afterFirst = probeCount;
    await XboardModule.bootstrapAsync(container); // 第二次应 no-op
    expect(probeCount, afterFirst, reason: 'single-flight 守卫：第二次不再竞速');
  });

  test('永不抛：race controller 未就绪（bootstrap 失败）→ bootstrapAsync 安全返回', () async {
    bindTestConfig();
    // SDK initialize 抛 → bootstrap 失败 → _raceController 未创建。
    when(
      () => sdk.initialize(
        any(),
        panelType: any(named: 'panelType'),
        customStorage: any(named: 'customStorage'),
        proxyUrl: any(named: 'proxyUrl'),
        userAgent: any(named: 'userAgent'),
        httpConfig: any(named: 'httpConfig'),
        useMemoryStorage: any(named: 'useMemoryStorage'),
        enableLogging: any(named: 'enableLogging'),
        usePrintLogger: any(named: 'usePrintLogger'),
        allowNonFlclashUa: any(named: 'allowNonFlclashUa'),
      ),
    ).thenThrow(StateError('init boom'));
    await XboardModule.bootstrap(
      container,
      tokenStorage: FakeTokenStorage(),
      sdk: sdk,
    );
    // 不抛即通过。
    await XboardModule.bootstrapAsync(container);
    expect(container.read(bootstrapReadyProvider), isFalse);
  });

  test(
    'module wires foreground update checks without mobile timer or login',
    () async {
      bindTestConfig();
      SharedPreferences.setMockInitialValues({});
      final probing = Completer<void>();
      final reachable = Completer<bool>();
      final updateApi = _MockAppUpdateApi();
      final requested = Completer<void>();
      var checks = 0;
      when(() => sdk.appUpdate).thenReturn(updateApi);
      when(
        () => updateApi.checkUpdate(
          platform: any(named: 'platform'),
          abi: any(named: 'abi'),
          currentVersionCode: any(named: 'currentVersionCode'),
        ),
      ).thenAnswer((_) async {
        checks++;
        if (!requested.isCompleted) requested.complete();
        return null;
      });
      await XboardModule.bootstrap(
        container,
        tokenStorage: FakeTokenStorage(),
        sdk: sdk,
        debugProbe: (endpoint) async {
          if (endpoint != 'https://factory.example.com') return false;
          if (!probing.isCompleted) probing.complete();
          return reachable.future;
        },
      );
      expect(container.read(bootstrapReadyProvider), isTrue);
      expect(checks, 0, reason: 'No cold-start or VPN-on check was requested');

      // Resume also starts a race. Hold that actual probe instead of relying
      // on process startup time for uname to delay an already valid check.
      final race = container.read(injectedRaceControllerProvider)!;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await probing.future.timeout(const Duration(seconds: 5));
      expect(race.isApiReadyFor(sdk.baseUrl), isFalse);
      expect(checks, 0, reason: 'Early resumed must wait for a valid API');
      reachable.complete(true);
      await requested.future.timeout(const Duration(seconds: 5));
      expect(race.isApiReadyFor(sdk.baseUrl), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(checks, 1);
      race.finishApiInitialization();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(
        checks,
        1,
        reason: 'Repeated restores use the update service throttle',
      );
      expect(container.read(availableUpdateProvider), isNull);
    },
  );

  test('无缓存时仅 seed 可信出厂地址；已替换后不能重新加入撤回的出厂地址', () async {
    bindTestConfig();
    SharedPreferences.setMockInitialValues({}); // 无缓存
    await XboardModule.bootstrap(
      container,
      tokenStorage: FakeTokenStorage(),
      sdk: sdk,
      debugProbe: (_) async => true,
    );
    // loadLocal fallback 资产在测试环境不存在 → null → 用出厂 endpoint。
    expect(container.read(apiEndpointProvider), 'https://factory.example.com');
    final updateApi = _MockAppUpdateApi();
    final requested = Completer<void>();
    var checks = 0;
    when(() => sdk.appUpdate).thenReturn(updateApi);
    when(
      () => updateApi.checkUpdate(
        platform: any(named: 'platform'),
        abi: any(named: 'abi'),
        currentVersionCode: any(named: 'currentVersionCode'),
      ),
    ).thenAnswer((_) async {
      checks++;
      if (!requested.isCompleted) requested.complete();
      return null;
    });
    final race = container.read(injectedRaceControllerProvider)!;
    expect(race.recoveryCandidates(), ['https://factory.example.com']);
    await XboardModule.bootstrapAsync(container);
    await requested.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);
    expect(
      checks,
      1,
      reason: 'First API availability recovers the deferred check',
    );
    XbUpdateService.resetThrottle();
    await race.raceApi([const BootstrapEndpoint(url: _apiB)]);
    expect(race.recoveryCandidates(), [_apiB]);
    await Future<void>.delayed(Duration.zero);
    expect(
      checks,
      1,
      reason: 'Ordinary failover must not create a separate automatic check',
    );
  });
}

class _FakeTokenStorageFallback extends Fake implements TokenStorage {}

class _MockAppUpdateApi extends Mock implements AppUpdateApi {}
