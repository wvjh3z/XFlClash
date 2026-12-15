/// W1.5.10 — XboardModule.bootstrap 同步阶段单测（DD-17 render-first，零网络）。
///
/// 注入 fake TokenStorage，使用真实 SDK 验证冷启动身份，其余接线用 fake SDK：
/// - SDK initialize 被调（用本地 endpoint）
/// - 写 apiEndpoint / subscriptionEndpoint / xboardSdk / bootstrapReady provider
/// - bootstrapReady 切 true（fallback 兜底）
/// - firstLaunch：无 token → true
/// - bootstrap 永不抛（SDK initialize 抛异常时 bootstrapReady 保持 false）

library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart' as app;
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/xboard_module.dart';
import 'package:fl_clash/xboard/sdk/secure_storage_token_storage.dart';

import '../_fixtures/fake_token_storage.dart';
import '../_fixtures/fake_xboard_sdk.dart';

class _Subscriptions extends Mock implements XboardSubscriptionService {}

class _ColdStartStorage extends FakeTokenStorage {
  _ColdStartStorage(this.failAt) : super(initialToken: 'fixture-account');

  final int? failAt;
  int reads = 0;

  @override
  Future<String?> readToken() async {
    if (++reads == failAt) throw StateError('Storage unavailable');
    return super.readToken();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late FakeXBoardSDK sdk;
  XBoardSDK? realSdk;
  late _Subscriptions subscriptions;

  setUpAll(() {
    registerFallbackValue(_FakeTokenStorageFallback());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({}); // W4.6 firstLaunch 读 consent key
    subscriptions = _Subscriptions();
    container = ProviderContainer(
      overrides: [
        subscriptionServiceProvider.overrideWithValue(subscriptions),
        xboardConnectivityProvider.overrideWith((ref) => const Stream.empty()),
      ],
    );
    sdk = FakeXBoardSDK();
    // initialize 默认成功（具名参，用 any/named 宽松匹配）。
    when(() => sdk.initialize(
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
        )).thenAnswer((_) async {});
  });

  tearDown(() async {
    await XboardModule.dispose();
    realSdk?.dispose();
    realSdk = null;
    container.dispose();
    XboardConfig.resetForTest();
  });

  for (final (failAt, loggedIn) in [(null, true), (2, false), (3, true)]) {
    test('真实 SDK 冷启动：读取故障 $failAt，UI 身份与 T2 跟随 SDK 会话', () async {
      final storage = _ColdStartStorage(failAt);
      final instance = XBoardSDK.instance;
      realSdk = instance;
      when(() => subscriptions.sync(force: true))
          .thenAnswer((_) async => XbSyncOutcome.skipped);

      await XboardModule.bootstrap(
        container,
        tokenStorage: storage,
        sdk: instance,
        debugProbe: (_) async => false,
        config: const XboardConfig(
          subscribeUserAgent: 'fixture flclash',
          devApiEndpoint: 'https://fixture.invalid',
          devSubscriptionEndpoint: 'https://fixture.invalid/sub',
          debug: false,
          kIsTest: true,
        ),
      );
      await pumpEventQueue();

      expect(container.read(bootstrapReadyProvider), isTrue);
      expect(instance.isAuthenticated, loggedIn);
      expect(await instance.getToken(), loggedIn ? 'fixture-account' : null);
      expect(
        container.read(app.authStateProvider),
        loggedIn ? app.AuthState.authenticated : app.AuthState.unauthenticated,
      );
      final auth = container.read(app.authStateProvider.notifier);
      expect(auth.isSessionCurrent(auth.sessionRevision), loggedIn);
      if (loggedIn) {
        verify(() => subscriptions.sync(force: true)).called(1);
      }
      verifyNoMoreInteractions(subscriptions);
      // 首次启动检测和 SDK 初始化各读一次；UI 不再另读持久层。
      expect(storage.reads, 2);
    });
  }

  test('同步阶段成功：写 4 provider + bootstrapReady=true', () async {
    final storage = FakeTokenStorage(); // 无 token

    await XboardModule.bootstrap(container, tokenStorage: storage, sdk: sdk);

    expect(container.read(bootstrapReadyProvider), isTrue);
    expect(container.read(apiEndpointProvider), XboardConfig.current.devApiEndpoint);
    expect(container.read(subscriptionEndpointProvider),
        XboardConfig.current.devSubscriptionEndpoint);
    expect(container.read(xboardSdkProvider), same(sdk));
  });

  test('SDK initialize 用本地 endpoint 作 baseUrl（位置参）', () async {
    final storage = FakeTokenStorage();

    await XboardModule.bootstrap(container, tokenStorage: storage, sdk: sdk);

    final captured = verify(() => sdk.initialize(
          captureAny(),
          panelType: any(named: 'panelType'),
          customStorage: any(named: 'customStorage'),
          proxyUrl: any(named: 'proxyUrl'),
          userAgent: any(named: 'userAgent'),
          httpConfig: any(named: 'httpConfig'),
          useMemoryStorage: any(named: 'useMemoryStorage'),
          enableLogging: any(named: 'enableLogging'),
          usePrintLogger: any(named: 'usePrintLogger'),
          allowNonFlclashUa: any(named: 'allowNonFlclashUa'),
        )).captured;
    expect(captured.single, XboardConfig.current.devApiEndpoint);
  });

  test('SDK initialize 传 httpConfig：超时 5s + 保留 UA 伪装（perf + R4.4）', () async {
    final storage = FakeTokenStorage();
    await XboardModule.bootstrap(container, tokenStorage: storage, sdk: sdk);

    final captured = verify(() => sdk.initialize(
          any(),
          panelType: any(named: 'panelType'),
          customStorage: any(named: 'customStorage'),
          proxyUrl: any(named: 'proxyUrl'),
          userAgent: any(named: 'userAgent'),
          httpConfig: captureAny(named: 'httpConfig'),
          useMemoryStorage: any(named: 'useMemoryStorage'),
          enableLogging: any(named: 'enableLogging'),
          usePrintLogger: any(named: 'usePrintLogger'),
          allowNonFlclashUa: any(named: 'allowNonFlclashUa'),
        )).captured;
    final cfg = captured.single as HttpConfig;
    // 超时全部 5s（默认 30s 偏长）。
    expect(cfg.connectTimeoutSeconds, 5);
    expect(cfg.receiveTimeoutSeconds, 5);
    expect(cfg.sendTimeoutSeconds, 5);
    // UA 伪装保留（传 httpConfig 会覆盖直参，必须在 config 内带上，否则丢 R4.4 伪装）。
    expect(cfg.userAgent, isNotNull);
    expect(cfg.allowNonFlclashUa, isTrue);
  });

  test('step 0 firstLaunch：无 token + 无 consent → true', () async {
    final storage = FakeTokenStorage(); // 无 token
    await XboardModule.bootstrap(container, tokenStorage: storage, sdk: sdk);
    expect(container.read(firstLaunchProvider), isTrue);
  });

  test('step 0 firstLaunch：有 token → 保持 false', () async {
    final storage = FakeTokenStorage(initialToken: 'raw-token');
    await XboardModule.bootstrap(container, tokenStorage: storage, sdk: sdk);
    expect(container.read(firstLaunchProvider), isFalse);
  });

  test('step 0 firstLaunch：无 token 但已 consent → 保持 false（W4.6 § J）', () async {
    SharedPreferences.setMockInitialValues({'xb_consent_v1': true});
    final storage = FakeTokenStorage(); // 无 token
    await XboardModule.bootstrap(container, tokenStorage: storage, sdk: sdk);
    expect(container.read(firstLaunchProvider), isFalse); // 用过 → 非首次
  });

  for (final key in <List<int>?>[null, [1, 2], List.filled(32, 1)]) {
    test('production storage injection stays non-null for key length ${key?.length}', () async {
      final config = XboardConfig(
        subscribeUserAgent: 'fixture flclash',
        devApiEndpoint: 'https://fixture.invalid',
        devSubscriptionEndpoint: 'https://fixture.invalid/sub',
        debug: false,
        kIsTest: false,
        bootstrapAesKeyBytes: key,
        flavorId: 'storage_fixture',
      );
      await XboardModule.bootstrap(container, sdk: sdk, config: config);
      final storage = container.read(injectedTokenStorageProvider);
      expect(storage, isNotNull);
      verify(() => sdk.initialize(
        any(),
        panelType: any(named: 'panelType'),
        customStorage: any(named: 'customStorage', that: same(storage)),
        proxyUrl: any(named: 'proxyUrl'),
        userAgent: any(named: 'userAgent'),
        httpConfig: any(named: 'httpConfig'),
        useMemoryStorage: false,
        enableLogging: any(named: 'enableLogging'),
        usePrintLogger: any(named: 'usePrintLogger'),
        allowNonFlclashUa: any(named: 'allowNonFlclashUa'),
      )).called(1);
      if (key?.length == 32) {
        // Test host has no native keychain: the actual factory uses AES fallback.
        await storage!.writeToken('fixture-token');
        expect(await storage.readToken(), 'fixture-token');
        expect((await SharedPreferences.getInstance()).getKeys(),
            contains('${kXbAccessTokenKey}_storage_fixture_record_v2'));
      } else {
        expect(storage, isA<UnavailableTokenStorage>());
        await expectLater(storage!.writeToken('fixture-token'), throwsStateError);
      }
    });
  }

  test('SDK initialize 抛异常 → bootstrap 不抛 + bootstrapReady 保持 false', () async {
    final storage = FakeTokenStorage();
    when(() => sdk.initialize(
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
        )).thenThrow(StateError('boom'));

    // 不抛（DD-2）
    await XboardModule.bootstrap(container, tokenStorage: storage, sdk: sdk);
    expect(container.read(bootstrapReadyProvider), isFalse);
  });
}

/// mocktail registerFallbackValue 用占位（customStorage: any(named:) 需要）。
class _FakeTokenStorageFallback extends Fake implements TokenStorage {}
