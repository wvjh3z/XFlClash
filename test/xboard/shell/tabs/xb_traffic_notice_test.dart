import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/plan_item.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_home_quota.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_traffic_notice.dart';
import 'package:fl_clash/xboard/shell/tabs/shop/xb_shop_navigation.dart';
import 'package:fl_clash/xboard/util/format.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart';
import 'package:fl_clash/xboard/pages/reset_traffic_page.dart';

class _Auth extends AuthStateNotifier {
  @override
  AuthState build() => AuthState.authenticated;
  void leave() => state = AuthState.unauthenticated;
}

class _Service extends Mock implements XboardService {}

const gb = 1024 * 1024 * 1024;
XbDomainSubscription sub(num percent, {int? id = 7}) => XbDomainSubscription(
  email: 'fixture@example.invalid',
  uuid: 'fixture',
  planId: id,
  planName: '测试套餐',
  totalBytes: 100 * gb,
  usedBytes: (percent * gb).round(),
  expiredAt: DateTime.now().add(const Duration(days: 2)),
);
void brand(String id) => XboardConfig.bind(
  XboardConfig(
    appName: id,
    flavorId: id,
    subscribeUserAgent: 'fixture',
    devApiEndpoint: '',
    devSubscriptionEndpoint: '',
    debug: true,
    kIsTest: true,
    formA: true,
  ),
);

void main() {
  // xbPush deliberately throttles using wall-clock time across routes/tests.
  // Respect that production guard instead of disabling it in widget fixtures.
  setUp(() => Future<void>.delayed(const Duration(milliseconds: 550)));

  for (final width in [284.0, 326.0, 392.0]) {
    testWidgets('双胶囊文字独立居中，图标与箭头等距 $width', (t) async {
      brand('brand_b');
      addTearDown(XboardConfig.resetForTest);
      await t.pumpWidget(ProviderScope(
        overrides: [
          authStateProvider.overrideWith(_Auth.new),
          userProfileProvider.overrideWith((_) async => sub(57.5).copyWith(
            expiredAt: DateTime.now().add(const Duration(days: 184, hours: 12)),
          )),
        ],
        child: MaterialApp(home: Scaffold(body: Center(
          child: SizedBox(width: width, child: XbHomeQuota(onTapAccount: () {})),
        ))),
      ));
      await t.pumpAndSettle();
      final insets = <double>[];
      for (final (id, label, icon) in [
        ('home-volume', '剩余 42.5 GB', Icons.data_usage),
        ('home-expiry', '184 天到期', Icons.schedule),
      ]) {
        final chip = find.byKey(ValueKey(id));
        final box = t.getRect(chip);
        final left = t.getCenter(find.descendant(of: chip, matching: find.byIcon(icon)));
        final right = t.getCenter(find.descendant(of: chip, matching: find.byIcon(Icons.chevron_right)));
        expect(t.getCenter(find.text(label)).dx, closeTo(box.center.dx, .01));
        expect(left.dx - box.left, closeTo(box.right - right.dx, .01));
        insets.add(left.dx - box.left);
      }
      expect(insets.first, closeTo(insets.last, .01));
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  test('exact byte thresholds, exhausted, invalid total and negative use', () {
    for (final row in [
      (799, 1000, null),
      (800, 1000, null),
      (899, 1000, null),
      (900, 1000, 90),
      (949, 1000, 90),
      (90 * gb - 1, 100 * gb, null),
      (90 * gb, 100 * gb, 90),
      (95 * gb - 1, 100 * gb, 90),
      (95 * gb, 100 * gb, 95),
      (100 * gb - 1, 100 * gb, 95),
      (100 * gb, 100 * gb, 100),
      (900, 1001, null),
      (901, 1001, 90),
      (950, 1001, 90),
      (951, 1001, 95),
      (899999999999999999, 1000000000000000000, null),
      (900000000000000000, 1000000000000000000, 90),
      (950000000000000000, 1000000000000000000, 95),
      (950, 1000, 95),
      (999, 1000, 95),
      (1000, 1000, 100),
      (1200, 1000, 100),
      (0, 0, null),
      (100, -1, null),
      (-1, 100, null),
    ]) {
      expect(trafficNoticeLevel(row.$1, row.$2), row.$3);
    }
  });
  for (final b in ['brand_a', 'brand_b']) {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ]) {
      for (final dark in [false, true]) {
        for (final used in [
          90 * gb - 1,
          90 * gb,
          95 * gb - 1,
          95 * gb,
          100 * gb - 1,
          100 * gb,
        ]) {
          testWidgets(
            '$b $platform dark=$dark usedBytes=$used quota and reset',
            (t) async {
              brand(b);
              addTearDown(XboardConfig.resetForTest);
              t.view.devicePixelRatio = 1;
              t.view.physicalSize = Size(
                platform == TargetPlatform.android ? 320 : 1000,
                1000,
              );
              addTearDown(t.view.reset);
              final service = _Service();
              when(
                () => service.getPlans(),
              ).thenAnswer((_) async => const XbSuccess<List<PlanItem>>([]));
              final c = ProviderContainer(
                overrides: [
                  authStateProvider.overrideWith(_Auth.new),
                  userProfileProvider.overrideWith(
                    (ref) async => sub(0).copyWith(usedBytes: used),
                  ),
                  xboardServiceProvider.overrideWithValue(service),
                ],
              );
              addTearDown(c.dispose);
              await t.pumpWidget(
                UncontrolledProviderScope(
                  container: c,
                  child: MaterialApp(
                    theme: ThemeData(
                      platform: platform,
                      brightness: dark ? Brightness.dark : Brightness.light,
                    ),
                    home: const Scaffold(
                      body: XbBrandTheme(
                        brandColor: Color(0xffd92e1a),
                        child: XbHomeQuota(),
                      ),
                    ),
                  ),
                ),
              );
              await t.pumpAndSettle();
              final volume = find.byKey(const ValueKey('home-volume'));
              final expiry = find.byKey(const ValueKey('home-expiry'));
              expect(t.getCenter(volume).dx, lessThan(t.getCenter(expiry).dx));
              expect(find.text('续费'), findsOneWidget);
              expect(
                find.text(used == 100 * gb - 1
                    ? '剩余 <0.1 GB'
                    : '剩余 ${xbGb(100 * gb - used)} GB'),
                findsOneWidget,
              );
              expect(t.takeException(), isNull);
              if (used < 90 * gb) {
                expect(find.text('重置'), findsNothing);
                verifyNever(service.getPlans);
                return;
              }
              final reset = find.text('重置');
              expect(
                t.widget<Text>(reset).style!.color,
                used == 100 * gb
                    ? t.widget<Text>(find.text('续费')).style!.color
                    : XbTokens.of(t.element(reset)).onWarn,
              );
              await t.tap(reset);
              await t.pumpAndSettle();
              expect(
                t
                    .widget<ResetTrafficPage>(find.byType(ResetTrafficPage))
                    .planId,
                7,
              );
              expect(
                find.textContaining('不支持'),
                findsWidgets,
              ); // no reset price must remain a safe empty state
            },
          );
        }
      }
      for (final scenario in [
        'logout',
        'changed-plan',
        'reset-usage',
        'no-plan',
        'expired',
        'invalid-total',
        'negative-used',
        'loading',
        'error',
      ]) {
        testWidgets('$b $platform click uses current account: $scenario', (
          t,
        ) async {
          brand(b);
          addTearDown(XboardConfig.resetForTest);
          var current = sub(95);
          var fail = false;
          final service = _Service();
          when(
            () => service.getPlans(),
          ).thenAnswer((_) async => const XbSuccess<List<PlanItem>>([]));
          final c = ProviderContainer(
            overrides: [
              authStateProvider.overrideWith(_Auth.new),
              userProfileProvider.overrideWith((ref) async {
                if (fail) throw StateError('fixture');
                return current;
              }),
              xboardServiceProvider.overrideWithValue(service),
            ],
          );
          addTearDown(c.dispose);
          await t.pumpWidget(
            UncontrolledProviderScope(
              container: c,
              child: const MaterialApp(
                home: Scaffold(
                  body: XbBrandTheme(
                    brandColor: Color(0xffd92e1a),
                    child: XbHomeQuota(),
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          if (scenario == 'logout') {
            (c.read(authStateProvider.notifier) as _Auth).leave();
          } else {
            fail = scenario == 'error';
            current = switch (scenario) {
              'changed-plan' => sub(90, id: 8),
              'no-plan' => sub(95, id: null),
              'expired' => sub(95).copyWith(expiredAt: DateTime.now()),
              'invalid-total' => sub(95).copyWith(totalBytes: 0),
              'negative-used' => sub(-1),
              'reset-usage' => sub(90).copyWith(usedBytes: 90 * gb - 1),
              _ => sub(95),
            };
            c.invalidate(userProfileProvider);
            if (scenario != 'loading') {
              try {
                await c.read(userProfileProvider.future);
              } catch (_) {}
            }
          }
          // Invoke the painted callback before the next frame; it must read the new state.
          t.widget<InkWell>(find.byKey(const ValueKey('home-volume'))).onTap!();
          await t.pumpAndSettle();
          if (scenario == 'changed-plan') {
            expect(
              t.widget<ResetTrafficPage>(find.byType(ResetTrafficPage)).planId,
              8,
            );
          } else {
            expect(find.byType(ResetTrafficPage), findsNothing);
            expect(find.byType(XbHomeQuota), findsOneWidget);
            verifyNever(service.getPlans);
            if (scenario != 'loading') expect(find.text('重置'), findsNothing);
          }
          expect(t.takeException(), isNull);
        });
      }
      testWidgets('$b $platform expiry entry issues one shop intent per tap', (
        t,
      ) async {
        brand(b);
        addTearDown(XboardConfig.resetForTest);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1000, 1100);
        addTearDown(t.view.reset);
        final service = _Service();
        final intents = <XbShopIntent>[];
        final c = ProviderContainer(
          overrides: [
            authStateProvider.overrideWith(_Auth.new),
            userProfileProvider.overrideWith((ref) async => sub(95)),
            xboardServiceProvider.overrideWithValue(service),
          ],
        );
        addTearDown(c.dispose);
        c.read(bootstrapReadyProvider.notifier).set(true);
        await t.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              theme: ThemeData(platform: platform),
              home: Scaffold(
                body: XbBrandTheme(
                  brandColor: const Color(0xffd92e1a),
                  child: XbShopNavigation(
                    onOpen: intents.add,
                    child: const XbHomeQuota(),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(find.text('续费'));
        await t.pumpAndSettle();
        await t.tap(find.text('续费'));
        expect(intents.map((intent) => intent.planId), [7, 7]);
        expect(identical(intents.first, intents.last), isFalse);
        expect(intents.every((intent) => intent.authenticated), isTrue);
        verifyNever(service.getPlans);
        expect(t.takeException(), isNull);
      });
    }
  }
}
