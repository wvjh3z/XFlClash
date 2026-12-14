/// 出口 IP 卡 XbIpCard + XbNetworkAdapter 投影。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/xboard/shell/adapters/xb_network_adapter.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_ip_card.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbSpinner;

class _FakeNetwork extends XbNetworkAdapter {
  const _FakeNetwork(this.status);
  final XbIpStatus status;
  @override
  XbIpStatus ipStatus(WidgetRef ref) => status;
  @override
  void forceCheck(WidgetRef ref) {}
}

const _ready = XbIpStatus(loading: false, ip: '103.190.179.15', countryCode: 'SG');
final _status = StateProvider<XbIpStatus>((_) => _ready);

class _RefreshingNetwork extends XbNetworkAdapter {
  @override
  XbIpStatus ipStatus(WidgetRef ref) => ref.watch(_status);

  @override
  void forceCheck(WidgetRef ref) {
    ref.read(_status.notifier).state = const XbIpStatus(loading: true);
  }
}

Future<void> _pump(WidgetTester t, XbIpStatus status) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        xbNetworkAdapterProvider.overrideWithValue(_FakeNetwork(status)),
      ],
      child: const MaterialApp(home: Scaffold(body: XbIpCard())),
    ),
  );
  await t.pump();
}

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.windows, TargetPlatform.macOS, TargetPlatform.linux]) {
    for (final scale in [1.0, 1.4, 2.0]) {
      testWidgets('$platform exit IP card keeps its bounds throughout refresh at ${scale}x', (t) async {
        final container = ProviderContainer(overrides: [
          xbNetworkAdapterProvider.overrideWithValue(_RefreshingNetwork()),
        ]);
        addTearDown(container.dispose);
        final desktop = platform != TargetPlatform.android;
        await t.pumpWidget(UncontrolledProviderScope(container: container, child: MaterialApp(
          theme: buildXbTheme(brandColor: Colors.red, brightness: Brightness.light).copyWith(platform: platform),
          home: Scaffold(body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: SizedBox(width: desktop ? 360 : 320, child: Column(children: [
              XbIpCard(embedded: desktop), const SizedBox(key: ValueKey('next'), height: 1),
            ])),
          )),
        )));
        final card = find.byType(XbIpCard);
        final next = find.byKey(const ValueKey('next'));
        final column = find.descendant(of: card, matching: find.byType(Expanded)).first;
        final initial = t.getRect(card);
        final nextPosition = t.getTopLeft(next);
        final columnBounds = t.getRect(column);
        void expectStable() {
          expect(t.getRect(card), initial);
          expect(t.getTopLeft(next), nextPosition);
          expect(t.getRect(column), columnBounds);
          expect(t.takeException(), isNull);
        }
        await t.tap(find.byTooltip('刷新出口 IP'));
        await t.pump();
        expect(find.text('正在检测出口'), findsOneWidget);
        expect(find.byType(XbSpinner), findsOneWidget);
        expectStable();
        for (final status in [
          const XbIpStatus(loading: true, ip: '103.190.179.15', countryCode: 'SG'),
          const XbIpStatus(loading: false, failed: true, ip: '103.190.179.15', countryCode: 'SG'),
          const XbIpStatus(loading: true),
          const XbIpStatus(loading: false, failed: true),
          _ready,
        ]) {
          container.read(_status.notifier).state = status;
          await t.pump();
          expectStable();
        }
        expect(find.text('103.190.179.15'), findsOneWidget);
      });
    }
  }
  testWidgets('有 IP（香港）→ 国旗 + 出口 IP · 香港 + IP 值', (t) async {
    await _pump(
      t,
      const XbIpStatus(loading: false, ip: '47.243.10.20', countryCode: 'HK'),
    );
    expect(find.text('出口 IP · 香港'), findsOneWidget);
    expect(find.text('47.243.10.20'), findsOneWidget);
    expect(find.text('🇭🇰', findRichText: true), findsOneWidget);
  });

  testWidgets('AE 显示国家阿联酋而非城市迪拜', (t) async {
    await _pump(t, const XbIpStatus(loading: false, ip: '203.0.113.24', countryCode: 'AE'));
    expect(find.text('出口 IP · 阿联酋'), findsOneWidget);
    expect(find.text('🇦🇪', findRichText: true), findsOneWidget);
  });

  testWidgets('未连接本地 IP（中国）→ 出口 IP · 中国', (t) async {
    await _pump(
      t,
      const XbIpStatus(loading: false, ip: '113.96.1.2', countryCode: 'CN'),
    );
    expect(find.text('出口 IP · 中国'), findsOneWidget);
    expect(find.text('113.96.1.2'), findsOneWidget);
  });

  testWidgets('检测中（无旧值）→ 保留检测状态，刷新按钮忙碌禁用', (t) async {
    await _pump(t, const XbIpStatus(loading: true, ip: null));
    expect(find.text('正在检测出口'), findsOneWidget);
    expect(t.widget<TextButton>(find.byType(TextButton)).onPressed, isNull);
    expect(find.byType(XbSpinner), findsOneWidget);
    expect(find.text('出口 IP'), findsOneWidget); // 无国家括号
  });

  testWidgets('后台复核显示标注的上次 IP', (t) async {
    await _pump(t, const XbIpStatus(loading: true, ip: '203.0.113.1', countryCode: 'HK'));
    expect(find.text('正在检测出口'), findsNothing);
    expect(find.text('203.0.113.1'), findsOneWidget);
    expect(find.text('上次出口 · 香港'), findsOneWidget);
    expect(find.text('复核中'), findsOneWidget);
    expect(find.byType(XbSpinner), findsOneWidget);
  });

  testWidgets('检测失败（非加载 + 无 IP）→ 检测失败', (t) async {
    await _pump(t, const XbIpStatus(loading: false, ip: null));
    expect(find.text('暂未获取出口地址'), findsOneWidget);
  });

  testWidgets('网络变化优先于旧值，清除旧国家和 IP', (t) async {
    final container = ProviderContainer(overrides: [
      xbNetworkAdapterProvider.overrideWithValue(_RefreshingNetwork()),
    ]);
    addTearDown(container.dispose);
    await t.pumpWidget(UncontrolledProviderScope(container: container,
      child: const MaterialApp(home: Scaffold(body: XbIpCard()))));
    expect(find.text('103.190.179.15'), findsOneWidget);
    container.read(_status.notifier).state = const XbIpStatus(loading: true, networkChanged: true);
    await t.pump();
    expect(find.text('网络已变化'), findsOneWidget);
    expect(find.text('正在检测新出口'), findsOneWidget);
    expect(find.text('103.190.179.15'), findsNothing);
    expect(find.textContaining('新加坡'), findsNothing);
    expect(find.text('🇸🇬', findRichText: true), findsNothing);
  });

  testWidgets('复核失败保留旧结果并可手动重试', (t) async {
    await _pump(t, const XbIpStatus(loading: false, failed: true, ip: '203.0.113.1', countryCode: 'HK'));
    expect(find.text('上次出口 · 香港'), findsOneWidget);
    expect(find.text('复核失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(t.widget<TextButton>(find.byType(TextButton)).onPressed, isNotNull);
  });

  testWidgets('未知国家码 → 回退显示码本身', (t) async {
    await _pump(
      t,
      const XbIpStatus(loading: false, ip: '1.2.3.4', countryCode: 'ZZ'),
    );
    expect(find.text('出口 IP · ZZ'), findsOneWidget);
  });
}
