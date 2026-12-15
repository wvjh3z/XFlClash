/// UB-GAP-22/27: keep testNode and ProxiesAction real; replace only Core I/O.
library;

import 'dart:async';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/network_recovery_provider.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_group_delay_action.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_node_group.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbSpinner;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import '../../../helpers/test_profiles.dart';
import '../_node_profile_stub.dart';

class _Core extends Mock implements CoreHandlerInterface {}
const _url = 'https://fixture.invalid/delay';

void main() {
  setUpAll(() => registerFallbackValue(
    const TestDelayParams(proxyName: 'fixture', testUrl: _url, timeout: 100)));
  testWidgets('a verified route change stops the pool but keeps the 60s cooldown', (tester) async {
    final core = _Core();
    final release = Completer<void>();
    final started = <String>[];
    when(() => core.testDelay(any())).thenAnswer((call) async {
      final params = call.positionalArguments.single as TestDelayParams;
      started.add(params.proxyName);
      await release.future;
      return Delay(name: params.proxyName, url: _url, value: -1);
    });
    final nodes = List.generate(11, (i) => Proxy(name: 'n$i', type: 'ss'));
    final group = Group(name: 'G', type: GroupType.Selector, testUrl: _url, all: nodes);
    final c = ProviderContainer(overrides: [
      confirmedNodeProfile,
      coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      profilesProvider.overrideWith(() => TestProfiles([])),
      currentProfileIdProvider.overrideWithBuild((_, _) => 42),
      groupsProvider.overrideWithBuild((_, _) => [group]),
      proxiesTabStateProvider.overrideWithValue(ProxiesTabState(
        groups: [group], currentGroupName: group.name, proxyCardType: ProxyCardType.standard,
      )),
      realTestUrlProvider(_url).overrideWithValue(_url),
    ]);
    addTearDown(c.dispose);
    c.read(authStateProvider.notifier).markAuthenticated();
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: MaterialApp(
      theme: buildXbTheme(brandColor: Colors.red, brightness: Brightness.light),
      home: Scaffold(body: XbGroupDelayAction(group: XbGroupSummary(
        name: group.name, nodeCount: nodes.length, currentSelected: 'n0',
        isUrlTest: false, kind: XbGroupKind.selector, testUrl: _url,
        nodes: [for (final p in nodes) XbNodeItem(name: p.name, type: p.type)],
      ))),
    )));
    await tester.tap(find.text('测延迟'));
    await tester.pump();
    expect(started, hasLength(10));
    c.read(networkRecoveryProvider.notifier).publish(routeChanged: true);
    release.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(c.read(coreStatusProvider), CoreStatus.connected);
    expect(c.read(xbMeasuringNodesProvider), isEmpty);
    expect(started, hasLength(10), reason: 'no retry or new node on the old route');
    expect(find.text('测延迟 60s'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('nested selector retries keep the initial leaf and URL', (tester) async {
    final core = _Core();
    final first = Completer<Delay>();
    final seen = <TestDelayParams>[];
    when(() => core.testDelay(any())).thenAnswer((call) {
      seen.add(call.positionalArguments.single as TestDelayParams);
      if (seen.length == 1) return first.future;
      throw TimeoutException('no response');
    });
    const child = Group(type: GroupType.Selector, name: 'nested', now: 'A',
        testUrl: _url, all: [Proxy(name: 'A', type: 'ss'), Proxy(name: 'B', type: 'ss')]);
    const parent = Group(type: GroupType.Selector, name: 'parent',
        testUrl: _url, all: [Proxy(name: 'nested', type: 'Selector')]);
    const profile = Profile(id: 1, label: 'fixture',
        autoUpdateDuration: Duration.zero, selectedMap: {'nested': 'A'});
    final container = ProviderContainer(overrides: [
      confirmedNodeProfile,
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      profilesProvider.overrideWith(() => TestProfiles([profile])),
      currentProfileIdProvider.overrideWithBuild((_, _) => 1),
      groupsProvider.overrideWithBuild((_, _) => [parent, child]),
      proxiesTabStateProvider.overrideWith((_) => const ProxiesTabState(
          groups: [parent, child], currentGroupName: 'parent', proxyCardType: ProxyCardType.standard)),
      realTestUrlProvider(_url).overrideWithValue(_url),
    ]);
    container.read(authStateProvider.notifier).markAuthenticated();
    late WidgetRef widgetRef;
    await tester.pumpWidget(UncontrolledProviderScope(container: container,
        child: Consumer(builder: (_, ref, _) { widgetRef = ref; return const SizedBox(); })));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      container.dispose();
    });
    container.read(delayDataSourceProvider.notifier).setDelay(
        const Delay(name: 'B', url: _url, value: 123));
    final flight = const XbNodesAdapter().testGroupDelay(widgetRef, 'parent');
    await tester.pump();
    expect(seen.single.proxyName, 'A');
    container.read(profilesProvider.notifier).put(profile.copyWith(selectedMap: {'nested': 'B'}));
    first.completeError(TimeoutException('first no response'));
    await flight;
    await tester.pump(const Duration(milliseconds: 1));
    expect(seen.map((p) => p.proxyName), ['A', 'A', 'A']);
    expect(seen.map((p) => p.testUrl), everyElement(_url));
    expect(container.read(delayProvider(proxyName: 'A', testUrl: _url)), -1);
    expect(container.read(delayProvider(proxyName: 'B', testUrl: _url)), 123,
        reason: 'B was not part of this frozen measurement; do not overwrite its sample');
    expect(container.read(xbMeasuringNodesProvider), isEmpty);
  });
  for (final brand in ['brand_a', 'brand_b']) {
    for (final scenario in ['old-null', 'old-positive', 'old-negative', 'fresh-control', 'leave-retry', 'leave-pool', 'single-null', 'single-positive', 'dispose-owner', 'offline', 'drop', 'rapid-reconnect', 'profile-switch', 'profile-roundtrip', 'profile-unchanged']) {
      testWidgets('$brand production group $scenario', (tester) async {
        XboardConfig.bind(XboardConfig(subscribeUserAgent: 'gap-validation',
          devApiEndpoint: 'https://fixture.invalid', devSubscriptionEndpoint: 'https://fixture.invalid',
          flavorId: brand, kIsTest: true, debug: false, formA: true));
        final core = _Core();
        final profileCase = scenario.startsWith('profile-');
        final interrupted = scenario == 'drop' || scenario == 'rapid-reconnect';
        var calls = 0;
        final pending = <({TestDelayParams params, Completer<Delay> reply})>[];
        when(() => core.testDelay(any())).thenAnswer((invocation) async {
          final params = invocation.positionalArguments.single as TestDelayParams;
          calls++;
          if (scenario.startsWith('leave-') && calls > (scenario == 'leave-pool' ? 10 : 1)) {
            return Delay(name: params.proxyName, url: params.testUrl, value: 120);
          }
          if (interrupted || profileCase) {
            if (calls > 10) return Delay(name: params.proxyName, url: params.testUrl, value: 120);
            final reply = Completer<Delay>();
            pending.add((params: params, reply: reply));
            return reply.future;
          }
          if (scenario.startsWith('leave-') || scenario.startsWith('single-') || scenario == 'dispose-owner') {
            final reply = Completer<Delay>();
            pending.add((params: params, reply: reply));
            return reply.future;
          }
          if (scenario == 'fresh-control') {
            return Delay(name: params.proxyName, url: params.testUrl, value: calls == 1 ? -1 : 120);
          }
          throw TimeoutException('synthetic no response');
        });
        final group = Group(type: GroupType.Selector, name: 'fixture-group', testUrl: _url,
          all: List.generate(scenario == 'leave-pool' || interrupted || profileCase ? 11 : 1, (i) => Proxy(name: 'node-$i', type: 'ss')));
        final container = ProviderContainer(overrides: [
          confirmedNodeProfile,
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          profilesProvider.overrideWith(() => TestProfiles([])),
          currentProfileIdProvider.overrideWithBuild((_, _) => profileCase ? 1 : null),
          groupsProvider.overrideWithBuild((_, _) => [group]),
          proxiesTabStateProvider.overrideWith((ref) => ProxiesTabState(groups: [group],
            currentGroupName: group.name, proxyCardType: ProxyCardType.standard)),
          realTestUrlProvider(_url).overrideWithValue(_url),
        ]);
        container.read(authStateProvider.notifier).markAuthenticated();
        container.listen(coreStatusProvider, (_, _) {});
        if (profileCase) container.listen(currentProfileIdProvider, (_, _) {});
        if (scenario != 'offline') {
          container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
        }
        var ownerDisposed = false;
        final old = scenario == 'old-positive' || scenario == 'single-positive'
            ? 123 : scenario == 'old-negative' ? -1 : null;
        if (old != null) {
          container.read(delayDataSourceProvider.notifier).setDelay(
            Delay(name: 'node-0', url: _url, value: old));
        }
        late WidgetRef widgetRef;
        await tester.pumpWidget(UncontrolledProviderScope(container: container,
          child: Consumer(builder: (context, ref, child) {
            widgetRef = ref;
            if (!scenario.startsWith('single-')) return const SizedBox();
            return const MaterialApp(home: Scaffold(body: XbNodeGroup(group: XbGroupSummary(
              name: 'fixture-group', nodeCount: 1, currentSelected: 'node-0',
              isUrlTest: false, kind: XbGroupKind.selector, testUrl: _url,
              nodes: [XbNodeItem(name: 'node-0', type: 'ss', testUrl: _url)],
            ))));
          })));
        addTearDown(() async {
          await tester.pumpWidget(const SizedBox());
          if (!ownerDisposed) container.dispose();
          XboardConfig.resetForTest();
        });
        Object? failure;
        final progress = <int>[];
        final operation = scenario.startsWith('single-')
            ? const XbNodesAdapter().testNode(widgetRef, proxyName: 'node-0', type: 'ss', testUrl: _url)
            : const XbNodesAdapter().testGroupDelay(widgetRef, group.name,
                onProgress: (done, _) => progress.add(done));
        final flight = operation
          .then<void>((_) {}, onError: (Object error, StackTrace stack) { failure = error; });
        await tester.pump();
        if (profileCase) {
          expect(calls, 10);
          final id = container.read(currentProfileIdProvider.notifier);
          final unchanged = scenario == 'profile-unchanged';
          id.value = unchanged ? 1 : 2;
          if (scenario == 'profile-roundtrip') id.value = 1;
          for (final item in pending) {
            item.reply.complete(Delay(name: item.params.proxyName, url: _url, value: -1));
          }
          await flight;
          await tester.pump(const Duration(milliseconds: 100));
          expect(failure, isNull);
          expect(calls, unchanged ? 21 : 10, reason: 'ten retries plus the queued node only for the original profile');
          expect(progress, unchanged ? orderedEquals(List.generate(11, (i) => i + 1)) : isEmpty);
          expect(container.read(xbMeasuringNodesProvider), isEmpty);
          expect(container.read(delayProvider(proxyName: 'node-10', testUrl: _url)), unchanged ? 120 : null);
          return;
        }
        if (scenario == 'offline' || interrupted) {
          if (scenario != 'offline') {
            expect(calls, 10);
            container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
            if (scenario == 'rapid-reconnect') {
              container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
            }
            for (final item in pending) {
              item.reply.complete(Delay(name: item.params.proxyName, url: _url, value: -1));
            }
          }
          await flight;
          await tester.pump(const Duration(milliseconds: 100));
          expect(failure, isNull);
          expect(calls, scenario == 'offline' ? 0 : 10);
          expect(container.read(xbMeasuringNodesProvider), isEmpty);
          expect(container.read(delayProvider(proxyName: 'node-0', testUrl: _url)), isNull);
          return;
        }
        if (scenario.startsWith('single-')) {
          expect(calls, 1);
          expect(container.read(delayTestPhaseProvider(proxyName: 'node-0', testUrl: _url)), isNotNull);
          expect(container.read(xbMeasuringNodesProvider), isEmpty);
          expect(find.byType(XbSpinner), findsOneWidget);
          if (old != null) expect(find.text('61ms'), findsNothing);
          pending.single.reply.complete(const Delay(name: 'node-0', url: _url, value: 120));
        }
        if (scenario.startsWith('leave-')) {
          expect(calls, scenario == 'leave-pool' ? 10 : 1);
          await tester.pumpWidget(const SizedBox());
          for (final item in pending) {
            item.reply.complete(Delay(name: item.params.proxyName, url: item.params.testUrl,
              value: scenario == 'leave-retry' ? -1 : 120));
          }
        }
        if (scenario == 'dispose-owner') {
          expect(calls, 1);
          await tester.pumpWidget(const SizedBox());
          container.dispose();
          ownerDisposed = true;
          pending.single.reply.complete(const Delay(name: 'node-0', url: _url, value: -1));
        }
        await flight;
        // Reads after the widget leaves use Riverpod's zero-delay disposal
        // scheduler; allow that normal scheduling turn before checking teardown.
        await tester.pump(const Duration(milliseconds: 1));
        if (!ownerDisposed) expect(container.read(xbMeasuringNodesProvider), isEmpty);
        if (ownerDisposed) {
          expect(failure, isNull);
          expect(calls, 1);
        } else if (scenario.startsWith('leave-')) {
          expect(failure, isNull, reason: 'production pooled tasks must not read a disposed WidgetRef');
          expect(calls, scenario == 'leave-pool' ? 11 : 2);
        } else {
          expect(failure, isNull);
          expect(calls, scenario.startsWith('old-') ? 3 : scenario == 'fresh-control' ? 2 : 1);
          expect(container.read(delayProvider(proxyName: 'node-0', testUrl: _url)),
            scenario == 'fresh-control' || scenario.startsWith('single-') ? 120 : -1);
        }
      });
    }
  }
}
