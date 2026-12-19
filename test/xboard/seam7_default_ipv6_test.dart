/// seam #7 — 「首次安装默认开 IPv6」（用户 2026-06-09 决策）。
///
/// 契约：
/// 1. 首次启动（无新旧配置）→ 建容器前 `patchClashConfig.ipv6 == true`
///    且标记落位。
/// 2. 已应用过（标记已在）→ bootstrap **不覆盖** ipv6（尊重用户后续修改，即便用户关成 false）。
library;

import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/common/constant.dart' show configKey;
import 'package:fl_clash/xboard/config/xb_brand_defaults.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart' show initProvider;
import 'package:fl_clash/providers/config.dart' show patchClashConfigProvider;
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/xboard_module.dart';

import '../_fixtures/fake_token_storage.dart';
import '../_fixtures/fake_xboard_sdk.dart';

class _FakeTokenStorageFallback extends Fake implements TokenStorage {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => registerFallbackValue(_FakeTokenStorageFallback()));

  late FakeXBoardSDK sdk;

  void stubInit() {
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
  }

  tearDown(() async {
    await XboardModule.dispose();
    XboardConfig.resetForTest();
  });

  Future<Config> boot() async {
    final prefs = await SharedPreferences.getInstance();
    return xbMigrateBrandDefaults(
      migrate: () async {
        final raw = prefs.getString(configKey);
        return raw == null
            ? const Config(themeProps: defaultThemeProps)
            : Config.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      },
      save: (c) => prefs.setString(configKey, jsonEncode(c)),
    );
  }

  for (final brand in ['brand_a', 'brand_b']) {
    group(brand, () {
      setUp(
        () => XboardConfig.bind(
          XboardConfig(
            subscribeUserAgent: 'test',
            devApiEndpoint: 'https://api.example.invalid',
            devSubscriptionEndpoint: 'https://sub.example.invalid',
            debug: false,
            kIsTest: true,
            formA: true,
            flavorId: brand,
          ),
        ),
      );
      test('首次启动（无标记）→ ipv6 默认开 + 落标记', () async {
        SharedPreferences.setMockInitialValues({}); // 无标记
        expect((await boot()).patchClashConfig.ipv6, isTrue);
        final config = (await boot()).patchClashConfig;
        expect(config.generalOverrideKeys, contains(GeneralOverrideKey.ipv6));
        expect(config.toUpdateParams(authentication: [],
          options: const CoreOptions(testUrl: 'https://example.invalid/test')).ipv6, isTrue);

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getBool(kXbIpv6DefaultAppliedKey),
          isTrue,
          reason: '应用后落标记',
        );
      });
      for (final override in [false, true]) {
        test('existing IPv6 off survives a missing marker, override=$override', () async {
          final original = Config(
            themeProps: defaultThemeProps,
            patchClashConfig: PatchClashConfig(
              ipv6: false,
              generalOverrideKeys: {if (override) GeneralOverrideKey.ipv6},
            ),
          );
          SharedPreferences.setMockInitialValues({configKey: jsonEncode(original)});
          final config = (await boot()).patchClashConfig;
          expect(config.ipv6, isFalse);
          expect(config.generalOverrideKeys.contains(GeneralOverrideKey.ipv6), override);
          sdk = FakeXBoardSDK();
          stubInit();
          final container = ProviderContainer(overrides: [
            initProvider.overrideWithBuild((_, _) => true),
            patchClashConfigProvider.overrideWithBuild((_, _) => config),
          ]);
          addTearDown(container.dispose);
          container.listen(patchClashConfigProvider, (_, _) {});
          await XboardModule.bootstrap(container, tokenStorage: FakeTokenStorage(), sdk: sdk);
          await pumpEventQueue();
          expect(container.read(patchClashConfigProvider).ipv6, isFalse);
        });
      }

      test('已应用过（标记在）+ 用户关成 false → 不被覆盖（尊重用户）', () async {
        // 模拟：已应用过默认 + 用户后来手动关了 ipv6。
        SharedPreferences.setMockInitialValues({
          kXbIpv6DefaultAppliedKey: true,
        });
        sdk = FakeXBoardSDK();
        stubInit();

        final container = ProviderContainer(
          overrides: [initProvider.overrideWithBuild((ref, notifier) => true)],
        );
        addTearDown(container.dispose);
        container.listen(patchClashConfigProvider, (_, _) {});
        // 用户已关 ipv6。
        container
            .read(patchClashConfigProvider.notifier)
            .update((s) => s.copyWith(ipv6: false));

        await XboardModule.bootstrap(
          container,
          tokenStorage: FakeTokenStorage(),
          sdk: sdk,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(
          container.read(patchClashConfigProvider).ipv6,
          isFalse,
          reason: '标记已在 → seam #7 跳过，尊重用户的关闭',
        );
      });
    });
  }
}
