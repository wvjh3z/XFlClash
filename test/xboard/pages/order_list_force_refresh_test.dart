/// 订单列表页实时性回归：进入时必须 forceRefresh=true 拉取（绕 SDK 缓存），
/// 否则新建的待支付订单看不到、转圈一闪而过。
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/xboard/models/checkout_outcome_ui.dart';
import 'package:fl_clash/xboard/models/order_summary.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/pages/order_list_page.dart';
import 'package:fl_clash/xboard/pages/order_payment_page.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbCard;

class _SignedIn extends AuthStateNotifier {
  @override
  AuthState build() => AuthState.authenticated;
}

class _MockService extends Mock implements XboardService {}

OrderSummary _order(String tradeNo, String planName, XbOrderStatus status) =>
    OrderSummary(
      tradeNo: tradeNo,
      planName: planName,
      period: XbPlanPeriod.monthly,
      totalAmountYuan: 12,
      status: status,
      createdAt: DateTime(2026, 6, 9, 11),
    );

Future<void> _pumpOrders(
  WidgetTester tester,
  _MockService service, {
  double width = 390,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [authStateProvider.overrideWith(_SignedIn.new), xboardServiceProvider.overrideWithValue(service)],
      child: const MaterialApp(home: OrderListPage()),
    ),
  );
  await tester.pumpAndSettle();
}

_MockService _serviceWith(List<OrderSummary> orders) {
  final service = _MockService();
  when(
    () => service.getOrders(page: 1, pageSize: 50, forceRefresh: true),
  ).thenAnswer(
    (_) async => XbSuccess(
      XbPagedList(
        items: orders,
        page: 1,
        pageSize: 50,
        total: orders.length,
      ),
    ),
  );
  return service;
}

Future<void> _startCancellation(WidgetTester t) async {
  await t.tap(find.widgetWithText(FilledButton, '继续支付'));
  await t.pumpAndSettle();
  for (final label in ['取消订单', '确认取消']) {
    final button = find.text(label).last;
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }
  expect(find.text('正在取消…'), findsOneWidget);
}

void main() {
  for (final (amount, scenario) in [
    (0.0, '迟到'),
    (12.0, '迟到'),
    (12.0, '仍待支付'),
    (12.0, '换会话'),
    (12.0, '未支付'),
    (12.0, '提前返回'),
  ]) {
    testWidgets('详情返回后按结算回执强刷，状态以列表为准：$amount $scenario', (t) async {
      var row = _order('T1', '原套餐', XbOrderStatus.pending).copyWith(totalAmountYuan: amount);
      final service = _MockService();
      final reply = Completer<XbResult<CheckoutOutcomeUi>>();
      var reads = 0;
      when(() => service.getOrders(page: 1, pageSize: 50, forceRefresh: true))
          .thenAnswer((_) async {
        reads++;
        return XbSuccess(XbPagedList(items: [row], page: 1, pageSize: 50, total: 1));
      });
      when(() => service.getOrder('T1')).thenAnswer(
        (_) async => XbSuccess<OrderDetail?>(OrderDetail(summary: row)),
      );
      when(() => service.getPaymentMethods()).thenAnswer(
        (_) async => const XbSuccess([PaymentMethodItem(id: 'alipay', name: '支付宝')]),
      );
      when(() => service.checkout('T1', any())).thenAnswer((_) => reply.future);

      await _pumpOrders(t, service);
      final pay = find.widgetWithText(FilledButton, '继续支付');
      await t.tap(pay);
      await t.pumpAndSettle();
      final submit = find.text('立即支付').last;
      await t.ensureVisible(submit);
      await t.tap(submit);
      await t.pump();
      expect(find.text('正在支付…'), findsOneWidget);
      Future<void> finish() async {
        if (scenario != '仍待支付' && scenario != '未支付') {
          row = row.copyWith(status: XbOrderStatus.completed);
        }
        reply.complete(scenario == '未支付'
            ? const XbSuccess(CheckoutCanceled())
            : const XbSuccess(CheckoutPaid()));
        await t.pumpAndSettle();
      }

      if (scenario == '提前返回') await finish();
      Navigator.of(t.element(find.byType(OrderPaymentPage))).pop();
      await t.pumpAndSettle();
      expect(find.byType(OrderPaymentPage, skipOffstage: false), findsNothing);
      expect(reads, 2);
      if (scenario != '提前返回') {
        expect(pay, findsOneWidget);
        if (scenario == '换会话') {
          final container = ProviderScope.containerOf(t.element(find.byType(OrderListPage)), listen: false);
          container.read(authStateProvider.notifier).markAuthenticated();
        }
        await finish();
      }
      final completed = scenario == '迟到' || scenario == '提前返回';
      expect(find.text('已完成'), completed ? findsOneWidget : findsNothing);
      expect(pay, completed ? findsNothing : findsOneWidget);
      expect(reads, scenario == '迟到' || scenario == '仍待支付' ? 3 : 2);
      verify(() => service.checkout('T1', 'alipay')).called(1);
      verifyNever(() => service.cancelOrder(any()));
      expect(t.takeException(), isNull);
    });
  }

  for (final (lateReply, success, newSession) in [
    (false, true, false),
    (true, true, false),
    (true, false, false),
    (true, true, true),
  ]) {
    testWidgets('取消订单后返回列表：回执迟到=$lateReply 成功=$success 换会话=$newSession', (t) async {
      var row = _order('T1', '原套餐', XbOrderStatus.pending);
      final service = _MockService();
      final reply = Completer<XbResult<bool>>();
      var reads = 0;
      when(() => service.getOrders(page: 1, pageSize: 50, forceRefresh: true))
          .thenAnswer((_) async {
        reads++;
        return XbSuccess(XbPagedList(items: [row], page: 1, pageSize: 50, total: 1));
      });
      when(() => service.getOrder('T1')).thenAnswer(
        (_) async => XbSuccess<OrderDetail?>(OrderDetail(summary: row)),
      );
      when(() => service.getPaymentMethods()).thenAnswer(
        (_) async => const XbSuccess([PaymentMethodItem(id: 'alipay', name: '支付宝')]),
      );
      when(() => service.cancelOrder('T1')).thenAnswer((_) => reply.future);

      await _pumpOrders(t, service);
      final pay = find.widgetWithText(FilledButton, '继续支付');
      await _startCancellation(t);
      Future<void> finish() async {
        if (success) row = row.copyWith(status: XbOrderStatus.cancelled);
        reply.complete(XbSuccess(success));
        await t.pumpAndSettle();
      }

      if (!lateReply) await finish();
      Navigator.of(t.element(find.byType(OrderPaymentPage))).pop();
      await t.pumpAndSettle();
      expect(find.byType(OrderPaymentPage, skipOffstage: false), findsNothing);
      expect(reads, 2);
      if (lateReply) {
        expect(pay, findsOneWidget);
        expect(find.text('正在刷新订单'), findsNothing);
        if (newSession) {
          final container = ProviderScope.containerOf(t.element(find.byType(OrderListPage)), listen: false);
          container.read(authStateProvider.notifier).markAuthenticated();
        }
        await finish();
      }

      final cancelled = success && !newSession;
      expect(find.text('已取消'), cancelled ? findsOneWidget : findsNothing);
      expect(pay, cancelled ? findsNothing : findsOneWidget);
      expect(reads, lateReply && cancelled ? 3 : 2);
      verify(() => service.cancelOrder('T1')).called(1);
      verifyNever(() => service.checkout(any(), any()));
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('取消回执抢先刷新后，可打开新快照的另一单，不等旧返回请求', (t) async {
    final first = _order('T1', '原套餐', XbOrderStatus.pending);
    final second = _order('T2', '新套餐', XbOrderStatus.pending);
    final service = _serviceWith([first]);
    final reply = Completer<XbResult<bool>>();
    final old = Completer<XbResult<XbPagedList<OrderSummary>>>();
    for (final row in [first, second]) {
      when(() => service.getOrder(row.tradeNo)).thenAnswer(
        (_) async => XbSuccess<OrderDetail?>(OrderDetail(summary: row)),
      );
    }
    when(() => service.getPaymentMethods()).thenAnswer(
      (_) async => const XbSuccess([PaymentMethodItem(id: 'alipay', name: '支付宝')]),
    );
    when(() => service.cancelOrder('T1')).thenAnswer((_) => reply.future);
    await _pumpOrders(t, service);
    await _startCancellation(t);
    var reads = 0;
    when(() => service.getOrders(page: 1, pageSize: 50, forceRefresh: true))
        .thenAnswer((_) async {
      if (++reads == 1) return old.future;
      return XbSuccess(XbPagedList(
        items: [first.copyWith(status: XbOrderStatus.cancelled), second],
        page: 1, pageSize: 50, total: 2,
      ));
    });
    Navigator.of(t.element(find.byType(OrderPaymentPage))).pop();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(reads, 1);
    expect(find.text('正在刷新订单'), findsOneWidget);
    reply.complete(const XbSuccess(true));
    await t.pumpAndSettle();
    expect(reads, 2);
    expect(find.text('正在刷新订单'), findsNothing);
    expect(find.text('已取消'), findsOneWidget);
    expect(find.text('新套餐', findRichText: true), findsOneWidget);

    // xbPush uses DateTime.now(), not the widget test's simulated clock.
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 510)));
    await t.tap(find.widgetWithText(FilledButton, '继续支付'));
    await t.pumpAndSettle();
    expect(t.widget<OrderPaymentPage>(find.byType(OrderPaymentPage)).tradeNo, 'T2');
    old.complete(XbSuccess(XbPagedList(items: [first], page: 1, pageSize: 50, total: 1)));
    await t.pumpAndSettle();
    verify(() => service.getOrder('T2')).called(1);
    verify(() => service.cancelOrder('T1')).called(1);
    verifyNever(() => service.checkout(any(), any()));
    expect(t.takeException(), isNull);
  });

  for (final staleFails in [false, true]) {
    testWidgets('详情返回立即强刷，旧请求迟到不覆盖新快照（失败=$staleFails）', (t) async {
      final pending = _order('T1', '原套餐', XbOrderStatus.pending);
      final service = _serviceWith([pending]);
      when(() => service.getOrder('T1')).thenAnswer(
        (_) async => const XbSuccess<OrderDetail?>(null),
      );
      await _pumpOrders(t, service);
      final old = Completer<XbResult<XbPagedList<OrderSummary>>>();
      final fresh = Completer<XbResult<XbPagedList<OrderSummary>>>();
      var reads = 0;
      when(() => service.getOrders(page: 1, pageSize: 50, forceRefresh: true))
          .thenAnswer((_) => ++reads == 1 ? old.future : fresh.future);
      final refresh = t.widget<RefreshIndicator>(find.byType(RefreshIndicator)).onRefresh();
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, '继续支付'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      Navigator.of(t.element(find.byType(OrderPaymentPage))).pop();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(reads, 2);
      fresh.complete(XbSuccess(XbPagedList(
        items: [_order('T1', '已更新套餐', XbOrderStatus.completed)],
        page: 1, pageSize: 50, total: 1,
      )));
      await t.pumpAndSettle();
      expect(find.text('已更新套餐', findRichText: true), findsOneWidget);
      if (staleFails) {
        old.completeError(StateError('stale'));
      } else {
        old.complete(XbSuccess(XbPagedList(items: [pending], page: 1, pageSize: 50, total: 2)));
      }
      await refresh;
      await t.pumpAndSettle();
      expect(reads, 2);
      verifyNever(() => service.getOrders(page: 2, pageSize: 50, forceRefresh: false));
      // Another refresh renders the retained snapshot, not FutureBuilder's data.
      final next = Completer<XbResult<XbPagedList<OrderSummary>>>();
      when(() => service.getOrders(page: 1, pageSize: 50, forceRefresh: true))
          .thenAnswer((_) => next.future);
      final retry = t.widget<RefreshIndicator>(find.byType(RefreshIndicator)).onRefresh();
      await t.pump();
      expect(find.text('已更新套餐', findRichText: true), findsOneWidget);
      expect(find.text('继续支付'), findsNothing);
      next.complete(await fresh.future);
      await retry;
      await t.pumpAndSettle();
      expect(find.text('正在刷新订单'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('刷新中保留订单，标题栏显示进度，成功后替换记录', (tester) async {
    final service = _serviceWith([_order('A', '刷新前的订单', XbOrderStatus.completed)]);
    await _pumpOrders(tester, service);
    final response = Completer<XbResult<XbPagedList<OrderSummary>>>();
    when(() => service.getOrders(page: 1, pageSize: 50, forceRefresh: true))
        .thenAnswer((_) => response.future);
    final refresh = tester.widget<RefreshIndicator>(find.byType(RefreshIndicator)).onRefresh();
    await tester.pump();
    expect(find.descendant(of: find.byType(AppBar), matching: find.text('正在刷新订单')), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('正在刷新订单，显示上次记录'), findsNothing);
    expect(find.text('刷新前的订单', findRichText: true), findsOneWidget);
    response.complete(XbSuccess(XbPagedList(items: [_order('B', '刷新后的订单', XbOrderStatus.completed)],
        page: 1, pageSize: 50, total: 1)));
    await refresh;
    await tester.pumpAndSettle();
    expect(find.text('正在刷新订单'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('刷新后的订单', findRichText: true), findsOneWidget);
  });

  testWidgets('sign-out drops A immediately; B reload cannot retain A or its actions', (tester) async {
    final a = _serviceWith([_order('A', 'A的订单', XbOrderStatus.pending)]);
    final b = _MockService();
    final delayed = Completer<XbResult<XbPagedList<OrderSummary>>>();
    when(() => b.getOrders(page: 1, pageSize: 50, forceRefresh: true)).thenAnswer((_) => delayed.future);
    final c = ProviderContainer(overrides: [xboardServiceProvider.overrideWithValue(a)]);
    addTearDown(c.dispose);
    final auth = c.read(authStateProvider.notifier)..markAuthenticated();
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const MaterialApp(home: OrderListPage())));
    await tester.pumpAndSettle();
    expect(find.text('A的订单', findRichText: true), findsOneWidget);
    auth.markUnauthenticated();
    await tester.pump();
    expect(find.text('A的订单', findRichText: true), findsNothing);
    expect(find.text('请先登录后查看订单'), findsOneWidget);
    c.updateOverrides([xboardServiceProvider.overrideWithValue(b)]);
    auth.markAuthenticated();
    await tester.pump();
    expect(find.text('继续支付'), findsNothing);
    delayed.complete(XbSuccess(XbPagedList(items: [_order('B', 'B的订单', XbOrderStatus.completed)], page: 1, pageSize: 50, total: 1)));
    await tester.pumpAndSettle();
    expect(find.text('B的订单', findRichText: true), findsOneWidget);
    verify(() => b.getOrders(page: 1, pageSize: 50, forceRefresh: true)).called(1);
  });

  testWidgets('late old-owner response cannot replace the newly loaded list', (tester) async {
    final old = _MockService();
    final lateResult = Completer<XbResult<XbPagedList<OrderSummary>>>();
    when(() => old.getOrders(page: 1, pageSize: 50, forceRefresh: true)).thenAnswer((_) => lateResult.future);
    final next = _serviceWith([_order('B', '新账号订单', XbOrderStatus.completed)]);
    final c = ProviderContainer(overrides: [xboardServiceProvider.overrideWithValue(old)]);
    addTearDown(c.dispose);
    final auth = c.read(authStateProvider.notifier)..markAuthenticated();
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const MaterialApp(home: OrderListPage())));
    auth.markUnauthenticated();
    c.updateOverrides([xboardServiceProvider.overrideWithValue(next)]);
    auth.markAuthenticated();
    await tester.pumpAndSettle();
    lateResult.complete(XbSuccess(XbPagedList(items: [_order('A','旧账号迟到订单',XbOrderStatus.pending)],page:1,pageSize:50,total:1)));
    await tester.pumpAndSettle();
    expect(find.text('新账号订单', findRichText: true), findsOneWidget);
    expect(find.text('旧账号迟到订单', findRichText: true), findsNothing);
    expect(find.text('继续支付'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing amount is not rendered as a zero-price pending order', (tester) async {
    final unknown = _order('M', '未报价', XbOrderStatus.pending).copyWith(totalAmountYuan: null);
    final zero = _order('Z', '零价套餐', XbOrderStatus.pending).copyWith(totalAmountYuan: 0);
    expect(OrderSummary.fromJson(unknown.toJson()).needsVerification, isTrue);
    expect(OrderSummary.fromJson(zero.toJson()).canContinuePayment, isTrue);
    await _pumpOrders(tester, _serviceWith([unknown, zero]));
    expect(find.text('金额待核实'), findsOneWidget);
    expect(find.text('待核实订单'), findsOneWidget);
    expect(find.text('¥0.00'), findsOneWidget);
    expect(find.text('继续支付'), findsOneWidget);
  });

  testWidgets('unknown status or period is visible without payment or history actions', (tester) async {
    final pending = _order('OLD','周期缺失',XbOrderStatus.pending);
    await _pumpOrders(tester, _serviceWith([pending.copyWith(period: null), pending.copyWith(tradeNo:'OTHER',status:null)]));
    expect(find.text('待核实订单'),findsOneWidget);
    expect(find.text('状态待核实'),findsNWidgets(2));
    expect(find.textContaining('周期未知'),findsOneWidget);
    expect(find.text('历史订单'),findsNothing);
    expect(find.text('继续支付'),findsNothing);
  });

  testWidgets('OrderListPage 进入时以 forceRefresh:true 拉订单（实时）', (tester) async {
    final svc = _MockService();
    final pending = OrderSummary(
      tradeNo: 'T-PENDING-1',
      planName: '专业版',
      period: XbPlanPeriod.monthly,
      totalAmountYuan: 12.0,
      status: XbOrderStatus.pending,
      createdAt: DateTime(2026, 6, 9, 11, 0),
    );
    when(() => svc.getOrders(
          page: any(named: 'page'),
          pageSize: any(named: 'pageSize'),
          forceRefresh: any(named: 'forceRefresh'),
        )).thenAnswer((invocation) async {
          final page = invocation.namedArguments[#page] as int;
          final archived = pending.copyWith(
            tradeNo: 'T-DONE',
            planName: '已完成套餐',
            status: XbOrderStatus.completed,
          );
          return XbResult.success(XbPagedList<OrderSummary>(
            items: page == 1 ? [archived] : [pending],
            page: page,
            pageSize: 1,
            total: 2,
          ));
        });

    await _pumpOrders(tester, svc);

    // 关键断言：必须以 forceRefresh:true 调用（绕缓存实时拉）。
    final captured = verify(() => svc.getOrders(
          page: any(named: 'page'),
          pageSize: any(named: 'pageSize'),
          forceRefresh: captureAny(named: 'forceRefresh'),
        )).captured;
    expect(captured, [true, false],
        reason: '首页刷新同一份快照，后续分页不能重置快照');

    // 待支付订单应显示出来。
    expect(find.text('专业版', findRichText: true), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '继续支付'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('需要处理')).dy,
      lessThan(tester.getTopLeft(find.text('历史订单')).dy),
    );
  });

  testWidgets('移动待付卡仅全宽继续支付按钮可打开原订单，连点不叠加', (
    tester,
  ) async {
    final pending = _order('TRADE-409-REAL', '待付套餐', XbOrderStatus.pending);
    final service = _serviceWith([pending]);
    when(() => service.getOrder(pending.tradeNo)).thenAnswer(
      (_) async => const XbSuccess<OrderDetail?>(null),
    );
    await _pumpOrders(tester, service);

    final summary = find.text('待付套餐', findRichText: true);
    final button = find.widgetWithText(FilledButton, '继续支付');
    expect(find.descendant(of: button, matching: find.byType(Icon)), findsNothing);
    final card = find.ancestor(of: button, matching: find.byType(XbCard));
    final cardRect = tester.getRect(card);
    final buttonRect = tester.getRect(button);
    // 按钮铺满卡片内容区：每边 1 dp 卡片边框 + 13 dp 按钮内距。
    const inset = 1.0 + 13.0;
    expect(buttonRect.left, cardRect.left + inset);
    expect(buttonRect.right, cardRect.right - inset);
    expect(
      tester.getTopLeft(button).dy,
      greaterThan(tester.getBottomLeft(summary).dy),
    );
    await tester.tap(summary);
    await tester.pumpAndSettle();
    expect(find.byType(OrderPaymentPage), findsNothing);
    verifyNever(() => service.getOrder(any()));

    await tester.tap(button);
    await tester.tap(button, warnIfMissed: false);
    await tester.pumpAndSettle();
    final detail = tester.widget<OrderPaymentPage>(
      find.byType(OrderPaymentPage, skipOffstage: false),
    );
    expect(detail.tradeNo, pending.tradeNo);
    verify(() => service.getOrder(pending.tradeNo)).called(1);
  });

  final first = _order('TRADE-OLD', '第一条记录', XbOrderStatus.completed)
      .copyWith(createdAt: DateTime(2026, 4, 30));
  final second = _order('TRADE-NEW', '第二条记录', XbOrderStatus.cancelled);
  final third = _order('TRADE-PROC', '第三条记录', XbOrderStatus.processing);

  for (final width in [390.0, 1000.0]) {
    testWidgets('非法订单号只进待核实分组，点击不打开详情 $width', (tester) async {
      final service = _serviceWith([
        _order('A/B', '异常待付单', XbOrderStatus.pending),
        _order(' A ', '异常历史单', XbOrderStatus.completed),
      ]);
      await _pumpOrders(tester, service, width: width);
      expect(find.text('待核实订单'), findsOneWidget);
      expect(find.text('状态待核实'), findsNWidgets(2));
      expect(find.text('需要处理'), findsNothing);
      expect(find.text('继续支付'), findsNothing);
      expect(find.text('历史订单'), findsNothing);
      for (final label in ['异常待付单', '异常历史单']) {
        final row = find.text(label, findRichText: true);
        final card = find.ancestor(of: row, matching: find.byType(XbCard));
        expect(tester.widget<XbCard>(card).onTap, isNull);
        await tester.tap(row);
        await tester.pumpAndSettle();
        expect(find.byType(OrderPaymentPage), findsNothing);
      }
      verifyNever(() => service.getOrder(any()));
    });

    testWidgets('跨页待付置顶，历史列表大幅跳滚后仍打开正确原单 $width', (tester) async {
      final service = _MockService();
      final rows = [
        for (var i = 0; i < 201; i++)
          _order('H-$i', '记录 $i', XbOrderStatus.completed),
        _order('P-201', '最后一页待付', XbOrderStatus.pending),
      ];
      for (var page = 1; page <= 5; page++) {
        final number = page;
        when(() => service.getOrders(page: number, pageSize: 50, forceRefresh: number == 1))
            .thenAnswer((_) async => XbSuccess(XbPagedList(
              items: rows.skip((number - 1) * 50).take(50).toList(),
              page: number, pageSize: 50, total: rows.length,
            )));
      }
      when(() => service.getOrder('H-200'))
          .thenAnswer((_) async => const XbSuccess<OrderDetail?>(null));
      await _pumpOrders(tester, service, width: width);
      expect(find.text('继续支付').hitTestable(), findsOneWidget);
      final last = find.text('记录 200', findRichText: true);
      expect(last, findsNothing);
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(last.hitTestable(), findsOneWidget);
      await tester.tap(last);
      await tester.pumpAndSettle();
      expect(tester.widget<OrderPaymentPage>(find.byType(OrderPaymentPage)).tradeNo, 'H-200');
      verify(() => service.getOrder('H-200')).called(1);
    });
  }

  testWidgets('移动历史订单同卡分隔，保持服务顺序及原订单详情入口', (
    tester,
  ) async {
    final service = _serviceWith([first, second, third]);
    when(() => service.getOrder(second.tradeNo)).thenAnswer(
      (_) async => const XbSuccess<OrderDetail?>(null),
    );
    await _pumpOrders(tester, service);

    final group = find.byType(DecoratedSliver);
    expect(group, findsOneWidget);
    expect(find.text('继续支付'), findsNothing);
    expect(
      find.descendant(of: group, matching: find.byType(Divider)),
      findsNWidgets(2),
    );
    expect(
      find.descendant(of: group, matching: find.byType(Icon)),
      findsNothing,
    );
    final firstRow = find.text('第一条记录', findRichText: true);
    final secondRow = find.text('第二条记录', findRichText: true);
    final thirdRow = find.text('第三条记录', findRichText: true);
    expect(
      tester.getTopLeft(firstRow).dy,
      lessThan(tester.getTopLeft(secondRow).dy),
    );
    expect(
      tester.getTopLeft(secondRow).dy,
      lessThan(tester.getTopLeft(thirdRow).dy),
    );

    await tester.tap(secondRow);
    await tester.pumpAndSettle();
    expect(
      tester.widget<OrderPaymentPage>(find.byType(OrderPaymentPage)).tradeNo,
      second.tradeNo,
    );
    verify(() => service.getOrder(second.tradeNo)).called(1);
  });

  testWidgets('宽窗口历史订单维持两列，奇数末项仍在左列', (tester) async {
    await _pumpOrders(tester, _serviceWith([first, second, third]), width: 1000);

    final a = tester.getTopLeft(find.text('第一条记录', findRichText: true));
    final b = tester.getTopLeft(find.text('第二条记录', findRichText: true));
    final c = tester.getTopLeft(find.text('第三条记录', findRichText: true));
    expect(a.dy, b.dy);
    expect(a.dx, lessThan(b.dx));
    expect(c.dx, a.dx);
    expect(c.dy, greaterThan(a.dy));
  });
}
