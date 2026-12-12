/// W1.3 — XbBottomBar 自定义底栏 widget test。
///
/// 覆盖：四项渲染 / 点击回调 index / 选中态主题色。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/xboard/shell/widgets/xb_bottom_bar.dart';

void main() {
  Future<void> pump(
    WidgetTester tester, {
    required int currentIndex,
    required ValueChanged<int> onTap,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar:
              XbBottomBar(currentIndex: currentIndex, onTap: onTap),
        ),
      ),
    );
  }

  testWidgets('渲染四项（首页/节点/商店/我的）', (tester) async {
    await pump(tester, currentIndex: 0, onTap: (_) {});
    expect(find.text('首页'), findsOneWidget);
    expect(find.text('节点'), findsOneWidget);
    expect(find.text('商店'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
  });

  testWidgets('点击节点 → onTap(1)', (tester) async {
    int? tapped;
    await pump(tester, currentIndex: 0, onTap: (i) => tapped = i);
    await tester.tap(find.text('节点'));
    expect(tapped, 1);
  });

  testWidgets('节点按压丢失结束事件，切到其他页后仍可直接点回，迟到抬手不重复切页', (tester) async {
    final taps = <int>[];
    await pump(tester, currentIndex: 0, onTap: taps.add);
    final lost = await tester.startGesture(tester.getCenter(find.text('节点')));
    await tester.pump(const Duration(milliseconds: 400));
    for (final (label, index) in [('商店', 2), ('首页', 0), ('节点', 1)]) {
      await tester.tap(find.text(label));
      await pump(tester, currentIndex: index, onTap: taps.add);
      await tester.pumpAndSettle();
    }
    expect(taps, [2, 0, 1]);
    await lost.up();
    await tester.pumpAndSettle();
    expect(taps, [2, 0, 1]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('选中项图标用主题色 primary', (tester) async {
    await pump(tester, currentIndex: 3, onTap: (_) {});
    // 选中「我的」→ person 实心图标，颜色 = primary。
    final icon = tester.widget<Icon>(find.byIcon(Icons.person));
    final ctx = tester.element(find.byIcon(Icons.person));
    expect(icon.color, Theme.of(ctx).colorScheme.primary);
  });

  testWidgets('按住底栏离开前台，恢复后不用重启就能点击原标签', (tester) async {
    final taps = <int>[];
    await pump(tester, currentIndex: 0, onTap: taps.add);
    final lost = await tester.startGesture(tester.getCenter(find.text('节点')));
    await tester.pump(const Duration(milliseconds: 400));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(taps, isEmpty);
    await tester.tap(find.text('节点'));
    expect(taps, [1]);
    await lost.up();
    await tester.pumpAndSettle();
    expect(taps, [1]);
  });
}
