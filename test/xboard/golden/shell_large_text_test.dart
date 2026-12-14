import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_connect_orb.dart';
import 'package:fl_clash/xboard/shell/widgets/xb_bottom_bar.dart';
import 'package:fl_clash/xboard/shell/widgets/xb_nav_rail.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_environment.dart';
import 'shell_fixture.dart';

void main() {
  setUpAll(loadGoldenFonts);
  setUp(setGoldenPackageInfo);
  for (final width in [320.0, 390.0, 900.0, 1280.0]) {
    for (final guest in [false, true]) {
      testWidgets('双倍字号下连接球和导航可用 width=$width guest=$guest', (t) async {
        final mobile = width < 600;
        final now = DateTime.utc(2026, 6, 1, 12);
        await pumpShell(
          t,
          size: Size(width, width == 320 ? 640 : 800),
          mobile: mobile,
          textScale: 2,
          brightness: guest ? Brightness.light : Brightness.dark,
          auth: guest ? AuthState.unauthenticated : AuthState.authenticated,
          core: guest ? CoreStatus.disconnected : CoreStatus.connected,
          expiryNow: now,
          subscription: XbDomainSubscription(
            email: 'user@example.invalid',
            uuid: 'fixture',
            planId: 1,
            totalBytes: 250 << 30,
            usedBytes: 245 << 30,
            expiredAt: now.add(const Duration(hours: 7)),
          ),
        );
        expect(t.takeException(), isNull);
        expect(find.byType(XbConnectOrb).hitTestable(), findsOneWidget);
        final nav = mobile ? find.byType(XbBottomBar) : find.byType(XbNavRail);
        for (final label in ['首页', '节点', '商店', '我的']) {
          expect(find.descendant(of: nav, matching: find.text(label)).hitTestable(), findsOneWidget);
        }
        if (!guest) {
          expect(find.text('重置'), findsOneWidget);
          expect(find.text('续费'), findsOneWidget);
          if (!mobile) {
            expect(find.text('剩余7小时'), findsOneWidget);
          }
        }
        await t.tap(find.descendant(of: nav, matching: find.text('我的')));
        await t.pump();
        await t.pump(const Duration(seconds: 1));
        expect(t.takeException(), isNull);
      });
    }
  }
}
