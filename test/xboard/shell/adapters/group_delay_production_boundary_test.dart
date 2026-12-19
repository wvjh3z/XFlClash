/// UB-GAP-22/27: keep testNode and ProxiesAction real; replace only Core I/O.
library;

import 'dart:async';
import 'package:fl_clash/common/constant.dart' show maxConcurrentDelayTests;
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/core/spill.dart' show CoreResultModel;
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/providers.dart' show ProxiesAction, proxiesActionProvider;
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
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../helpers/test_profiles.dart';
import '../_node_profile_stub.dart';

class _Core extends Mock implements CoreHandlerInterface {}

class _GuardProbe extends CoreHandlerInterface {
  final guards = <Duration?>[];

  @override
  Future<Object?> invokeMethod({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
    CoreResultModel? model,
  }) async {
    guards.add(timeout);
    return {'name': 'A', 'url': _url, 'value': 100};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _GroupReads extends ProxiesAction {
  int reads = 0;
  @override
  Future<void> updateGroups() async {
    reads++;
  }
}
const _url = 'https://fixture.invalid/delay';

void main() {
  setUpAll(() => registerFallbackValue(
    const TestDelayParams(proxyName: 'fixture', testUrl: _url, timeout: 100)));

  test('legacy request keeps 30s; fixed probe gets queue + probe + 5s', () async {
    final old = Delay.fromJson({'name': 'A', 'url': _url, 'value': 8000});
    expect(old.timeout, isNull);
    expect(old.toJson(), isNot(contains('timeout')));
    final handler = _GuardProbe();
    const request = TestDelayParams(proxyName: 'A', testUrl: _url, timeout: 8000);
    await handler.testDelay(request);
    await handler.testDelay(request.copyWith(timeout: 15000, fixed: true));
    expect(handler.guards, const [Duration(seconds: 30), Duration(seconds: 35)]);
  });

  testWidgets('主动测速回执合并分组刷新，断核后不再调用', (tester) async {
    final reads = _GroupReads();
    final c = ProviderContainer(overrides: [
      proxiesActionProvider.overrideWith(() => reads),
      profilesProvider.overrideWith(() => TestProfiles([])),
      coreHandlerProvider.overrideWithValue(CoreController.scoped(_Core())),
    ]);
    addTearDown(c.dispose);
    c.read(initProvider.notifier).value = true;
    c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    final actions = c.read(proxiesActionProvider.notifier);
    const sample = Delay(url: _url, name: 'A', value: 123, timeout: 15000);
    actions.publishFixedDelay(sample);
    await tester.pump(const Duration(seconds: 4));
    actions.publishFixedDelay(sample);
    await tester.pump(const Duration(seconds: 4));
    expect(reads.reads, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(reads.reads, 1);
    actions.publishFixedDelay(sample);
    c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pump(const Duration(seconds: 6));
    expect(reads.reads, 1);
  });

  for (final (single, replies, expected) in [
    (true, [8000], 8000),
    (true, [14249], 14249),
    (true, [14250, 124], 124),
    (true, [-1, 14251], 14251),
    (true, [14999, -1], -1),
    (true, [-2], -2),
    (false, [8000], 8000),
    (false, [14250, 120], 120),
    (false, [-1, 14999, 150], 150),
    (false, [14999, 14998, 14997], 14997),
    (false, [14999, -1, -1], -1),
  ]) {
    testWidgets('fixed 15s single=$single replies=$replies', (tester) async {
      final core = _Core();
      final requests = <TestDelayParams>[];
      when(() => core.testDelay(any())).thenAnswer((call) async {
        final params = call.positionalArguments.single as TestDelayParams;
        requests.add(params);
        return Delay.fromJson({
          'name': params.proxyName, 'url': params.testUrl,
          'value': replies[requests.length - 1], 'timeout': 15000,
        });
      });
      const group = Group(name: 'G', type: GroupType.Selector, testUrl: _url,
          all: [Proxy(name: 'A', type: 'ss')]);
      final c = ProviderContainer(overrides: [
        confirmedNodeProfile,
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        appSettingProvider.overrideWithBuild((_, _) => const AppSettingProps(delayTestTimeout: 2000)),
        profilesProvider.overrideWith(() => TestProfiles([])),
        groupsProvider.overrideWithValue(const [group]),
        proxiesTabStateProvider.overrideWith((_) => const ProxiesTabState(
          groups: [group], currentGroupName: 'G', proxyCardType: ProxyCardType.standard,
        )),
        realTestUrlProvider(_url).overrideWithValue(_url),
      ]);
      addTearDown(c.dispose);
      c.read(authStateProvider.notifier).markAuthenticated();
      late WidgetRef owner;
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: Consumer(
        builder: (_, ref, _) {
          owner = ref;
          return const SizedBox.shrink();
        },
      )));
      const adapter = XbNodesAdapter();
      final progress = <int>[];
      if (single) {
        final result = await adapter.testNode(owner, proxyName: 'A', type: 'ss', testUrl: _url);
        expect(result?.timeout, 15000);
        expect(result?.value, expected);
      } else {
        await adapter.testGroupDelay(owner, 'G', onProgress: (done, _) => progress.add(done));
        expect(progress, [1]);
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(requests, hasLength(replies.length));
      for (final request in requests) {
        expect(request.toJson(), containsPair('fixed', true));
        expect(request.timeout, 15000);
      }
      expect(c.read(delayProvider(proxyName: 'A', testUrl: _url)), expected);
      expect(c.read(xbMeasuringNodesProvider), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final single in [true, false]) {
    for (final queued in [true, false]) {
      testWidgets('临界复测失效：single=$single，${queued ? '排队时换网' : 'SDK 已换号但客户端未完成登录'}', (tester) async {
        final core = _Core();
        final first = Completer<int>();
        final blockers = Completer<int>();
        var probes = 0, occupied = 0;
        when(() => core.testDelay(any())).thenAnswer((call) async {
          final params = call.positionalArguments.single as TestDelayParams;
          final int value;
          if (params.proxyName == 'A') {
            value = ++probes == 1 ? await first.future : 120;
          } else {
            occupied++;
            value = await blockers.future;
          }
          return Delay(name: params.proxyName, url: params.testUrl, value: value, timeout: 15000);
        });
        const group = Group(name: 'G', type: GroupType.Selector, testUrl: _url,
            all: [Proxy(name: 'A', type: 'ss')]);
        final c = ProviderContainer(overrides: [
          confirmedNodeProfile,
          coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          profilesProvider.overrideWith(() => TestProfiles([])),
          groupsProvider.overrideWithValue(const [group]),
          proxiesTabStateProvider.overrideWith((_) => const ProxiesTabState(
            groups: [group], currentGroupName: 'G', proxyCardType: ProxyCardType.standard,
          )),
          realTestUrlProvider(_url).overrideWithValue(_url),
        ]);
        final auth = c.read(authStateProvider.notifier);
        if (queued) {
          auth.markAuthenticated();
        } else {
          SharedPreferences.setMockInitialValues({});
          final instance = sdk.XBoardSDK.instance;
          await tester.runAsync(() async {
            await instance.initialize('https://fixture.invalid', customStorage: MemoryTokenStorage());
            await instance.saveToken('fixture-A');
          });
          addTearDown(instance.dispose);
          auth.bindSdkSessions(instance);
          expect(await tester.runAsync(() => auth.completeAuthentication()), isTrue);
        }
        addTearDown(c.dispose);
        final revision = auth.sessionRevision;
        late WidgetRef owner;
        await tester.pumpWidget(UncontrolledProviderScope(container: c, child: Consumer(
          builder: (_, ref, _) {
            owner = ref;
            return const SizedBox.shrink();
          },
        )));
        const adapter = XbNodesAdapter();
        Future<Delay?> manual(String name) =>
            adapter.testNode(owner, proxyName: name, type: 'ss', testUrl: _url);
        final operation = single ? manual('A') : adapter.testGroupDelay(owner, 'G');
        await tester.pump();
        expect(probes, 1);
        final others = [
          if (queued) for (var i = 0; i < maxConcurrentDelayTests; i++) manual('other$i'),
        ];
        if (!queued) {
          await tester.runAsync(() async => sdk.XBoardSDK.instance.saveToken('fixture-B'));
          expect(auth.sessionRevision, revision);
          expect(auth.isSessionCurrent(revision), isFalse);
        }
        first.complete(14250);
        await tester.pump();
        if (queued) {
          expect(occupied, maxConcurrentDelayTests);
          expect(probes, 1);
          c.read(verifiedRouteEpochProvider.notifier).advance();
          blockers.complete(200);
        }
        await tester.pump();
        await operation;
        await Future.wait(others);
        await tester.pump(const Duration(milliseconds: 200));
        expect(probes, 1);
        expect(c.read(delayProvider(proxyName: 'A', testUrl: _url)), queued ? 14250 : isNull);
        expect(c.read(delayProvider(proxyName: 'other0', testUrl: _url)), isNull);
        expect(c.read(pendingDelayTestsProvider), isEmpty);
        expect(c.read(xbMeasuringNodesProvider), isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });
    }
  }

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
  for (final sameUrl in [true, false]) {
    testWidgets('直接节点与嵌套组仅在叶子和 URL 均相同时共用三次预算：$sameUrl', (tester) async {
      final core = _Core();
      final seen = <TestDelayParams>[];
      when(() => core.testDelay(any())).thenAnswer((call) async {
        final params = call.positionalArguments.single as TestDelayParams;
        seen.add(params);
        return Delay(name: params.proxyName, url: params.testUrl, value: 14999, timeout: 15000);
      });
      const leaf = Proxy(name: 'A', type: 'ss');
      const parent = Group(name: 'G', type: GroupType.Selector, testUrl: _url,
          all: [leaf, Proxy(name: 'child', type: 'Selector')]);
      final child = Group(name: 'child', type: GroupType.Selector, now: 'A',
          testUrl: sameUrl ? _url : '$_url/other', all: const [leaf]);
      final c = ProviderContainer(overrides: [
        confirmedNodeProfile,
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        profilesProvider.overrideWith(() => TestProfiles([])),
        groupsProvider.overrideWithValue([parent, child]),
        proxiesTabStateProvider.overrideWith((_) => ProxiesTabState(
          groups: [parent, child], currentGroupName: 'G', proxyCardType: ProxyCardType.standard,
        )),
        realTestUrlProvider(_url).overrideWithValue(_url),
      ]);
      addTearDown(c.dispose);
      c.read(authStateProvider.notifier).markAuthenticated();
      late WidgetRef owner;
      await tester.pumpWidget(UncontrolledProviderScope(container: c, child: Consumer(
        builder: (_, ref, _) {
          owner = ref;
          return const SizedBox.shrink();
        },
      )));
      const adapter = XbNodesAdapter();
      final progress = <(int, int)>[];
      await adapter.testGroupDelay(owner, 'G', onProgress: (done, total) => progress.add((done, total)));
      expect(progress, [(1, 2), (2, 2)]);
      expect(seen.map((p) => p.proxyName), everyElement('A'));
      expect(seen.where((p) => p.testUrl == _url), hasLength(3));
      expect(seen.where((p) => p.testUrl == '$_url/other'), hasLength(sameUrl ? 0 : 3));
      expect(c.read(xbMeasuringNodesProvider), isEmpty);
      seen.clear();
      await adapter.refresh(owner);
      expect(seen, hasLength(sameUrl ? 3 : 6));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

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
    for (final scenario in ['old-null', 'old-positive', 'old-negative', 'fresh-control', 'leave-retry', 'leave-pool', 'single-null', 'single-positive', 'single-no-reply', 'dispose-owner', 'offline', 'drop', 'rapid-reconnect', 'profile-switch', 'profile-roundtrip', 'profile-unchanged']) {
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
        final old = scenario == 'old-positive' || scenario == 'single-positive' || scenario == 'single-no-reply'
            ? 124 : scenario == 'old-negative' ? -1 : null;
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
        final previous = find.textContaining(RegExp(r'^31\s?ms$'));
        if (scenario.startsWith('single-') && old != null) {
          expect(previous, findsOneWidget);
        }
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
          expect(previous, findsNothing);
          if (scenario == 'single-no-reply') {
            pending.single.reply.completeError(TimeoutException('no response'));
          } else {
            pending.single.reply.complete(const Delay(name: 'node-0', url: _url, value: 120));
          }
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
          if (scenario.startsWith('single-')) {
            expect(find.byType(XbSpinner), findsNothing);
            expect(previous, findsNothing);
            expect(scenario == 'single-no-reply'
                ? find.text('超时')
                : find.textContaining(RegExp(r'^30\s?ms$')), findsOneWidget);
          }
          if (scenario != 'single-no-reply') {
            expect(container.read(delayProvider(proxyName: 'node-0', testUrl: _url)),
              scenario == 'fresh-control' || scenario.startsWith('single-') ? 120 : -1);
          }
        }
      });
    }
  }
}
