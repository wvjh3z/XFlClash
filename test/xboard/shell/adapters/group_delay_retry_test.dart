/// 分组测速的完整重试状态：中间失败不显示超时，整轮结束后发布最终显示。
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fl_clash/enum/enum.dart';
import 'package:mocktail/mocktail.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/providers/providers.dart' show coreHandlerProvider, proxiesActionProvider, ProxiesAction;
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/providers/home_latency_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/services/xboard_network_observer.dart';
import 'package:fl_clash/xboard/services/xboard_lifecycle_observer.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import '../../../_fixtures/fake_connectivity.dart';
import '../_node_profile_stub.dart';
import 'package:fl_clash/models/models.dart'
    show Delay, Group, Proxy, ProxiesTabState, TestDelayParams;
import 'package:fl_clash/providers/app.dart'
    show coreStatusProvider, delayDataSourceProvider, groupsProvider;
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/providers/config.dart' show currentProfileIdProvider;
import 'package:fl_clash/xboard/providers/network_recovery_provider.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import 'package:fl_clash/xboard/shell/tabs/nodes/xb_node_group.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbSpinner;

const _url = 'https://latency.test/generate_204';

class _Core extends Mock implements CoreHandlerInterface {}

class _Actions extends ProxiesAction {
  final selection = <String, String>{};
  @override void build() {}
  @override void changeProxyDebounce(String groupName, String proxyName, {bool fastReadback = false}) {
    selection[groupName] = proxyName;
    ref.invalidate(selectedMapProvider);
  }
  @override void publishFixedDelay(Delay delay) => ref.read(delayDataSourceProvider.notifier).setDelay(delay);
}

class _ControlledAdapter extends XbNodesAdapter {
  _ControlledAdapter(this.container);

  final ProviderContainer container;
  final attempts = <({String name, Completer<int> result})>[];

  void emitDelay(String name, int value) {
    container
        .read(delayDataSourceProvider.notifier)
        .setDelay(Delay(url: _url, name: name, value: value));
  }

  @override
  Future<Delay?> testNodeInContainer(
    ProviderContainer owner, {
    required bool Function() isCurrent,
    required String proxyName,
    required String type,
    String? testUrl,
  }) async {
    final result = Completer<int>();
    attempts.add((name: proxyName, result: result));
    emitDelay(proxyName, 0);
    final value = await result.future;
    emitDelay(proxyName, value);
    return Delay(url: _url, name: proxyName, value: value);
  }
}

Future<
  ({ProviderContainer container, _ControlledAdapter adapter, WidgetRef ref})
>
_pumpRetryGroup(
  WidgetTester tester, {
  int nodeCount = 1,
  bool secondGroup = false,
  _Core? core,
  _Actions? actions,
  bool Function()? running,
  FakeConnectivity? hardware,
}) async {
  final nodes = List.generate(
    nodeCount,
    (i) => Proxy(name: 'HK${i + 1}', type: 'ss'),
  );
  final group = Group(
    type: GroupType.Selector,
    name: 'HK',
    all: nodes,
    testUrl: _url,
  );
  final groups = [
    group,
    if (secondGroup)
      const Group(
        type: GroupType.Selector,
        name: 'JP',
        all: [Proxy(name: 'JP1', type: 'ss')],
        testUrl: _url,
      ),
  ];
  late _ControlledAdapter adapter;
  final container = ProviderContainer(
    overrides: [
      confirmedNodeProfile,
      xbNodesAdapterProvider.overrideWith((ref) => adapter),
      coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      groupsProvider.overrideWithBuild((ref, _) => groups),
      proxiesTabStateProvider.overrideWith(
        (ref) => ProxiesTabState(
          groups: groups,
          currentGroupName: 'HK',
          proxyCardType: ProxyCardType.standard,
        ),
      ),
      realTestUrlProvider(_url).overrideWithValue(_url),
      selectedMapProvider.overrideWith((ref) => Map.of(actions?.selection ?? const {})),
      if (running != null) isStartProvider.overrideWith((_) => running()),
      if (running != null) suspendProvider.overrideWith((_) => false),
      if (core != null) coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      if (actions != null) proxiesActionProvider.overrideWith(() => actions),
      if (hardware != null) xboardConnectivityClientProvider.overrideWithValue(hardware),
      realTestUrlProvider(null).overrideWithValue(_url),
      selectedProxyNameProvider('HK').overrideWithValue(''),
      proxyNameProvider('HK').overrideWithValue(null),
    ],
  );
  adapter = _ControlledAdapter(container);
  container.read(authStateProvider.notifier).markAuthenticated();
  addTearDown(container.dispose);
  late WidgetRef widgetRef;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: Consumer(
        builder: (context, ref, _) {
          widgetRef = ref;
          return MaterialApp(
            home: Scaffold(
              body: XbNodeGroup(
                group: XbGroupSummary(
                  name: 'HK',
                  nodeCount: nodeCount,
                  currentSelected: '',
                  isUrlTest: false,
                  kind: XbGroupKind.selector,
                  testUrl: _url,
                  nodes: [
                    for (final p in nodes)
                      XbNodeItem(name: p.name, type: p.type, testUrl: _url),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
  return (container: container, adapter: adapter, ref: widgetRef);
}

void main() {
  setUpAll(() => registerFallbackValue(const TestDelayParams(proxyName: '', testUrl: '', timeout: 1)));
  testWidgets('manual rows survive selection, VPN on/off, home probe and window restore', (t) async {
    final core = _Core(), actions = _Actions(), hardware = FakeConnectivity();
    var running = false, verified = 0;
    final h = await _pumpRetryGroup(t, nodeCount: 2, core: core, actions: actions,
        running: () => running, hardware: hardware);
    final c = h.container;
    late final EndpointRaceController race;
    race = EndpointRaceController(probe: (_) async => true, onVerifiedNetwork: () {
      c.read(networkRecoveryProvider.notifier).publish(routeChanged: race.networkGeneration != verified);
      verified = race.networkGeneration;
    });
    race.seedEndpoints(const [BootstrapEndpoint(url: 'https://api.invalid')], []);
    final network = XboardNetworkObserver(c, race);
    final life = XboardLifecycleObserver(raceController: race,
        isWindowsOverride: ThemeData().platform == TargetPlatform.windows,
        isMobileOverride: ThemeData().platform == TargetPlatform.android);
    addTearDown(() async { life.dispose(); network.dispose(); race.dispose(); await hardware.close(); });
    final group = h.adapter.testGroupDelay(h.ref, 'HK');
    await t.pump();
    for (final attempt in h.adapter.attempts) {
      attempt.result.complete(attempt.name == 'HK1' ? 120 : 160);
    }
    await group;
    Finder millis(int n) => find.textContaining(RegExp('^$n *ms\$'));
    void original(String step) {
      expect(millis(30), findsOneWidget, reason: step);
      expect(millis(40), findsOneWidget, reason: step);
    }
    await t.pump(); original('manual group completed');
    final originalColor = t.widget<Text>(millis(30)).style!.color;
    h.adapter.selectNode(h.ref, 'HK', 'HK1');
    await t.pump(); expect(actions.selection['HK'], 'HK1'); original('selection');
    Future<void> vpn(bool value) async {
      running = value; c.invalidate(isStartProvider); await t.pump();
      await t.pump(const Duration(milliseconds: 310)); await t.pump();
    }
    await vpn(true); expect(verified, greaterThan(0)); original('VPN connected');
    expect(t.widget<Text>(millis(30)).style!.color, originalColor);
    expect(find.byTooltip('上次测速，仅供参考'), findsNWidgets(2));
    final reply = Completer<Delay>();
    when(() => core.testDelay(any())).thenAnswer((_) => reply.future);
    final home = h.adapter.measureCurrentNodeBest(h.ref, explicitNode: 'HK1');
    await t.pump(); original('while home probe is running');
    reply.complete(const Delay(name: 'HK1', url: _url, value: 400));
    await home; await t.pump(); expect(c.read(homeLatencyProvider).ms, 400); original('after home probe');
    life.didChangeAppLifecycleState(AppLifecycleState.inactive);
    life.didChangeAppLifecycleState(AppLifecycleState.hidden);
    if (ThemeData().platform == TargetPlatform.android) life.didChangeAppLifecycleState(AppLifecycleState.paused);
    await t.pump(const Duration(minutes: 10));
    life.didChangeAppLifecycleState(AppLifecycleState.resumed); await t.pump(); original('window restored');
    final connectedEpoch = verified;
    await vpn(false); expect(verified, greaterThan(connectedEpoch)); original('VPN disconnected');
    final user = h.adapter.testNode(h.ref, proxyName: 'HK1', type: 'ss', testUrl: _url);
    h.adapter.attempts.last.result.complete(80); await user; await t.pump();
    expect(millis(20), findsOneWidget); expect(millis(40), findsOneWidget);
    expect(find.byTooltip('上次测速，仅供参考'), findsOneWidget);
  }, variant: const TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  }));
  testWidgets('cold start with the same profile and node begins unmeasured', (t) async {
    final first = await _pumpRetryGroup(t);
    first.container.read(currentProfileIdProvider.notifier).value = 123;
    final task = first.adapter.testNode(first.ref, proxyName: 'HK1', type: 'ss', testUrl: _url);
    first.adapter.attempts.single.result.complete(120);
    await task;
    first.container.read(networkRecoveryProvider.notifier).publish(routeChanged: true);
    await t.pump();
    expect(find.text('30ms'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    first.container.dispose();

    final next = await _pumpRetryGroup(t);
    next.container.read(currentProfileIdProvider.notifier).value = 123;
    await t.pump();
    expect(find.text('HK1', findRichText: true), findsOneWidget);
    expect(find.text('30ms'), findsNothing);
    expect(find.byIcon(Icons.bolt), findsWidgets);
    expect(next.adapter.attempts, isEmpty);
  });
  for (final changeAccount in [false, true]) {
    testWidgets('route change retains samples until replaced; owner change clears (account=$changeAccount)', (t) async {
      final h = await _pumpRetryGroup(t, nodeCount: 2);
      final group = h.adapter.testGroupDelay(h.ref, 'HK');
      await t.pump();
      for (final attempt in h.adapter.attempts) {
        attempt.result.complete(attempt.name == 'HK1' ? 120 : 160);
      }
      await group;
      // A home/core measurement must not replace a user's finished sample,
      // even before the first route change in this process.
      h.adapter.emitDelay('HK1', 400);
      await t.pump();
      expect(find.text('30ms'), findsOneWidget);
      expect(find.text('100ms'), findsNothing);
      final stale = h.adapter.testNode(h.ref, proxyName: 'HK1', type: 'ss', testUrl: _url);
      final lateReply = h.adapter.attempts.last.result;
      h.container.read(networkRecoveryProvider.notifier).publish(routeChanged: true);
      await t.pump();
      expect(find.text('30ms'), findsOneWidget);
      expect(find.text('40ms'), findsOneWidget);
      expect(find.byTooltip('上次测速，仅供参考'), findsNWidgets(2));
      final fresh = h.adapter.testNode(h.ref, proxyName: 'HK1', type: 'ss', testUrl: _url);
      h.adapter.attempts.last.result.complete(80);
      await fresh;
      lateReply.complete(404); await stale; await t.pump();
      expect(find.text('20ms'), findsOneWidget);
      expect(find.text('40ms'), findsOneWidget);
      expect(find.byTooltip('上次测速，仅供参考'), findsOneWidget);
      if (changeAccount) {
        h.container.read(authStateProvider.notifier).markUnauthenticated();
      } else {
        h.container.read(currentProfileIdProvider.notifier).value = 123;
      }
      await t.pump();
      expect(find.text('20ms'), findsNothing);
      expect(find.text('40ms'), findsNothing);
    });
  }

  for (final failures in [0, 1, 2]) {
    testWidgets('$failures 次超时后成功：整轮转圈，只显示最终延迟', (tester) async {
      final h = await _pumpRetryGroup(tester);
      final progress = <(int, int)>[];
      final task = h.adapter.testGroupDelay(
        h.ref,
        'HK',
        onProgress: (done, total) {
          progress.add((done, total));
        },
      );
      await tester.pump();
      for (var i = 0; i < failures; i++) {
        // 模拟 onDelay 先推送 -1，桥接 Future 稍后才结束这一尝试。
        h.adapter.emitDelay('HK1', -1);
        await tester.pump();
        expect(
          h.container.read(delayProvider(proxyName: 'HK1', testUrl: _url)),
          -1,
        );
        expect(find.text('超时'), findsNothing);
        expect(find.byType(XbSpinner), findsOneWidget);
        h.adapter.attempts.last.result.complete(-1);
        await tester.pump();
        expect(find.text('超时'), findsNothing);
        expect(find.byType(XbSpinner), findsOneWidget);
        expect(h.container.read(xbMeasuringNodesProvider), {'HK1'});
        expect(progress, isEmpty);
      }
      h.adapter.emitDelay('HK1', 121);
      await tester.pump();
      expect(find.text('30ms'), findsNothing);
      expect(find.byType(XbSpinner), findsOneWidget);
      h.adapter.attempts.last.result.complete(121);
      await tester.pump();
      await task;
      expect(h.adapter.attempts.length, failures + 1);
      expect(find.text('30ms'), findsOneWidget);
      expect(find.text('超时'), findsNothing);
      expect(find.byType(XbSpinner), findsNothing);
      expect(
        h.container.read(delayProvider(proxyName: 'HK1', testUrl: _url)),
        121,
      );
      expect(h.container.read(xbMeasuringNodesProvider), isEmpty);
      expect(progress, [(1, 1)]);
    });
  }

  testWidgets('连续三次超时：第三次结束后才显示超时，进度只计一次', (tester) async {
    final h = await _pumpRetryGroup(tester);
    final progress = <(int, int)>[];
    final task = h.adapter.testGroupDelay(
      h.ref,
      'HK',
      onProgress: (done, total) {
        progress.add((done, total));
      },
    );
    for (var i = 0; i < 3; i++) {
      h.adapter.emitDelay('HK1', -1);
      await tester.pump();
      expect(find.text('超时'), findsNothing);
      expect(find.byType(XbSpinner), findsOneWidget);
      h.adapter.attempts.last.result.complete(-1);
      await tester.pump();
      if (i < 2) expect(progress, isEmpty);
    }
    await task;
    expect(h.adapter.attempts.length, 3);
    expect(find.text('超时'), findsOneWidget);
    expect(find.byType(XbSpinner), findsNothing);
    expect(
      h.container.read(delayProvider(proxyName: 'HK1', testUrl: _url)),
      -1,
    );
    expect(h.container.read(xbMeasuringNodesProvider), isEmpty);
    expect(progress, [(1, 1)]);
  });

  testWidgets('首页与分组同时测速：一轮结束不会提前显示结果', (tester) async {
    final h = await _pumpRetryGroup(tester);
    final measuring = h.container.read(xbMeasuringNodesProvider.notifier);
    measuring.start('HK1'); // 模拟首页仍在测同名节点。
    final task = h.adapter.testGroupDelay(h.ref, 'HK');
    await tester.pump();
    h.adapter.attempts.last.result.complete(120);
    await tester.pump();
    await task;
    expect(find.text('30ms'), findsNothing);
    expect(find.byType(XbSpinner), findsOneWidget);
    measuring.finish('HK1');
    await tester.pump();
    expect(find.text('30ms'), findsOneWidget);
    expect(find.byType(XbSpinner), findsNothing);
  });

  testWidgets('离开页面后重试仍完成并解除测速态', (tester) async {
    final h = await _pumpRetryGroup(tester);
    final task = h.adapter.testGroupDelay(h.ref, 'HK');
    await tester.pumpWidget(const SizedBox());
    h.adapter.attempts.last.result.complete(-1);
    await tester.pump();
    h.adapter.attempts.last.result.complete(120);
    await tester.pump();
    await task;
    expect(h.adapter.attempts.length, 2);
    expect(h.container.read(xbMeasuringNodesProvider), isEmpty);
    expect(
      h.container.read(delayProvider(proxyName: 'HK1', testUrl: _url)),
      120,
    );
  });

  testWidgets('单次调用异常仍解除本轮测速标记', (tester) async {
    final h = await _pumpRetryGroup(tester);
    final task = h.adapter.testGroupDelay(h.ref, 'HK');
    final assertion = expectLater(task, throwsStateError);
    await tester.pump();
    h.adapter.attempts.last.result.completeError(StateError('test failure'));
    await tester.pump();
    await assertion;
    expect(h.container.read(xbMeasuringNodesProvider), isEmpty);
  });

  testWidgets('跨组刷新切换 Profile 再切回，不重试也不派发下一组', (tester) async {
    final h = await _pumpRetryGroup(tester, secondGroup: true);
    final id = h.container.read(currentProfileIdProvider.notifier);
    id.value = 1;
    final task = h.adapter.refresh(h.ref);
    // The pool dispatches through Future.then. Switch only after HK1 is in flight.
    await tester.pump();
    expect(h.adapter.attempts.map((a) => a.name), ['HK1']);
    final first = h.adapter.attempts.single.result;
    expect(first.isCompleted, isFalse);
    expect(h.container.read(xbMeasuringNodesProvider), {'HK1'});
    id.value = 2;
    id.value = 1;
    first.complete(-1);
    await tester.pump();
    expect(h.adapter.attempts.map((a) => a.name), ['HK1']);
    await task;
    expect(h.container.read(xbMeasuringNodesProvider), isEmpty);
  });

  testWidgets('跨组刷新在离开页面后继续测试后续分组', (tester) async {
    final h = await _pumpRetryGroup(tester, secondGroup: true);
    final task = h.adapter.refresh(h.ref);
    await tester.pumpWidget(const SizedBox());
    h.adapter.attempts.last.result.complete(120);
    await tester.pump();
    expect(h.adapter.attempts.map((a) => a.name), ['HK1', 'JP1']);
    h.adapter.attempts.last.result.complete(120);
    await tester.pump();
    await task;
    expect(h.container.read(xbMeasuringNodesProvider), isEmpty);
  });

  testWidgets('批量刷新共用重试状态，慢节点不阻塞并发池补位', (tester) async {
    final h = await _pumpRetryGroup(tester, nodeCount: 11);
    final task = h.adapter.refresh(h.ref, groupName: 'HK');
    await tester.pump();
    expect(h.adapter.attempts.length, 10);
    final first = List.of(h.adapter.attempts);
    first.first.result.complete(-1);
    first[1].result.complete(120);
    await tester.pump();
    expect(h.adapter.attempts.length, 12); // HK1 重试、HK11 补位。
    expect(h.container.read(xbMeasuringNodesProvider), contains('HK1'));
    expect(h.container.read(xbMeasuringNodesProvider), contains('HK11'));
    expect(h.container.read(xbMeasuringNodesProvider), isNot(contains('HK2')));
    for (final attempt in h.adapter.attempts) {
      if (!attempt.result.isCompleted) attempt.result.complete(120);
    }
    await tester.pump();
    await task;
    expect(h.container.read(xbMeasuringNodesProvider), isEmpty);
  });
}
