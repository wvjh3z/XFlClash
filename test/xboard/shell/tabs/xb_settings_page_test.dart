/// 形态 A 设置页单测：分组 + 全部选项齐全（复用 ToolsView 选项，原型风格）。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:fl_clash/xboard/providers/subscription_sync_status.dart';
import 'package:fl_clash/xboard/providers/update_diagnostic.dart';
import 'package:fl_clash/xboard/services/xb_apk_downloader.dart';

import 'package:fl_clash/xboard/shell/tabs/mine/xb_settings_page.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_ui_compatibility.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import '../../../helpers/test_app.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart' show themeSettingProvider;

class _TestViewSize extends ViewSize {
  @override
  Size build() => const Size(1080, 3200);
}

void main() {
  for (final action in ['cancel', 'copy', 'denied']) {
    testWidgets('support snapshot: $action, only previewed fields', (tester) async {
      XboardConfig.bind(const XboardConfig(
        subscribeUserAgent: 'secret-agent', devApiEndpoint: 'https://private.invalid',
        devSubscriptionEndpoint: 'https://subscription.invalid',
        flavorId: 'brand_a', kIsTest: true, debug: true, formA: true,
      ));
      addTearDown(XboardConfig.resetForTest);
      final writes = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          if (action == 'denied') throw PlatformException(code: 'denied');
          writes.add(call.arguments['text'] as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: XbSettingsPage())));
      final c = ProviderScope.containerOf(tester.element(find.byType(XbSettingsPage)), listen: false);
      c.read(coreStopReasonProvider.notifier).value = 'user@example.invalid 192.0.2.1 sensitive-node';
      c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.coreUnavailable);
      c.read(updateDiagnosticProvider.notifier).record(DownloadResult.invalidResponse);
      c.read(updateDiagnosticProvider.notifier).record(DownloadResult.installerCancelled);
      await tester.tap(find.text('客服诊断信息'));
      await tester.pumpAndSettle();
      final preview = tester.widget<Text>(find.textContaining('生成时间：')).data!;
      expect(preview, contains('内核暂不可用'));
      expect(preview, contains('最近应用内更新：取消安装'));
      expect(preview, contains('最近记录的异常：更新：安装包响应异常'));
      expect(preview, isNot(contains(RegExp(r'invalid|192\.0|secret-agent|sensitive-node'))));
      expect(writes, isEmpty);
      c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.loading);
      await tester.tap(find.text(action == 'cancel' ? '取消' : '复制'));
      await tester.pumpAndSettle();
      expect(writes, action == 'copy' ? [preview] : isEmpty);
      if (action == 'denied') {
        expect(find.text('无法写入剪贴板，请重试'), findsOneWidget);
        expect(find.text('已复制诊断信息'), findsNothing);
      }
    });
  }
  testWidgets('移动设置首先呈现主题，显示当前偏好并保留诊断及隐私入口', (tester) async {
    tester.view.physicalSize = const Size(390, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: XbSettingsPage())),
    );
    await tester.pump();
    expect(find.text('更多'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('备份与恢复'), findsNothing);
    expect(find.textContaining('导入应用数据'), findsNothing);
    expect(tester.getCenter(find.text('通用设置')).dy,
        lessThan(tester.getCenter(find.text('数据与诊断')).dy));
    expect(find.text('崩溃信息上报'), findsOneWidget);
    expect(find.text('跟随系统'), findsOneWidget);
    final scope = ProviderScope.containerOf(tester.element(find.byType(XbSettingsPage)));
    scope.read(themeSettingProvider.notifier)
        .update((settings) => settings.copyWith(themeMode: prism.ThemeMode.dark));
    await tester.pump();
    expect(find.text('深色'), findsOneWidget);
    expect(find.text('跟随系统'), findsNothing);
  });

  testWidgets('桌面搜索匹配名称和说明，隐藏空组，清空后恢复', (tester) async {
    tester.view.physicalSize = const Size(1080, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: Scaffold(body: XbSettingsPage(embedded: true))),
    ));
    await tester.pump();
    final search = find.byType(TextField);
    expect(find.text('搜索设置名称或说明'), findsOneWidget);
    await tester.enterText(search, '客服诊断');
    await tester.pump();
    expect(find.text('客服诊断信息'), findsOneWidget);
    expect(find.text('请求'), findsNothing);
    expect(find.text('隐私'), findsNothing);
    await tester.enterText(search, '  启动、连接  ');
    await tester.pump();
    expect(find.text('通用设置'), findsOneWidget);
    expect(find.text('更多'), findsNothing);
    expect(find.text('主题'), findsNothing);
    for (final term in ['备份', '恢复', '  webdav  ', '无匹配项']) {
      await tester.enterText(search, term);
      await tester.pump();
      expect(find.text('备份与恢复'), findsNothing);
      expect(find.text('没有匹配的设置，请换个关键词。'), findsOneWidget);
    }
    expect(find.text('设置'), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pump();
    expect(find.text('没有匹配的设置，请换个关键词。'), findsNothing);
    expect(find.text('客服诊断信息'), findsOneWidget);
    expect(find.text('主题'), findsOneWidget);
    expect(find.text('崩溃信息上报'), findsOneWidget);
    expect(find.text('语言'), findsNothing);
    expect(find.text('关于'), findsNothing);
  });

  for (final brand in ['brand_a', 'brand_b']) {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ]) {
      testWidgets('$brand $platform opens one real general settings page', (
        tester,
      ) async {
        XboardConfig.bind(
          XboardConfig(
            subscribeUserAgent: 'flclash',
            devApiEndpoint: 'https://example.test',
            devSubscriptionEndpoint: 'https://example.test',
            debug: true,
            kIsTest: true,
            flavorId: brand,
            formA: true,
            appName: brand == 'brand_a' ? 'OmoFly' : '袋鼠加速',
          ),
        );
        addTearDown(XboardConfig.resetForTest);
        tester.view.physicalSize = const Size(1080, 3200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              isMobileViewProvider.overrideWith(
                (ref) => platform == TargetPlatform.android,
              ),
              viewSizeProvider.overrideWith(_TestViewSize.new),
            ],
            child: prism.PrismApp(
              navigatorKey: globalState.navigatorKey,
              locale: const Locale('zh', 'CN'),
              localizationsDelegates: const [
                appLocalizationsDelegate,
                AppUiLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => XbUiCompatibilityHost(
                child: wrapViewScopes(context, child!),
              ),
              home: const XbSettingsPage(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('通用设置'), findsOneWidget);
        expect(find.text('基本配置'), findsNothing);
        expect(find.text('应用程序'), findsNothing);
        await tester.tap(find.text('通用设置'));
        await tester.pumpAndSettle();
        expect(find.byType(GeneralView), findsOneWidget);
        expect(
          find.text(currentAppLocalizations.startupAndBackground),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }, variant: TargetPlatformVariant({platform}));
    }
  }

  testWidgets('设置页渲染：更多/设置两组 + 全部选项（其他组/语言已隐藏）', (tester) async {
    // 设置列表较长，拉高测试视口让全部项一屏内 build（避免 ListView 懒加载漏项）。
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: XbSettingsPage())),
    );
    await tester.pump();

    // 分组标题：更多 / 设置（「其他」组用户 2026-06-29 全平台隐藏）。
    expect(find.text('设置'), findsWidgets); // AppBar 标题 + 分组
    expect(find.text('更多'), findsOneWidget);
    // 「其他」组（免责声明 / 关于）已隐藏。
    expect(find.text('其他'), findsNothing);
    expect(find.text('免责声明'), findsNothing);
    expect(find.text('关于'), findsNothing);

    expect(find.text('基本配置'), findsNothing);
    expect(find.text('应用程序'), findsNothing);

    expect(find.text('备份与恢复'), findsNothing);
    expect(find.textContaining('WebDAV'), findsNothing);
    for (final label in const [
      '主题',
      '通用设置',
      '进阶配置',
      '请求',
      '连接',
      '资源',
    ]) {
      expect(find.text(label), findsOneWidget, reason: '缺选项: $label');
    }
  });
}
