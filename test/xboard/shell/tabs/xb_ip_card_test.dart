/// 出口 IP 卡 XbIpCard + XbNetworkAdapter 投影。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/xboard/shell/adapters/xb_network_adapter.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_ip_card.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart';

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
        expect(find.text('检测中…'), findsOneWidget);
        expect(find.text('刷新中…'), findsOneWidget);
        expectStable();
        for (final status in [
          const XbIpStatus(loading: true, ip: '103.190.179.15', countryCode: 'SG'),
          const XbIpStatus(loading: false, failed: true),
          _ready,
        ]) {
          container.read(_status.notifier).state = status;
          await t.pumpAndSettle();
          expectStable();
        }
        expect(find.text('103.190.179.15'), findsOneWidget);
      });
    }
  }
  testWidgets('有 IP（香港）→ 国旗 + 出口 IP (香港) + IP 值', (t) async {
    await _pump(
      t,
      const XbIpStatus(loading: false, ip: '47.243.10.20', countryCode: 'HK'),
    );
    expect(find.text('出口 IP (香港)'), findsOneWidget);
    expect(find.text('47.243.10.20'), findsOneWidget);
    expect(find.text('🇭🇰', findRichText: true), findsOneWidget);
  });

  testWidgets('AE 显示国家阿联酋而非城市迪拜', (t) async {
    await _pump(t, const XbIpStatus(loading: false, ip: '203.0.113.24', countryCode: 'AE'));
    expect(find.text('出口 IP (阿联酋)'), findsOneWidget);
    expect(find.text('🇦🇪', findRichText: true), findsOneWidget);
  });

  testWidgets('未连接本地 IP（中国）→ 出口 IP (中国)', (t) async {
    await _pump(
      t,
      const XbIpStatus(loading: false, ip: '113.96.1.2', countryCode: 'CN'),
    );
    expect(find.text('出口 IP (中国)'), findsOneWidget);
    expect(find.text('113.96.1.2'), findsOneWidget);
  });

  testWidgets('检测中（无旧值）→ 保留检测状态，刷新按钮仅文字禁用', (t) async {
    await _pump(t, const XbIpStatus(loading: true, ip: null));
    expect(find.text('检测中…'), findsOneWidget);
    expect(t.widget<TextButton>(find.widgetWithText(TextButton, '刷新中…')).onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('出口 IP'), findsOneWidget); // 无国家括号
  });

  testWidgets('后台复核显示标注的上次 IP', (t) async {
    await _pump(t, const XbIpStatus(loading: true, ip: '203.0.113.1', countryCode: 'HK'));
    expect(find.text('检测中…'), findsNothing);
    expect(find.text('203.0.113.1'), findsOneWidget);
    expect(find.textContaining('上次结果，复核中'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '刷新中…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('检测失败（非加载 + 无 IP）→ 检测失败', (t) async {
    await _pump(t, const XbIpStatus(loading: false, ip: null));
    expect(find.text('检测失败'), findsOneWidget);
  });

  testWidgets('未知国家码 → 回退显示码本身', (t) async {
    await _pump(
      t,
      const XbIpStatus(loading: false, ip: '1.2.3.4', countryCode: 'ZZ'),
    );
    expect(find.text('出口 IP (ZZ)'), findsOneWidget);
  });
}
