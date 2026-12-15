import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart' show CoreStatus, GroupType;
import 'package:fl_clash/xboard/providers/subscription_sync_status.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_nodes_adapter.dart';
import 'package:fl_clash/xboard/shell/tabs/home/home_latency_provider.dart';
import '../_node_profile_stub.dart';

class _Core extends Mock implements CoreHandlerInterface {}

class _Actions extends ProxiesAction {
  final writes = <Delay>[];
  bool fail = false;
  @override
  void build() {}
  @override
  void publishFixedDelay(Delay delay) {
    if (fail) {
      throw StateError('controlled write failure');
    }
    writes.add(delay);
  }
}

class _Adapter extends XbNodesAdapter {
  @override
  ({String proxyName, String testUrl})? resolveMeasureTarget(
    WidgetRef ref, {
    String? explicitNode,
  }) => (proxyName: explicitNode ?? 'A', testUrl: 'https://example.invalid');
}

const url = 'https://example.invalid';
void main() {
  setUpAll(() => registerFallbackValue(
    const TestDelayParams(proxyName: '', testUrl: '', timeout: 1),
  ));
  Matcher paramsFor(String name) => isA<TestDelayParams>()
      .having((value) => value.proxyName, 'proxy', name)
      .having((value) => value.testUrl, 'url', url)
      .having((value) => value.timeout, 'milliseconds', 15000)
      .having((value) => value.fixed, 'fixed probe budget', true);
  for (final brand in ['brand_a', 'brand_b']) {
    for (final scenario in [
      'newer',
      'old_failure',
      'disconnect',
      'core-drop',
      'sync-start',
      'pause',
      'account',
      'unconfirmed',
      'profile-switch',
      'selection',
      'explicit-early-rollback',
      'explicit-late-rollback',
      'explicit-independent-rollback',
      'explicit-accepted',
      'explicit-failed-rollback',
      'explicit-failed-accepted',
      'explicit-delayed-commit',
      'reset',
      'dispose_page',
      'dispose_container',
      'write_failure',
      'core_failure',
      'same_node',
      'hidden_home',
      'success',
      'unanswered_then_success',
      'empty_then_success',
    ]) {
      testWidgets('$brand latency $scenario', (tester) async {
        var running = true;
        var suspended = false;
        var selected = <String, String>{'group': 'A'};
        final core = _Core();
        final actions = _Actions();
        final a = Completer<Delay>();
        final b = Completer<Delay>();
        var callsA = 0;
        when(() => core.testDelay(any(that: paramsFor('A')))).thenAnswer((_) {
          callsA++;
          if (['success', 'unanswered_then_success', 'empty_then_success']
                  .contains(scenario) && callsA > 1) {
            return Future.value(
              Delay(url: url, name: 'A', value: callsA == 2 ? 50 : 80),
            );
          }
          return a.future;
        });
        when(
          () => core.testDelay(any(that: paramsFor('B'))),
        ).thenAnswer((_) => b.future);
        final c = ProviderContainer(
          overrides: [
            coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
            coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
            proxiesActionProvider.overrideWith(() => actions),
            if (scenario != 'unconfirmed') confirmedNodeProfile,
            isStartProvider.overrideWith((ref) => running),
            suspendProvider.overrideWith((ref) => suspended),
            groupsProvider.overrideWithValue(const [
              Group(type: GroupType.Selector, name: 'group', now: 'A', all: [
                Proxy(name: 'A', type: 'ss'),
                Proxy(name: 'B', type: 'ss'),
              ]),
              Group(type: GroupType.Selector, name: 'other', now: 'A', all: [
                Proxy(name: 'A', type: 'ss'),
                Proxy(name: 'B', type: 'ss'),
              ]),
            ]),
            selectedMapProvider.overrideWith((ref) => selected),
          ],
        );
        final auth = c.read(authStateProvider.notifier)..markAuthenticated();
        var disposed = false;
        addTearDown(() {
          if (!disposed) {
            c.dispose();
          }
        });
        late WidgetRef ref;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: c,
            child: MaterialApp(
              theme: ThemeData(
                colorSchemeSeed: brand == 'brand_a'
                    ? Colors.red
                    : Colors.orange,
              ),
              home: Consumer(
                builder: (context, r, _) {
                  ref = r;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        final homeSubscription = c.listen(homeLatencyProvider, (_, _) {});
        addTearDown(homeSubscription.close);
        final adapter = _Adapter();
        if (scenario == 'unconfirmed') {
          // A scheduled callback may run after the list's proof disappeared.
          a.complete(const Delay(url: url, name: 'A', value: 54));
          await adapter.measureVisibleHome(ref, () => true);
          expect(callsA, 0);
          expect(c.read(homeLatencyProvider).attempted, isFalse);
          expect(actions.writes, isEmpty);
          await tester.pumpWidget(const SizedBox());
          return;
        }
        if (scenario.startsWith('explicit-')) {
          Future<void> select(String node) async {
            selected = {'group': node};
            c.invalidate(selectedMapProvider);
            await tester.pump();
          }

          final delayed = scenario == 'explicit-delayed-commit';
          final early = scenario == 'explicit-early-rollback';
          final failed = scenario.startsWith('explicit-failed-');
          if (!delayed) await select('B');
          final task = adapter.measureCurrentNodeBest(ref, explicitNode: 'B');
          if (early) await select('A');
          if (scenario == 'explicit-independent-rollback') {
            selected = {'group': 'B', 'other': 'B'};
            c.invalidate(selectedMapProvider);
            await tester.pump();
            expect(c.read(homeLatencyProvider).measuring, isTrue);
            await select('B'); // Only the unrelated group's write rolled back.
          }
          b.complete(Delay(url: url, name: 'B', value: failed ? -1 : 82));
          await task;
          await tester.pump();
          verify(() => core.testDelay(any(that: paramsFor('B')))).called(early ? 1 : 3);
          expect(c.read(homeLatencyProvider).ms, early || failed ? null : 82);
          expect(actions.writes.map((d) => d.name), early ? isEmpty : ['B']);
          if (failed) {
            a.complete(const Delay(url: url, name: 'A', value: 54));
            await select('B');
            expect(c.read(homeLatencyProvider).attempted, isTrue);
            await adapter.measureVisibleHome(ref, () => true);
            expect(callsA, 0, reason: 'failure alone must not trigger a retry loop');
            if (scenario == 'explicit-failed-rollback') {
              await select('A');
              expect(c.read(homeLatencyProvider).attempted, isFalse);
              await adapter.measureVisibleHome(ref, () => true);
              await adapter.measureVisibleHome(ref, () => true);
              expect(c.read(homeLatencyProvider).ms, 54);
              expect(actions.writes.map((d) => d.name), ['B', 'A']);
            }
          } else if (scenario == 'explicit-late-rollback' || scenario == 'explicit-independent-rollback') {
            await select('A');
            expect(c.read(homeLatencyProvider).ms, isNull);
            expect(c.read(homeLatencyProvider).attempted, isFalse);
          } else if (!early) {
            await select('B'); // Delayed commit or an equivalent map publication.
            expect(c.read(homeLatencyProvider).ms, 82);
          }
          expect(c.read(homeLatencyProvider).measuring, isFalse);
          expect(c.read(xbMeasuringNodesProvider), isEmpty);
          expect(callsA, scenario == 'explicit-failed-rollback' ? 3 : 0);
          await tester.pumpWidget(const SizedBox());
          return;
        }
        var visible = true;
        final first = scenario == 'hidden_home' || scenario == 'profile-switch'
            ? adapter.measureVisibleHome(ref, () => visible)
            : adapter.measureCurrentNodeBest(ref, explicitNode: 'A', rounds: 3);
        expect(c.read(xbMeasuringNodesProvider), contains('A'));
        await adapter.measureVisibleHome(ref, () => true);
        expect(callsA, 1, reason: 'showing Home does not duplicate a selection/connection sample');
        if (scenario == 'hidden_home') visible = false;
        if (scenario == 'newer' ||
            scenario == 'old_failure' ||
            scenario == 'same_node') {
          final target = scenario == 'same_node' ? 'A' : 'B';
          if (target == 'A') {
            when(
              () => core.testDelay(any(that: paramsFor('A'))),
            ).thenAnswer((_) => b.future);
          }
          final second = adapter.measureCurrentNodeBest(
            ref,
            explicitNode: target,
            rounds: 1,
          );
          b.complete(Delay(url: url, name: target, value: 30));
          await tester.pump();
          await second;
          expect(c.read(homeLatencyProvider).ms, 30);
          if (target == 'A') {
            expect(c.read(xbMeasuringNodesProvider), contains('A'));
          }
        } else if (scenario == 'core-drop') {
          c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
          c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
        } else if (scenario == 'sync-start') {
          c.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.loading);
          await tester.pump();
        } else if (scenario == 'disconnect') {
          running = false;
          c.invalidate(isStartProvider);
          await tester.pump();
        } else if (scenario == 'pause') {
          suspended = true;
          c.invalidate(suspendProvider);
          await tester.pump();
        } else if (scenario == 'account') {
          auth.markAuthenticated(); // Same authenticated enum, different session.
        } else if (scenario == 'profile-switch') {
          c.read(currentProfileIdProvider.notifier).value = 2;
        } else if (scenario == 'selection') {
          selected = {'group': 'B'};
          c.invalidate(selectedMapProvider);
          await tester.pump();
        } else if (scenario == 'reset') {
          c.read(homeLatencyProvider.notifier).reset();
        } else if (scenario == 'dispose_page' ||
            scenario == 'dispose_container') {
          await tester.pumpWidget(const SizedBox());
          if (scenario == 'dispose_container') {
            c.dispose();
            disposed = true;
          }
        } else if (scenario == 'write_failure') {
          actions.fail = true;
        }
        if (scenario == 'unanswered_then_success') {
          a.completeError(TimeoutException('fixture no answer'));
        } else if (scenario == 'empty_then_success') {
          a.completeError(const CoreMethodException(code: 'empty_result', message: 'fixture empty'));
        } else if (scenario == 'old_failure' || scenario == 'core_failure') {
          a.completeError(StateError('late failure'));
        } else {
          a.complete(const Delay(url: url, name: 'A', value: 200));
        }
        await tester.pump();
        await first;
        expect(tester.takeException(), isNull);
        if (!disposed) {
          if (['hidden_home', 'core-drop', 'sync-start', 'profile-switch'].contains(scenario)) {
            expect(callsA, 1);
            expect(c.read(homeLatencyProvider).attempted, isFalse);
            expect(actions.writes, isEmpty);
          }
          expect(c.read(xbMeasuringNodesProvider), isEmpty);
          final expected =
              ['newer', 'old_failure', 'same_node'].contains(scenario)
              ? 30
              : ['success', 'unanswered_then_success', 'empty_then_success'].contains(scenario)
              ? 50
              : null;
          expect(c.read(homeLatencyProvider).ms, expected);
          expect(c.read(homeLatencyProvider).measuring, isFalse);
          if (['success', 'unanswered_then_success', 'empty_then_success'].contains(scenario)) {
            expect(actions.writes.single.value, 50);
            verify(() => core.testDelay(any(that: paramsFor('A')))).called(3);
          } else if (!['write_failure'].contains(scenario)) {
            verify(
              () => core.testDelay(any(that: paramsFor('A'))),
            ).called(scenario == 'same_node' ? 2 : 1);
          }
        }
        await tester.pumpWidget(const SizedBox());
        if (!disposed) {
          c.dispose();
          disposed = true;
        }
        await tester.pump();
      });
    }
  }
}
