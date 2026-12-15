import 'dart:async';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/services/xboard_lifecycle_observer.dart';

import 'package:fl_clash/xboard/models/plan_item.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/pages/plan_detail_page.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/catalog_read_cache.dart';
import 'package:fl_clash/xboard/providers/network_recovery_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/widgets/xb_plan_notice_card.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbSelectableOption;
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/guest_catalog.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/shell/tabs/shop/shop_tab.dart';
import 'package:fl_clash/xboard/shell/tabs/shop/xb_shop_navigation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Auth extends AuthStateNotifier {
  _Auth(this.initial);
  final AuthState initial;

  @override
  AuthState build() => initial;

  void leave() => state = AuthState.unauthenticated;
}

class _Service extends Mock
    implements XboardService, XboardGuestCatalogControl {}

const _plans = [
  PlanItem(
    id: 4,
    name: '可续订套餐',
    transferEnableGb: 180,
    description: '<p>一</p><p>二</p><p>三</p><p>📶 第四条完整显示</p>',
    prices: [
      PricePlan(period: XbPlanPeriod.resetTraffic, amountYuan: 8),
      PricePlan(period: XbPlanPeriod.monthly, amountYuan: 25.01),
      PricePlan(period: XbPlanPeriod.yearly, amountYuan: 270.89),
    ],
  ),
  PlanItem(
    id: 9,
    name: '不限时套餐',
    transferEnableGb: 400,
    prices: [PricePlan(period: XbPlanPeriod.onetime, amountYuan: 359)],
  ),
];

XbDomainSubscription _profile({int? planId = 4, bool expired = false}) =>
    XbDomainSubscription(
      email: 'shop@example.invalid',
      uuid: 'shop-fixture',
      // A zero quota must not mask a real, valid plan ID.
      totalBytes: 0,
      usedBytes: 0,
      planId: planId,
      planName: '可续订套餐',
      expiredAt: expired
          ? DateTime.now().subtract(const Duration(days: 1))
          : null,
    );

ProviderContainer _container(
  _Service service, {
  required Future<XbDomainSubscription> Function() profile,
  AuthState auth = AuthState.authenticated,
  CatalogReadCache? cache,
}) {
  final container = ProviderContainer(
    overrides: [
      authStateProvider.overrideWith(() => _Auth(auth)),
      userProfileProvider.overrideWith((_) => profile()),
      xboardServiceProvider.overrideWithValue(service),
      if (cache != null) shopReadCacheProvider.overrideWithValue(cache),
    ],
  );
  container.read(bootstrapReadyProvider.notifier).set(true);
  addTearDown(container.dispose);
  return container;
}

Widget _app(
  ProviderContainer container, {
  bool mobile = true,
  XbShopIntent? intent,
  ValueChanged<XbShopIntent>? onHandled,
  VoidCallback? onLogin,
}) => UncontrolledProviderScope(
  container: container,
  child: MaterialApp(
    home: Scaffold(
      body: ShopTab(
        active: true,
        mobile: mobile,
        intent: intent,
        onIntentHandled: onHandled,
        onTapLogin: onLogin ?? () {},
      ),
    ),
  ),
);

Finder _text(String text) => find.text(text, findRichText: true);

Future<void> _tap(WidgetTester tester, String label) async {
  final target = _text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void _noWrites(_Service service) {
  verifyNever(
    () => service.createOrder(any(), any(), couponCode: any(named: 'couponCode')),
  );
}

void main() {
  setUpAll(() => registerFallbackValue(XbPlanPeriod.monthly));

  testWidgets('shop re-entry reuses price for 24 hours; pull refresh bypasses it', (t) async {
    var now = Duration.zero, calls = 0;
    final service = _Service();
    when(service.getPlans).thenAnswer((_) async { calls++; return const XbSuccess(_plans); });
    final c = ProviderContainer(overrides: [
      shopReadCacheProvider.overrideWithValue(CatalogReadCache(() => now)),
      authStateProvider.overrideWith(() => _Auth(AuthState.authenticated)),
      xboardServiceProvider.overrideWithValue(service),
      userProfileProvider.overrideWith((_) async => _profile()),
    ]);
    addTearDown(c.dispose);
    c.read(bootstrapReadyProvider.notifier).set(true);
    Future<void> reopen() async {
      await t.pumpWidget(const SizedBox()); await t.pump();
      await t.pumpWidget(_app(c)); await t.pumpAndSettle();
    }
    await reopen(); expect(calls, 1);
    now = const Duration(hours: 23, minutes: 59, seconds: 59);
    await reopen(); expect(calls, 1);
    now = const Duration(hours: 24);
    await reopen(); expect(calls, 2);
    final refresh = t.widget<RefreshIndicator>(find.byType(RefreshIndicator)).onRefresh();
    await t.pumpAndSettle(); await refresh;
    expect(calls, 3);
  });
  for (final auth in [AuthState.authenticated, AuthState.unauthenticated]) {
    testWidgets('$auth pull refresh replaces a cached empty shop before expiry', (t) async {
      final service = _Service();
      final user = auth == AuthState.authenticated;
      var reads = 0;
      when(user ? service.getPlans : service.getGuestCatalog).thenAnswer(
        (_) async => ++reads == 1 ? const XbSuccess(<PlanItem>[]) : const XbSuccess(_plans),
      );
      final c = _container(service, auth: auth, profile: () async => _profile(),
          cache: CatalogReadCache(() => Duration.zero));
      Future<void> reopen() async {
        await t.pumpWidget(const SizedBox());
        await t.pump();
        await t.pumpWidget(_app(c));
        await t.pumpAndSettle();
      }

      await reopen();
      await reopen();
      expect(reads, 1);
      expect(_text('暂无可购买套餐'), findsOneWidget);
      expect(find.byType(XbPlanNoticeCard), findsNothing);
      await t.drag(_text('暂无可购买套餐'), const Offset(0, 360));
      await t.pumpAndSettle();
      expect(reads, 2);
      expect(_text('暂无可购买套餐'), findsNothing);
      expect(_text(user ? '续费 可续订套餐' : '购买 可续订套餐'), findsOneWidget);
      await reopen();
      expect(_text('可续订套餐'), findsOneWidget);
      expect(reads, 2);
      verifyNever(user ? service.getGuestCatalog : service.getPlans);
      _noWrites(service);
    });

    testWidgets('$auth empty shop blocks offline refresh and retries a failed desktop refresh once', (t) async {
      final service = _Service();
      final pending = Completer<XbResult<List<PlanItem>>>();
      var reads = 0, profiles = 0;
      when(auth == AuthState.authenticated ? service.getPlans : service.getGuestCatalog)
          .thenAnswer((_) async {
        if (++reads == 1) return const XbSuccess(<PlanItem>[]);
        if (reads == 2) return pending.future;
        return const XbSuccess(_plans);
      });
      final c = _container(service, auth: auth, profile: () async {
        profiles++;
        return _profile();
      });
      await t.pumpWidget(_app(c, mobile: false));
      await t.pumpAndSettle();
      expect(_text('暂无可购买套餐'), findsOneWidget);

      final network = c.read(interfaceUnavailableProvider.notifier);
      final card = find.byType(XbPlanNoticeCard);
      network.set(true);
      await t.pumpAndSettle();
      expect(_text('暂无可购买套餐'), findsNothing);
      expect(t.widget<XbPlanNoticeCard>(card).title, '商店未同步');
      expect(t.widget<XbPlanNoticeCard>(card).onTap, isNull);
      await t.widget<RefreshIndicator>(find.byType(RefreshIndicator)).onRefresh();
      network.set(false);
      await t.pumpAndSettle();
      expect(reads, 1);
      expect(card, findsNothing);
      await t.tap(_text('刷新'));
      await t.tap(_text('刷新'));
      await t.pump();
      expect(reads, 2);
      pending.complete(const XbFailure(XbNetwork(XbNetworkKind.timeout, 'fixture')));
      await t.pumpAndSettle();
      expect(t.widget<XbPlanNoticeCard>(card).title, '价格同步失败');
      expect(find.textContaining('上次目录没有可购买套餐'), findsOneWidget);
      expect(_text('暂无可购买套餐'), findsNothing);
      await _tap(t, '刷新');
      expect(card, findsNothing);
      expect(_text('可续订套餐'), findsOneWidget);
      expect(reads, 3);
      expect(profiles, auth == AuthState.authenticated ? 1 : 0);
      _noWrites(service);
    });

    testWidgets('foreground restore keeps $auth shop prices across panel mirrors only', (t) async {
      SharedPreferences.setMockInitialValues({});
      final mobile = ThemeData().platform == TargetPlatform.android;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = mobile ? const Size(390, 844) : const Size(1280, 800);
      addTearDown(t.view.reset);
      final service = _Service();
      var reads = 0;
      final otherPanel = Completer<XbResult<List<PlanItem>>>();
      Future<XbResult<List<PlanItem>>> load() async =>
          ++reads == 1 ? const XbSuccess(_plans) : await otherPanel.future;
      when(service.getPlans).thenAnswer((_) => load());
      when(service.getGuestCatalog).thenAnswer((_) => load());
      final c = _container(service, auth: auth, profile: () async => _profile());
      const a = 'https://a.example.invalid', b = 'https://b.example.invalid';
      var winner = a;
      final race = EndpointRaceController(probe: (url) async => url == winner,
          onApiSwitch: (url) => c.read(apiEndpointProvider.notifier).set(url));
      addTearDown(race.dispose);
      c.read(injectedRaceControllerProvider.notifier).set(race);
      await race.raceApi(const [BootstrapEndpoint(url: a), BootstrapEndpoint(url: b)]);
      final observer = XboardLifecycleObserver(raceController: race,
          isWindowsOverride: !mobile, isMobileOverride: mobile)..attach();
      addTearDown(observer.dispose);
      await t.pumpWidget(_app(c, mobile: mobile));
      await t.pumpAndSettle();
      winner = b;
      for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden,
        if (mobile) ...[AppLifecycleState.paused, AppLifecycleState.hidden],
        AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        t.binding.handleAppLifecycleStateChanged(state);
        await t.pump();
      }
      await t.pump();
      expect(c.read(apiEndpointProvider), b);
      expect(reads, 1);
      expect(_text('可续订套餐'), findsOneWidget);
      c.read(apiEndpointProvider.notifier).set('https://another-panel.example.invalid');
      await t.pump();
      expect(reads, 2);
      expect(_text('可续订套餐'), findsNothing);
      otherPanel.complete(const XbSuccess([]));
      await t.pumpAndSettle();
    }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.android}));
  }

  testWidgets('首次读价显示骨架，资料晚到时保留套餐并显示进度条', (t) async {
    final service = _Service();
    final prices = Completer<XbResult<List<PlanItem>>>();
    final profile = Completer<XbDomainSubscription>();
    when(service.getPlans).thenAnswer((_) => prices.future);
    final c = _container(service, profile: () => profile.future);
    await t.pumpWidget(_app(c));
    await t.pump();
    final skeleton = find.byKey(const ValueKey('shop-placeholder-0'));
    expect(skeleton, findsOneWidget);
    final placeholder = t.getRect(skeleton);
    expect(_text('正在读取套餐价格…'), findsNothing);
    prices.complete(const XbSuccess(_plans));
    await t.pump();
    await t.pump();
    expect(skeleton, findsNothing);
    final actual = t.getRect(find.byKey(const ValueKey(4)));
    expect(actual.left, placeholder.left);
    expect(actual.width, placeholder.width);
    expect(find.byKey(const ValueKey('shop-plan-title-4')), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    profile.complete(_profile());
    await t.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(t.getRect(find.byKey(const ValueKey(4))).topLeft, placeholder.topLeft);
  });
  for (final scenario in ['price', 'profile', 'both']) {
    testWidgets('one refresh strip for $scenario, retries only failed sources', (t) async {
      final service = _Service();
      final nextCatalog = Completer<XbResult<List<PlanItem>>>();
      final nextProfile = Completer<XbDomainSubscription>();
      var prices = 0, profiles = 0;
      const error = XbNetwork(XbNetworkKind.timeout, 'fixture');
      when(service.getPlans).thenAnswer((_) async {
        if (++prices == 1) return scenario == 'profile' ? const XbSuccess(_plans) : const XbFailure(error);
        return nextCatalog.future;
      });
      final c = _container(service, profile: () async {
        if (++profiles == 1) {
          if (scenario != 'price') throw error;
          return _profile();
        }
        return nextProfile.future;
      });
      await t.pumpWidget(_app(c));
      await t.pumpAndSettle();
      final card = find.byType(XbPlanNoticeCard);
      expect(card, findsOneWidget);
      final notice = t.widget<XbPlanNoticeCard>(card);
      expect(notice.urgent, isFalse);
      expect(notice.icon, Icons.access_time);
      final source = {'price':'价格','profile':'套餐资料','both':'价格和套餐资料'}[scenario];
      expect(notice.title, '$source同步失败');
      c.read(interfaceUnavailableProvider.notifier).set(true);
      await t.pump();
      expect(t.widget<XbPlanNoticeCard>(card).onTap, isNull);
      c.read(interfaceUnavailableProvider.notifier).set(false);
      await t.pump();
      final refresh = t.widget<XbPlanNoticeCard>(card).onTap!;
      refresh(); refresh();
      await t.pump();
      expect(t.widget<XbPlanNoticeCard>(card).actionLabel, '正在刷新…');
      expect(t.widget<XbPlanNoticeCard>(card).onTap, isNull);
      expect(find.descendant(of: card, matching: find.byType(CircularProgressIndicator)), findsNothing);
      expect(prices, scenario == 'profile' ? 1 : 2);
      expect(profiles, scenario == 'price' ? 1 : 2);
      nextCatalog.complete(const XbSuccess(_plans));
      nextProfile.complete(_profile());
      await t.pumpAndSettle();
      expect(card, findsNothing);
      expect(_text('续费 可续订套餐'), findsOneWidget);
      _noWrites(service);
    });
  }
  for (final empty in [true, false]) {
    testWidgets('failed guest refresh preserves ${empty ? "empty" : "nonempty"} snapshot read-only', (t) async {
      final s = _Service();
      var reads = 0;
      when(s.getGuestCatalog).thenAnswer((_) async => ++reads == 1 ? XbSuccess(empty ? <PlanItem>[] : _plans) :
          const XbFailure(XbNetwork(XbNetworkKind.timeout, 'fixture')));
      final c = _container(s, auth: AuthState.unauthenticated, profile: () async => _profile());
      await t.pumpWidget(_app(c));
      await t.pumpAndSettle();
      c.invalidate(shopReadCacheProvider);
      await t.pumpAndSettle();
      expect(find.byType(XbPlanNoticeCard), findsOneWidget);
      expect(find.textContaining(empty ? '上次目录没有可购买套餐' : '当前显示上次价格'), findsOneWidget);
      if (!empty) {
        final button = find.ancestor(of: _text('购买 可续订套餐'), matching: find.byType(OutlinedButton));
        expect(t.widget<OutlinedButton>(button).onPressed, isNull);
      }
      expect(reads, 2);
      _noWrites(s);
    });
  }
  for (final mode in ['default', 'manual', 'no-year', 'invalid-year', 'manual-before-profile']) {
    testWidgets('switch target period/price and checkout agree: $mode', (t) async {
      final s = _Service();
      final profile = Completer<XbDomainSubscription>();
      when(s.getPlans).thenAnswer((_) async => XbSuccess([_plans.first.copyWith(prices: [
        const PricePlan(period: XbPlanPeriod.monthly, amountYuan: 25.01),
        if (mode != 'no-year') PricePlan(period: XbPlanPeriod.yearly, amountYuan: mode == 'invalid-year' ? 12.123 : 270.89),
      ])]));
      final c = _container(s, profile: () => profile.future);
      if (mode != 'manual-before-profile') profile.complete(_profile(planId: 8));
      await t.pumpWidget(_app(c));
      await t.pump();
      await t.pump();
      if (mode.startsWith('manual')) {
        await t.ensureVisible(_text('月付'));
        await t.tap(_text('月付'));
        await t.pump();
        if (!profile.isCompleted) profile.complete(_profile(planId: 8));
        await t.pumpAndSettle();
      }
      final annual = mode == 'default';
      final period = annual ? XbPlanPeriod.yearly : XbPlanPeriod.monthly;
      expect(t.widget<Semantics>(find.byKey(const ValueKey(('shop-period', 4, XbPlanPeriod.monthly)))).properties.selected, isTrue);
      expect(_text('¥25.01  / 月'), findsOneWidget);
      await _tap(t, '购买 可续订套餐');
      await _tap(t, '确认更换');
      expect(t.widget<PlanDetailPage>(find.byType(PlanDetailPage)).initialPeriod, period);
      final selected = find.byWidgetPredicate((w) => w is XbSelectableOption && w.selected);
      expect(find.descendant(of: selected, matching: find.text(annual ? '年付' : '月付')), findsOneWidget);
      _noWrites(s);
    });
  }

  for (final auth in [AuthState.authenticated, AuthState.unauthenticated]) {
    testWidgets('visible $auth shop refreshes prices expired offline only on verified recovery', (t) async {
      var now = Duration.zero;
      var reads = 0;
      final service = _Service();
      final next = Completer<XbResult<List<PlanItem>>>();
      Future<XbResult<List<PlanItem>>> fetch() async =>
          ++reads == 1 ? const XbSuccess(_plans) : await next.future;
      when(service.getPlans).thenAnswer((_) => fetch());
      when(service.getGuestCatalog).thenAnswer((_) => fetch());
      final c = ProviderContainer(overrides: [
        shopReadCacheProvider.overrideWithValue(CatalogReadCache(() => now)),
        authStateProvider.overrideWith(() => _Auth(auth)),
        xboardServiceProvider.overrideWithValue(service),
        userProfileProvider.overrideWith((_) async => _profile()),
        isOfflineProvider.overrideWithValue(false),
      ]);
      addTearDown(c.dispose);
      c.read(bootstrapReadyProvider.notifier).set(true);
      await t.pumpWidget(_app(c));
      await t.pumpAndSettle();
      expect(_text('可续订套餐'), findsOneWidget);
      final network = c.read(interfaceUnavailableProvider.notifier);
      final recovery = c.read(networkRecoveryProvider.notifier);
      network.set(true);
      await t.pump();
      now = const Duration(hours: 23, minutes: 59, seconds: 59);
      network.set(false);
      recovery.publish();
      await t.pumpAndSettle();
      expect(reads, 1, reason: 'fresh recovery must not renew the TTL');

      network.set(true);
      now = const Duration(hours: 24);
      await t.pump();
      expect(_text('商店未同步'), findsOneWidget);
      network.set(false);
      await t.pump();
      expect(reads, 1, reason: 'interface availability alone is not verification');
      recovery.publish();
      await t.pump();
      await t.pump();
      expect(reads, 2);
      expect(_text('可续订套餐'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      recovery.publish();
      await t.pump();
      expect(reads, 2);
      next.complete(XbSuccess([_plans.last]));
      await t.pumpAndSettle();
      expect(_text('可续订套餐'), findsNothing);
      expect(_text('不限时套餐'), findsOneWidget);
      expect(reads, 2);
      _noWrites(service);
    });

    testWidgets('visible $auth shop retries failed catalog only, without order writes', (t) async {
      final service = _Service();
      int reads = 0;
      Future<XbResult<List<PlanItem>>> fetch() async => ++reads == 1
          ? const XbFailure(XbNetwork(XbNetworkKind.timeout, 'fixture'))
          : const XbSuccess(_plans);
      when(service.getPlans).thenAnswer((_) => fetch());
      when(service.getGuestCatalog).thenAnswer((_) => fetch());
      final c = _container(service, auth: auth, profile: () async => _profile());
      await t.pumpWidget(_app(c));
      await t.pumpAndSettle();
      expect(reads, 1);
      c.read(networkRecoveryProvider.notifier).publish();
      await t.pumpAndSettle();
      expect(_text('可续订套餐'), findsOneWidget);
      c.read(networkRecoveryProvider.notifier).publish();
      expect(reads, 2);
      _noWrites(service);
    });
  }

  for (final expired in [false,true]) {
    testWidgets('owned non-renewable plan cannot enter checkout (expired=$expired)', (t) async {
      final service = _Service();
      when(service.getPlans).thenAnswer((_) async => XbSuccess([_plans.first.copyWith(renewable: false), _plans.last]));
      await t.pumpWidget(_app(_container(service, profile: () async => _profile(expired: expired))));
      await t.pumpAndSettle();
      final button = find.ancestor(of: _text('当前套餐不可续费'), matching: find.byType(OutlinedButton));
      expect(t.widget<OutlinedButton>(button).onPressed, isNull);
      expect(_text('购买 不限时套餐'), findsOneWidget);
      _noWrites(service);
    });
  }
  testWidgets('six compact choices fit a 320dp shop without scrolling', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 840);
    addTearDown(t.view.reset);
    final service = _Service();
    final prices = [for (final period in XbPlanPeriod.values.take(6)) PricePlan(period: period, amountYuan: 20.0 + period.index)];
    when(service.getPlans).thenAnswer((_) async => XbSuccess([_plans.first.copyWith(prices: prices, transferEnableGb: 100, description: '<p>流量　100 GB/月</p>')]));
    await t.pumpWidget(_app(_container(service, profile: () async => _profile())));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.data_usage), findsNothing);
    expect(find.textContaining('100 GB/月', findRichText: true), findsOneWidget);
    final colors = <Color?>{};
    for (final price in prices) {
      final chip = find.byKey(ValueKey(('shop-period', 4, price.period)));
      final button = t.widget<OutlinedButton>(find.descendant(of: chip, matching: find.byType(OutlinedButton)));
      colors.add(button.style!.foregroundColor!.resolve({}));
    }
    expect(colors, hasLength(6));
    final last = find.byKey(const ValueKey(('shop-period', 4, XbPlanPeriod.threeYearly)));
    final row = find.ancestor(of: last, matching: find.byType(SingleChildScrollView)).first;
    expect(t.getRect(last).right, lessThanOrEqualTo(t.getRect(row).right));
    expect(t.getSize(last).height, greaterThanOrEqualTo(44));
    await t.tap(last);
    await t.pumpAndSettle();
    final price = t.renderObject<RenderParagraph>(_text('¥25.00  / 三年'));
    expect(price.text.getSpanForPosition(const TextPosition(offset: 1))?.style?.fontSize, 26);
    _noWrites(service);
  });
  testWidgets('catalog shows cents, real periods and complete details', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1000, 900);
    addTearDown(t.view.reset);
    final service = _Service();
    when(service.getPlans).thenAnswer((_) async => const XbSuccess(_plans));
    final c = _container(service, profile: () async => _profile());
    await t.pumpWidget(_app(c, mobile: false));
    await t.pumpAndSettle();

    final first = find.byKey(const ValueKey('shop-plan-title-4'));
    final second = find.byKey(const ValueKey('shop-plan-title-9'));
    final yearly = find.byKey(
      const ValueKey(('shop-period', 4, XbPlanPeriod.yearly)),
    );
    expect(t.getTopLeft(first).dy, t.getTopLeft(second).dy);
    expect(_text('商店'), findsNothing);
    expect(t.getTopLeft(first).dy - t.getTopLeft(find.byType(ShopTab)).dy, lessThan(80));
    expect(_text('¥25.01  / 月'), findsOneWidget);
    expect(_text('¥359.00  一次性'), findsOneWidget);
    expect(find.textContaining('第四条完整显示', findRichText: true), findsWidgets);
    expect(_text('流量重置包'), findsNothing);
    expect(FocusManager.instance.primaryFocus?.context?.widget.key,
        isNot(const ValueKey('shop-plan-title-4')));

    await t.tap(yearly);
    await t.pumpAndSettle();
    expect(_text('¥270.89  / 年'), findsOneWidget);
    expect(_text('¥359.00  一次性'), findsOneWidget);
    expect(find.byType(PlanDetailPage), findsNothing);

    t.view.physicalSize = const Size(390, 900);
    await t.pumpWidget(_app(c, mobile: true));
    await t.pumpAndSettle();
    expect(t.getTopLeft(first).dy, lessThan(t.getTopLeft(second).dy));
    expect(_text('商店'), findsNothing);
    expect(t.getTopLeft(first).dy - t.getTopLeft(find.byType(ShopTab)).dy, lessThan(80));
    expect(t.widget<Semantics>(yearly).properties.selected, isTrue);
    verify(service.getPlans).called(1);
    _noWrites(service);
  });

  for (final scenario in ['fresh', 'accept', 'cancel', 'before-tap']) {
    testWidgets('shop checks price TTL at checkout and after covered recovery: $scenario', (t) async {
      var now = Duration.zero;
      var reads = 0;
      final service = _Service();
      when(service.getPlans).thenAnswer((_) async =>
          ++reads == 1 ? const XbSuccess(_plans) : XbSuccess([_plans.last]));
      final c = _container(service,
        profile: () async => _profile(),
        cache: CatalogReadCache(() => now),
      );
      await t.pumpWidget(_app(c));
      await t.pumpAndSettle();
      if (scenario == 'before-tap') now = const Duration(hours: 24);
      await _tap(t, '续费 可续订套餐');
      if (scenario != 'before-tap') {
        expect(_text('确认续费相同套餐'), findsOneWidget);
        final network = c.read(interfaceUnavailableProvider.notifier);
        network.set(true);
        await t.pump();
        now = scenario == 'fresh'
            ? const Duration(hours: 23, minutes: 59, seconds: 59)
            : const Duration(hours: 24);
        network.set(false);
        await t.pump();
        c.read(networkRecoveryProvider.notifier).publish();
        await t.pumpAndSettle();
        expect(reads, 1, reason: 'the confirmation still covers the shop');
        await _tap(t, scenario == 'cancel' ? '再想想' : '继续续费');
      }
      expect(_text('确认续费相同套餐'), findsNothing);
      if (scenario == 'fresh') {
        expect(find.byType(PlanDetailPage), findsOneWidget);
        expect(reads, 1);
      } else {
        expect(find.byType(PlanDetailPage), findsNothing);
        expect(reads, 2);
        expect(_text('可续订套餐'), findsNothing);
        expect(_text('不限时套餐'), findsOneWidget);
      }
      _noWrites(service);
    });
  }

  for (final scenario in ['renew', 'switch', 'expired']) {
    testWidgets('$scenario confirmation and period handoff never submit', (t) async {
      final service = _Service();
      when(service.getPlans).thenAnswer((_) async => const XbSuccess(_plans));
      final expired = scenario == 'expired';
      final c = _container(service, profile: () async => _profile(expired: expired));
      await t.pumpWidget(_app(c));
      await t.pumpAndSettle();

      final same = scenario != 'switch';
      final action = switch (scenario) {
        'renew' => '续费 可续订套餐',
        'switch' => '购买 不限时套餐',
        _ => '购买 可续订套餐',
      };
      if (expired) await _tap(t, '年付');
      await _tap(t, action);
      if (!expired) {
        expect(find.byType(PlanDetailPage), findsNothing);
        final title = same ? '确认续费相同套餐' : '确认更换套餐';
        expect(_text(title), findsOneWidget);
        double rightEdge(String value) {
          final paragraph = t.renderObject<RenderParagraph>(find.text(value));
          final boxes = paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: value.length));
          final right = boxes.map((box) => box.right).reduce((a, b) => a > b ? a : b);
          return paragraph.localToGlobal(Offset(right, 0)).dx;
        }
        expect(rightEdge(same ? '不会改变' : '清零'),
            closeTo(rightEdge(same ? '按购买周期增加' : '按购买周期重新计算'), 1));
        expect(
          find.textContaining(same ? '流量重置日不变' : '剩余流量和有效期不会保留', findRichText: true),
          findsOneWidget,
        );
        if (same) {
          expect(_text('当前的可续订套餐仍在有效期内。'), findsOneWidget);
          expect(_text('不会改变'), findsOneWidget);
          expect(_text('按购买周期增加'), findsOneWidget);
          expect(t.getSize(find.widgetWithText(FilledButton,'继续续费')).width,
              closeTo(t.getSize(find.widgetWithText(OutlinedButton, '再想想')).width, 0.1));
        }
        await _tap(t, '再想想');
        expect(_text(title), findsNothing);
        _noWrites(service);
        await _tap(t, action);
        await _tap(t, same ? '继续续费' : '确认更换');
      }
      expect(find.byType(AlertDialog), findsNothing);
      final page = t.widget<PlanDetailPage>(find.byType(PlanDetailPage));
      expect(page.renew, scenario == 'renew');
      expect(page.plan.id, same ? 4 : 9);
      expect(page.initialPeriod, same ? XbPlanPeriod.yearly : XbPlanPeriod.onetime);
      expect(page.confirmedFor, expired ? null : 4);
      Navigator.of(t.element(find.byType(PlanDetailPage))).pop();
      await t.pumpAndSettle();
      expect(find.ancestor(of: _text(action), matching: find.byType(OutlinedButton)), findsOneWidget);
      final displayed = scenario == 'renew' ? XbPlanPeriod.monthly : page.initialPeriod!;
      expect(t.widget<Semantics>(find.byKey(ValueKey(('shop-period', page.plan.id, displayed)))).properties.selected, isTrue);
      _noWrites(service);
    });
  }

  testWidgets('intent waits for profile; downlisted intent returns to top', (t) async {
    final service = _Service();
    when(service.getPlans).thenAnswer((_) async => const XbSuccess(_plans));
    final response = Completer<XbDomainSubscription>();
    final c = _container(service, profile: () => response.future);
    final handled = <XbShopIntent>[];
    const intent = XbShopIntent(
      authenticated: true,
      revision: 0,
      planId: null,
      waitForProfile: true,
    );
    await t.pumpWidget(_app(c, intent: intent, onHandled: handled.add));
    await t.pump();
    await t.pump();
    expect(handled, isEmpty);
    response.complete(_profile(planId: 9, expired: true));
    await t.pumpAndSettle();
    expect(handled, [intent]);
    expect(FocusManager.instance.primaryFocus?.context?.widget.key,
        const ValueKey('shop-plan-title-9'));

    const downlisted = XbShopIntent(
      authenticated: true,
      revision: 0,
      planId: 33,
      waitForProfile: false,
    );
    await t.pumpWidget(_app(c, intent: downlisted, onHandled: handled.add));
    await t.pumpAndSettle();
    expect(handled, [intent, downlisted]);
    expect(FocusManager.instance.primaryFocus?.context?.widget.key,
        isNot(const ValueKey('shop-plan-title-9')));
    expect(find.byType(PlanDetailPage), findsNothing);
    _noWrites(service);
  });

  testWidgets('guest browses public prices; tapping only requests login', (t) async {
    final service = _Service();
    final reply = Completer<XbResult<List<PlanItem>>>();
    when(service.getPlans).thenAnswer((_) => reply.future);
    when(service.getGuestCatalog).thenAnswer(
      (_) async => XbSuccess([
        _plans.last.copyWith(id: 12, name: '真实公开套餐'),
      ]),
    );
    var profileReads = 0;
    final c = _container(
      service,
      auth: AuthState.unauthenticated,
      profile: () async {
        profileReads++;
        return _profile();
      },
    );
    var login = 0;
    await t.pumpWidget(_app(c, onLogin: () => login++));
    await t.pumpAndSettle();
    expect(_text('真实公开套餐'), findsOneWidget);
    expect(_text('¥359.00  一次性'), findsOneWidget);
    expect(find.byType(PlanDetailPage), findsNothing);
    verify(service.getGuestCatalog).called(1);
    verifyNever(service.getPlans);
    expect(profileReads, 0);
    final buy = _text('购买 真实公开套餐');
    final outline = find.ancestor(of: buy, matching: find.byType(OutlinedButton));
    expect(t.widget<OutlinedButton>(outline).style!.foregroundColor!.resolve({}), const Color(0xFF365A73));
    await _tap(t, '购买 真实公开套餐');
    expect(login, 1);
    expect(outline, findsOneWidget);
    expect(find.byType(PlanDetailPage), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    final auth = c.read(authStateProvider.notifier) as _Auth;
    auth.markAuthenticated();
    await t.pump();
    verify(service.getPlans).called(1);
    auth.leave();
    await t.pump();
    reply.complete(const XbSuccess(_plans));
    await t.pumpAndSettle();
    expect(_text('真实公开套餐'), findsOneWidget);
    expect(_text('可续订套餐'), findsNothing);
    _noWrites(service);
  });
}
