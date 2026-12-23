/// HomeTab 组装、账号入口与连接拦截。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart'
    show PatchClashConfig, Group, Proxy, ProxiesTabState;
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/providers.dart'
    show
        selectedMapProvider,
        groupsProvider,
        currentProfileIdProvider,
        currentProfileProvider,
        setupActionProvider,
        SetupAction,
        excludeSSIDsProvider,
        currentSSIDProvider,
        currentGroupsStateProvider;
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/models/xb_notice.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/providers/notice_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/widgets/xb_announcement.dart';
import 'package:fl_clash/xboard/widgets/xb_panel_notice.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/subscription_expiry.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import 'package:fl_clash/xboard/shell/tabs/home/home_tab.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_connect_orb.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_home_quota.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_line_card.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_speed_card.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_mode_segment.dart';
import 'package:fl_clash/xboard/shell/tabs/mine/mine_tab.dart';
import 'package:fl_clash/xboard/shell/widgets/xb_tab_refresh_indicator.dart';
import '../_net_detection_stub.dart';
import '../_fixture_delay_core.dart';
import '../_node_profile_stub.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/common/constant.dart' show renderThrottleDuration;
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/xboard/providers/home_latency_provider.dart';
import 'package:fl_clash/xboard/providers/subscription_sync_status.dart';

class _AccountApi extends Mock implements XboardService, XboardDisplayReads {}

class _Sync extends Mock implements XboardSubscriptionService {}

const _activePlan = XbDomainSubscription(
  email: 'fixture@example.invalid', uuid: 'fixture', planId: 7,
  totalBytes: 100, usedBytes: 50,
);

class _FakeAuth extends AuthStateNotifier {
  _FakeAuth(this._initial);
  final AuthState _initial;
  @override
  AuthState build() => _initial;
  @override
  String get displayCacheOwner => 'fixture-owner';
  void change(AuthState next) => state = next;
}

ProxiesTabState _tab() => const ProxiesTabState(
  groups: [
    Group(
      type: GroupType.Selector,
      hidden: false,
      name: '智能优选',
      all: [Proxy(name: '香港01', type: 'ss')],
    ),
  ],
  currentGroupName: '智能优选',
  proxyCardType: ProxyCardType.standard,
);

ProxiesTabState _emptyTab() => const ProxiesTabState(
  groups: [],
  currentGroupName: null,
  proxyCardType: ProxyCardType.standard,
);

Future<void> pumpHome(
  WidgetTester tester, {
  required AuthState auth,
  ProxiesTabState? tab,
  XbDomainSubscription? profile,
  XboardService? service,
  DateTime Function()? clock,
  void Function(String?, String?)? onTapToNodes,
  SetupAction? setup,
  bool running = false,
  bool ready = true,
  bool Function()? runningNow,
  FixtureDelayCore? delayCore,
  Future<LoginProfileKind> Function()? lookupProfile,
  String Function()? selectedNode,
  NodeReadPhase phase = NodeReadPhase.idle,
  Future<XbNoticeState> Function()? notices,
  Future<XbDomainSubscription> Function()? readAccount,
}) async {
  final sync = _Sync();
  when(() => sync.isSyncing).thenReturn(false);
  when(() => sync.loginProfileKind(any(), 2, 'fixture-owner'))
      .thenAnswer((_) async => lookupProfile == null
          ? LoginProfileKind.subscription : await lookupProfile());
  final container = ProviderContainer(
    overrides: [
      authStateProvider.overrideWith(() => _FakeAuth(auth)),
      if (notices != null) noticeStateProvider.overrideWith((_) => notices()),
      if (readAccount != null) userProfileProvider.overrideWith((_) => readAccount()),
      if (profile != null) userProfileProvider.overrideWith((_) async => profile),
      if (service != null) xboardServiceProvider.overrideWithValue(service),
      if (clock != null) expiryClockProvider.overrideWithValue(clock),
      isStartProvider.overrideWith((ref) => runningNow?.call() ?? running),
      coreHandlerProvider.overrideWithValue(CoreController.scoped(delayCore ?? FixtureDelayCore())),
      proxiesTabStateProvider.overrideWith((ref) => tab ?? _tab()),
      netDetectionOverride(),
      if (setup != null) setupActionProvider.overrideWith(() => setup),
      if (setup == null) confirmedNodeProfile,
      if (setup != null) subscriptionServiceProvider.overrideWithValue(sync),
      if (setup != null) currentProfileIdProvider.overrideWithBuild((_, _) => 2),
      excludeSSIDsProvider.overrideWithValue(const ['Office Wi-Fi']),
      groupsProvider.overrideWithValue([
        Group(
          type: GroupType.Selector,
          hidden: false,
          name: '智能优选',
          now: '香港01',
          all: [
            const Proxy(name: '香港01', type: 'ss'),
            if (selectedNode != null) const Proxy(name: '香港02', type: 'ss'),
          ],
        ),
      ]),
      selectedMapProvider.overrideWith((ref) => {'智能优选': selectedNode?.call() ?? '香港01'}),
      currentProfileProvider.overrideWith((ref) => null),
      patchClashConfigProvider.overrideWithBuild(
        (ref, _) => const PatchClashConfig(mode: Mode.rule),
      ),
    ],
  );
  addTearDown(container.dispose);
  container.read(bootstrapReadyProvider.notifier).set(ready);
  container.read(coreStatusProvider.notifier).value =
      setup != null || running || runningNow?.call() == true
          ? CoreStatus.connected : CoreStatus.disconnected;
  container.read(nodeReadPhaseProvider.notifier).set(phase);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: Scaffold(body: HomeTab(onTapToNodes: onTapToNodes))),
    ),
  );
  await tester.pump();
}

class _RecordingSetup extends SetupAction {
  final calls = <bool>[];
  @override
  void build() {}
  @override
  Future<bool> profileApplied(int profileId) async => profileId == 2;
  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    calls.add(running);
    // End at the native boundary; success followups are covered elsewhere.
    return false;
  }
}

void main() {
  testWidgets('窄屏大字：品牌名与异常操作不重叠，离线确认仅本轮有效', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpHome(tester, auth: AuthState.unauthenticated);
    final scope = ProviderScope.containerOf(tester.element(find.byType(HomeTab)), listen: false);
    final network = scope.read(interfaceUnavailableProvider.notifier);
    final orb = tester.getRect(find.byType(XbConnectOrb));
    for (var i = 0; i < 2; i++) {
      network.set(true);
      await tester.pump();
      final pill = tester.getRect(find.byType(XbStatusPill));
      expect(tester.getRect(find.text(XboardConfig.current.appName)).right, lessThan(pill.left));
      expect(pill.right, lessThanOrEqualTo(320 - 18));
      expect(pill.bottom, lessThan(orb.top));
      expect(tester.getRect(find.byType(XbConnectOrb)), orb);
      await tester.tap(find.text('知道了'));
      await tester.pump();
      expect(find.byType(XbStatusPill), findsNothing);
      network.set(false);
      await tester.pump();
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final width in [320.0, 390.0, 1100.0]) {
    testWidgets('首页异常胶囊不挤压正文，刷新后恢复公告入口 $width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var fail = false;
      var reads = 0;
      var accountFail = false;
      final feed = XbNoticeState(
        notices: [XbNotice(id: 1, title: '通知', content: '正文', createdAt: DateTime(2026), updatedAt: 1)],
        unreadIds: const {},
        userIdHash: 'fixture-owner',
      );
      await pumpHome(tester, auth: AuthState.authenticated,
          readAccount: () async {
            if (accountFail) throw StateError('offline');
            return _activePlan;
          },
          notices: () async {
            reads++;
            if (fail) throw StateError('offline');
            return feed;
          });
      await tester.pump();
      expect(find.text('查看公告'), findsOneWidget);
      final scope = ProviderScope.containerOf(tester.element(find.byType(HomeTab)), listen: false);
      final notice = tester.state(find.byType(XbNoticePill));
      List<Rect> positions() => [
        for (final type in [XbConnectOrb, XbSpeedCard, XbLineCard, XbModeSegment])
          tester.getRect(find.byType(type)),
      ];
      final normal = positions();
      scope.read(interfaceUnavailableProvider.notifier).set(true);
      await tester.pump();
      expect(positions(), normal);
      expect(find.text('网络断开'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pump();
      expect(find.text('网络断开'), findsNothing);
      scope.read(interfaceUnavailableProvider.notifier).set(false);
      fail = true;
      scope.invalidate(noticeStateProvider);
      await tester.pump();
      await tester.pump();
      expect(find.text('公告未更新'), findsOneWidget);
      expect(find.text('查看公告'), findsNothing);
      expect(positions(), normal);
      final before = reads;
      fail = false;
      await tester.tap(find.text('刷新').first);
      await tester.pump();
      await tester.pump();
      expect(reads, before + 1);
      expect(find.text('公告未更新'), findsNothing);
      expect(find.text('查看公告'), findsOneWidget);
      accountFail = true;
      scope.invalidate(userProfileProvider);
      await tester.pump();
      await tester.pump();
      expect(find.text('资料未更新'), findsOneWidget);
      expect(positions(), normal);
      accountFail = false;
      await tester.tap(find.text('资料未更新'));
      await tester.pump();
      await tester.pump();
      expect(reads, before + 1);
      final pending = Completer<bool>();
      var calls = 0;
      final race = EndpointRaceController(
        probe: (_) => ++calls <= 2 ? Future.value(false) : pending.future,
      );
      addTearDown(race.dispose);
      scope.read(injectedRaceControllerProvider.notifier).set(race);
      await race.raceApi(const [BootstrapEndpoint(url: 'https://panel.invalid')]);
      await tester.pump();
      expect(positions(), normal);
      expect(find.text('服务连接异常'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      await tester.tap(find.text('服务连接异常'));
      await tester.pump();
      expect(find.text('检测中'), findsOneWidget);
      expect(positions(), normal);
      pending.complete(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('查看公告'), findsOneWidget);
      expect(tester.state(find.byType(XbNoticePill)), same(notice));
      expect(positions(), normal);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final kind in LoginProfileKind.values) {
    testWidgets('Home only samples an applied, confirmed profile: $kind', (tester) async {
      final answer = Completer<LoginProfileKind>();
      final core = FixtureDelayCore();
      var reads = 0;
      await pumpHome(tester, auth: AuthState.authenticated, running: true,
          profile: _activePlan, setup: _RecordingSetup(), delayCore: core,
          lookupProfile: () {
            reads++;
            return answer.future;
          });
      final c = ProviderScope.containerOf(tester.element(find.byType(HomeTab)), listen: false);
      expect(core.calls, 0, reason: 'restored groups alone cannot authorize a probe');
      expect(c.read(homeLatencyProvider).attempted, isFalse);
      expect(reads, 1);
      answer.complete(kind);
      await tester.pump();
      await tester.pump();
      await tester.pump(renderThrottleDuration);
      final allowed = kind != LoginProfileKind.unconfirmed;
      expect(core.calls, allowed ? 3 : 0);
      expect(c.read(homeLatencyProvider).ms, allowed ? 48 : null);
      expect(c.read(homeLatencyProvider).attempted, allowed);
      await tester.pump(const Duration(seconds: 5));
      expect(core.calls, allowed ? 3 : 0);
      expect(reads, 1);
    });
  }

  testWidgets('手选节点三测全失败不轮询，回滚后首页自动补测原节点一次', (tester) async {
    var selected = '香港01';
    final core = FixtureDelayCore();
    await pumpHome(tester, auth: AuthState.authenticated, running: true,
        profile: _activePlan, delayCore: core, selectedNode: () => selected);
    final ref = tester.state<ConsumerState<HomeTab>>(find.byType(HomeTab)).ref;
    final c = ProviderScope.containerOf(ref.context, listen: false);
    await tester.pump(renderThrottleDuration);
    expect(core.calls, 3);

    selected = '香港02';
    c.invalidate(selectedMapProvider);
    c.read(selectedMapProvider); // Publish the optimistic choice before measuring.
    core.sample = -1;
    await c.read(xbNodesAdapterProvider).measureCurrentNodeBest(ref, explicitNode: selected);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(core.calls, 6);
    expect(c.read(homeLatencyProvider).ms, isNull);
    expect(c.read(homeLatencyProvider).attempted, isTrue);

    core.sample = 72;
    selected = '香港01';
    c.invalidate(selectedMapProvider);
    await tester.pump();
    await tester.pump();
    await tester.pump(renderThrottleDuration);
    expect(c.read(homeLatencyProvider).ms, 72);
    final url = c.read(realTestUrlProvider(null));
    expect(c.read(delayProvider(proxyName: '香港01', testUrl: url)), 72);
    expect(c.read(delayProvider(proxyName: '香港02', testUrl: url)), -1);
    await tester.pump(const Duration(seconds: 5));
    expect(core.calls, 9);
  });

  testWidgets('Home defers one sample through subscription and Core recovery', (tester) async {
    final core = FixtureDelayCore();
    await pumpHome(tester, auth: AuthState.authenticated, running: true,
        delayCore: core, phase: NodeReadPhase.loading);
    final c = ProviderScope.containerOf(tester.element(find.byType(HomeTab)), listen: false);
    expect(core.calls, 0);
    c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.refreshQueued);
    await tester.pump();
    expect(core.calls, 0);
    c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.idle);
    await tester.pump();
    expect(core.calls, 0);
    c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pump();
    await tester.pump();
    expect(core.calls, 3);
    await tester.pump(renderThrottleDuration);
    expect(core.calls, 3);
  });
  testWidgets('外部已连接、快捷开关和重连各测一轮；无重绘轮询', (tester) async {
    var running = true;
    final core = FixtureDelayCore();
    await pumpHome(tester, auth: AuthState.authenticated, runningNow: () => running, delayCore: core);
    final c = ProviderScope.containerOf(tester.element(find.byType(HomeTab)), listen: false);
    final delay = c.listen(delayProvider(proxyName: '香港01', testUrl: c.read(realTestUrlProvider(null))), (_, _) {});
    addTearDown(delay.close);
    await tester.pump();
    expect(core.calls, 3);
    expect(c.read(homeLatencyProvider).ms, 48);
    await tester.pump(const Duration(seconds: 5));
    expect(core.calls, 3);
    running = false;
    c.invalidate(isStartProvider);
    await tester.pump();
    expect(c.read(homeLatencyProvider).ms, isNull);
    running = true;
    c.invalidate(isStartProvider);
    await tester.pump();
    await tester.pump();
    expect(core.calls, 6);
    c.read(coreStatusProvider.notifier).value = CoreStatus.connecting;
    await tester.pump();
    core.sample = 72;
    c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pump();
    await tester.pump();
    expect(core.calls, 9);
    await tester.pump(renderThrottleDuration);
    expect(delay.read(), 72);
    expect(core.calls, 9);
  });
  testWidgets('移动首页准备阶段不显示可操作的游客登录邀请', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpHome(tester, auth: AuthState.unauthenticated, ready: false);
    expect(find.text('正在准备服务，请稍候…'), findsOneWidget);
    expect(find.text('登录账号'), findsNothing);
    expect(tester.widget<XbHomeQuota>(find.byType(XbHomeQuota)).preparing, isTrue);
    expect(tester.widget<XbConnectOrb>(find.byType(XbConnectOrb)).showLock, isFalse);
    final container = ProviderScope.containerOf(tester.element(find.byType(HomeTab)), listen: false);
    container.read(bootstrapReadyProvider.notifier).set(true);
    await tester.pump();
    expect(find.text('登录账号'), findsOneWidget);
    expect(find.text('正在准备服务，请稍候…'), findsNothing);
  });

  for (final brand in ['brand_a', 'brand_b']) {
    for (final width in [450.0, 1200.0]) {
      for (final scenario in [
        'logout',
        'login',
        'login-empty',
        'paused-logout',
      ]) {
        testWidgets('$brand width=$width latest auth without repaint $scenario', (
          tester,
        ) async {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          XboardConfig.bind(
            XboardConfig(
              subscribeUserAgent: 'test',
              devApiEndpoint: 'https://api.example.invalid',
              devSubscriptionEndpoint: 'https://sub.example.invalid',
              debug: false,
              kIsTest: true,
              flavorId: brand,
              formA: true,
            ),
          );
          addTearDown(XboardConfig.resetForTest);
          final loggingIn = scenario.startsWith('login');
          final setup = _RecordingSetup();
          await pumpHome(
            tester,
            auth: loggingIn
                ? AuthState.unauthenticated
                : AuthState.authenticated,
            tab: scenario == 'login-empty' ? _emptyTab() : null,
            setup: setup,
            running: scenario == 'paused-logout',
          );
          final c = ProviderScope.containerOf(
            tester.element(find.byType(HomeTab)),
            listen: false,
          );
          if (scenario == 'paused-logout') {
            c.read(currentSSIDProvider.notifier).value = 'Office Wi-Fi';
            await tester.pump();
            expect(find.text('已暂停'), findsOneWidget);
          }
          final latest = loggingIn
              ? AuthState.authenticated
              : AuthState.unauthenticated;
          (c.read(authStateProvider.notifier) as _FakeAuth).change(latest);
          expect(c.read(authStateProvider), latest);
          // Do not pump: exercise the callback installed by the old HomeTab frame.
          await tester.tap(find.byType(XbConnectOrb));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          expect(setup.calls, switch (scenario) {
            'login' => [true],
            'paused-logout' => [false],
            _ => <bool>[],
          });
          expect(
            find.text('请先登录账号后再连接'),
            scenario == 'logout' ? findsOneWidget : findsNothing,
          );
          if (scenario == 'login-empty') {
            expect(find.text('暂未获取可用线路，请检查网络并刷新节点'), findsNothing);
            expect(find.text('去节点页刷新，或查看套餐', findRichText: true), findsOneWidget);
            expect(find.text('连接后自动优选', findRichText: true), findsNothing);
          }
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpWidget(const SizedBox.shrink());
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  for (final brand in ['brand_a', 'brand_b']) {
    testWidgets(
      '$brand native direct request leaves mounted home in real smart mode',
      (tester) async {
        XboardConfig.bind(
          XboardConfig(
            subscribeUserAgent: 'test',
            devApiEndpoint: 'https://api.example.invalid',
            devSubscriptionEndpoint: 'https://sub.example.invalid',
            debug: false,
            kIsTest: true,
            flavorId: brand,
            formA: true,
          ),
        );
        addTearDown(XboardConfig.resetForTest);
        await pumpHome(tester, auth: AuthState.authenticated);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(HomeTab)),
          listen: false,
        );
        final originalState = tester.state(find.byType(HomeTab));
        container.read(setupActionProvider.notifier).changeMode(Mode.direct);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(tester.state(find.byType(HomeTab)), same(originalState));
        expect(container.read(patchClashConfigProvider).mode, Mode.rule);
        expect(container.read(currentGroupsStateProvider).value, isNotEmpty);
        final scheme = Theme.of(
          tester.element(find.byType(XbModeSegment)),
        ).colorScheme;
        expect(
          tester.widget<Text>(find.text('智能')).style!.color,
          scheme.primary,
        );
        expect(find.textContaining('模式状态异常'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('移动游客：登录入口在连接球与速率之间，套餐在速率下方', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpHome(tester, auth: AuthState.unauthenticated);
    expect(tester.widget<XbHomeQuota>(find.byType(XbHomeQuota)).guest, isTrue);
    final login = tester.getRect(find.text('登录账号'));
    final speed = tester.getRect(find.byType(XbSpeedCard));
    expect(login.top, greaterThan(tester.getRect(find.byType(XbConnectOrb)).bottom));
    expect(login.bottom, lessThan(speed.top));
    expect(tester.getRect(find.text('查看套餐')).top, greaterThan(speed.bottom));
    expect(find.byType(XbConnectOrb), findsOneWidget);
    expect(find.byType(XbSpeedCard), findsOneWidget);
    expect(find.byType(XbModeSegment), findsOneWidget);
  });

  testWidgets('游客态：显示 MyClient 标题 + 不显示线路卡（原型对齐）', (tester) async {
    await pumpHome(tester, auth: AuthState.unauthenticated);
    expect(find.text('MyClient'), findsOneWidget);
    // 原型 guest 态无当前线路卡（curnode 仅 auth）。
    expect(find.byType(XbLineCard), findsNothing);
    // 游客说明行。
    expect(find.text('登录后同步线路'), findsOneWidget);
    expect(find.text('无需登录即可浏览'), findsOneWidget);
  });

  testWidgets('移动已登录：双胶囊位于连接球与速度卡之间，显示线路卡', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpHome(tester, auth: AuthState.authenticated);
    expect(find.text('登录账号'), findsNothing);
    expect(find.text('查看套餐'), findsNothing);
    final volume = tester.getRect(find.byKey(const ValueKey('home-volume')));
    final expiry = tester.getRect(find.byKey(const ValueKey('home-expiry')));
    expect(volume.right, lessThan(expiry.left));
    expect(volume.center.dy, expiry.center.dy);
    expect(volume.top, greaterThan(tester.getRect(find.byType(XbConnectOrb)).bottom));
    expect(volume.bottom, lessThan(tester.getRect(find.byType(XbSpeedCard)).top));
    expect(find.byType(XbConnectOrb), findsOneWidget);
    expect(find.byType(XbLineCard), findsOneWidget);
  });

  group('连接拦截', () {
    for (final (name, type, usable) in [
      ('REJECT-DROP', 'RejectDrop', false),
      ('PASS-RULE', 'PassRule', false),
      ('REJECT-DROP', 'Reject', false),
      ('PASS-RULE', 'Reject', false),
      ('REJECT-DROP', 'ss', true),
      ('PASS-RULE', 'Vmess', true),
    ]) {
      testWidgets('仅有 $name ($type) 时按实际代理类型判断线路', (tester) async {
        final setup = _RecordingSetup();
        await pumpHome(
          tester,
          auth: AuthState.authenticated,
          setup: setup,
          profile: _activePlan,
          tab: _tab().copyWith(groups: [
            Group(type: GroupType.Selector, name: '智能优选', all: [
              Proxy(name: name, type: type),
            ]),
          ]),
        );
        await tester.tap(find.byType(XbConnectOrb));
        await tester.pump();
        expect(setup.calls, usable ? [true] : <bool>[]);
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }

    for (final width in [390.0, 1280.0]) {
      for (final scenario in [
        '过期', '用尽', '无套餐', '缺套餐编号', '零总额', '刷新后到期',
        '有效', '续费成功', '服务端仍拒绝', '换号',
      ]) {
        testWidgets('我的刷新后回到首页：$scenario width=$width', (tester) async {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final setup = _RecordingSetup();
          final api = _AccountApi();
          var now = DateTime(2026);
          final deadline = now.add(const Duration(hours: 1));
          final first = switch (scenario) {
            '有效' => _activePlan,
            '用尽' => _activePlan.copyWith(usedBytes: 100),
            '无套餐' => _activePlan.copyWith(planId: null, totalBytes: 0, usedBytes: 0),
            '缺套餐编号' => _activePlan.copyWith(planId: null),
            '零总额' => _activePlan.copyWith(totalBytes: 0, usedBytes: 0),
            '刷新后到期' => _activePlan.copyWith(expiredAt: deadline),
            _ => _activePlan.copyWith(expiredAt: DateTime(2000)),
          };
          final renewed = scenario == '续费成功' || scenario == '服务端仍拒绝';
          var reads = 0;
          when(api.getCommissionRate).thenAnswer((_) async => const XbSuccess(10));
          when(api.getDisplaySubscription).thenAnswer((_) async {
            if (++reads == 1) return XbSuccess(first);
            if (renewed) return const XbSuccess(_activePlan);
            return const XbFailure(XbNetwork(XbNetworkKind.unknown, 'fixture'));
          });
          await pumpHome(tester, auth: AuthState.authenticated, setup: setup,
              service: api, clock: () => now);
          final c = ProviderScope.containerOf(tester.element(find.byType(HomeTab)), listen: false);
          expect(c.read(userProfileProvider).requireValue, first);
          final auth = c.read(authStateProvider.notifier);
          if (scenario == '服务端仍拒绝') {
            c.read(subscriptionSyncStatusProvider.notifier).publish(
              XbSyncOutcome.trafficExhausted, auth.sessionRevision,
            );
          }
          Future<void> switchTo(Widget tab) async {
            await tester.pumpWidget(UncontrolledProviderScope(
              container: c, child: MaterialApp(home: Scaffold(body: tab)),
            ));
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 500));
          }

          await switchTo(const MineTab());
          await tester.widget<XbTabRefreshIndicator>(find.byType(XbTabRefreshIndicator)).onRefresh();
          await tester.pump();
          expect(reads, 2);
          expect(c.read(userProfileProvider).hasError, !renewed);
          if (scenario == '刷新后到期') now = deadline;
          if (scenario == '换号') {
            auth.markUnauthenticated();
            await tester.pump();
            c.invalidate(userProfileProvider);
            auth.markAuthenticated();
          }
          await switchTo(const HomeTab());
          await tester.tap(find.byType(XbConnectOrb));
          await tester.pump();
          final allowed = ['有效', '续费成功', '换号'].contains(scenario);
          expect(setup.calls, allowed ? [true] : <bool>[]);
          if (first.hasNoPlan) {
            expect(find.text('暂无可用套餐，去节点页查看'), findsOneWidget);
          }
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }

      for (final server in [false, true]) {
        testWidgets('流量用尽不再提示保护，保留主动断开 server=$server width=$width', (tester) async {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final setup = _RecordingSetup();
          await pumpHome(tester, auth: AuthState.authenticated, setup: setup,
              running: true, profile: server ? _activePlan : _activePlan.copyWith(usedBytes: 100));
          if (server) {
            expect(find.text('数据已加密保护'), findsOneWidget);
            final c = ProviderScope.containerOf(tester.element(find.byType(HomeTab)), listen: false);
            c.read(subscriptionSyncStatusProvider.notifier).publish(
              XbSyncOutcome.trafficExhausted, c.read(authStateProvider.notifier).sessionRevision,
            );
            await tester.pump();
          }
          expect(find.text('已连接'), findsOneWidget);
          expect(find.text('数据已加密保护'), findsNothing);
          expect(find.descendant(
            of: find.byType(XbConnectOrb),
            matching: find.text(width == 390 ? '流量已用尽' : '流量已用尽，连接尚未断开'),
          ), findsOneWidget);
          expect(setup.calls, isEmpty);
          await tester.tap(find.byType(XbConnectOrb));
          await tester.pump();
          expect(setup.calls, [false]);
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }

      for (final scenario in ['过期', '过期断开', '服务端过期', '空分组']) {
        testWidgets('线路门槛 $scenario width=$width', (tester) async {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final setup = _RecordingSetup();
          final running = scenario == '过期断开';
          await pumpHome(
            tester,
            auth: AuthState.authenticated,
            setup: setup,
            running: running,
            tab: scenario == '空分组'
                ? _tab().copyWith(groups: const [
                    Group(type: GroupType.Selector, name: '智能优选', all: []),
                  ])
                : null,
            profile: XbDomainSubscription(
              email: 'fixture@example.invalid',
              uuid: 'fixture',
              planId: 7,
              totalBytes: 100,
              usedBytes: 50,
              expiredAt: scenario.startsWith('过期') ? DateTime(2000) : null,
            ),
          );
          if (scenario == '服务端过期') {
            final c = ProviderScope.containerOf(
              tester.element(find.byType(HomeTab)), listen: false,
            );
            c.read(subscriptionSyncStatusProvider.notifier).publish(
              XbSyncOutcome.subscriptionExpired,
              c.read(authStateProvider.notifier).sessionRevision,
            );
            // Tap before the next frame to exercise the live guard.
          }
          await tester.tap(find.byType(XbConnectOrb));
          await tester.pump();
          expect(setup.calls, running ? [false] : <bool>[]);
          if (!running) {
            expect(find.descendant(
              of: find.byType(XbLineCard),
              matching: find.text('暂无可用线路', findRichText: true),
            ), findsOneWidget);
            if (scenario == '空分组') {
              expect(find.descendant(
                of: find.byType(XbConnectOrb),
                matching: find.text('暂无可用线路'),
              ), findsOneWidget);
              expect(find.text('点击连接'), findsNothing);
            }
            expect(find.text(scenario == '空分组'
                ? '去节点页刷新，或查看套餐' : '套餐到期，续费后可用'), findsOneWidget);
          }
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpWidget(const SizedBox.shrink());
        });
      }
    }

    testWidgets('有效分组不绕过本轮账号复核，确认新资料后恢复启动', (tester) async {
      const current = XbDomainSubscription(
        email: 'fixture@example.invalid', uuid: 'fixture', planId: 7,
        totalBytes: 100, usedBytes: 50,
      );
      final setup = _RecordingSetup();
      await pumpHome(tester, auth: AuthState.authenticated, setup: setup, profile: current);
      final c = ProviderScope.containerOf(tester.element(find.byType(HomeTab)));
      final hold = c.read(nodeProfileHoldProvider.notifier);
      hold.acceptFresh(c.read(authStateProvider.notifier).sessionRevision, current.copyWith(usedBytes: 100));
      await tester.tap(find.byType(XbConnectOrb));
      await tester.pump();
      expect(setup.calls, isEmpty);
      expect(find.text('流量已用尽，去节点页查看'), findsOneWidget);
      hold.acceptFresh(c.read(authStateProvider.notifier).sessionRevision, current);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('流量已用尽，去节点页查看'), findsNothing);
      await tester.tap(find.byType(XbConnectOrb));
      await tester.pump();
      expect(setup.calls, [true]);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('桌面无线路整卡：标题、边距与内行各导航一次', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final taps = <(String?, String?)>[];
      await pumpHome(
        tester,
        auth: AuthState.authenticated,
        tab: _emptyTab(),
        setup: _RecordingSetup(),
        onTapToNodes: (group, node) => taps.add((group, node)),
      );
      await tester.tap(find.byType(XbConnectOrb));
      await tester.pump();
      final title = find.text('当前线路');
      await tester.tap(title);
      await tester.tapAt(tester.getTopLeft(title) - const Offset(4, 4));
      await tester.tap(find.text('去节点页刷新，或查看套餐'));
      expect(taps, List.filled(3, (null, null)));
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('游客点连接 → 拦截 + 居中提示「请先登录」，不连接', (tester) async {
      await pumpHome(tester, auth: AuthState.unauthenticated);
      await tester.tap(find.byType(XbConnectOrb));
      await tester.pump(); // 触发 toast 插入 overlay
      await tester.pump(const Duration(milliseconds: 250)); // 淡入
      expect(find.text('请先登录账号后再连接'), findsOneWidget);
      // 走完 3s 停留 + 淡出，清理 timer（避免 pending timer 报错）。
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('已登录 + 无可用线路点连接 → 仅在线路卡内提示', (tester) async {
      await pumpHome(tester, auth: AuthState.authenticated, tab: _emptyTab());
      await tester.tap(find.byType(XbConnectOrb));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('暂未获取可用线路，请检查网络并刷新节点'), findsNothing);
      expect(find.text('去节点页刷新，或查看套餐'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });
  });
}
