/// R4.6 step2b — SubscriptionTriggers：gate（bootstrapReady + authenticated）+ onResume 24h 节流。
///
/// onAuthenticated/onResume 收 ProviderContainer（始终存活接线，由 xboard_module 调）；
/// onManualRefresh 收 WidgetRef（UI 调）。聚焦「未就绪不触发」「就绪触发账号刷新」「onResume 节流」。
/// 用 userProfileProvider 的重拉次数（getSubscription 调用计数）作可观测信号。
library;

import 'package:flutter/widgets.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/services/xboard_lifecycle_observer.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/account_refresh.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/subscription_triggers.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';

class _Subscriptions extends Mock implements XboardSubscriptionService {}

class _MockService extends Mock implements XboardService {}

class _MockStopwatch extends Mock implements Stopwatch {}

class _ReadyStub extends BootstrapReady {
  _ReadyStub(this._v);
  final bool _v;
  @override
  bool build() => _v;
}

class _AuthStub extends AuthStateNotifier {
  _AuthStub(this._v, {this.interactive = false});
  final AuthState _v;
  final bool interactive;
  @override
  int? get interactiveSessionRevision => interactive ? sessionRevision : null;
  @override
  AuthState build() => _v;
}

void main() {
  late _MockService service;
  var getSubCalls = 0;

  setUp(() {
    service = _MockService();
    getSubCalls = 0;
    SubscriptionTriggers.debugSetResumeStopwatchFactory(null);
    when(() => service.getSubscription()).thenAnswer((_) async {
      getSubCalls++;
      return XbResult.success(
        const XbDomainSubscription(
          email: 'a@b.com',
          uuid: 'x',
          totalBytes: 1,
          usedBytes: 0,
        ),
      );
    });
  });

  tearDown(() => SubscriptionTriggers.debugSetResumeStopwatchFactory(null));

  ProviderContainer makeContainer({
    required bool ready,
    required AuthState auth,
    Duration Function()? clock,
  }) {
    final c = ProviderContainer(
      overrides: [
        if (clock != null) accountClockProvider.overrideWithValue(clock),
        xboardServiceProvider.overrideWithValue(service),
        bootstrapReadyProvider.overrideWith(() => _ReadyStub(ready)),
        authStateProvider.overrideWith(() => _AuthStub(auth)),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  /// 等 userProfile 的 FutureProvider 跑完（getSubscription 计数稳定）。
  Future<void> settle(ProviderContainer c) async {
    // 主动消费 + 等微任务/异步完成。
    c.read(userProfileProvider);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  for (final degraded in [true, false]) {
    for (final interactive in [true, false]) {
      testWidgets('subscription boot degraded=$degraded interactive=$interactive', (t) async {
        final subscriptions = _Subscriptions();
        when(() => subscriptions.sync(force: any(named: 'force')))
            .thenAnswer((_) async => XbSyncOutcome.ok);
        when(subscriptions.syncAfterPayment).thenAnswer((_) async => XbSyncOutcome.ok);
        final c = ProviderContainer(overrides: [
          subscriptionBootDegradedProvider.overrideWithValue(degraded),
          bootstrapReadyProvider.overrideWith(() => _ReadyStub(true)),
          authStateProvider.overrideWith(
            () => _AuthStub(AuthState.authenticated, interactive: interactive),
          ),
          xboardServiceProvider.overrideWithValue(service),
          subscriptionServiceProvider.overrideWithValue(subscriptions),
        ]);
        addTearDown(c.dispose);
        c.read(interfaceUnavailableProvider.notifier).set(true);
        late WidgetRef ui;
        await t.pumpWidget(UncontrolledProviderScope(container: c, child: Consumer(
          builder: (_, ref, _) {
            ui = ref;
            ref.watch(userProfileProvider);
            return const SizedBox.shrink();
          },
        )));
        await t.pump();
        SubscriptionTriggers.onAuthenticated(c);
        verifyNever(() => subscriptions.sync(force: any(named: 'force')));
        final before = getSubCalls;
        c.read(interfaceUnavailableProvider.notifier).set(false);
        SubscriptionTriggers.onVerifiedNetwork(c);
        await t.pump();
        await t.pump();
        expect(getSubCalls, greaterThan(before));
        SubscriptionTriggers.onResume(c);
        await t.pump();
        if (degraded && !interactive) {
          verifyNever(() => subscriptions.sync(force: any(named: 'force')));
        } else {
          verify(() => subscriptions.sync(force: true)).called(1);
          verify(() => subscriptions.sync(force: false)).called(1);
        }
        SubscriptionTriggers.onManualRefresh(ui);
        SubscriptionTriggers.onOrderCompleted(ui);
        verify(() => subscriptions.sync(force: true)).called(1);
        verify(subscriptions.syncAfterPayment).called(1);
        await t.pump();
      });
    }
  }

  test('未就绪（bootstrapReady=false）→ onAuthenticated no-op（不重拉账号）', () async {
    final c = makeContainer(ready: false, auth: AuthState.authenticated);
    await settle(c);
    final before = getSubCalls;
    SubscriptionTriggers.onAuthenticated(c);
    await settle(c);
    expect(getSubCalls, before); // 未就绪 → invalidate 未发生
  });

  test('游客（unauthenticated）→ onAuthenticated no-op', () async {
    final c = makeContainer(ready: true, auth: AuthState.unauthenticated);
    await settle(c);
    final before = getSubCalls;
    SubscriptionTriggers.onAuthenticated(c);
    await settle(c);
    expect(getSubCalls, before);
  });

  test('就绪 + 已登录 → onAuthenticated 重拉账号信息', () async {
    final c = makeContainer(ready: true, auth: AuthState.authenticated);
    await settle(c);
    final before = getSubCalls;
    SubscriptionTriggers.onAuthenticated(c); // invalidate userProfile
    await settle(c); // 重新消费 → 重拉
    expect(getSubCalls, greaterThan(before));
  });

  testWidgets('onManualRefresh（WidgetRef）→ 重拉账号信息', (t) async {
    late WidgetRef captured;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          xboardServiceProvider.overrideWithValue(service),
          bootstrapReadyProvider.overrideWith(() => _ReadyStub(true)),
          authStateProvider.overrideWith(
            () => _AuthStub(AuthState.authenticated),
          ),
        ],
        child: Consumer(
          builder: (_, ref, _) {
            captured = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    captured.read(userProfileProvider);
    await t.pump(const Duration(milliseconds: 20));
    final before = getSubCalls;
    SubscriptionTriggers.onManualRefresh(captured);
    await t.pump(const Duration(milliseconds: 20));
    captured.read(userProfileProvider);
    await t.pump(const Duration(milliseconds: 20));
    expect(getSubCalls, greaterThan(before));
  });

  testWidgets('账号资料满 30 分钟复查，切页和回前台不重复请求', (t) async {
    final start = t.binding.clock.now();
    final c = makeContainer(
      ready: true, auth: AuthState.authenticated,
      clock: () => t.binding.clock.now().difference(start),
    );
    await c.read(userProfileProvider.future);
    final active = c.listen(accountAutoRefreshProvider, (_, _) {});
    await t.pump(const Duration(minutes: 29, seconds: 59));
    expect(getSubCalls, 1);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(getSubCalls, 2);
    await t.pump(const Duration(minutes: 15));
    c.invalidate(userProfileProvider);
    await c.read(userProfileProvider.future);
    await t.pump(const Duration(minutes: 15));
    expect(getSubCalls, 3);
    active.close();
    await t.pump();
    await t.pump(const Duration(hours: 1));
    expect(getSubCalls, 3);
    final again = c.listen(accountAutoRefreshProvider, (_, _) {});
    await t.pump(Duration.zero);
    expect(getSubCalls, 4);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    await t.pump(const Duration(hours: 1));
    expect(getSubCalls, 4);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    SubscriptionTriggers.onResume(c);
    await t.pump();
    await t.pump();
    expect(getSubCalls, 5);
    again.close();
    await t.pump();
  });

  testWidgets('离线暂停，联网仅补一次，退出账号后不再定时拉取', (t) async {
    final start = t.binding.clock.now();
    final c = makeContainer(
      ready: true, auth: AuthState.authenticated,
      clock: () => t.binding.clock.now().difference(start),
    );
    await c.read(userProfileProvider.future);
    final active = c.listen(accountAutoRefreshProvider, (_, _) {});
    c.read(interfaceUnavailableProvider.notifier).set(true);
    await t.pump();
    await t.pump(const Duration(hours: 2));
    expect(getSubCalls, 1);
    c.read(interfaceUnavailableProvider.notifier).set(false);
    await t.pump(Duration.zero);
    await t.pump(Duration.zero);
    expect(getSubCalls, 2);
    c.read(authStateProvider.notifier).markUnauthenticated();
    await t.pump();
    await t.pump(const Duration(hours: 1));
    expect(getSubCalls, 2);
    active.close();
  });

  test('onResume 不重复拉取刚成功的资料', () async {
    final c = makeContainer(ready: true, auth: AuthState.authenticated);
    await settle(c);

    SubscriptionTriggers.onResume(c);
    await settle(c); // 重拉
    final afterFirst = getSubCalls;
    expect(afterFirst, 1);

    SubscriptionTriggers.onResume(c); // 节流窗口内 → no-op
    await settle(c);
    expect(getSubCalls, afterFirst); // 未再 invalidate（settle 的 read 命中缓存不增计数）
  });
  test('Failed foreground account refresh does not consume a successful 24h window', () async {
    var now = Duration.zero;
    var fail = false;
    SubscriptionTriggers.debugSetResumeStopwatchFactory(() {
      final began = now;
      final clock = _MockStopwatch();
      when(() => clock.elapsed).thenAnswer((_) => now - began);
      return clock;
    });
    when(service.getSubscription).thenAnswer((_) async {
      getSubCalls++;
      if (fail) throw StateError('synthetic account request failure');
      return XbResult.success(const XbDomainSubscription(
        email: 'fixture@example.invalid', uuid: 'fixture', totalBytes: 1, usedBytes: 0));
    });
    final c = makeContainer(ready: true, auth: AuthState.authenticated, clock: () => now);
    await c.read(userProfileProvider.future);
    now = accountRefreshInterval;
    fail = true;
    SubscriptionTriggers.onResume(c);
    await expectLater(c.read(userProfileProvider.future), throwsA(isA<StateError>()));
    final failedCalls = getSubCalls;
    fail = false;
    now = const Duration(hours: 23);
    SubscriptionTriggers.onResume(c);
    await settle(c);
    expect(getSubCalls, failedCalls + 1);
    now = const Duration(hours: 24);
    SubscriptionTriggers.onResume(c);
    await c.read(userProfileProvider.future);
    expect(getSubCalls, failedCalls + 1);
  });
  test(
    'Windows foreground: 24h boundary, two-day return and logout reset refresh account without Mine tab',
    () async {
      var now = Duration.zero;
      SubscriptionTriggers.debugSetResumeStopwatchFactory(() {
        final began = now;
        final clock = _MockStopwatch();
        when(() => clock.elapsed).thenAnswer((_) => now - began);
        return clock;
      });
      final c = makeContainer(ready: true, auth: AuthState.authenticated, clock: () => now);
      now = -accountRefreshInterval;
      await settle(c);
      now = Duration.zero;
      final race = EndpointRaceController(probe: (_) async => false);
      addTearDown(race.dispose);
      final obs = XboardLifecycleObserver(
        raceController: race,
        isMobileOverride: false,
        isWindowsOverride: true,
        onForegroundRefresh: () => SubscriptionTriggers.onResume(c),
      );
      addTearDown(obs.dispose);
      obs.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle(c);
      final first = getSubCalls;
      expect(first, 2);
      now = const Duration(hours: 24) - const Duration(microseconds: 1);
      obs.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle(c);
      expect(getSubCalls, first);
      now = const Duration(hours: 24);
      obs.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle(c);
      expect(getSubCalls, first + 1);
      now += const Duration(days: 2);
      obs.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle(c);
      expect(getSubCalls, first + 2);
      obs.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle(c);
      expect(getSubCalls, first + 2);
      SubscriptionTriggers.resetResumeThrottle();
      now += accountRefreshInterval;
      obs.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await settle(c);
      expect(getSubCalls, first + 3);
    },
  );

  test(
    'Windows foreground does not refresh unauthenticated or unready accounts',
    () async {
      for (final state in [
        (false, AuthState.authenticated),
        (true, AuthState.unauthenticated),
      ]) {
        final c = makeContainer(ready: state.$1, auth: state.$2);
        await settle(c);
        final before = getSubCalls;
        final race = EndpointRaceController(probe: (_) async => false);
        addTearDown(race.dispose);
        final obs = XboardLifecycleObserver(
          raceController: race,
          isMobileOverride: false,
          isWindowsOverride: true,
          onForegroundRefresh: () => SubscriptionTriggers.onResume(c),
        );
        obs.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await settle(c);
        expect(getSubCalls, before);
        obs.dispose();
      }
    },
  );
}
