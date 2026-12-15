import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/subscription_expiry.dart';
import 'package:fl_clash/xboard/providers/subscription_sync_status.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_home_quota.dart';
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbBrandTheme;

class _FakeAuth extends AuthStateNotifier {
  _FakeAuth(this._initial);
  final AuthState _initial;
  @override
  AuthState build() => _initial;
}

final _now = DateTime.utc(2026, 6, 1, 12);
final _volume = find.byKey(const ValueKey('home-volume'));
final _expiry = find.byKey(const ValueKey('home-expiry'));
const _gb = 1024 * 1024 * 1024;
const _plan = XbDomainSubscription(
  email: 'fixture@example.invalid',
  uuid: 'fixture',
  totalBytes: 125 * _gb,
  usedBytes: 225 * _gb ~/ 2,
  planId: 1,
);

Future<void> _pump(
  WidgetTester t, {
  AuthState auth = AuthState.authenticated,
  XbDomainSubscription? profile = _plan,
  XbDomainSubscription? stale,
  DateTime Function()? clock,
  VoidCallback? onRead,
  VoidCallback? onTapAccount,
  VoidCallback? onTapRenew,
  VoidCallback? onTapLogin,
  bool preparing = false,
  double scale = 1,
}) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        authStateProvider.overrideWith(() => _FakeAuth(auth)),
        expiryClockProvider.overrideWithValue(clock ?? () => _now),
        staleAccountDisplayProvider.overrideWithValue(stale),
        userProfileProvider.overrideWith((ref) async {
          onRead?.call();
          if (profile == null) throw StateError('fixture');
          return profile;
        }),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: XbBrandTheme(
              brandColor: const Color(0xFFD92E1A),
              child: XbHomeQuota(
                onTapAccount: onTapAccount,
                onTapRenew: onTapRenew,
                onTapLogin: onTapLogin,
                preparing: preparing,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump();
}

void main() {
  testWidgets('未传 guest 仍按登录态拦截资料读取，点击只触发登录', (t) async {
    var reads = 0;
    var logins = 0;
    await _pump(
      t,
      auth: AuthState.unauthenticated,
      onRead: () => reads++,
      onTapLogin: () => logins++,
    );
    expect(_volume, findsNothing);
    expect(_expiry, findsNothing);
    await t.tap(find.text('登录账号'));
    expect(logins, 1);
    expect(reads, 0);
  });

  testWidgets('准备中不读取账号或开放登录', (t) async {
    var reads = 0;
    await _pump(t, preparing: true, onRead: () => reads++);
    expect(find.text('正在准备服务，请稍候…'), findsOneWidget);
    expect(find.text('登录账号'), findsNothing);
    expect(reads, 0);
  });

  testWidgets('长期有效且流量充足：两侧均进入账号', (t) async {
    var taps = 0;
    await _pump(
      t,
      profile: _plan.copyWith(usedBytes: 0),
      onTapAccount: () => taps++,
    );
    expect(find.text('长期有效'), findsOneWidget);
    expect(find.text('剩余 125.0 GB'), findsOneWidget);
    expect(find.text('续费'), findsNothing);
    expect(find.text('重置'), findsNothing);
    await t.tap(_volume);
    await t.tap(_expiry);
    expect(taps, 2);
  });

  for (final (left, label) in [
    (const Duration(days: 7), '7 天到期'),
    (const Duration(days: 2, hours: 12), '2 天到期'),
    (const Duration(hours: 7), '7 小时到期'),
    (const Duration(minutes: 1), '1 小时到期'),
    (Duration.zero, '已过期'),
    (const Duration(days: -1), '已过期'),
  ]) {
    testWidgets('$left：显示 $label，续费回调只触发一次', (t) async {
      var taps = 0;
      await _pump(
        t,
        profile: _plan.copyWith(expiredAt: _now.add(left)),
        onTapRenew: () => taps++,
      );
      expect(find.text(label), findsOneWidget);
      expect(find.text('剩余 12.5 GB'), findsOneWidget);
      expect(
        find.text('重置'),
        left > Duration.zero ? findsOneWidget : findsNothing,
      );
      await t.tap(find.text('续费'));
      expect(taps, 1);
    });
  }

  testWidgets('无需重新读取资料，跨过七天和到期边界更新操作', (t) async {
    var now = _now;
    const step = Duration(milliseconds: 1);
    const week = Duration(days: 7);
    final deadline = now.add(week + step);
    await _pump(
      t,
      profile: _plan.copyWith(expiredAt: deadline),
      clock: () => now,
    );
    expect(find.text('7 天到期'), findsOneWidget);
    expect(find.text('续费'), findsNothing);
    now = now.add(step);
    await t.pump(step);
    expect(find.text('续费'), findsOneWidget);
    expect(find.text('重置'), findsOneWidget);
    now = deadline;
    await t.pump(week);
    expect(find.text('已过期'), findsOneWidget);
    expect(find.text('重置'), findsNothing);
  });

  testWidgets('资料失败无缓存：显示占位，两个入口禁用', (t) async {
    await _pump(t, profile: null, onTapAccount: () => fail('empty'));
    expect(find.text('剩余 —'), findsOneWidget);
    expect(find.text('到期 —'), findsOneWidget);
    expect(find.text('重置'), findsNothing);
    expect(find.text('续费'), findsNothing);
    expect(t.widget<InkWell>(_volume).onTap, isNull);
    expect(t.widget<InkWell>(_expiry).onTap, isNull);
  });

  for (final profile in [_plan.copyWith(planId: null), _plan.copyWith(totalBytes: 0)]) {
    testWidgets('无套餐不误报长期有效或可重置 total=${profile.totalBytes}', (t) async {
      await _pump(t, profile: profile);
      expect(find.text('暂无套餐'), findsOneWidget);
      expect(find.text('长期有效'), findsNothing);
      expect(find.text('重置'), findsNothing);
    });
  }

  for (final denial in [
    XbSyncOutcome.subscriptionExpired,
    XbSyncOutcome.noSubscription,
    XbSyncOutcome.authExpired,
  ]) {
    testWidgets('$denial 撤销重置并拦截旧回调，保留续费和正常用尽入口', (t) async {
      var renewals = 0;
      final now = DateTime.now();
      await _pump(
        t,
        profile: _plan.copyWith(expiredAt: now.add(const Duration(days: 2))),
        clock: () => now,
        onTapRenew: () => renewals++,
      );
      final c = ProviderScope.containerOf(
        t.element(find.byType(XbHomeQuota)),
        listen: false,
      );
      void publish(XbSyncOutcome outcome) => c
          .read(subscriptionSyncStatusProvider.notifier)
          .publish(outcome, c.read(authStateProvider.notifier).sessionRevision);
      expect(find.text('重置'), findsOneWidget);
      final reset = t.widget<InkWell>(_volume).onTap!;
      publish(denial);
      reset(); // Before the next frame, the old chip still receives taps.
      await t.pump();
      expect(find.text('重置'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      await t.tap(find.text('续费'));
      expect(renewals, 1);
      publish(XbSyncOutcome.failed);
      await t.pump();
      expect(find.text('重置'), findsNothing);
      publish(XbSyncOutcome.trafficExhausted);
      await t.pump();
      expect(find.text('重置'), findsOneWidget);
    });
  }

  testWidgets('超额用量剩余归零，长期套餐仍可重置', (t) async {
    await _pump(t, profile: _plan.copyWith(usedBytes: _plan.totalBytes + 1));
    expect(find.text('剩余 0.0 GB'), findsOneWidget);
    expect(find.text('重置'), findsOneWidget);
    expect(find.text('长期有效'), findsOneWidget);
    expect(find.text('续费'), findsNothing);
  });

  testWidgets('上次资料仍可查看，但不能重置或续费', (t) async {
    await _pump(
      t,
      profile: null,
      stale: _plan.copyWith(expiredAt: _now.add(const Duration(days: 2))),
      onTapAccount: () => fail('stale'),
      onTapRenew: () => fail('stale'),
    );
    expect(find.text('上次剩余 12.5 GB'), findsOneWidget);
    expect(find.text('2 天到期'), findsOneWidget);
    expect(t.widget<InkWell>(_volume).onTap, isNull);
    expect(t.widget<InkWell>(_expiry).onTap, isNull);
  });

  for (final scale in [1.0, 1.15, 1.16, 1.4, 2.0]) {
    testWidgets('缓存提示不改变双胶囊位置和尺寸，字号 $scale', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(326, 800);
      addTearDown(t.view.reset);
      for (final used in [0, 95, 100]) {
        final data = _plan.copyWith(
          totalBytes: 100 * _gb, usedBytes: used * _gb,
          expiredAt: _now.add(Duration(days: used == 0 ? 183 : 2)),
        );
        List<Rect> bounds() => [
          t.getRect(_volume), t.getRect(_expiry), t.getRect(find.byType(XbHomeQuota)),
        ];
        await _pump(t, profile: data, scale: scale, onTapAccount: () {});
        final live = bounds();
        await t.pumpWidget(const SizedBox.shrink());
        await _pump(t, profile: null, stale: data, scale: scale, onTapAccount: () {});
        expect(find.textContaining('上次剩余'), findsOneWidget);
        expect(bounds(), live);
        expect(t.widget<InkWell>(_volume).onTap, isNull);
        expect(t.widget<InkWell>(_expiry).onTap, isNull);
        await t.pumpWidget(const SizedBox.shrink());
      }
    });
  }

  testWidgets('320 宽 200% 大字：两项纵向排列且操作可见', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 640);
    addTearDown(t.view.reset);
    await _pump(
      t,
      scale: 2,
      profile: _plan.copyWith(expiredAt: _now.add(const Duration(hours: 7))),
    );
    expect(t.getRect(_volume).bottom, lessThan(t.getRect(_expiry).top));
    expect(find.text('重置').hitTestable(), findsOneWidget);
    expect(find.text('续费').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
