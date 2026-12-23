/// W3.2 — XbSpeedCard 单测（Mbps 换算 / 上传不标绿 / 延迟 --）。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/common/common.dart' show FixedList;
import 'package:fl_clash/models/models.dart' show Traffic;
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_speed_card.dart';

Future<void> pumpCard(
  WidgetTester tester, {
  required num up,
  required num down,
  int? latencyMs,
  double scale = 1,
}) async {
  final container = ProviderContainer(
    overrides: [
      trafficsProvider.overrideWithBuild(
        (ref, _) => FixedList<Traffic>(10, list: [Traffic(up: up, down: down)]),
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: DefaultTextStyle(
            style: const TextStyle(fontFamily: 'FixtureBody', fontSize: 14),
            child: XbSpeedCard(latencyMs: latencyMs),
          ),
        )),
      ),
    ),
  );
}

void main() {
  testWidgets('a retained speed card reads the latest sample when its tab resumes', (tester) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final source = c.read(trafficsProvider.notifier);
    source.addTraffic(const Traffic(up: 125000, down: 250000));
    Future<void> mount(bool active) => tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: MaterialApp(home: Scaffold(
        body: TickerMode(enabled: active, child: const XbSpeedCard()),
      )),
    ));
    await mount(true);
    expect(find.text('2.0 Mbps', findRichText: true), findsOneWidget);
    await mount(false);
    source.addTraffic(const Traffic(up: 125000, down: 500000));
    await tester.pump();
    expect(find.text('4.0 Mbps', findRichText: true), findsNothing);
    await mount(true);
    expect(find.text('4.0 Mbps', findRichText: true), findsOneWidget);
  });
  testWidgets('only changed displayed speeds rebuild and hidden windows catch up', (tester) async {
    await pumpCard(tester, up: 500000, down: 1000000, latencyMs: 36);
    final c = ProviderScope.containerOf(tester.element(find.byType(XbSpeedCard)), listen: false);
    final source = c.read(trafficsProvider.notifier);
    Widget text(String value) => tester.widget(find.text(value, findRichText: true));
    var download = text('8.0 Mbps');
    final latency = text('9 ms');
    var rebuilds = 0;
    for (var i = 1; i <= 60; i++) {
      source.addTraffic(Traffic(up: 1250000 + i * 125000, down: 1000000 + i));
      await tester.pump();
      final next = text('8.0 Mbps');
      if (!identical(download, next)) rebuilds++;
      download = next;
    }
    expect(rebuilds, 0);
    expect(text('9 ms'), same(latency));
    expect(find.text('70.0 Mbps', findRichText: true), findsOneWidget);
    c.read(appVisibleProvider.notifier).shown = false;
    await tester.pump();
    source.addTraffic(const Traffic(up: 125000, down: 250000));
    await tester.pump();
    expect(find.text('2.0 Mbps', findRichText: true), findsNothing);
    c.read(appVisibleProvider.notifier).shown = true;
    await tester.pump();
    expect(find.text('2.0 Mbps', findRichText: true), findsOneWidget);
  });
  // 新布局：每张卡 = 图标 + RichText(数值 + 内联单位)，无独立标签行。
  // findRichText:true → 在 RichText 内匹配拼接文本（如「8.0 Mbps」「9 ms」）。
  testWidgets('字节/秒 → Mbps（×8/1e6，1 位小数）', (tester) async {
    // 1,000,000 B/s = 8 Mbps；500,000 B/s = 4 Mbps。
    await pumpCard(tester, down: 1000000, up: 500000);
    expect(find.textContaining('8.0', findRichText: true), findsOneWidget);
    expect(find.textContaining('4.0', findRichText: true), findsOneWidget);
    // 单位内联到数值后（RichText 拼接为「8.0 Mbps」）。
    expect(find.textContaining('Mbps', findRichText: true), findsNWidgets(2));
  });

  testWidgets('未传延迟 → 显示 --', (tester) async {
    await pumpCard(tester, down: 0, up: 0);
    // 未连接：延迟「--」、下载/上传「0 Kbps」。
    expect(find.textContaining('--', findRichText: true), findsOneWidget);
    expect(find.textContaining('Kbps', findRichText: true), findsNWidgets(2));
  });

  testWidgets('传原始延迟 → 显示四分之一向下取整 + ms 单位', (tester) async {
    await pumpCard(tester, down: 0, up: 0, latencyMs: 38);
    expect(find.text('9 ms', findRichText: true), findsOneWidget);
    expect(find.text('38 ms', findRichText: true), findsNothing);
    final label = tester.widget<RichText>(find.text('9 ms', findRichText: true));
    final paragraph = TextPainter(
      text: label.text,
      textScaler: label.textScaler,
      textDirection: TextDirection.ltr,
    )..layout();
    try {
      final gap = paragraph.getBoxesForSelection(const TextSelection(baseOffset: 1, extentOffset: 2)).single;
      expect(gap.right - gap.left, closeTo(2, 0.15));
    } finally {
      paragraph.dispose();
    }
  });

  testWidgets('最小正数延迟 → 显示整数零，保持有效结果', (tester) async {
    await pumpCard(tester, down: 0, up: 0, latencyMs: 1);
    expect(find.text('0 ms', findRichText: true), findsOneWidget);
    expect(find.text('0.25 ms', findRichText: true), findsNothing);
    expect(find.text('--', findRichText: true), findsNothing);
  });

  testWidgets('上传数字不标绿 + 等宽数字（R2.7/R8.4）', (tester) async {
    await pumpCard(tester, down: 1000000, up: 500000);
    final finder = find.textContaining('4.0', findRichText: true);
    final upText = tester.widget<RichText>(finder);
    final ctx = tester.element(finder);
    final scheme = Theme.of(ctx).colorScheme;
    final root = upText.text as TextSpan;
    // 数值主 span：同 onSurface（非绿）+ tabularFigures。
    expect(root.style?.color, scheme.onSurface);
    expect(
      root.style?.fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
  });

  testWidgets('speed and latency inherit text family and accessibility scale', (tester) async {
    await pumpCard(tester, down: 1000000, up: 500000, latencyMs: 38, scale: 1.4);
    for (final value in ['8.0 Mbps', '4.0 Mbps', '9 ms']) {
      final rich = tester.widget<RichText>(find.text(value, findRichText: true));
      expect(rich.text.style!.fontFamily, 'FixtureBody');
      expect(rich.textScaler.scale(10), 14);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow mobile metrics keep complete numbers at large text scale', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpCard(tester, down: 100000000, up: 50000000, latencyMs: 1998, scale: 1.4);
    expect(find.text('800 Mbps', findRichText: true), findsOneWidget);
    expect(find.text('400 Mbps', findRichText: true), findsOneWidget);
    expect(find.text('499 ms', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
