import 'dart:async';

import 'package:fl_clash/xboard/models/plan_item.dart';
import 'package:fl_clash/xboard/widgets/xb_plan_details.dart';
import 'package:fl_clash/xboard/widgets/xb_plan_device_help.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/providers/catalog_read_cache.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/widgets/xb_plan_nodes_dialog.dart';
import 'package:fl_clash/xboard/widgets/xb_emoji_text.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:material_ui/material_ui.dart';

class _Service extends Mock implements XboardService {}

void main() {
  testWidgets('nodes are requested on tap for this plan only; failure and retry keep the dialog usable', (t) async {
    final service = _Service();
    final first = Completer<XbResult<List<PlanNodeItem>>>();
    var calls = 0;
    when(() => service.getPlanNodes(91)).thenAnswer((_) async {
      if (++calls == 1) return first.future;
      return const XbSuccess([(name: '香港 01', officialOnly: true)]);
    });
    await t.pumpWidget(ProviderScope(overrides: [xboardServiceProvider.overrideWithValue(service)],
      child: const MaterialApp(home: Scaffold(body: XbPlanDetails(plan: PlanItem(
        id: 91, name: '目标套餐', prices: [], transferEnableGb: 0,
        description: '<p>🌐 可用节点：全节点可用</p><p>设备：5 台</p>',
      )))),
    ));
    expect(calls, 0);
    await t.tap(find.text('查看节点'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    expect(find.text('正在实时获取节点'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    first.completeError(StateError('offline'));
    await t.pumpAndSettle();
    await t.tap(find.text('重试'));
    await t.pumpAndSettle();
    expect(find.text('目标套餐 · 节点列表（包含 1 个节点）'), findsOneWidget);
    expect(find.textContaining('官方客户端专属'), findsOneWidget);
    await t.tap(find.text('我知道了'));
    await t.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await t.tap(find.text('查看节点'));
    await t.pumpAndSettle();
    expect(find.text('目标套餐 · 节点列表（包含 1 个节点）'), findsOneWidget);
    verify(() => service.getPlanNodes(91)).called(2);
    verifyNoMoreInteractions(service);
  });
  test('plan node cache merges pending reads and expires each plan ten minutes after success', () async {
    var now = Duration.zero;
    final service = _Service();
    final first = Completer<XbResult<List<PlanNodeItem>>>();
    var calls = 0;
    when(() => service.getPlanNodes(1)).thenAnswer((_) async {
      if (++calls == 1) return first.future;
      return const XbSuccess([(name: '新节点', officialOnly: false)]);
    });
    when(() => service.getPlanNodes(2)).thenAnswer((_) async => const XbSuccess([]));
    final container = ProviderContainer(overrides: [
      xboardServiceProvider.overrideWithValue(service),
      catalogReadCacheProvider.overrideWithValue(CatalogReadCache(() => now)),
    ]);
    addTearDown(container.dispose);
    final load = container.read(planNodesReadProvider);
    final request = load(1);
    expect(identical(request, load(1)), isTrue);
    await load(2);
    first.complete(const XbSuccess([]));
    await request;
    now = const Duration(minutes: 9, seconds: 59);
    expect((await load(1)).dataOrNull, isEmpty);
    expect(calls, 1);
    now = const Duration(minutes: 10);
    expect((await load(1)).dataOrNull!.single.name, '新节点');
    expect(calls, 2);
    verify(() => service.getPlanNodes(2)).called(1);
  });
  testWidgets('unavailable list, late response after closing, and successful empty list are distinct', (t) async {
    final lateReply = Completer<XbResult<List<PlanNodeItem>>>();
    var attempt = 0;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body: TextButton(
      onPressed: () => showDialog<void>(context: context, builder: (_) => XbPlanNodesDialog(
        plan: const PlanItem(id: 3, name: '套餐', prices: [], transferEnableGb: 0),
        load: (_) async => switch (++attempt) {
          1 => const XbFailure<List<PlanNodeItem>>(XbBusiness(XbBusinessKind.planNotFound, '此套餐暂未提供公开节点列表', null)),
          2 => await lateReply.future,
          _ => const XbSuccess<List<PlanNodeItem>>([]),
        },
      )), child: const Text('打开'),
    )))));
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    expect(find.text('此套餐暂未提供公开节点列表'), findsOneWidget);
    expect(find.text('暂无节点'), findsNothing);
    expect(find.text('重试'), findsNothing);
    await t.tap(find.text('我知道了'));
    await t.pumpAndSettle();
    await t.tap(find.text('打开'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.text('我知道了'));
    await t.pumpAndSettle();
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    lateReply.completeError(StateError('obsolete'));
    await t.pumpAndSettle();
    expect(find.text('暂无节点'), findsOneWidget);
    expect(find.text('重试'), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('wrapped names share one row height and only the node list scrolls', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    const longName = '新加坡 · 高速线路 · 官方客户端 · 测试节点 01';
    final nodes = <PlanNodeItem>[
      (name: '香港', officialOnly: false),
      (name: longName, officialOnly: true),
      for (var i = 0; i < 30; i++) (name: '节点 $i', officialOnly: false),
    ];
    await t.pumpWidget(MaterialApp(home: Scaffold(body: XbPlanNodesDialog(
      plan: const PlanItem(id: 1, name: '示例', prices: [], transferEnableGb: 0),
      load: (_) async => XbSuccess(nodes),
    ))));
    await t.pumpAndSettle();
    Finder row(String name) => find.ancestor(
      of: find.byWidgetPredicate((w) => w is XbEmojiText && w.text == name),
      matching: find.byType(Container),
    ).first;
    final short = t.getRect(row('香港'));
    final long = t.getRect(row(longName));
    expect(long.height, greaterThan(47));
    expect(short.height, long.height);
    expect(long.top - short.bottom, closeTo(8, .01));
    final title = find.text('示例 · 节点列表（包含 32 个节点）');
    final action = find.text('我知道了');
    final headerRect = t.getRect(title);
    final footerRect = t.getRect(action);
    final list = find.byType(ListView);
    expect(t.getSize(list).height, lessThanOrEqualTo(400));
    await t.drag(list, const Offset(0, -240));
    await t.pumpAndSettle();
    expect(t.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable))).position.pixels,
        greaterThan(0));
    expect(t.getRect(title), headerRect);
    expect(t.getRect(action), footerRect);
    expect(t.takeException(), isNull);
  });
  testWidgets('first VIP badge stays inside a narrow scrolling viewport at double text size', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 720);
    addTearDown(t.view.reset);
    final nodes = <PlanNodeItem>[
      (name: '香港', officialOnly: true),
      for (var i = 0; i < 24; i++) (name: '节点 $i', officialOnly: i == 0),
    ];
    await t.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
        child: child!,
      ),
      home: Scaffold(body: XbPlanNodesDialog(
        plan: const PlanItem(id: 1, name: '示例', prices: [], transferEnableGb: 0),
        load: (_) async => XbSuccess(nodes),
      )),
    ));
    await t.pumpAndSettle();
    final viewport = t.getRect(find.byType(ListView));
    final badge = t.getRect(find.ancestor(of: find.text('VIP').first, matching: find.byType(Container)).first);
    final firstName = find.byWidgetPredicate((w) => w is XbEmojiText && w.text == '香港');
    final card = t.getRect(find.ancestor(of: firstName, matching: find.byType(Container)).first);
    expect(badge.top, greaterThanOrEqualTo(viewport.top - .01));
    expect(badge.top, closeTo(card.top - 7, .01));
    final nextName = find.byWidgetPredicate((w) => w is XbEmojiText && w.text == '节点 0');
    final nextCard = t.getRect(find.ancestor(of: nextName, matching: find.byType(Container)).first);
    final nextBadge = t.getRect(find.ancestor(of: find.text('VIP').at(1), matching: find.byType(Container)).first);
    expect(nextCard.top - card.bottom, closeTo(8, .01));
    expect(nextBadge.top - card.bottom, closeTo(1, .01));
    expect(nextBadge.bottom, lessThanOrEqualTo(t.getRect(nextName).top));
    expect(badge.left, greaterThanOrEqualTo(card.left - .01));
    expect(badge.right, closeTo(card.right - 9, .01));
    expect(badge.bottom, lessThanOrEqualTo(t.getRect(firstName).top));
    expect(t.takeException(), isNull);
  });
  test('only decorate the device field, including section and br layouts', () {
    const unrelated = '<p>备注：请保管好设备</p>';
    expect(withPlanDeviceHelp(unrelated), unrelated);
    for (final html in [
      '<p>💻 <b>设备</b> 个人 5 台设备同时使用</p>',
      '<div>📱 设备</div><div>个人 <b>5 台</b>设备同时使用</div>',
      '<div>💻 设备：个人 5 台设备同时使用<br>重置：每月</div>',
    ]) {
      expect(withPlanDeviceHelp(html), contains('设备同时使用<$deviceHelpTag>'));
    }
  });
  test('device and node notes cannot steal later rich-text field actions', () {
    const notes = '<p>设备异常请联系客服</p><p>节点故障请重试</p>'
        '<p>设备限制说明见下文</p><p>可用节点列表可能变动</p>';
    expect(withPlanDeviceHelp(notes), notes);
    const fields = '<p>💻 <b>设备</b>：个人 <b>5 台</b>设备同时使用</p>'
        '<p>🌐 <b>可用节点</b>　<b>全节点可用</b></p>';
    final decorated = withPlanDeviceHelp('$notes$fields');
    expect(decorated, startsWith(notes));
    expect(decorated, contains('个人 <b>5 台</b>设备同时使用<$deviceHelpTag>'));
    expect(decorated, contains('<b>全节点可用</b><$planNodesTag>'));
  });
  test('adjacent headings do not consume another field as their value', () {
    const fields = '<div>设备</div><div>节点：手机设备专线</div>';
    final decorated = withPlanDeviceHelp(fields);
    expect(decorated, contains('设备<$deviceHelpTag>'));
    expect(decorated, contains('手机设备专线<$planNodesTag>'));
  });
  test('spaced notes do not take actions from adjacent inline label/value spans', () {
    const notes = '<p>设备 异常请联系客服</p><p>节点 异常请稍候再试</p>'
        '<p>设备 异常请联系24小时客服</p><p>节点 维护至18:00</p>';
    expect(withPlanDeviceHelp(notes), notes);
    const device = '<b>设备</b><span>个人 5 台设备同时使用</span>';
    const nodes = '<b>可用节点</b><span>全节点可用</span>';
    final decorated = withPlanDeviceHelp('$notes<p>$device</p><p>$nodes</p>');
    expect(decorated, startsWith(notes));
    expect(decorated, contains('$device<$deviceHelpTag>'));
    expect(decorated, contains('$nodes<$planNodesTag>'));
  });
  test('compact counts keep the actions outside inline formatting', () {
    final decorated = withPlanDeviceHelp('<p>设备<b>5台</b><br>节点数量<b>２０个</b></p>');
    expect(decorated, contains('设备<b>5台</b><$deviceHelpTag>'));
    expect(decorated, contains('节点数量<b>２０个</b><$planNodesTag>'));
  });
  testWidgets('inline detail actions stay with the corresponding field', (t) async {
    Future<void> show(bool actions, TargetPlatform platform, bool checkout) async {
      await t.pumpWidget(ProviderScope(child: MaterialApp(theme: ThemeData(platform: platform), home: Scaffold(body: XbPlanDetails(
        compact: true, tightDescription: checkout, plan: PlanItem(id: 1, name: '示例', transferEnableGb: 0, prices: const [],
          description: '<p>流量　120 GB/月</p><p>${actions ? '节点' : '范围'}　全节点可用</p>'
              '<p>${actions ? '设备' : '终端'}　个人 5 台设备同时使用</p><p>重置　每月重置可用流量</p>'),
      )))));
      await t.pumpAndSettle();
    }
    double middle(String value) {
      final finder = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(value));
      final p = t.renderObject<RenderParagraph>(finder.last);
      final start = p.text.toPlainText().indexOf(value);
      final box = p.getBoxesForSelection(TextSelection(baseOffset:start,extentOffset:start+value.length)).first;
      return p.localToGlobal(box.toRect().center).dy;
    }
    for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
      for (final checkout in [false, true]) {
        const rows = ['120 GB/月', '全节点可用', '个人 5 台', '每月重置'];
        await show(false, platform, checkout);
        final baseline = rows.map(middle).toList();
        await show(true, platform, checkout);
        final actual = rows.map(middle).toList();
        for (var i = 1; i < rows.length; i++) {
          expect(actual[i] - actual[i - 1], closeTo(baseline[i] - baseline[i - 1], 1),
              reason: '$platform checkout=$checkout ${rows[i - 1]} → ${rows[i]}');
        }
        expect(t.getCenter(find.text('查看说明')).dy, closeTo(middle('个人 5 台'), 2));
        expect(find.text('查看节点'), findsOneWidget);
      }
    }
  });
  testWidgets(
    'tap inline help, scroll on a narrow screen and dismiss without leaving plan',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 600);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: XbPlanDetails(
                plan: PlanItem(
                  id: 1,
                  name: '示例',
                  description: '<p>💻 <b>设备</b> 个人 5 台设备同时使用</p>',
                  transferEnableGb: 0,
                  prices: [],
                ),
              ),
            ),
          ),
        ),
      );
      final help = find.byTooltip('查看设备使用与共享说明');
      expect(help, findsOneWidget);
      await t.tap(help);
      await t.pumpAndSettle();
      expect(find.text('设备使用与共享说明'), findsOneWidget);
      expect(find.text('支持'), findsNWidgets(2));
      expect(find.text('严禁'), findsOneWidget);
      final badges = [find.text('支持').first, find.text('支持').last, find.text('严禁')];
      final fills = <Color?>[];
      final rights = <double>[];
      for (final badge in badges) {
        final container = find.ancestor(of: badge, matching: find.byType(Container)).first;
        final widget = t.widget<Container>(container);
        expect(widget.padding, const EdgeInsets.symmetric(horizontal: 7, vertical: 2));
        final decoration = widget.decoration! as BoxDecoration;
        expect(decoration.borderRadius, BorderRadius.circular(8));
        fills.add(decoration.color);
        rights.add(t.getRect(container).right);
      }
      expect(fills.first, isNotNull);
      expect(fills[1], fills.first);
      expect(fills.last, isNot(fills.first));
      expect(rights, everyElement(closeTo(rights.first, .5)));
      expect(find.text('支持个人名下手机、电脑、平板等终端合理使用。'), findsOneWidget);
    expect(find.text('支持同住家庭成员或小范围同一 Wi-Fi 环境下日常使用。'), findsOneWidget);
    expect(find.text('严禁在社交网络、论坛公开订阅链接或节点，严禁分享给他人使用或转租给他人。'), findsOneWidget);
    expect(find.text('请保护好订阅链接，个人及家庭日常共享请勿公开传播。'), findsOneWidget);
    await t.tap(find.text('我知道了'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(help, findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
