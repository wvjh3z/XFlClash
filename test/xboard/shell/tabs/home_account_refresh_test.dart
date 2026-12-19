import 'dart:async';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/account_refresh.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_connect_orb.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_home_quota.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_speed_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../golden/golden_environment.dart';
import '../../golden/shell_fixture.dart';
import '../../_update_check_fixture.dart';

class _Api extends Mock implements XboardService, XboardDisplayReads {}

final refresh = find.byKey(const ValueKey('home-account-refresh'));
const gb = 1024 * 1024 * 1024;
const plan = XbDomainSubscription(
  email: 'demo@example.invalid',
  uuid: 'fixture',
  planId: 1,
  totalBytes: 100 * gb,
  usedBytes: 57 * gb + gb ~/ 2,
);

void main() {
  setUpAll(loadGoldenFonts);
  test('late completion cannot unlock the next account', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final auth = c.read(authStateProvider.notifier);
    auth.markAuthenticated();
    final releaseA = c.read(accountRefreshBusyProvider.notifier).acquire()!;
    auth.markUnauthenticated();
    auth.markAuthenticated();
    final gate = c.read(accountRefreshBusyProvider.notifier);
    final releaseB = gate.acquire()!;
    releaseA();
    expect(gate.acquire(), isNull);
    releaseB();
    expect(c.read(accountRefreshBusyProvider), isFalse);
  });
  testWidgets('Mine keeps the shared manual gate while only its version query is pending', (t) async {
    final service = _Api();
    var reads = 0;
    when(service.getDisplaySubscription).thenAnswer((_) async {
      reads++;
      return const XbSuccess(plan);
    });
    when(service.getCommissionRate).thenAnswer((_) async => const XbSuccess(10));
    await pumpShell(t, core: CoreStatus.disconnected, mobile: true,
        size: const Size(390, 900), service: service, useServiceProfile: true);
    final c = ProviderScope.containerOf(t.element(refresh), listen: false);
    final version = Completer<sdk.AppUpdateModel?>();
    var checks = 0;
    await installUpdateCheck(t, c, () {
      checks++;
      return version.future;
    });
    expect(await c.read(authStateProvider.notifier).completeAuthentication(), isTrue);
    await t.pump();
    await t.tap(find.text('我的').last);
    await t.pumpAndSettle();
    final before = reads;
    await t.tap(find.text('刷新信息'));
    await t.pump();
    await t.pump();
    expect(checks, 1);
    expect(reads, before + 1);
    expect(c.read(accountCooldownProvider), 0);
    await t.tap(find.text('首页').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(refresh);
    await t.pump();
    expect(reads, before + 1);
    version.complete(null);
    await t.pump();
    await t.pump();
    expect(c.read(accountCooldownProvider), 60);
    await t.pumpWidget(const SizedBox());
  });
  for (final width in [300.0, 390.0, 1280.0]) {
    testWidgets('球两侧刷新、失败重试与冷却不移动其他内容 $width', (t) async {
      final api = _Api();
      var requests = 0;
      final pending = Completer<XbResult<XbDomainSubscription>>();
      when(api.getDisplaySubscription).thenAnswer(
        (_) async => switch (++requests) {
          1 => const XbSuccess(plan),
          2 => pending.future,
          _ => XbSuccess(plan.copyWith(usedBytes: 58 * gb)),
        },
      );
      await pumpShell(
        t,
        core: CoreStatus.disconnected,
        mobile: width < 600,
        size: Size(width, 900),
        service: api,
        useServiceProfile: true,
      );
      final c = ProviderScope.containerOf(t.element(refresh));
      List<Rect> geometry() => [
        for (final type in [XbConnectOrb, XbHomeQuota, XbSpeedCard])
          t.getRect(find.byType(type)),
      ];
      final before = geometry();
      expect(t.getSize(refresh).shortestSide, greaterThanOrEqualTo(48));
      expect(t.getCenter(refresh).dx, greaterThan(before.first.center.dx));
      expect(t.getBottomRight(refresh).dy, closeTo(before[1].top, .1));
      final label = find.descendant(of: refresh, matching: find.text('刷新'));
      expect(t.getCenter(label).dy, closeTo(before[1].top - 14, 1));
      expect(
        t.getCenter(find.text('刚刚更新')).dy,
        closeTo(t.getCenter(label).dy, 1),
      );
      expect(find.text('剩余 42.5 GB'), findsOneWidget);
      await t.tap(refresh);
      await t.tap(refresh);
      await t.pump();
      expect(requests, 2);
      expect(find.text('刷新中'), findsOneWidget);
      expect(geometry(), before);
      pending.complete(
        const XbFailure(XbNetwork(XbNetworkKind.timeout, 'fixture')),
      );
      await t.pump();
      await t.pump();
      expect(find.text('资料未更新'), findsOneWidget);
      expect(
        find.descendant(of: refresh, matching: find.text('重试')),
        findsOneWidget,
      );
      expect(find.text('上次剩余 42.5 GB'), findsOneWidget);
      expect(geometry(), before);
      await t.tap(refresh);
      await t.pump();
      await t.pump();
      expect(requests, 3);
      expect(find.text('剩余 42.0 GB'), findsOneWidget);
      expect(c.read(accountCooldownProvider), 60);
      expect(geometry(), before);
      await t.tap(refresh);
      await t.pump(const Duration(seconds: 60));
      expect(requests, 3);
      expect(c.read(accountCooldownProvider), 0);
      c.read(interfaceUnavailableProvider.notifier).set(true);
      await t.pump();
      expect(t.widget<TextButton>(refresh).onPressed, isNull);
      expect(geometry(), before);
    });
  }
  testWidgets('游客不显示资料操作', (t) async {
    await pumpShell(
      t,
      core: CoreStatus.disconnected,
      auth: AuthState.unauthenticated,
    );
    expect(refresh, findsNothing);
  });
}
