/// W4.1·W4.2 — NodesTab 单测（游客 / 空态；populated 留 W6.4 集成冒烟）。
library;

import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/action.dart' show CoreAction, coreActionProvider;
import 'package:fl_clash/providers/app.dart' show coreStatusProvider, groupsProvider, initProvider;
import 'package:fl_clash/models/models.dart' show ProxiesTabState, Group, Proxy, PatchClashConfig;
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/config.dart' show patchClashConfigProvider;
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/config/xb_global_policy.dart';
import 'package:fl_clash/xboard/providers/subscription_sync_status.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/pages/reset_traffic_page.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_line_card.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/nodes_tab.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_node_group.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbSpinner;
import '../_node_profile_stub.dart';

class _FakeAuth extends AuthStateNotifier {
  _FakeAuth(this._initial);
  final AuthState _initial;
  @override
  AuthState build() => _initial;
}

class _RestartCore extends CoreAction {
  int calls = 0;
  final first = Completer<bool>();

  @override
  Future<bool> restartCore() async {
    calls++;
    if (calls == 1) {
      ref.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
      try {
        return await first.future;
      } finally {
        ref.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
      }
    }
    ref.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    return true;
  }
}

ProxiesTabState _emptyTab() => const ProxiesTabState(
  groups: [],
  currentGroupName: null,
  proxyCardType: ProxyCardType.standard,
);

/// 多分组 + 长节点名（验证顶部 tab 只显示选中组 + 名字不截断）。
ProxiesTabState _multiTab() => const ProxiesTabState(
  groups: [
    Group(
      type: GroupType.URLTest,
      name: '智能优选',
      now: '🇭🇰 香港 IEPL 专线 01 — 超长名字测试不被截断显示完整',
      all: [
        Proxy(name: '🇭🇰 香港 IEPL 专线 01 — 超长名字测试不被截断显示完整', type: 'ss'),
        Proxy(name: '🇯🇵 东京 IEPL 02', type: 'vmess'),
      ],
    ),
    Group(
      type: GroupType.Selector,
      name: '香港',
      now: '🇭🇰 香港 BGP 02',
      all: [Proxy(name: '🇭🇰 香港 BGP 02', type: 'ss')],
    ),
  ],
  currentGroupName: '智能优选',
  proxyCardType: ProxyCardType.standard,
);

Future<void> pumpNodes(
  WidgetTester tester, {
  required AuthState auth,
  ProxiesTabState? tab,
  String? targetGroup,
  String? targetNode,
  int targetNonce = 0,
  List<Override> extraOverrides = const [],
  ThemeData? theme,
  VoidCallback? onTapLogin,
}) async {
  final state = tab ?? _emptyTab();
  // 隔离 FlClash 内核 provider：给每组选中态 + 每节点延迟固定值，避免触达真实 DB。
  final overrides = [
    authStateProvider.overrideWith(() => _FakeAuth(auth)),
    confirmedNodeProfile,
    proxiesTabStateProvider.overrideWith((ref) => state),
    ...extraOverrides,
  ];
  for (final g in state.groups) {
    overrides.add(selectedProxyNameProvider(g.name).overrideWithValue(g.now));
    overrides.add(proxyNameProvider(g.name).overrideWithValue(null));
    for (final p in g.all) {
      overrides.add(
        delayProvider(
          proxyName: p.name,
          testUrl: g.testUrl,
        ).overrideWithValue(48),
      );
    }
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: theme,
        home: Scaffold(
          body: NodesTab(
            onTapLogin: onTapLogin,
            targetGroup: targetGroup,
            targetNode: targetNode,
            targetNonce: targetNonce,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('自动分组手选后，当前线路和对勾等待内核回读，定位目标不变', (tester) async {
    final now = StateProvider<String>((_) => '');
    final lock = StateProvider<String?>((_) => null);
    const group = Group(name: '优选', type: GroupType.URLTest, now: 'A', all: [
      Proxy(name: 'A', type: 'ss'), Proxy(name: 'B', type: 'ss'),
    ]);
    final c = ProviderContainer(overrides: [
      confirmedNodeProfile,
      authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
      groupsProvider.overrideWithBuild((ref, _) => [group.copyWith(now: ref.watch(now))]),
      selectedMapProvider.overrideWith((ref) => {'优选': ?ref.watch(lock)}),
      patchClashConfigProvider.overrideWithBuild((_, _) => const PatchClashConfig(mode: Mode.rule)),
      proxiesTabStateProvider.overrideWith((_) => const ProxiesTabState(
        groups: [group], currentGroupName: '优选', proxyCardType: ProxyCardType.standard,
      )),
      for (final p in group.all) delayProvider(proxyName: p.name, testUrl: null).overrideWithValue(48),
    ]);
    addTearDown(c.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: c,
      child: const MaterialApp(home: Scaffold(body: NodesTab(
        targetGroup: '优选', targetNode: 'A', targetNonce: 1,
      ))),
    ));
    void expectRoute(String name) {
      final row = find.ancestor(of: find.text(name, findRichText: true), matching: find.byType(InkWell)).first;
      expect(find.descendant(of: row, matching: find.text('当前线路')), findsOneWidget);
      expect(find.descendant(of: row, matching: find.byIcon(Icons.check)), findsOneWidget);
      expect(find.text('当前线路'), findsOneWidget);
      expect(tester.widget<XbNodeGroup>(find.byType(XbNodeGroup)).scrollToNode, 'A');
    }
    await tester.pumpAndSettle();
    expect(find.text('当前线路'), findsNothing);
    expect(find.text('自动'), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);
    c.read(lock.notifier).state = 'B';
    await tester.pumpAndSettle();
    expect(find.text('当前线路'), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);
    c.read(lock.notifier).state = null;
    c.read(now.notifier).state = 'A';
    await tester.pumpAndSettle();
    expectRoute('A');
    expect(find.text('自动'), findsOneWidget);
    c.read(lock.notifier).state = 'B';
    await tester.pumpAndSettle();
    expectRoute('A');
    expect(find.text('自动'), findsNothing);
    c.read(now.notifier).state = 'B';
    await tester.pumpAndSettle();
    expectRoute('B');
    c.read(now.notifier).state = '已移除';
    await tester.pumpAndSettle();
    expect(find.text('当前线路'), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('$platform 当前线路跟随生效分组和节点，不跟随浏览或首页定位', (tester) async {
      final selected = StateProvider<String>((_) => 'A');
      final now = StateProvider<String>((_) => 'A');
      const members = [Proxy(name: 'A', type: 'ss'), Proxy(name: 'B', type: 'ss')];
      const groups = [
        Group(name: '入口', type: GroupType.Selector, all: [
          ...members, Proxy(name: '其他', type: 'Selector'),
        ]),
        Group(name: '其他', type: GroupType.Selector, now: 'B', all: members),
      ];
      final c = ProviderContainer(overrides: [
        confirmedNodeProfile,
        authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
        groupsProvider.overrideWithBuild((ref, _) => [
          groups.first.copyWith(now: ref.watch(now)), groups.last,
        ]),
        selectedMapProvider.overrideWith((ref) => {'入口': ref.watch(selected), '其他': 'B'}),
        patchClashConfigProvider.overrideWithBuild((_, _) => const PatchClashConfig(mode: Mode.rule)),
        proxiesTabStateProvider.overrideWith((_) => const ProxiesTabState(
          groups: groups, currentGroupName: '入口', proxyCardType: ProxyCardType.standard,
        )),
        for (final p in groups.first.all) delayProvider(proxyName: p.name, testUrl: null).overrideWithValue(48),
      ]);
      addTearDown(c.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(theme: ThemeData(platform: platform),
          home: const Scaffold(body: NodesTab(targetGroup: '入口', targetNode: 'A', targetNonce: 1))),
      ));
      await tester.pumpAndSettle();
      Finder row(String name) => find.ancestor(of: find.text(name, findRichText: true), matching: find.byType(InkWell)).first;
      Finder label(String name) => find.descendant(of: row(name), matching: find.text('当前线路'));
      expect(label('A'), findsOneWidget);
      c.read(selected.notifier).state = 'B';
      await tester.pumpAndSettle();
      expect(label('A'), findsOneWidget);
      expect(find.descendant(of: row('A'), matching: find.byIcon(Icons.check)), findsOneWidget);
      expect(find.descendant(of: row('B'), matching: find.byIcon(Icons.check)), findsNothing);
      c.read(now.notifier).state = 'B';
      await tester.pumpAndSettle();
      expect(label('B'), findsOneWidget);
      expect(label('A'), findsNothing);
      await tester.tap(find.text('其他', findRichText: true).first);
      await tester.pumpAndSettle();
      expect(find.text('当前线路'), findsNothing);
      expect(find.descendant(of: row('B'), matching: find.byIcon(Icons.check)), findsOneWidget);
      c.read(selected.notifier).state = '其他';
      await tester.pumpAndSettle();
      expect(find.text('当前线路'), findsNothing);
      c.read(now.notifier).state = '其他';
      await tester.pumpAndSettle();
      expect(label('B'), findsOneWidget);
      await tester.tap(find.text('入口', findRichText: true).first);
      await tester.pumpAndSettle();
      expect(find.text('当前线路'), findsNothing);
      final list = find.byType(XbNodeGroup);
      expect(tester.widget<XbNodeGroup>(list).scrollToNode, isNull);
      expect(find.descendant(of: list, matching: find.byIcon(Icons.check)), findsOneWidget);
      c.read(now.notifier).state = 'B';
      await tester.pumpAndSettle();
      expect(label('B'), findsOneWidget);
    });
  }

  testWidgets('游客态 → 登录引导（R4.7）', (tester) async {
    await pumpNodes(tester, auth: AuthState.unauthenticated);
    expect(find.text('登录后查看专属线路', findRichText: true), findsOneWidget);
    expect(find.text('立即登录', findRichText: true), findsOneWidget);
  });

  testWidgets('Android 游客使用锁形地球插图与白字渐变登录按钮，键盘可进入', (
    tester,
  ) async {
    const brand = Color(0xFFD92E1A);
    var logins = 0;
    await pumpNodes(
      tester,
      auth: AuthState.unauthenticated,
      theme: buildXbTheme(
        brandColor: brand,
        brightness: Brightness.light,
      ).copyWith(platform: TargetPlatform.android),
      onTapLogin: () => logins++,
    );
    final badge = find.byKey(const ValueKey('nodes-guest-badge'));
    expect(tester.getSize(badge), const Size(150, 102));
    expect(find.text('登录账号后，自动同步套餐和可用线路。'), findsOneWidget);

    final gradient = find.byKey(const ValueKey('nodes-guest-login-gradient'));
    final loginDecoration = tester.widget<DecoratedBox>(
      find.descendant(of: gradient, matching: find.byType(DecoratedBox)).first,
    ).decoration as BoxDecoration;
    expect((loginDecoration.gradient! as LinearGradient).colors, [
      const Color(0xFFFF5A44),
      brand,
    ]);
    final login = find.descendant(of: gradient, matching: find.byType(FilledButton));
    expect(tester.getSize(login).height, 50);
    expect(tester.widget<FilledButton>(login).style?.foregroundColor?.resolve({}), Colors.white);
    expect(find.text('刷新节点'), findsNothing);
    expect(find.text('测延迟'), findsNothing);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(find.bySemanticsLabel('立即登录'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(logins, 1);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('非红品牌的节点主操作使用当前品牌色与白字', (tester) async {
    const brand = Color(0xff1f8a52);
    await pumpNodes(tester, auth: AuthState.unauthenticated,
      theme: buildXbTheme(brandColor: brand, brightness: Brightness.dark)
          .copyWith(platform: TargetPlatform.android),
      onTapLogin: () {},
    );
    final action = find.byKey(const ValueKey('nodes-guest-login-gradient'));
    final fill = tester.widget<DecoratedBox>(
      find.descendant(of: action, matching: find.byType(DecoratedBox)).first,
    ).decoration as BoxDecoration;
    final colors = (fill.gradient! as LinearGradient).colors;
    expect(colors.last, brand);
    expect(colors.first, isNot(brand));
    final ink = tester.widget<RichText>(
      find.descendant(of: find.text('立即登录'), matching: find.byType(RichText)),
    ).text.style?.color;
    expect(ink, Colors.white);
  });

  testWidgets('低高度游客可滚到登录按钮，桌面仍用独立上方布局', (tester) async {
    tester.view.physicalSize = const Size(320, 180);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var logins = 0;
    await pumpNodes(
      tester,
      auth: AuthState.unauthenticated,
      theme: ThemeData(platform: TargetPlatform.android),
      onTapLogin: () => logins++,
    );
    final login = find.text('立即登录');
    expect(login.hitTestable(), findsNothing);
    await tester.ensureVisible(login);
    await tester.tap(login);
    expect(logins, 1);
    expect(tester.takeException(), isNull);

    await pumpNodes(
      tester,
      auth: AuthState.unauthenticated,
      theme: ThemeData(platform: TargetPlatform.windows),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nodes-guest-badge')), findsNothing);
    expect(find.byKey(const ValueKey('nodes-desktop-guest-badge')), findsOneWidget);
    expect(find.byKey(const ValueKey('nodes-guest-login-gradient')), findsOneWidget);
    expect(login, findsOneWidget);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('服务端用尽、本地仅 80%：重置解释冲突且不下单 width=$width', (tester) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpNodes(tester, auth: AuthState.authenticated, extraOverrides: [
        userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
          email: 'fixture@example.invalid', uuid: 'fixture', planId: 1,
          totalBytes: 100, usedBytes: 80,
        )),
      ]);
      final c = ProviderScope.containerOf(tester.element(find.byType(NodesTab)));
      c.read(subscriptionSyncStatusProvider.notifier).publish(
        XbSyncOutcome.trafficExhausted, c.read(authStateProvider.notifier).sessionRevision,
      );
      await tester.pump();
      await tester.tap(find.text('重置流量'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.textContaining('请到「我的」刷新账号资料后重试'), findsOneWidget);
      expect(find.byType(ResetTrafficPage), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('流量用尽提供重置和换套餐，提示有效期不变', (tester) async {
    await pumpNodes(tester, auth: AuthState.authenticated, extraOverrides: [
      userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
        email: 'fixture@example.invalid', uuid: 'fixture', planId: 1,
        totalBytes: 1024, usedBytes: 1024,
      )),
    ]);
    expect(find.byKey(const ValueKey('nodes-exhausted-art')), findsOneWidget);
    expect(find.text('重置流量'), findsOneWidget);
    expect(find.text('购买 / 更改套餐'), findsOneWidget);
    expect(find.text('重置流量不会延长套餐有效期'), findsOneWidget);
    expect(find.text('刷新节点'), findsOneWidget);
  });

  for (final (planId, total) in [(null, 100), (7, 0)]) {
    testWidgets('无套餐不展示缓存节点 planId=$planId total=$total', (tester) async {
      await pumpNodes(tester, auth: AuthState.authenticated, tab: _multiTab(), extraOverrides: [
        userProfileProvider.overrideWith((_) async => XbDomainSubscription(
          email: 'fixture@example.invalid', uuid: 'fixture',
          planId: planId, totalBytes: total, usedBytes: 0,
        )),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('当前无可用线路', findRichText: true), findsOneWidget);
      expect(find.text('🇯🇵 东京 IEPL 02', findRichText: true), findsNothing);
    });
  }

  testWidgets('已登录 + 无分组 → 空态引导续费（R4.6）', (tester) async {
    await pumpNodes(tester, auth: AuthState.authenticated, extraOverrides: [
      userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
        email: 'fixture@example.invalid', uuid: 'fixture', totalBytes: 0, usedBytes: 0,
      )),
    ]);
    expect(find.text('当前无可用线路', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('nodes-empty-art')), findsOneWidget);
    expect(find.textContaining('已购买套餐？请先刷新节点。'), findsOneWidget);
    expect(find.text('前往续费 / 购买', findRichText: true), findsOneWidget);
    // 空态内不再放「刷新重试」（右上角已有「刷新节点」）。
    expect(find.text('刷新重试', findRichText: true), findsNothing);
    // 空态顶部保留「刷新节点」按钮（原型 nodes('empty') abar 一致，触发重拉订阅）。
    expect(find.text('刷新节点', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('nodes-guest-badge')), findsNothing);
    expect(find.byKey(const ValueKey('nodes-guest-login-gradient')), findsNothing);
  });

  testWidgets('内核未就绪时显示本机校验状态而非网络故障', (tester) async {
    await pumpNodes(tester, auth: AuthState.authenticated, extraOverrides: [
      userProfileProvider.overrideWith((_) async => throw StateError('offline')),
    ]);
    final container = ProviderScope.containerOf(tester.element(find.byType(NodesTab)));
    container.read(subscriptionSyncStatusProvider.notifier).publish(
      XbSyncOutcome.coreUnavailable,
      container.read(authStateProvider.notifier).sessionRevision,
    );
    await tester.pump();
    expect(find.text('本机代理内核未就绪'), findsOneWidget);
    expect(find.textContaining('已下载线路配置'), findsNothing);
    expect(find.text('请检查网络后刷新节点。'), findsNothing);
  });

  testWidgets('有效套餐的准备、获取和等待内核状态不引导购买', (tester) async {
    await pumpNodes(tester, auth: AuthState.authenticated, extraOverrides: [
      userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
        email: 'fixture@example.invalid', uuid: 'fixture', planId: 1, totalBytes: 100, usedBytes: 0,
      )),
    ]);
    await tester.pump();
    expect(find.text('线路准备中'), findsOneWidget);
    final c = ProviderScope.containerOf(tester.element(find.byType(NodesTab)));
    c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.loading);
    await tester.pump();
    expect(find.text('正在获取线路'), findsOneWidget);
    c.read(subscriptionSyncStatusProvider.notifier).publish(
      XbSyncOutcome.waitingForCore, c.read(authStateProvider.notifier).sessionRevision,
    );
    await tester.pump();
    expect(find.text('正在启动代理内核'), findsOneWidget);
    expect(find.textContaining('已下载线路配置'), findsNothing);
    expect(find.text('前往续费 / 购买'), findsNothing);
    c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    c.read(initProvider.notifier).value = true;
    await tester.pump();
    expect(find.text('代理内核未连接'), findsOneWidget);
    expect(find.text('正在启动代理内核'), findsNothing);
    c.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    await tester.pump();
    expect(find.text('正在启动代理内核'), findsOneWidget);
    c.read(subscriptionSyncStatusProvider.notifier).publish(
      XbSyncOutcome.refreshQueued, c.read(authStateProvider.notifier).sessionRevision,
    );
    await tester.pump();
    expect(find.text('线路刷新已排队'), findsOneWidget);
    expect(find.text('正在获取线路'), findsNothing);
  });

  testWidgets('Windows 底座直接重启时隐藏刷新，冷启动不误报重启', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final core = _RestartCore();
    await pumpNodes(tester, auth: AuthState.authenticated, extraOverrides: [
      coreActionProvider.overrideWith(() => core),
      userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
        email: 'fixture@example.invalid', uuid: 'fixture', planId: 1, totalBytes: 100, usedBytes: 0,
      )),
    ]);
    final c = ProviderScope.containerOf(tester.element(find.byType(NodesTab)));
    final status = c.read(coreStatusProvider.notifier);
    final refresh = find.byKey(const ValueKey('node-refresh-press-surface'));
    status.value = CoreStatus.connecting;
    await tester.pump();
    expect(find.text('重启中…'), findsNothing);
    status.value = CoreStatus.connected;
    c.read(initProvider.notifier).value = true;
    await tester.pump();
    expect(refresh, findsOneWidget);
    final pending = c.read(coreActionProvider.notifier).restartCore();
    await tester.pump();
    expect(refresh, findsNothing);
    expect(find.text('重启中…'), findsOneWidget);
    expect(find.text('重启内核'), findsNothing);
    core.first.completeError(StateError('fixture'));
    await expectLater(pending, throwsStateError);
    await tester.pump();
    expect(refresh, findsNothing);
    expect(find.text('重启内核'), findsOneWidget);
    status.value = CoreStatus.connected;
    await tester.pump();
    expect(refresh, findsOneWidget);
    expect(find.text('重启内核'), findsNothing);
  });

  testWidgets('Windows 断核居中重启，等待时防重复，失败可重试，连回后隐藏', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final core = _RestartCore();
    await pumpNodes(tester, auth: AuthState.authenticated, extraOverrides: [
      coreActionProvider.overrideWith(() => core),
      userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
        email: 'fixture@example.invalid', uuid: 'fixture', planId: 1, totalBytes: 100, usedBytes: 0,
      )),
    ]);
    final c = ProviderScope.containerOf(tester.element(find.byType(NodesTab)));
    c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    c.read(subscriptionSyncStatusProvider.notifier).publish(
      XbSyncOutcome.waitingForCore, c.read(authStateProvider.notifier).sessionRevision,
    );
    await tester.pump();
    final button = find.text('重启内核');
    expect(button, findsNothing);
    c.read(initProvider.notifier).value = true;
    await tester.pump();
    expect(button, findsOneWidget);
    final control = find.byWidgetPredicate((widget) => widget is FilledButton);
    final center = tester.getCenter(control);
    expect(center.dx, closeTo(tester.getCenter(find.byType(NodesTab)).dx, 1));
    expect(center.dy, greaterThan(tester.getBottomLeft(find.text('请重启代理内核，恢复后即可刷新线路。')).dy));
    final refresh = find.byKey(const ValueKey('node-refresh-press-surface'));
    expect(refresh, findsNothing);
    c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.tap(button);
    expect(core.calls, 0);
    await tester.pump();
    expect(refresh, findsOneWidget);
    c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await tester.tap(refresh);
    await tester.pump();
    expect(refresh, findsNothing);
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    expect(core.calls, 1);
    expect(find.text('重启中…'), findsOneWidget);
    expect(find.text('请稍候，恢复后即可刷新线路。'), findsOneWidget);
    expect(refresh, findsNothing);
    expect(find.byType(XbSpinner), findsOneWidget);
    expect(tester.getCenter(control).dx, closeTo(center.dx, 1));
    expect(tester.widget<FilledButton>(control).onPressed, isNull);
    core.first.completeError(StateError('fixture'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(refresh, findsNothing);
    await tester.tap(button);
    await tester.pump();
    expect(core.calls, 2);
    expect(button, findsNothing);
    expect(refresh, findsOneWidget);
    expect(c.read(coreStatusProvider), CoreStatus.connected);
    expect(tester.takeException(), isNull);
  });

  testWidgets('空列表且资料读取失败不引导购买', (tester) async {
    await pumpNodes(tester, auth: AuthState.authenticated, extraOverrides: [
      userProfileProvider.overrideWith((_) async => throw StateError('offline')),
    ]);
    await tester.pump();
    expect(find.text('线路暂未同步'), findsOneWidget);
    expect(find.text('前往续费 / 购买'), findsNothing);
    expect(find.text('刷新节点'), findsOneWidget);
  });

  testWidgets('多分组 → 顶部 tab 列全部分组名，只显示选中组节点', (tester) async {
    await pumpNodes(tester, auth: AuthState.authenticated, tab: _multiTab());
    // 顶部 tab 两个分组名都在。
    expect(find.text('智能优选', findRichText: true), findsWidgets);
    expect(find.text('香港', findRichText: true), findsWidgets);
    // 默认选中「智能优选」→ 只显示该组节点，不显示「香港」组的节点。
    expect(find.text('🇯🇵 东京 IEPL 02', findRichText: true), findsOneWidget);
    expect(find.text('🇭🇰 香港 BGP 02', findRichText: true), findsNothing);
    // 长节点名渲染不抛溢出（pumpAndSettle 无异常即通过）。
    await tester.pumpAndSettle();
  });

  testWidgets('点顶部 tab 切换分组 → 显示该组节点', (tester) async {
    await pumpNodes(tester, auth: AuthState.authenticated, tab: _multiTab());
    // 点「香港」tab。
    await tester.tap(find.text('香港', findRichText: true).first);
    await tester.pumpAndSettle();
    expect(find.text('🇭🇰 香港 BGP 02', findRichText: true), findsOneWidget);
    // 切走后不再显示「智能优选」组的节点。
    expect(find.text('🇯🇵 东京 IEPL 02', findRichText: true), findsNothing);
  });

  testWidgets('首页定位：targetGroup 指定 → 打开即切到该分组 + 选中节点行可见', (tester) async {
    // 默认选中组是「智能优选」，但定位目标是「香港」组 → 应自动切到香港组。
    await pumpNodes(
      tester,
      auth: AuthState.authenticated,
      tab: _multiTab(),
      targetGroup: '香港',
      targetNode: '🇭🇰 香港 BGP 02',
      targetNonce: 1,
    );
    await tester.pumpAndSettle();
    // 切到香港组 → 显示其节点（选中行可见），不显示智能优选组节点。
    expect(find.text('🇭🇰 香港 BGP 02', findRichText: true), findsOneWidget);
    expect(find.text('🇯🇵 东京 IEPL 02', findRichText: true), findsNothing);
  });

  for (final depth in [0, 1, 2]) {
    testWidgets('首页定位：全局模式经 $depth 层子组，居中 GLOBAL 实际选中行', (tester) async {
      tester.view.physicalSize = const Size(390, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final member = ['香港节点', '香港组', '自动选择'][depth];
      final groups = [
        Group(
          name: 'GLOBAL',
          type: GroupType.Selector,
          hidden: true,
          now: member,
          all: [
            for (var i = 0; i < 60; i++)
              if (i == 35)
                Proxy(name: member, type: depth == 0 ? 'ss' : 'Selector')
              else
                Proxy(name: '节点$i', type: 'ss'),
          ],
        ),
        if (depth == 2)
          const Group(
            name: '自动选择',
            type: GroupType.Selector,
            now: '香港组',
            all: [Proxy(name: '香港组', type: 'Selector')],
          ),
        if (depth > 0)
          const Group(
            name: '香港组',
            type: GroupType.Selector,
            now: '香港节点',
            all: [Proxy(name: '香港节点', type: 'ss')],
          ),
      ];
      await pumpNodes(
        tester,
        auth: AuthState.authenticated,
        tab: ProxiesTabState(
          groups: groups,
          currentGroupName: 'GLOBAL',
          proxyCardType: ProxyCardType.standard,
        ),
        targetGroup: depth == 0 ? 'GLOBAL' : '香港组',
        targetNode: '香港节点',
        targetNonce: 1,
        extraOverrides: [
          groupsProvider.overrideWithValue(groups),
          selectedMapProvider.overrideWith((_) => const {}),
          patchClashConfigProvider.overrideWithBuild(
            (ref, _) => const PatchClashConfig(mode: Mode.global),
          ),
        ],
      );
      await tester.pumpAndSettle();
      final list = find.byType(XbNodeGroup);
      expect(tester.widget<XbNodeGroup>(list).group.name, 'GLOBAL');
      final row = find.descendant(
        of: list,
        matching: find.text(member, findRichText: true),
      );
      expect(row, findsOneWidget);
      expect(tester.getCenter(row).dy, closeTo(tester.getCenter(list).dy, 45));
    });
  }

  for (final managed in [true, false]) {
    testWidgets('only a generated empty GLOBAL hides REJECT, managed=$managed', (tester) async {
      final groups = [
        Group(name: 'GLOBAL', type: GroupType.Selector, hidden: true, now: 'REJECT',
          icon: managed ? xbGlobalIcon : '',
          all: const [Proxy(name: 'REJECT', type: 'Reject')]),
      ];
      await pumpNodes(tester, auth: AuthState.authenticated,
        tab: ProxiesTabState(groups: groups, currentGroupName: 'GLOBAL', proxyCardType: ProxyCardType.standard),
        extraOverrides: [
          groupsProvider.overrideWithValue(groups),
          patchClashConfigProvider.overrideWithBuild((_, _) => const PatchClashConfig(mode: Mode.global)),
        ],
      );
      expect(find.text('当前无可用线路', findRichText: true), managed ? findsOneWidget : findsNothing);
      expect(find.text('REJECT', findRichText: true), managed ? findsNothing : findsOneWidget);
    });
  }

  for (final locate in [false, true]) {
    testWidgets('GLOBAL duplicate names have one row and one confirmed pick, locate=$locate', (tester) async {
      const groups = [
        Group(name: 'GLOBAL', type: GroupType.Selector, hidden: true, now: 'Z', all: [
          Proxy(name: 'Z', type: 'ss'),
          Proxy(name: 'Z', type: 'ss', providerName: 'feed'),
        ]),
      ];
      await tester.pumpWidget(ProviderScope(overrides: [
        authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
        confirmedNodeProfile,
        groupsProvider.overrideWithValue(groups),
        selectedMapProvider.overrideWith((_) => const {'GLOBAL': 'Z'}),
        patchClashConfigProvider.overrideWithBuild((_, _) => const PatchClashConfig(mode: Mode.global)),
        proxiesTabStateProvider.overrideWith((_) => const ProxiesTabState(
          groups: groups, currentGroupName: 'GLOBAL', proxyCardType: ProxyCardType.standard,
        )),
        proxyNameProvider('GLOBAL').overrideWithValue('Z'),
        selectedProxyNameProvider('GLOBAL').overrideWithValue('Z'),
        delayProvider(proxyName: 'Z', testUrl: null).overrideWithValue(48),
      ], child: MaterialApp(home: Scaffold(body: NodesTab(
        targetGroup: locate ? 'GLOBAL' : null,
        targetNode: locate ? 'Z' : null,
        targetNonce: locate ? 1 : 0,
      )))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Z', findRichText: true), findsOneWidget);
      expect(find.text('当前线路'), findsOneWidget);
      expect(find.byIcon(Icons.check), findsOneWidget);
    });
  }

  for (final (now, saved, expected) in [
    ('', null, '自动选择'),
    ('DIRECT', null, 'DIRECT'),
    ('DIRECT', 'DIRECT', 'DIRECT'),
    // Both branches end at the same leaf. Only Core confirms the first hop.
    ('香港组', '订阅已移除的组', '香港组'),
    ('香港组', '自动选择', '香港组'),
  ]) {
    testWidgets('首页点击：GLOBAL now="$now" 手选=$saved，定位首跳 $expected', (tester) async {
      tester.view.physicalSize = const Size(390, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final groups = [
        Group(
          name: 'GLOBAL',
          type: GroupType.Selector,
          now: now,
          all: [
            const Proxy(name: 'DIRECT', type: 'Direct'),
            const Proxy(name: '自动选择', type: 'Selector'),
            for (var i = 0; i < 40; i++) Proxy(name: '节点$i', type: 'ss'),
            // Both the parent and leaf also exist as unrelated direct choices.
            const Proxy(name: '香港组', type: 'Selector'),
            const Proxy(name: '香港节点', type: 'ss'),
          ],
        ),
        const Group(name: '自动选择', type: GroupType.Selector,
          all: [Proxy(name: '香港组', type: 'Selector')]),
        const Group(name: '香港组', type: GroupType.Selector,
          all: [Proxy(name: '香港节点', type: 'ss')]),
      ];
      NodesTab? target;
      await tester.pumpWidget(ProviderScope(
        overrides: [
          authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
          confirmedNodeProfile,
          groupsProvider.overrideWithValue(groups),
          selectedMapProvider.overrideWith((_) => {'GLOBAL': ?saved}),
          patchClashConfigProvider.overrideWithBuild(
            (ref, _) => const PatchClashConfig(mode: Mode.global),
          ),
          proxiesTabStateProvider.overrideWith((ref) => ProxiesTabState(
            groups: ref.watch(currentGroupsStateProvider).value,
            currentGroupName: 'GLOBAL',
            proxyCardType: ProxyCardType.standard,
          )),
          for (final node in groups.first.all)
            delayProvider(proxyName: node.name, testUrl: null).overrideWithValue(48),
        ],
        child: MaterialApp(home: Scaffold(body: StatefulBuilder(
          builder: (_, update) => target ?? XbLineCard(
            onTapToNodes: (group, node) => update(() {
              target = NodesTab(targetGroup: group, targetNode: node, targetNonce: 1);
            }),
          ),
        ))),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text(expected == 'DIRECT' ? 'DIRECT' : '香港节点', findRichText: true));
      await tester.pumpAndSettle();
      final list = find.byType(XbNodeGroup);
      final visible = tester.widget<XbNodeGroup>(list);
      expect(visible.group.name, 'GLOBAL');
      expect(visible.scrollToNode, expected);
      expect(visible.currentNode, now.isEmpty ? isNull : now);
      final marks = now.isEmpty ? findsNothing : findsOneWidget;
      expect(find.descendant(of: list, matching: find.text('当前线路')), marks);
      expect(find.descendant(of: list, matching: find.byIcon(Icons.check)), marks);
      expect(find.descendant(of: list, matching: find.text(expected, findRichText: true)).hitTestable(),
          findsOneWidget);
    });
  }

  testWidgets('退出换号：同名分组不继承旧选择和首页滚动目标', (tester) async {
    await pumpNodes(
      tester,
      auth: AuthState.authenticated,
      tab: _multiTab(),
      targetGroup: '香港',
      targetNode: '🇭🇰 香港 BGP 02',
      targetNonce: 1,
    );
    await tester.pumpAndSettle();
    final hk = find.text('🇭🇰 香港 BGP 02', findRichText: true);
    XbNodeGroup hkGroup() => tester.widget<XbNodeGroup>(
      find.ancestor(of: hk, matching: find.byType(XbNodeGroup)),
    );
    expect(hkGroup().scrollToNode, '🇭🇰 香港 BGP 02');

    final auth = ProviderScope.containerOf(tester.element(find.byType(NodesTab)))
        .read(authStateProvider.notifier);
    auth.markUnauthenticated();
    await tester.pumpAndSettle();
    auth.startAuthenticating();
    await tester.pump();
    auth.markAuthenticated();
    await tester.pumpAndSettle();
    expect(find.text('🇯🇵 东京 IEPL 02', findRichText: true), findsOneWidget);
    expect(hk, findsNothing);
    await tester.tap(find.text('香港', findRichText: true).first);
    await tester.pumpAndSettle();
    expect(hkGroup().scrollToNode, isNull);
  });

  testWidgets('套餐已过期（仍有分组缓存）→ 清空节点 + 过期空态（不展示缓存节点）', (tester) async {
    // 用户有套餐有流量（planId+totalBytes 齐全），但 expiredAt 已过 → build() 应以过期
    // 为先：清空节点、显示「当前无可用线路」空态，而非渲染缓存的分组节点。
    final expired = XbDomainSubscription(
      email: 'a@b.com',
      uuid: 'x',
      planId: 7,
      planName: '标准套餐',
      totalBytes: 100 * 1024 * 1024 * 1024,
      usedBytes: 1024,
      expiredAt: DateTime.now().subtract(const Duration(days: 1)),
    );
    await pumpNodes(
      tester,
      auth: AuthState.authenticated,
      tab: _multiTab(),
      extraOverrides: [
        userProfileProvider.overrideWith((ref) async => expired),
      ],
    );
    await tester.pumpAndSettle();
    // 过期空态可见，缓存节点被清空。
    expect(find.text('当前无可用线路', findRichText: true), findsOneWidget);
    expect(find.text('🇯🇵 东京 IEPL 02', findRichText: true), findsNothing);
    // 顶部仍保留「刷新节点」。
    expect(find.text('刷新节点', findRichText: true), findsOneWidget);
  });

  testWidgets('首页定位后手动滚动，换选回读及新增分组都保留滚动位置', (tester) async {
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final groups = [
      Group(type: GroupType.Selector, name: '长列表', now: '节点0',
        all: List.generate(40, (i) => Proxy(name: '节点$i', type: 'ss'))),
      const Group(type: GroupType.Selector, name: '其他组', all: [Proxy(name: '其他节点', type: 'ss')]),
      const Group(type: GroupType.Selector, name: '新增组', all: [Proxy(name: '新增节点', type: 'ss')]),
    ];
    final source = StateProvider<List<Group>>((ref) => groups.take(2).toList());
    final container = ProviderContainer(overrides: [
      authStateProvider.overrideWith(() => _FakeAuth(AuthState.authenticated)),
      confirmedNodeProfile,
      userProfileProvider.overrideWith((ref) async => const XbDomainSubscription(
        email: 'fixture@example.com', uuid: 'fixture', totalBytes: 1000,
        usedBytes: 0, planId: 1)),
      groupsProvider.overrideWithBuild((ref, _) => ref.watch(source)),
      selectedMapProvider.overrideWith((_) => const {}),
      proxiesTabStateProvider.overrideWith((ref) => ProxiesTabState(
        groups: ref.watch(source), currentGroupName: '长列表', proxyCardType: ProxyCardType.standard)),
      patchClashConfigProvider.overrideWithBuild((ref, _) => const PatchClashConfig(mode: Mode.rule)),
      for (final g in groups) ...[
        selectedProxyNameProvider(g.name).overrideWithValue(null),
        proxyNameProvider(g.name).overrideWithValue(null),
        for (final node in g.all)
          delayProvider(proxyName: node.name, testUrl: null).overrideWithValue(120),
      ],
    ]);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    });
    await tester.pumpWidget(UncontrolledProviderScope(container: container,
      child: MaterialApp(theme: ThemeData(platform: TargetPlatform.android),
        home: const Scaffold(body: NodesTab(
          targetGroup: '长列表', targetNode: '节点0', targetNonce: 1,
        )))));
    await tester.pumpAndSettle();
    final scrollable = find.descendant(of: find.byType(XbNodeGroup), matching: find.byType(Scrollable));
    await tester.drag(scrollable, const Offset(0, -600));
    await tester.pumpAndSettle();
    final before = tester.state<ScrollableState>(scrollable).position.pixels;
    expect(before, greaterThan(0));
    final changed = groups.first.copyWith(now: '节点35');
    container.read(source.notifier).state = [changed, groups[1]];
    await tester.pumpAndSettle();
    expect(tester.widget<XbNodeGroup>(find.byType(XbNodeGroup)).currentNode, '节点35');
    expect(tester.state<ScrollableState>(scrollable).position.pixels, closeTo(before, 0.1));
    container.read(source.notifier).state = [changed, ...groups.skip(1)];
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scrollable).position.pixels, closeTo(before, 0.1));
    expect(tester.takeException(), isNull);
  });
}
