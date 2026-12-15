import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart'
    show ChangeProxyParams, ChangeProxyResult, Delay, Group, PatchClashConfig, Profile, ProxiesTabState, Proxy, TestDelayParams;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/home_latency_provider.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart' show bootstrapReadyProvider;
import 'package:fl_clash/xboard/shell/adapters/xb_confirmed_route.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import 'package:fl_clash/xboard/shell/tabs/home/home_tab.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_line_card.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_speed_card.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_node_group.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import '../../helpers/test_profiles.dart';
import '_net_detection_stub.dart';
import '_node_profile_stub.dart';

const _a = Proxy(name: 'node-A', type: 'ss');
const _b = Proxy(name: 'node-B', type: 'ss');
const _entry = 'entry';
const _other = 'other';
const _first = Group(type: GroupType.Selector, name: _entry,
    now: 'node-A', all: [_a, _b, Proxy(name: _other, type: 'Selector')]);
const _second = Group(type: GroupType.Selector, name: _other,
    now: 'node-A', all: [_a, _b]);

class _Core extends Fake implements CoreHandlerInterface {
  _Core(this.groups);
  List<Group> groups;
  final picks = <String>[];
  final probes = <String>[];
  Completer<void>? hold;

  @override
  Future<ChangeProxyResult> changeProxy(ChangeProxyParams p) async {
    final target = groups.singleWhere((g) => g.name == p.groupName);
    expect(target.all.any((n) => n.name == p.proxyName), isTrue);
    picks.add('${p.groupName}:${p.proxyName}');
    groups = [for (final g in groups)
      if (g == target) g.copyWith(now: p.proxyName) else g];
    return const ChangeProxyResult(changed: true);
  }

  @override
  Future<void> closeConnections() async {}
  @override
  Future<void> resetConnections() async {}
  @override
  Future<Delay> testDelay(TestDelayParams p) async {
    probes.add(p.proxyName);
    if (hold != null) await hold!.future;
    return Delay(name: p.proxyName, url: p.testUrl, value: p.proxyName == _a.name ? 80 : 240);
  }
}

// Keep production debounce and optimistic profile writes. Replace only the
// isolate readback with the groups accepted by the synthetic Core.
class _Actions extends ProxiesAction {
  _Actions(this.core);
  final _Core core;
  @override
  Future<void> updateGroups() async {
    ref.read(groupsProvider.notifier).value = core.groups;
  }
}

ProviderContainer _routes(_Core core, Map<String, String> picks, {bool running = true}) {
  final profile = Profile(id: 2, label: 'fixture', autoUpdateDuration: Duration.zero, selectedMap: picks);
  final c = ProviderContainer(overrides: [
    confirmedNodeProfile,
    profilesProvider.overrideWith(() => TestProfiles([profile])),
    currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
    coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
    coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
    proxiesActionProvider.overrideWith(() => _Actions(core)),
    groupsProvider.overrideWithBuild((_, _) => core.groups),
    patchClashConfigProvider.overrideWithBuild((_, _) => const PatchClashConfig(mode: Mode.rule)),
    proxiesTabStateProvider.overrideWith((ref) => ProxiesTabState(
        groups: ref.watch(groupsProvider), currentGroupName: _entry,
        proxyCardType: ProxyCardType.standard)),
    isStartProvider.overrideWith((_) => running),
    suspendProvider.overrideWith((_) => false),
    userProfileProvider.overrideWith((_) async => const XbDomainSubscription(
      email: 'a@example.invalid', uuid: 'fixture', planId: 1, totalBytes: 100, usedBytes: 32,
    )),
    netDetectionOverride(),
  ]);
  addTearDown(c.dispose);
  c.listen(profilesProvider, (_, _) {});
  c.listen(currentProfileIdProvider, (_, _) {});
  c.listen(groupsProvider, (_, _) {});
  c.listen(selectedMapProvider, (_, _) {});
  c.read(authStateProvider.notifier).markAuthenticated();
  c.read(bootstrapReadyProvider.notifier).set(true);
  return c;
}

Future<void> _show(WidgetTester t, ProviderContainer c, Widget body) async {
  await t.pumpWidget(UncontrolledProviderScope(
    container: c, child: MaterialApp(
      theme: ThemeData(platform: TargetPlatform.linux),
      home: Scaffold(body: body),
    ),
  ));
  await t.pump();
  await t.pump(const Duration(milliseconds: 150));
  await t.pump();
}

Widget _rows(String name) => Consumer(builder: (_, ref, _) {
  final group = ref.watch(xbNodesAdapterProvider).nodesView(ref)
      .groups.singleWhere((g) => g.name == name);
  return XbNodeGroup(group: group, showDelayAction: false);
});

Finder _line(String name) => find.descendant(
    of: find.byType(XbLineCard), matching: find.text(name, findRichText: true));

void main() {
  for (final brand in ['brand_a', 'brand_b']) {
    group(brand, () {
      setUp(() {
        XboardConfig.bind(XboardConfig(
          subscribeUserAgent: 'test', devApiEndpoint: '', devSubscriptionEndpoint: '',
          debug: false, kIsTest: true, formA: true, flavorId: brand,
        ));
        addTearDown(XboardConfig.resetForTest);
      });

      for (final type in [GroupType.Selector, GroupType.URLTest, GroupType.Fallback]) {
        for (final stale in [false, true]) {
          testWidgets('$type removed member, saved pick=$stale', (t) async {
            final core = _Core([_first.copyWith(type: type)]);
            final c = _routes(core, stale ? {_entry: _a.name} : {}, running: false);
            await _show(t, c, _rows(_entry));
            expect(find.byIcon(Icons.check), findsOneWidget);
            expect(c.read(selectedProxyNameProvider(_entry)), _a.name);
            core.groups = [Group(type: type, name: _entry, now: _b.name, all: const [_b])];
            c.read(groupsProvider.notifier).value = core.groups;
            await t.pump();
            await t.pump();
            expect(find.text(_a.name, findRichText: true), findsNothing);
            expect(find.text(_b.name, findRichText: true), findsOneWidget);
            expect(c.read(selectedMapProvider)[_entry], stale ? _a.name : null);
            expect(c.read(selectedProxyNameProvider(_entry)), _b.name);
            expect(find.byIcon(Icons.check), findsOneWidget);
            expect(find.text('自动'), !stale && type != GroupType.Selector ? findsOneWidget : findsNothing);
            await _show(t, c, const XbLineCard());
            expect(_line(_b.name), findsOneWidget);
            if (stale) {
              c.read(groupsProvider.notifier).value = [core.groups.single.copyWith(now: null)];
              await t.pump();
              expect(_line(_b.name), findsOneWidget);
              await _show(t, c, _rows(_entry));
              // The remaining candidate is not a confirmed selection until
              // Core reports it again. A removed saved lock is not evidence.
              expect(find.text(_b.name, findRichText: true), findsOneWidget);
              expect(find.byIcon(Icons.check), findsNothing);
              expect(find.text('当前线路'), findsNothing);
              expect(find.text('自动'), findsNothing);
              c.read(groupsProvider.notifier).value = core.groups;
              await t.pump();
              await t.pump();
              expect(find.byIcon(Icons.check), findsOneWidget);
              expect(c.read(selectedMapProvider)[_entry], _a.name);
            }
            expect(core.picks, isEmpty);
          });
        }
      }

      for (final scenario in ['entry', 'independent', 'nested', 'computed']) {
        testWidgets('selection on $scenario and home sample agree', (t) async {
          final nested = scenario == 'nested';
          final computed = scenario == 'computed';
          final pick = nested || scenario == 'independent' ? _other : _entry;
          final root = nested ? _other : _a.name;
          final core = _Core([
            _first.copyWith(now: root, type: computed ? GroupType.URLTest : GroupType.Selector),
            _second,
          ]);
          final c = _routes(core, {_entry: root, _other: _a.name});
          await _show(t, c, const HomeTab());
          expect(_line(_a.name), findsOneWidget);
          expect(c.read(homeLatencyProvider).ms, 80);
          expect(core.probes, List.filled(3, _a.name));
          await _show(t, c, _rows(pick));
          await t.tap(find.text(_b.name, findRichText: true));
          await t.pump();
          if (computed || scenario == 'independent') {
            expect(c.read(homeLatencyProvider).ms, 80, reason: 'home still shows A');
          }
          await t.pump(const Duration(milliseconds: 700));
          await t.pump(const Duration(milliseconds: 700));
          await t.pump();
          expect(core.picks, ['$pick:${_b.name}']);
          expect(c.read(selectedMapProvider)[pick], _b.name);
          final changed = scenario != 'independent';
          final leaf = changed ? _b.name : _a.name;
          expect(c.read(xbConfirmedRouteProvider)?.leaf, leaf);
          await _show(t, c, const HomeTab());
          await t.pump(const Duration(seconds: 5));
          await t.pump();
          expect(_line(leaf), findsOneWidget);
          expect(core.probes, [...List.filled(3, _a.name), if (changed) ...List.filled(3, _b.name)]);
          expect(c.read(homeLatencyProvider).ms, changed ? 240 : 80);
          expect(t.widget<XbSpeedCard>(find.byType(XbSpeedCard)).latencyMs, changed ? 240 : 80);
          expect(t.takeException(), isNull);
          await t.pumpWidget(const SizedBox());
        });
      }

      testWidgets('same saved map, late Core readback supersedes in-flight sample', (t) async {
        final core = _Core([_first.copyWith(type: GroupType.URLTest)])..hold = Completer<void>();
        final c = _routes(core, {});
        await _show(t, c, const HomeTab());
        expect(core.probes, [_a.name]);
        c.read(groupsProvider.notifier).value = [core.groups.first.copyWith(now: _b.name)];
        core.hold!.complete();
        await t.pump();
        await t.pump();
        await t.pump(const Duration(seconds: 2));
        expect(_line(_b.name), findsOneWidget);
        expect(c.read(homeLatencyProvider).ms, 240);
        expect(core.probes, [_a.name, ...List.filled(3, _b.name)]);
        await t.pumpWidget(const SizedBox());
      });
    });
  }
}
