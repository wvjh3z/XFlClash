import 'dart:ui' show SemanticsAction;

import 'package:emoji_regex/emoji_regex.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_group_tabs.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_ui_compatibility.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as material;
import 'package:prism_ui/prism_ui.dart' as prism;

XbGroupSummary group(String name) => XbGroupSummary(
  name: name,
  nodeCount: 0,
  currentSelected: '',
  isUrlTest: false,
  kind: XbGroupKind.selector,
  nodes: const [],
);

class Fixture {
  Fixture(int count)
    : groups = List.generate(count, (i) => group('🇭🇰 分组 ${i + 1}'));
  List<XbGroupSummary> groups;
  String? selection;
  bool visible = true;
  int targetNonce = 0;
  int outsideCalls = 0;
  final calls = <String>[];
  final navigator = GlobalKey<NavigatorState>();
  late StateSetter update;
}

Future<Fixture> pumpGroups(
  WidgetTester tester, {
  int count = 12,
  double width = 390,
  Brightness brightness = Brightness.light,
  bool outsideAction = false,
  bool trailing = false,
  bool desktop = false,
  XbGroupPolicy? policy,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.reset);
  final fixture = Fixture(count);
  if (policy != null) {
    fixture.groups.insert(0, group('🖐️ 手动选择'));
    if (policy == XbGroupPolicy.global) fixture.groups.insert(0, group('GLOBAL'));
  }
  await tester.pumpWidget(
    prism.PrismApp(
      navigatorKey: fixture.navigator,
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        AppUiLocalizations.delegate,
        ...material.GlobalMaterialLocalizations.delegates,
      ],
      theme: prism.ThemeData(brightness: brightness),
      emojiFont: (family: 'Twemoji', pattern: emojiRegex()),
      builder: (_, child) => XbUiCompatibilityHost(child: child!),
      home: material.Scaffold(
        body: StatefulBuilder(
          builder: (_, setState) {
            fixture.update = setState;
            if (!fixture.visible) return const Text('owner removed');
            final content = XbGroupTabs(
              groups: fixture.groups,
              policy: policy ?? XbGroupPolicy.rule,
              selected: fixture.selection ?? fixture.groups.first.name,
              targetNonce: fixture.targetNonce,
              headerBuilder: trailing
                  ? (_, group) => SizedBox(height: 44, child: Text('action:${group.name}'))
                  : null,
              toolbarBuilder: desktop ? (_, group, strip) => SizedBox(
                height: 58, child: Row(children: [
                  const Text('选择线路'), Expanded(child: strip), const Text('操作'),
                ]),
              ) : null,
              header: const SizedBox(
                height: 56,
                child: Center(child: Text('group header')),
              ),
              onSelected: (name) {
                fixture.calls.add(name);
                setState(() => fixture.selection = name);
              },
              groupBuilder: (_, group) =>
                  Center(child: Text('content:${group.name}')),
            );
            return Column(
              children: [
                Expanded(child: trailing
                    ? material.Theme(
                        data: buildXbTheme(brandColor: const Color(0xffd92e1a), brightness: brightness),
                        child: content,
                      )
                    : content),
                if (outsideAction)
                  material.TextButton(
                    onPressed: () => fixture.outsideCalls++,
                    child: const Text('outside action'),
                  ),
              ],
            );
          },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return fixture;
}

Future<void> openMenu(WidgetTester tester) async {
  await tester.tap(find.byType(prism.IconButton));
  await tester.pump();
  expect(find.byType(prism.PopupMenu), findsOneWidget);
}

Future<void> pickLast(WidgetTester tester, Fixture fixture) async {
  final item = find.descendant(
    of: find.byType(prism.PopupMenu),
    matching: find.text(fixture.groups.last.name, findRichText: true),
  );
  final scroll = find.descendant(
    of: find.byType(prism.PopupMenu),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(item, 180, scrollable: scroll);
  // The native menu intentionally exposes half a row and has an elastic
  // release. Existence/partial visibility is not a valid tap target yet.
  await tester.ensureVisible(item);
  await tester.pumpAndSettle();
  final visible = tester.getRect(item).intersect(tester.getRect(scroll));
  expect(visible.height, greaterThanOrEqualTo(tester.getSize(item).height - 1));
  await tester.tap(item);
}

void main() {
  testWidgets('desktop resize reveals the active chip without changing groups', (tester) async {
    final fixture = await pumpGroups(tester, count: 10, width: 1900, desktop: true);
    final last = find.text(fixture.groups.last.name, findRichText: true);
    await tester.tap(last);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(600, 800);
    await tester.pumpAndSettle();
    expect(find.byTooltip('展开全部分组'), findsOneWidget);
    expect(last.hitTestable(), findsOneWidget);
    expect(fixture.calls, [fixture.groups.last.name]);
  });

  for (final desktop in [false, true]) {
    testWidgets('policy badge straddles the unmoved chip: desktop=$desktop', (tester) async {
      const manual = '🖐️ 手动选择';
      final fixture = await pumpGroups(tester, desktop: desktop);
      fixture.update(() => fixture.groups.insert(0, group(manual)));
      await tester.pumpAndSettle();
      Rect chipRect(String name) {
        final label = find.text(name, findRichText: true);
        final chip = find.ancestor(of: label, matching: find.byType(
          desktop ? material.InkWell : prism.Card,
        )).first;
        return tester.getRect(chip);
      }

      final before = chipRect(manual);
      final neighbor = fixture.groups[1].name;
      final neighborBefore = chipRect(neighbor);
      await pumpGroups(tester, desktop: desktop, policy: XbGroupPolicy.rule);
      expect(chipRect(manual), before);
      expect(chipRect(neighbor), neighborBefore);
      final badge = tester.getRect(find.text('主策略'));
      expect(badge.top, lessThan(before.top));
      expect(badge.bottom, greaterThan(before.top));
    });
    for (final policy in [XbGroupPolicy.rule, XbGroupPolicy.global]) {
      testWidgets('policy menu: desktop=$desktop, $policy', (tester) async {
        final fixture = await pumpGroups(tester, desktop: desktop, policy: policy);
        final global = policy == XbGroupPolicy.global;
        if (desktop) {
          final label = find.text(global ? 'GLOBAL' : '🖐️ 手动选择', findRichText: true);
          final chip = find.ancestor(of: label, matching: find.byType(material.InkWell)).first;
          expect(tester.getSize(chip).height, 33);
        }
        await tester.tap(find.byTooltip('展开全部分组'));
        await tester.pumpAndSettle();
        final menu = find.byKey(const ValueKey('desktop-group-menu'));
        if (desktop) {
          expect(tester.getSize(menu).width, 200);
        } else {
          final rows = find.descendant(of: menu, matching: find.byType(material.ListTile));
          expect(tester.getSize(rows.first).height, 44);
          expect(tester.getSize(menu).height, 7.5 * 44 + 16);
          expect(tester.getSize(menu).width, inInclusiveRange(160,280));
        }
        final manual = find.descendant(of: menu, matching: find.text('🖐️ 手动选择', findRichText: true));
        expect(find.descendant(of: menu, matching: find.text(global ? '唯一策略' : '主策略')), findsOneWidget);
        expect(tester.widget<material.ListTile>(find.ancestor(of: manual, matching: find.byType(material.ListTile))).enabled, !global);
        await tester.tap(manual);
        await tester.pumpAndSettle();
        expect(menu, global ? findsOneWidget : findsNothing);
        expect(fixture.calls, isEmpty);
      });
    }
  }

  testWidgets('desktop menu re-selection reveals a manually scrolled-away chip', (tester) async {
    final fixture = await pumpGroups(tester, desktop: true);
    final horizontal = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
    ).first;
    final position = tester.state<ScrollableState>(horizontal).position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
    final first = find.text(fixture.groups.first.name, findRichText: true);
    expect(first.hitTestable(), findsNothing);
    await tester.tap(find.byTooltip('展开全部分组'));
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('desktop-group-menu'));
    await tester.tap(find.descendant(of: menu, matching: first));
    await tester.pumpAndSettle();
    expect(menu, findsNothing);
    expect(first.hitTestable(), findsOneWidget);
    expect(fixture.calls, isEmpty);
  });

  for (final count in [6, 40]) {
    testWidgets(
      'desktop overflow: $count groups fit content or scroll to the last',
      (tester) async {
        final fixture = await pumpGroups(tester, count: count, desktop: true);
        final arrow = find.byTooltip('展开全部分组');
        expect(arrow, findsOneWidget);
        await tester.tap(arrow);
        await tester.pumpAndSettle();
        final menu = find.byKey(const ValueKey('desktop-group-menu'));
        final rect = tester.getRect(menu);
        expect(rect.top, greaterThan(30));
        expect(rect.bottom, count == 6 ? lessThan(600) : closeTo(800, 1));
        final item = find.descendant(
          of: menu,
          matching: find.text(fixture.groups.last.name, findRichText: true),
        );
        await tester.scrollUntilVisible(
          item,
          160,
          scrollable: find.descendant(
            of: menu,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
        expect(fixture.selection, fixture.groups.last.name);
        await tester.tap(arrow);
        await tester.pumpAndSettle();
        expect(item.hitTestable(), findsOneWidget);
        if (count == 6) {
          tester.view.physicalSize = const Size(1600, 800);
          await tester.pumpAndSettle();
          expect(menu, findsNothing);
          expect(arrow, findsNothing);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('header action follows selected group without crowding the overflow menu', (tester) async {
    final fixture = await pumpGroups(tester, width: 360, trailing: true);
    final chipContext = tester.element(find.byType(prism.Card).first);
    expect(prism.Theme.of(chipContext).colorScheme.surfaceBright,
        material.Theme.of(chipContext).colorScheme.surfaceContainerLow);
    expect(prism.Theme.of(chipContext).scaffoldBackgroundColor,
        material.Theme.of(chipContext).scaffoldBackgroundColor);
    expect(find.text('action:${fixture.groups.first.name}'), findsOneWidget);
    await openMenu(tester);
    await pickLast(tester, fixture);
    await tester.pumpAndSettle();
    expect(find.text('action:${fixture.groups.last.name}'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  setUp(() {
    final original = WidgetController.hitTestWarningShouldBeFatal;
    WidgetController.hitTestWarningShouldBeFatal = true;
    addTearDown(() => WidgetController.hitTestWarningShouldBeFatal = original);
  });
  for (final brightness in Brightness.values) {
    testWidgets(
      '${brightness.name}: native popup opens, returns, selects once and reveals Emoji tab',
      (tester) async {
        final fixture = await pumpGroups(tester, brightness: brightness);
        await openMenu(tester);
        final route = ModalRoute.of(
          tester.element(find.byType(prism.PopupMenu)),
        )!;
        expect(route.transitionDuration, greaterThan(Duration.zero));
        await tester.pump(const Duration(milliseconds: 80));
        expect(
          route.animation!.value,
          lessThan(1),
          reason: 'Opening is not replaced by a static menu',
        );
        await tester.pumpAndSettle();
        final menu = tester.widget<prism.PopupMenu>(
          find.byType(prism.PopupMenu),
        );
        expect(menu.maxVisibleItems, 7);
        expect(menu.items.length, 12);
        expect(
          menu.items.where((item) => item.checked == true).single.label,
          fixture.groups.first.name,
        );
        expect(
          find.descendant(
            of: find.byType(prism.PopupMenu),
            matching: find.byType(prism.EmojiText),
          ),
          findsWidgets,
        );
        await pickLast(tester, fixture);
        await tester.pump();
        expect(
          fixture.calls,
          isEmpty,
          reason: 'Selection waits for the native return animation',
        );
        await tester.pumpAndSettle();
        expect(fixture.calls, [fixture.groups.last.name]);
        expect(find.byType(prism.PopupMenu), findsNothing);
        expect(
          find.text('content:${fixture.groups.last.name}'),
          findsOneWidget,
        );
        final tab = find.text(fixture.groups.last.name, findRichText: true);
        expect(tab, findsOneWidget);
        final bounds = tester.getRect(tab);
        expect(bounds.left, greaterThanOrEqualTo(0));
        expect(bounds.right, lessThanOrEqualTo(390));
        expect(fixture.navigator.currentState!.canPop(), isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('No overflow has no arrow or popup', (tester) async {
    await pumpGroups(tester, count: 2, width: 800);
    expect(find.byType(prism.IconButton), findsNothing);
    expect(find.byType(prism.PopupAnchor), findsNothing);
    expect(find.byType(prism.PopupMenu), findsNothing);
  });

  testWidgets('Back closes local menu without leaving owner', (tester) async {
    final fixture = await pumpGroups(tester);
    await openMenu(tester);
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(prism.PopupMenu), findsNothing);
    expect(find.byType(XbGroupTabs), findsOneWidget);
    expect(fixture.calls, isEmpty);
  });

  testWidgets(
    'Outside tap dismisses menu without activating the shell action',
    (tester) async {
      final fixture = await pumpGroups(tester, outsideAction: true);
      await openMenu(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('outside action'));
      await tester.pumpAndSettle();
      expect(find.byType(prism.PopupMenu), findsNothing);
      expect(fixture.outsideCalls, 0);
      await tester.tap(find.text('outside action'));
      await tester.pumpAndSettle();
      expect(fixture.outsideCalls, 1);
    },
  );

  for (final activations in [1, 2]) {
    testWidgets(
      'Menu activation $activations times cannot pop the local content page',
      (tester) async {
        final semantics = tester.ensureSemantics();
        try {
          final fixture = await pumpGroups(tester);
          await openMenu(tester);
          await tester.pumpAndSettle();
          final name = fixture.groups[1].name;
          final label = find.descendant(
            of: find.byType(prism.PopupMenu),
            matching: find.text(name, findRichText: true),
          );
          final item = find.ancestor(
            of: label,
            matching: find.byType(prism.PressRegion),
          );
          final node = tester.getSemantics(item.first);
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
            reason:
                'The negative control must invoke the actionable row, not its text leaf',
          );
          final owner =
              tester.binding.renderViews.single.owner!.semanticsOwner!;
          for (var i = 0; i < activations; i++) {
            owner.performAction(node.id, SemanticsAction.tap);
          }
          await tester.pumpAndSettle();
          expect(fixture.calls, [name]);
          expect(find.text('content:$name'), findsOneWidget);
          expect(find.byType(XbGroupTabs), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  for (final removeOwner in [false, true]) {
    testWidgets(
      'Deferred pick is ignored after ${removeOwner ? 'owner removal' : 'group replacement'}',
      (tester) async {
        final fixture = await pumpGroups(tester);
        await openMenu(tester);
        await tester.pumpAndSettle();
        await pickLast(tester, fixture);
        await tester.pump();
        expect(fixture.calls, isEmpty);
        fixture.update(() {
          if (removeOwner) {
            fixture.visible = false;
          } else {
            fixture.groups = [group('🇯🇵 新分组')];
            fixture.selection = fixture.groups.first.name;
          }
        });
        await tester.pumpAndSettle();
        expect(fixture.calls, isEmpty);
        expect(find.byType(prism.PopupMenu), findsNothing);
        expect(
          find.text(removeOwner ? 'owner removed' : 'content:🇯🇵 新分组'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('External group target closes old menu and follows the new tab', (
    tester,
  ) async {
    final fixture = await pumpGroups(tester);
    await openMenu(tester);
    await tester.pumpAndSettle();
    fixture.update(() => fixture.selection = fixture.groups.last.name);
    await tester.pumpAndSettle();
    expect(find.byType(prism.PopupMenu), findsNothing);
    expect(find.text('content:${fixture.groups.last.name}'), findsOneWidget);
    expect(
      fixture.calls,
      isEmpty,
      reason: 'External target is not a second user action',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Native page swipe keeps the selected group in sync', (
    tester,
  ) async {
    final fixture = await pumpGroups(tester, count: 3);
    await tester.drag(find.byType(prism.TabBarView), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(fixture.selection, fixture.groups[1].name);
    expect(find.text('content:${fixture.groups[1].name}'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Repeated external target closes menu even when group is unchanged',
    (tester) async {
      final fixture = await pumpGroups(tester);
      await openMenu(tester);
      await tester.pumpAndSettle();
      fixture.update(() => fixture.targetNonce++);
      await tester.pumpAndSettle();
      expect(find.byType(prism.PopupMenu), findsNothing);
      expect(fixture.calls, isEmpty);
      expect(find.text('content:${fixture.groups.first.name}'), findsOneWidget);
    },
  );
}
