import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart' show AppGlyphs, GlyphIcon;
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_line_card.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/nodes_tab.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_node_group.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_group_delay_action.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_group_tabs.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import '../_node_profile_stub.dart';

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
      testWidgets('$brand $platform 直接进入和首页定位都标在最深可见跳', (tester) async {
        tester.view.physicalSize = platform == TargetPlatform.android
            ? const Size(390, 760)
            : const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        XboardConfig.bind(XboardConfig(
          subscribeUserAgent: 'test', devApiEndpoint: '', devSubscriptionEndpoint: '',
          debug: false, kIsTest: true, flavorId: brand == 'Daishu' ? 'brand_b' : 'brand_a',
        ));
        addTearDown(XboardConfig.resetForTest);
        const groups = [
          Group(name: 'Root', type: GroupType.Selector, hidden: false, now: 'Branch',
            all: [Proxy(name: 'Branch', type: 'Selector')]),
          Group(name: 'Branch', type: GroupType.Selector, hidden: false, now: 'Auto',
            all: [Proxy(name: 'Auto', type: 'URLTest')]),
          Group(name: 'Auto', type: GroupType.URLTest, hidden: true, now: 'Tokyo',
            all: [Proxy(name: 'Tokyo', type: 'ss')]),
        ];
        final c = ProviderContainer(overrides: [
          authStateProvider.overrideWith(_SignedIn.new),
          confirmedNodeProfile,
          userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
            email: 'fixture@example.test', uuid: 'fixture', totalBytes: 1000, usedBytes: 0, planId: 1,
          )),
          groupsProvider.overrideWithValue(groups),
          selectedMapProvider.overrideWith((_) => const {}),
          patchClashConfigProvider.overrideWithBuild((_, _) => const PatchClashConfig(mode: Mode.rule)),
          proxiesTabStateProvider.overrideWith((ref) => ProxiesTabState(
            groups: ref.watch(currentGroupsStateProvider).value,
            currentGroupName: 'Root', proxyCardType: ProxyCardType.standard,
          )),
          for (final group in groups)
            delayProvider(proxyName: group.now!, testUrl: null).overrideWithValue(48),
        ]);
        addTearDown(c.dispose);
        Future<void> show(Widget body) async {
          await tester.pumpWidget(UncontrolledProviderScope(
            container: c,
            child: MaterialApp(theme: ThemeData(platform: platform), home: Scaffold(body: body)),
          ));
          await tester.pumpAndSettle();
        }
        void expectBranch({String? scroll}) {
          final list = tester.widget<XbNodeGroup>(find.byType(XbNodeGroup));
          expect(list.group.name, 'Branch');
          expect(list.currentNode, 'Auto');
          expect(list.scrollToNode, scroll);
          expect(find.text('Tokyo', findRichText: true), findsNothing);
          expect(find.text('当前线路'), findsOneWidget);
          expect(find.byIcon(Icons.check), findsOneWidget);
        }
        await show(const NodesTab());
        expectBranch();
        NodesTab? target;
        await show(XbLineCard(onTapToNodes: (group, node) {
          target = NodesTab(targetGroup: group, targetNode: node, targetNonce: 1);
        }));
        await tester.tap(find.text('Tokyo', findRichText: true));
        expect(target?.targetGroup, 'Auto');
        await show(target!);
        expectBranch(scroll: 'Auto');
      });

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
          final business = brandB ? '🖐️ 手动选择' : '手动选择';
          final groups = [
            Group(
              name: business,
              type: GroupType.Selector,
              hidden: false,
              now: 'node-a',
              all: const [
                Proxy(name: 'DIRECT', type: 'Direct'),
                Proxy(name: 'node-a', type: 'ss'),
                Proxy(name: 'REJECT', type: 'Reject'),
              ],
            ),
            const Group(
              name: 'GLOBAL',
              type: GroupType.Selector,
              hidden: true,
              now: 'node-b',
              all: [
                Proxy(name: 'node-b', type: 'ss'),
                Proxy(name: 'node-d', type: 'ss'),
              ],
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
                confirmedNodeProfile,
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
                selectedMapProvider.overrideWith((_) => const {}),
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
                ],
                for (final key in {for (final g in groups) for (final p in g.all) (p.name, g.testUrl)})
                  delayProvider(proxyName: key.$1, testUrl: key.$2).overrideWithValue(48),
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
          Iterable<String> tabNames() =>
              tester.widget<XbGroupTabs>(find.byType(XbGroupTabs)).groups.map((g) => g.name);
          Iterable<String> members() => tester.widget<XbNodeGroup>(find.byType(XbNodeGroup))
              .group.nodes.map((node) => node.name);
          expect(
            active(),
            'GLOBAL',
          ); // Initial entry, even though business is first.
          expect(tabNames(), ['GLOBAL', business, 'Hidden']);
          expect(members(), ['node-b', 'node-d']);
          expect(groups[1].all.first.name, 'node-b');
          expect(find.text('当前线路'), findsOneWidget);
          expect(find.byIcon(Icons.check), findsOneWidget);
          container.read(mode.notifier).state = Mode.rule;
          await tester.pumpAndSettle();
          expect(active(), business);
          expect(tabNames(), [business]);
          expect(members(), ['DIRECT', 'node-a', 'REJECT']);
          expect(find.text('当前线路'), findsOneWidget);
          expect(find.text('node-a', findRichText: true), findsOneWidget);
          expect(find.text('主策略'), findsOneWidget);
          expect(find.text('GLOBAL', findRichText: true), findsNothing);
          expect(find.text('Hidden', findRichText: true), findsNothing);
          container.read(mode.notifier).state = Mode.global;
          await tester.pumpAndSettle();
          expect(active(), 'GLOBAL');
          expect(tabNames(), ['GLOBAL', business, 'Hidden']);
          expect(members(), ['node-b', 'node-d']);
          expect(find.text('当前线路'), findsOneWidget);
          expect(find.text('node-b', findRichText: true), findsOneWidget);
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
            'GLOBAL',
          );
          await tester.drag(find.byType(XbNodeGroup), const Offset(-350, 0));
          await tester.pumpAndSettle();
          expect(active(), 'GLOBAL');
          await tester.ensureVisible(find.text('GLOBAL', findRichText: true).first);
          expect(find.text('唯一策略'), findsOneWidget);
          expect(find.text('主策略'), findsNothing);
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
          expect(tabNames(), ['GLOBAL', 'Hidden']);
          container.read(sourceGroups.notifier).state = [
            groups[1].copyWith(hidden: false),
            groups[0],
          ];
          container.read(mode.notifier).state = Mode.rule;
          await tester.pumpAndSettle();
          expect(
            find.text('GLOBAL', findRichText: true),
            findsNothing,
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
