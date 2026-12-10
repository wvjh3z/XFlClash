import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart' show AppGlyphs, GlyphIcon;
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/nodes_tab.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_node_group.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_group_delay_action.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_group_tabs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _SignedIn extends AuthStateNotifier {
  @override
  AuthState build() => AuthState.authenticated;
}

void main() {
  for (final brand in ['OmoFly', 'Daishu']) {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ]) {
      testWidgets(
        '$brand $platform uses its mode-specific group policy',
        (tester) async {
          final desktop = platform != TargetPlatform.android;
          tester.view.physicalSize = desktop
              ? const Size(1280, 900)
              : const Size(440, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final mode = StateProvider<Mode>((ref) => Mode.global);
          final brandB = brand == 'Daishu';
          XboardConfig.bind(XboardConfig(
            subscribeUserAgent: 'test', devApiEndpoint: '', devSubscriptionEndpoint: '',
            debug: false, kIsTest: true, flavorId: brandB ? 'brand_b' : 'brand_a',
          ));
          addTearDown(XboardConfig.resetForTest);
          final business = brandB ? '🖐️ 手动选择' : '$brand Select';
          final groups = [
            Group(
              name: business,
              type: GroupType.Selector,
              hidden: false,
              now: 'node-a',
              all: const [Proxy(name: 'node-a', type: 'ss')],
            ),
            const Group(
              name: 'GLOBAL',
              type: GroupType.Selector,
              hidden: true,
              now: 'node-b',
              all: [Proxy(name: 'node-b', type: 'ss')],
            ),
            const Group(
              name: 'Hidden',
              type: GroupType.Selector,
              hidden: true,
              now: 'node-c',
              all: [Proxy(name: 'node-c', type: 'ss')],
            ),
          ];
          final sourceGroups = StateProvider<List<Group>>((ref) => groups);
          late ProviderContainer container;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authStateProvider.overrideWith(_SignedIn.new),
                userProfileProvider.overrideWith(
                  (ref) async => const XbDomainSubscription(
                    email: 'fixture@example.test',
                    uuid: 'fixture',
                    totalBytes: 1000,
                    usedBytes: 0,
                    planId: 1,
                  ),
                ),
                groupsProvider.overrideWithBuild(
                  (ref, _) => ref.watch(sourceGroups),
                ),
                patchClashConfigProvider.overrideWithBuild(
                  (ref, _) => PatchClashConfig(mode: ref.watch(mode)),
                ),
                // Use upstream's actual visibility projection, without touching DB/core.
                proxiesTabStateProvider.overrideWith(
                  (ref) => ProxiesTabState(
                    groups: ref.watch(currentGroupsStateProvider).value,
                    currentGroupName: 'GLOBAL',
                    proxyCardType: ProxyCardType.standard,
                  ),
                ),
                for (final g in groups) ...[
                  selectedProxyNameProvider(g.name).overrideWithValue(g.now),
                  proxyNameProvider(g.name).overrideWithValue(null),
                  for (final p in g.all)
                    delayProvider(
                      proxyName: p.name,
                      testUrl: g.testUrl,
                    ).overrideWithValue(48),
                ],
              ],
              child: MaterialApp(
                theme: ThemeData(platform: platform),
                home: Builder(
                  builder: (context) {
                    container = ProviderScope.containerOf(context);
                    return const Scaffold(body: NodesTab());
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(XbGroupTabs), findsOneWidget);
          expect(tester.widget<XbGroupDelayAction>(find.byType(XbGroupDelayAction)).compact, isTrue);
          expect(tester.widget<XbNodeGroup>(find.byType(XbNodeGroup)).showDelayAction, isFalse);
          final capsule = find.byKey(const ValueKey('nodes-action-capsule'));
          expect(capsule, findsOneWidget);
          {
            expect(tester.getSize(capsule), const Size(157, 44));
            expect(tester.getSize(find.byKey(const ValueKey('nodes-action-capsule-face'))), const Size(157, 36));
            final delaySurface = find.byKey(const ValueKey('node-delay-press-surface'));
            final refreshSurface = find.byKey(const ValueKey('node-refresh-press-surface'));
            final divider = find.byKey(const ValueKey('nodes-action-divider'));
            expect(tester.getSize(divider), const Size(1, 16));
            expect(tester.getSize(delaySurface), const Size(76, 44));
            expect(tester.getSize(refreshSurface), const Size(76, 44));
            expect(tester.widget<Material>(delaySurface).clipBehavior, Clip.antiAlias);
            expect(tester.widget<Material>(refreshSurface).clipBehavior, Clip.antiAlias);
            Finder glyphIn(Finder action) =>
                find.descendant(of: action, matching: find.byType(GlyphIcon));
            final bolt = tester.widget<GlyphIcon>(glyphIn(delaySurface));
            final refresh = tester.widget<GlyphIcon>(glyphIn(refreshSurface));
            expect(bolt.glyph, AppGlyphs.bolt);
            expect(bolt.size, 15);
            expect(refresh.glyph, AppGlyphs.refresh);
            expect(refresh.size, 19);
            final delayLabel = find.descendant(of: delaySurface, matching: find.text('测延迟'));
            final refreshLabel = find.descendant(of: refreshSurface, matching: find.text('刷新节点'));
            for (final (icon, label) in [
              (glyphIn(delaySurface), delayLabel),
              (glyphIn(refreshSurface), refreshLabel),
            ]) {
              expect(tester.getCenter(icon).dy, closeTo(tester.getCenter(label).dy, 1));
              expect(tester.getTopRight(icon).dx, lessThan(tester.getTopLeft(label).dx));
            }
            expect(find.descendant(of: capsule, matching: find.byType(XbGroupDelayAction)), findsOneWidget);
            expect(find.descendant(of: capsule, matching: find.bySemanticsLabel('刷新节点')), findsOneWidget);
            expect(tester.getCenter(capsule).dy, closeTo(tester.getCenter(find.text('选择线路')).dy, 1));
          }
          String active() =>
              tester.widget<XbNodeGroup>(find.byType(XbNodeGroup)).group.name;
          expect(
            active(),
            'GLOBAL',
          ); // Initial entry, even though business is first.
          container.read(mode.notifier).state = Mode.rule;
          await tester.pumpAndSettle();
          expect(active(), business);
          expect(find.text('主策略'), brandB ? findsOneWidget : findsNothing);
          expect(find.text('GLOBAL', findRichText: true), findsNothing);
          expect(find.text('Hidden', findRichText: true), findsNothing);
          container.read(mode.notifier).state = Mode.global;
          await tester.pumpAndSettle();
          expect(active(), 'GLOBAL');
          expect(find.text('当前无可用线路'), findsNothing);
          expect(find.text('Hidden', findRichText: true), findsWidgets);
          // The Android toolbar reserves space for the delay action; a retained
          // off-screen tab must be scrolled into view before a pointer tap.
          await tester.ensureVisible(find.text(business, findRichText: true).first);
          await tester.pumpAndSettle();
          await tester.tap(find.text(business, findRichText: true).first);
          await tester.pumpAndSettle();
          expect(
            active(),
            brandB ? 'GLOBAL' : business,
          );
          if (brandB) {
            await tester.drag(find.byType(XbNodeGroup), const Offset(-350, 0));
            await tester.pumpAndSettle();
            expect(active(), 'GLOBAL');
            await tester.ensureVisible(find.text('GLOBAL', findRichText: true).first);
            expect(find.text('唯一策略'), findsOneWidget);
            expect(find.text('主策略'), findsNothing);
          }
          container.read(mode.notifier).state = Mode.rule;
          await tester.pumpAndSettle();
          expect(active(), business);
          expect(find.text('Hidden', findRichText: true), findsNothing);
          container.read(mode.notifier).state = Mode.global;
          await tester.pumpAndSettle();
          expect(
            active(),
            'GLOBAL',
          ); // Mode change resets entry, ordinary rebuild doesn't.
          await tester.ensureVisible(find.text(business, findRichText: true).first);
          await tester.pumpAndSettle();
          await tester.tap(find.text(business, findRichText: true).first);
          await tester.pumpAndSettle();
          container.read(sourceGroups.notifier).state = [groups[2], groups[1]];
          await tester.pumpAndSettle();
          expect(
            active(),
            'GLOBAL',
          ); // Refresh removed the browsed group; prefer GLOBAL.
          container.read(sourceGroups.notifier).state = [
            groups[1].copyWith(hidden: false),
            groups[0],
          ];
          container.read(mode.notifier).state = Mode.rule;
          await tester.pumpAndSettle();
          expect(
            find.text('GLOBAL', findRichText: true),
            brandB ? findsNothing : findsWidgets,
          );
          if (desktop) {
            tester.view.physicalSize = const Size(440, 900);
            await tester.pumpAndSettle();
            expect(find.byType(XbGroupTabs), findsOneWidget,
              reason: 'Desktop narrow windows keep the shared group selector');
          }
          container.read(mode.notifier).state = Mode.direct;
          await tester.pumpAndSettle();
          expect(find.byType(XbNodeGroup), findsNothing);
        },
      );
    }
  }
}
