/// 我的支持下拉，节点仅按钮刷新；覆盖防重、冷却、游客及会话边界。
library;

import 'dart:async';
import 'dart:ui' show ImageByteFormat;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'xb_action_finders.dart';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart'
    show Group, PatchClashConfig, ProxiesTabState, Proxy;
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/app.dart' show coreStatusProvider;
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/invite_provider.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import '_node_profile_stub.dart';
import 'package:fl_clash/xboard/shell/tabs/mine/mine_tab.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/nodes_tab.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbSpinner;
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockService extends Mock implements XboardService {}

class _MockSync extends Mock implements XboardSubscriptionService {}

class _PendingDelay extends XbNodesAdapter {
  final response = Completer<void>();
  int calls = 0;

  @override
  Future<void> testGroupDelay(
    WidgetRef ref,
    String groupName, {
    void Function(int, int)? onProgress,
  }) {
    calls++;
    return response.future;
  }
}

class _Auth extends AuthStateNotifier {
  _Auth(this.initial);
  final AuthState initial;

  @override
  AuthState build() => initial;
}

enum _Page { mine, nodes, both, pageView }

enum _Nodes { populated, empty, expired, exhausted }

const _group = Group(
  type: GroupType.Selector,
  name: '手选线路',
  now: '可用测试节点',
  all: [Proxy(name: '可用测试节点', type: 'ss')],
);

class _Fixture {
  _Fixture({this.nodeContent = _Nodes.populated}) {
    when(service.getSubscription).thenAnswer((_) {
      accountCalls++;
      return accountResponse?.future ?? Future.value(XbResult.success(data));
    });
    when(() => sync.sync(force: true)).thenAnswer((_) {
      syncCalls++;
      return syncResponse?.future ?? Future.value(XbSyncOutcome.ok);
    });
  }

  final _Nodes nodeContent;
  final service = _MockService();
  final sync = _MockSync();
  Completer<XbResult<XbDomainSubscription>>? accountResponse;
  Completer<XbSyncOutcome>? syncResponse;
  int accountCalls = 0;
  int syncCalls = 0;
  int profileLoads = 0;
  String account = 'A';
  String? lastProfileAccount;
  late ProviderContainer container;

  XbDomainSubscription get data => XbDomainSubscription(
    email: 'account-$account@example.invalid',
    uuid: 'account-$account',
    planName: '测试套餐',
    planId: 1,
    totalBytes: 100 * 1024 * 1024 * 1024,
    usedBytes:
        (nodeContent == _Nodes.exhausted ? 100 : 10) * 1024 * 1024 * 1024,
    expiredAt: nodeContent == _Nodes.expired ? DateTime(2020) : null,
  );
}

Future<_Fixture> _pump(
  WidgetTester tester, {
  required _Page page,
  double width = 390,
  bool guest = false,
  _Nodes nodes = _Nodes.populated,
  _Fixture? fixture,
  GlobalKey? captureKey,
  XbNodesAdapter? nodesAdapter,
}) async {
  final originalErrorBuilder = ErrorWidget.builder;
  final f = fixture ?? _Fixture(nodeContent: nodes);
  tester.view.physicalSize = Size(width, 1000);
  tester.view.devicePixelRatio = 1;
  XboardConfig.bind(
    const XboardConfig(
      subscribeUserAgent: 'pull-refresh-test',
      devApiEndpoint: 'https://example.invalid',
      devSubscriptionEndpoint: 'https://example.invalid',
      debug: false,
      kIsTest: true,
      formA: true,
    ),
  );
  f.container = ProviderContainer(
    overrides: [
      authStateProvider.overrideWith(
        () =>
            _Auth(guest ? AuthState.unauthenticated : AuthState.authenticated),
      ),
      xboardServiceProvider.overrideWithValue(f.service),
      confirmedNodeProfile,
      subscriptionServiceProvider.overrideWithValue(f.sync),
      if (nodesAdapter != null)
        xbNodesAdapterProvider.overrideWithValue(nodesAdapter),
      if (nodesAdapter != null)
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      userProfileProvider.overrideWith((ref) async {
        f.profileLoads++;
        if (f.lastProfileAccount == f.account && page != _Page.nodes) {
          final result = await f.service.getSubscription();
          return result.when(success: (value) => value, failure: (error) => throw error);
        }
        f.lastProfileAccount = f.account;
        return f.data;
      }),
      inviteInfoProvider.overrideWith(
        (ref) async => const XbInviteInfo(
          code: 'test-code',
          registeredCount: 0,
          pendingYuan: 0,
          totalYuan: 0,
          commissionRate: 20,
          commissionBalanceYuan: 0,
          accountBalanceYuan: 0,
        ),
      ),
      proxiesTabStateProvider.overrideWith(
        (ref) => ProxiesTabState(
          groups: f.nodeContent == _Nodes.empty ? const [] : const [_group],
          currentGroupName: _group.name,
          proxyCardType: ProxyCardType.standard,

        ),
      ),
      patchClashConfigProvider.overrideWithBuild(
        (ref, _) => const PatchClashConfig(mode: Mode.rule),
      ),
      selectedProxyNameProvider(_group.name).overrideWithValue(_group.now),
      proxyNameProvider(_group.name).overrideWithValue(null),
      delayProvider(
        proxyName: '可用测试节点',
        testUrl: _group.testUrl,
      ).overrideWithValue(48),
    ],
  );
  addTearDown(() async {
    ErrorWidget.builder = originalErrorBuilder;
    await tester.pumpWidget(const SizedBox.shrink());
    f.container.dispose();
    XboardConfig.resetForTest();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final Widget body = switch (page) {
    _Page.mine => const MineTab(),
    _Page.nodes => const NodesTab(),
    _Page.both => const Row(
      children: [
        Expanded(child: MineTab()),
        Expanded(child: NodesTab()),
      ],
    ),
    _Page.pageView => PageView(children: const [NodesTab(), MineTab()]),
  };
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: f.container,
      child: MaterialApp(home: Scaffold(body: captureKey == null
          ? body : RepaintBoundary(key: captureKey, child: body))),
    ),
  );
  await _finishAnimations(tester);
  return f;
}

Finder _tab(bool nodes) => find.byType(nodes ? NodesTab : MineTab);

Finder _inside(bool nodes, Finder child) =>
    find.descendant(of: _tab(nodes), matching: child);

Finder _cooldown(bool nodes) => _inside(
  nodes,
  findActionLabel(RegExp(nodes ? r'刷新节点 \d+s' : r'刷新信息 \d+s')),
);

Future<void> _pull(WidgetTester tester, {required bool nodes}) async {
  if (nodes) {
    await tester.drag(_tab(true), const Offset(0, 450));
    await _finishAnimations(tester);
    expect(_inside(true, find.byType(RefreshIndicator)), findsNothing);
    return;
  }
  final indicator = _inside(nodes, find.byType(RefreshIndicator));
  expect(indicator, findsOneWidget);
  final scrollable = find.descendant(
    of: indicator,
    matching: find.byWidgetPredicate(
      (w) =>
          w is Scrollable &&
          (w.axisDirection == AxisDirection.down ||
              w.axisDirection == AxisDirection.up),
    ),
  );
  expect(scrollable, findsOneWidget);
  // 真实手势验证 ScrollPhysics 和 ScrollNotification 接线，不能用 onRefresh 代替。
  await tester.drag(scrollable, const Offset(0, 450));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

Future<void> _finishAnimations(WidgetTester tester) async {
  // 页面流量动画、请求 spinner 与骨架可能不收敛，使用有界 pump。
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 800));
}

void _expectBusy(WidgetTester tester, {required bool nodes}) {
  final busy = _inside(nodes, nodes ? find.text('刷新节点') : findActionLabel('刷新中…'));
  expect(busy, findsOneWidget);
  if (nodes) {
    final capsule = _inside(true, find.byKey(const ValueKey('node-refresh-press-surface')));
    final refresh = capsule.evaluate().isNotEmpty ? capsule : find.ancestor(of: busy, matching: find.byType(TextButton));
    expect(tester.widget<XbSpinner>(find.descendant(of: refresh, matching: find.byType(XbSpinner))).color, XbTokens.warn);
    expect(find.descendant(of: busy, matching: find.byType(CircularProgressIndicator)), findsNothing);
  }
  final button = find.ancestor(
    of: busy,
    matching: find.byWidgetPredicate((w) => w is TextButton),
  );
  if (button.evaluate().isNotEmpty) {
    expect(tester.widget<TextButton>(button).onPressed, isNull);
  } else {
    final ink = find.descendant(of: _inside(true, find.byKey(const ValueKey('node-refresh-press-surface'))), matching: find.byType(InkResponse));
    expect(tester.widget<InkResponse>(ink).onTap, isNull);
  }
  expect(_cooldown(nodes), findsNothing, reason: '请求完成后才启动 60 秒 CD');
}

void main() {
  testWidgets('按住测速只改变左半胶囊像素，不染灰右侧刷新', (tester) async {
    final captureKey = GlobalKey();
    await _pump(tester, page: _Page.nodes, captureKey: captureKey);
    final boundary = captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final origin = tester.getTopLeft(find.byKey(captureKey));
    final left = tester.getRect(find.byKey(const ValueKey('node-delay-press-surface'))).shift(-origin);
    final right = tester.getRect(find.byKey(const ValueKey('node-refresh-press-surface'))).shift(-origin);
    Future<List<int>> pixels() async => (await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ImageByteFormat.rawRgba);
      image.dispose();
      return data!.buffer.asUint8List().toList();
    }))!;
    final before = await pixels();
    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('node-delay-press-surface'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    // Tap recognition starts the ink ticker; paint a subsequent animation frame.
    await tester.pump(const Duration(milliseconds: 200));
    final after = await pixels();
    final width = boundary.size.width.round();
    int changed(Rect rect) {
      var count = 0;
      for (var y = rect.top.ceil(); y < rect.bottom.floor(); y++) {
        for (var x = rect.left.ceil(); x < rect.right.floor(); x++) {
          final i = (y * width + x) * 4;
          if (before[i] != after[i] || before[i + 1] != after[i + 1] || before[i + 2] != after[i + 2]) count++;
        }
      }
      return count;
    }
    expect(changed(left), greaterThan(0));
    expect(changed(right), 0);
    await gesture.cancel();
    await tester.pump(const Duration(milliseconds: 500));
  });
  for (final width in [390.0, 1280.0]) {
    testWidgets('我的 $width：下拉刷新与按钮共用在途防重及完成后的 60 秒 CD', (tester) async {
      final response = Completer<XbResult<XbDomainSubscription>>();
      final f = _Fixture()..accountResponse = response;
      await _pump(tester, page: _Page.mine, width: width, fixture: f);
      expect(f.accountCalls, 0, reason: '渲染我的页面不会自动触发刷新按钮流程');
      expect(f.profileLoads, 1);

      await _pull(tester, nodes: false);
      expect(f.accountCalls, 1);
      _expectBusy(tester, nodes: false);
      await tester.tap(_inside(false, find.text('刷新中…')));
      await tester.pump(const Duration(seconds: 5));
      expect(f.accountCalls, 1);
      expect(f.profileLoads, 2);
      _expectBusy(tester, nodes: false);

      response.complete(XbResult.success(f.data));
      await _finishAnimations(tester);
      expect(f.profileLoads, 2, reason: '沿用按钮刷新完成后重载共享账号信息');
      expect(find.text('个人信息已安全更新'), findsOneWidget);
      expect(_cooldown(false), findsOneWidget);
      await tester.tap(_cooldown(false));
      await _pull(tester, nodes: false);
      expect(f.accountCalls, 1, reason: '按钮和下拉共享同一个 60 秒 CD');
      expect(f.profileLoads, 2);
      expect(tester.takeException(), isNull);
    });

    for (final nodes in [_Nodes.populated, _Nodes.empty]) {
      testWidgets('节点 $width/${nodes.name}：下拉不刷新，按钮保留在途和 CD', (
        tester,
      ) async {
        final response = Completer<XbSyncOutcome>();
        final f = _Fixture(nodeContent: nodes)..syncResponse = response;
        await _pump(tester, page: _Page.nodes, width: width, fixture: f);
        final capsule = find.byKey(const ValueKey('nodes-action-capsule'));
        final capsuleSize = capsule.evaluate().isEmpty ? null : tester.getSize(capsule);
        if (width == 390 && nodes == _Nodes.populated) {
          expect(capsuleSize, const Size(157, 44));
        }
        expect(f.syncCalls, 0, reason: '渲染节点页面不会自动手动强刷订阅');
        await _pull(tester, nodes: true);
        expect(f.syncCalls, 0);
        await tester.tap(_inside(true, find.text('刷新节点')));
        await tester.pump();
        expect(f.syncCalls, 1);
        _expectBusy(tester, nodes: true);
        if (capsuleSize != null) {
          expect(tester.getSize(capsule), capsuleSize);
          expect(find.descendant(of: capsule, matching: find.text('刷新节点')), findsOneWidget);
          expect(find.descendant(of: capsule, matching: find.text('测延迟')), findsOneWidget);
        }
        await tester.tap(_inside(true, find.text('刷新节点')));
        await tester.pump(const Duration(seconds: 5));
        expect(f.syncCalls, 1);
        _expectBusy(tester, nodes: true);

        response.complete(XbSyncOutcome.ok);
        await _finishAnimations(tester);
        expect(find.text('节点信息已安全更新'), findsOneWidget);
        final box = find.ancestor(of: find.text('节点信息已安全更新'), matching: find.byType(Material)).first;
        expect(tester.getCenter(box), tester.getCenter(find.byType(Overlay).first));
        expect(_cooldown(true), findsOneWidget);
        if (capsuleSize != null) {
          expect(tester.getSize(capsule), capsuleSize);
          final refreshAction = _cooldown(true);
          expect(find.descendant(of: refreshAction, matching: find.textContaining(RegExp(r'^\d+s$'))), findsOneWidget);
          expect(find.descendant(of: capsule, matching: find.text('刷新节点')), findsOneWidget);
          expect(find.descendant(of: capsule, matching: find.text('测延迟')), findsOneWidget,
              reason: 'Refresh cooldown does not put the delay action into cooldown');
        }
        await tester.tap(_cooldown(true));
        await _pull(tester, nodes: true);
        expect(f.syncCalls, 1);
        expect(f.accountCalls, 0, reason: '节点刷新仍只同步订阅，不调用我的信息刷新');
        expect(f.profileLoads, 1);
        verify(() => f.sync.sync(force: true)).called(1);
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('移动标题胶囊测速进行中仍可启动刷新，刷新结束不改变测速状态', (
    tester,
  ) async {
    final sync = Completer<XbSyncOutcome>();
    final f = _Fixture()..syncResponse = sync;
    final delay = _PendingDelay();
    await _pump(tester, page: _Page.nodes, fixture: f, nodesAdapter: delay);

    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('手选线路 · 测延迟'));
      await tester.pump();
      expect(delay.calls, 1);
      expect(find.bySemanticsLabel('手选线路 · 测速中'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('刷新节点'));
      await tester.pump();
      expect(f.syncCalls, 1);
      _expectBusy(tester, nodes: true);
      expect(find.bySemanticsLabel('手选线路 · 测速中'), findsOneWidget);

      sync.complete(XbSyncOutcome.ok);
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp(r'^刷新节点 \d+s$')), findsOneWidget);
      expect(find.bySemanticsLabel('手选线路 · 测速中'), findsOneWidget);

      delay.response.complete();
      await tester.pump();
      expect(find.bySemanticsLabel(RegExp(r'^手选线路 · 测速冷却 \d+ 秒$')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^刷新节点 \d+s$')), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  for (final nodes in [_Nodes.expired, _Nodes.exhausted]) {
    testWidgets('节点 ${nodes.name} 空态：下拉不触发同步，按钮仍可刷新', (tester) async {
      final f = await _pump(tester, page: _Page.nodes, nodes: nodes);
      expect(find.text('可用测试节点', findRichText: true), findsNothing);
      await _pull(tester, nodes: true);
      expect(f.syncCalls, 0);
      await tester.tap(_inside(true, find.text('刷新节点')));
      await _finishAnimations(tester);
      expect(f.syncCalls, 1);
      expect(_cooldown(true), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('我的：按钮网络失败后可下拉立即重试', (tester) async {
    final f = _Fixture();
    when(f.service.getSubscription).thenAnswer((_) async {
      f.accountCalls++;
      return const XbFailure<XbDomainSubscription>(
        XbNetwork(XbNetworkKind.connectionFailed, '测试网络不可用'),
      );
    });
    await _pump(tester, page: _Page.mine, fixture: f);
    await tester.tap(find.text('刷新信息'));
    await _finishAnimations(tester);
    expect(f.accountCalls, 1);
    expect(f.profileLoads, 2);
    expect(find.text('个人信息刷新失败，请稍后重试'), findsOneWidget);
    expect(find.text('个人信息已安全更新'), findsNothing);
    expect(_cooldown(false), findsNothing);
    await _pull(tester, nodes: false);
    expect(f.accountCalls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('节点：流量用尽的刷新结果与空态都提示重置流量', (tester) async {
    final f = _Fixture();
    when(() => f.sync.sync(force: true)).thenAnswer((_) async => XbSyncOutcome.trafficExhausted);
    await _pump(tester, page: _Page.nodes, fixture: f);
    await tester.tap(findActionLabel('刷新节点'));
    await _finishAnimations(tester);
    expect(find.text('本周期流量已用尽，请重置流量或更改套餐'), findsOneWidget);
    expect(find.text('重置流量'), findsOneWidget);
    expect(find.text('可用测试节点', findRichText: true), findsNothing);
  });

  testWidgets('节点：空间不足保留旧节点，释放后立即重试', (tester) async {
    final f = _Fixture();
    when(() => f.sync.sync(force: true)).thenAnswer((_) async =>
        ++f.syncCalls == 1 ? XbSyncOutcome.storageFull : XbSyncOutcome.ok);
    await _pump(tester, page: _Page.nodes, fixture: f);
    await tester.tap(findActionLabel('刷新节点'));
    await _finishAnimations(tester);
    expect(find.text('可用测试节点', findRichText: true), findsOneWidget);
    expect(find.text('存储空间不足，请释放空间后刷新节点'), findsOneWidget);
    expect(_cooldown(true), findsNothing);
    await tester.tap(findActionLabel('刷新节点'));
    await _finishAnimations(tester);
    expect(f.syncCalls, 2);
    expect(_cooldown(true), findsOneWidget);
  });

  testWidgets('节点：同步失败保留旧节点，仅按钮可立即重试', (tester) async {
    final f = _Fixture();
    when(() => f.sync.sync(force: true)).thenAnswer((_) async {
      f.syncCalls++;
      return XbSyncOutcome.failed;
    });
    await _pump(tester, page: _Page.nodes, fixture: f);
    await tester.tap(findActionLabel('刷新节点'));
    await _finishAnimations(tester);
    expect(f.syncCalls, 1);
    expect(find.text('可用测试节点', findRichText: true), findsOneWidget);
    expect(find.text('节点信息刷新失败，请稍后重试'), findsOneWidget);
    expect(find.text('节点信息已安全更新'), findsNothing);
    expect(_cooldown(true), findsNothing);
    await _pull(tester, nodes: true);
    expect(f.syncCalls, 1);
    await tester.tap(findActionLabel('刷新节点'));
    await _finishAnimations(tester);
    expect(f.syncCalls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的与节点各自维护 CD：我的下拉进入冷却不会阻止节点按钮刷新', (tester) async {
    final f = await _pump(tester, page: _Page.both, width: 1280);
    await _pull(tester, nodes: false);
    await _finishAnimations(tester);
    expect(_cooldown(false), findsOneWidget);
    expect(findActionLabel('刷新节点'), findsOneWidget);
    await _pull(tester, nodes: true);
    expect(f.syncCalls, 0);
    await tester.tap(findActionLabel('刷新节点'));
    await _finishAnimations(tester);
    expect(f.accountCalls, 1);
    expect(f.syncCalls, 1);
    expect(_cooldown(false), findsOneWidget);
    expect(_cooldown(true), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('横向分组滚动和切 Tab 不刷新；切到我的后垂直下拉仍能刷新', (tester) async {
    final f = await _pump(tester, page: _Page.pageView);
    final groups = _inside(
      true,
      find.byWidgetPredicate(
        (w) => w is ListView && w.scrollDirection == Axis.horizontal,
      ),
    );
    expect(groups, findsOneWidget);
    await tester.drag(groups, const Offset(200, 0));
    await _finishAnimations(tester);
    expect(f.syncCalls, 0);
    expect(f.accountCalls, 0);

    // Group content now owns its native horizontal pager. Drag the page header
    // to exercise the outer shell pager, rather than ambiguously selecting both.
    await tester.dragFrom(
      tester.getCenter(_inside(true, find.text('选择线路'))),
      const Offset(-450, 0),
    );
    await _finishAnimations(tester);
    expect(find.text('刷新信息'), findsOneWidget);
    expect(f.syncCalls, 0);
    expect(f.accountCalls, 0, reason: '不恢复已经取消的切 Tab 自动刷新');
    await _pull(tester, nodes: false);
    await _finishAnimations(tester);
    expect(f.accountCalls, 1);
    expect(f.syncCalls, 0);
    expect(tester.takeException(), isNull);
  });

  for (final width in [1280.0, 2560.0]) {
    testWidgets('游客两页 $width：拖动页面不发受保护请求，登录后也不自动按钮刷新', (tester) async {
      final f = await _pump(
        tester,
        page: _Page.both,
        width: width,
        guest: true,
      );
      await tester.drag(_tab(false), const Offset(0, 450));
      await tester.drag(_tab(true), const Offset(0, 450));
      await _finishAnimations(tester);
      expect(f.accountCalls, 0);
      expect(f.syncCalls, 0);
      expect(f.profileLoads, 0);
      f.container.read(authStateProvider.notifier).markAuthenticated();
      await _finishAnimations(tester);
      expect(f.accountCalls, 0);
      expect(f.syncCalls, 0);
      expect(f.profileLoads, 1, reason: '登录后的正常账号首载不等于触发刷新按钮');
      expect(tester.takeException(), isNull);
    });
  }

  for (final nodes in [false, true]) {
    testWidgets('${nodes ? '节点' : '我的'}：旧账号刷新晚到，不给新账号施加 CD', (tester) async {
      final f = _Fixture()
        ..accountResponse = Completer<XbResult<XbDomainSubscription>>()
        ..syncResponse = Completer<XbSyncOutcome>();
      await _pump(tester, page: nodes ? _Page.nodes : _Page.mine, fixture: f);
      Future<void> refresh() async {
        if (nodes) {
          await tester.tap(findActionLabel('刷新节点'));
          await tester.pump();
        } else {
          await _pull(tester, nodes: false);
        }
      }
      await refresh();
      final auth = f.container.read(authStateProvider.notifier);
      auth.markUnauthenticated();
      await tester.pump();
      f.account = 'B';
      f.container.invalidate(userProfileProvider);
      auth.markAuthenticated();
      await _finishAnimations(tester);
      final bLoads = f.profileLoads;
      if (nodes) {
        f.syncResponse!.complete(XbSyncOutcome.subscriptionExpired);
        f.syncResponse = null;
      } else {
        f.accountResponse!.complete(
          const XbFailure<XbDomainSubscription>(XbUnauthorized('旧账号已过期')),
        );
        f.accountResponse = null;
      }
      await _finishAnimations(tester);
      expect(_cooldown(nodes), findsNothing);
      expect(f.profileLoads, bLoads);
      expect(find.text('套餐已过期，请前往续费 / 购买'), findsNothing);
      await refresh();
      await _finishAnimations(tester);
      expect(nodes ? f.syncCalls : f.accountCalls, 2);
      expect(_cooldown(nodes), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
