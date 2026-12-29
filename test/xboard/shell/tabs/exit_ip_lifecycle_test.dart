import 'dart:async';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/xboard/providers/exit_ip_provider.dart';
import 'package:fl_clash/xboard/providers/windows_pressure_provider.dart';
import 'package:fl_clash/xboard/services/exit_ip_probe.dart';
import 'package:fl_clash/xboard/shell/tabs/home/xb_ip_card.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart' show StateProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _Route extends RouteTracker {
  @override
  RouteState build() => const RouteState(); // Never live: direct lookup must still work.
  @override
  void attach() {}
  @override
  void detach() {}
  void hostChanged() => state = state.copyWith(hostEpoch: state.hostEpoch + 1);
  void firstSync() =>
      applySnapshot(const RouteSnapshot(coreEpoch: 1, routeVersion: 1));
  void repeatSnapshot() => applySnapshot(
    RouteSnapshot(coreEpoch: state.coreEpoch, routeVersion: state.routeVersion),
  );
  void advanceRoute() =>
      state = state.copyWith(routeVersion: state.routeVersion + 1);
}

class _Probe extends XbExitIpProbe {
  final answer = Completer<XbExitIpResult?>();
  bool cancelled = false;
  @override
  Future<XbExitIpResult?> run() => answer.future;
  @override
  void cancel() {
    cancelled = true;
    super.cancel();
  }
}

// First frame delivers the async probe result; the next paints Riverpod consumers.
Future<void> flushProbe(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('commit pressure defers automatic probes but not manual retry', (tester) async {
    final low = StateProvider((ref) => true);
    final probes = <_Probe>[];
    final c = ProviderContainer(overrides: [
      windowsPressureProvider.overrideWithBuild((ref, _) => ref.watch(low)),
      routeTrackerProvider.overrideWith(_Route.new),
      isStartProvider.overrideWith((ref) => false),
      suspendProvider.overrideWith((ref) => false),
      patchClashConfigProvider.overrideWithBuild((ref, _) => const PatchClashConfig()),
      selectedMapProvider.overrideWith((ref) => {}),
      xbExitIpProbeFactoryProvider.overrideWithValue(() {
        final probe = _Probe();
        probes.add(probe);
        return probe;
      }),
    ]);
    addTearDown(c.dispose);
    c.listen(xbExitIpProvider, (_, _) {});
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(probes, isEmpty);
    c.read(xbExitIpProvider.notifier).refresh(immediate: true);
    probes.single.answer.complete(const XbExitIpResult('1.2.3.4', 'HK'));
    await flushProbe(tester);
    expect(c.read(supportExitIpProvider).value, '1.2.3.4');
    final route = c.read(routeTrackerProvider.notifier) as _Route;
    route.hostChanged();
    route.hostChanged();
    await tester.pump(const Duration(seconds: 1));
    expect(c.read(supportExitIpProvider).value, isNull);
    expect(probes, hasLength(1));
    c.read(low.notifier).state = false;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(probes, hasLength(2));
  });

  testWidgets('inactive home defers probes without exposing an old route to chat', (tester) async {
    final probes = <_Probe>[];
    final c = ProviderContainer(overrides: [
      routeTrackerProvider.overrideWith(_Route.new),
      isStartProvider.overrideWith((ref) => false),
      suspendProvider.overrideWith((ref) => false),
      patchClashConfigProvider.overrideWithBuild((ref, _) => const PatchClashConfig()),
      selectedMapProvider.overrideWith((ref) => {}),
      xbExitIpProbeFactoryProvider.overrideWithValue(() {
        final probe = _Probe();
        probes.add(probe);
        return probe;
      }),
    ]);
    addTearDown(c.dispose);
    Future<void> home(bool enabled) async {
      await tester.pumpWidget(UncontrolledProviderScope(
        container: c,
        child: MaterialApp(home: Scaffold(
          body: TickerMode(enabled: enabled, child: const XbIpCard()),
        )),
      ));
      await tester.pump();
    }
    await home(true);
    await tester.pump(const Duration(milliseconds: 300));
    probes.single.answer.complete(const XbExitIpResult('1.2.3.4', 'HK'));
    await flushProbe(tester);
    final chat = c.read(supportExitIpProvider);
    expect(chat.value, '1.2.3.4');
    await home(false);
    final route = c.read(routeTrackerProvider.notifier) as _Route;
    for (var i = 0; i < 3; i++) {
      route.hostChanged();
      await tester.pump(const Duration(seconds: 1));
    }
    expect(chat.value, isNull);
    expect(probes, hasLength(1));
    await home(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(probes, hasLength(2));
    probes.last.answer.complete(const XbExitIpResult('1.2.3.5', 'JP'));
    await flushProbe(tester);
    expect(chat.value, '1.2.3.5');
    await home(false);
    await home(true);
    await tester.pump(const Duration(seconds: 1));
    expect(probes, hasLength(2), reason: 'unchanged tabs reuse the current IP');
    route.hostChanged();
    await tester.pump(const Duration(milliseconds: 300));
    final old = probes.last;
    expect(probes, hasLength(3));
    await home(false);
    expect(old.cancelled, isTrue);
    old.answer.complete(const XbExitIpResult('1.2.3.6', 'JP'));
    await flushProbe(tester);
    expect(chat.value, isNull);
    await home(true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(probes, hasLength(4));
    probes.last.answer.complete(const XbExitIpResult('1.2.3.7', 'HK'));
    await flushProbe(tester);
    expect(chat.value, '1.2.3.7');
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('unchanged foreground resumes reuse a successful IP', (tester) async {
    final visible = StateProvider<bool>((ref) => true);
    final probes = <_Probe>[];
    final container = ProviderContainer(overrides: [
      routeTrackerProvider.overrideWith(_Route.new),
      isStartProvider.overrideWith((ref) => false),
      suspendProvider.overrideWith((ref) => false),
      appVisibleProvider.overrideWithBuild((ref, _) => ref.watch(visible)),
      patchClashConfigProvider.overrideWithBuild((ref, _) => const PatchClashConfig()),
      selectedMapProvider.overrideWith((ref) => {}),
      xbExitIpProbeFactoryProvider.overrideWithValue(() {
        final probe = _Probe();
        probes.add(probe);
        return probe;
      }),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: XbIpCard())),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    probes.single.answer.complete(const XbExitIpResult('203.0.113.1', 'HK'));
    await flushProbe(tester);
    for (var i = 0; i < 3; i++) {
      container.read(visible.notifier).state = false;
      await tester.pump();
      expect(container.read(xbExitIpProvider).result?.ip, '203.0.113.1');
      container.read(visible.notifier).state = true;
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(probes, hasLength(1), reason: 'visibility alone is not a route change');
      expect(container.read(xbExitIpProvider).loading, isFalse);
    }
    container.read(xbExitIpProvider.notifier).refresh(immediate: true);
    expect(probes, hasLength(2), reason: 'manual refresh must still run immediately');
    probes.last.answer.complete(const XbExitIpResult('203.0.113.2', 'JP'));
    await flushProbe(tester);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('background route changes coalesce and failed lookup retries on resume', (tester) async {
    final visible = StateProvider<bool>((ref) => true);
    final probes = <_Probe>[];
    final container = ProviderContainer(overrides: [
      routeTrackerProvider.overrideWith(_Route.new),
      isStartProvider.overrideWith((ref) => false),
      suspendProvider.overrideWith((ref) => false),
      appVisibleProvider.overrideWithBuild((ref, _) => ref.watch(visible)),
      patchClashConfigProvider.overrideWithBuild((ref, _) => const PatchClashConfig()),
      selectedMapProvider.overrideWith((ref) => {}),
      xbExitIpProbeFactoryProvider.overrideWithValue(() {
        final probe = _Probe();
        probes.add(probe);
        return probe;
      }),
    ]);
    addTearDown(container.dispose);
    final ipForChat = container.read(supportExitIpProvider);
    await tester.pump(const Duration(seconds: 1));
    expect(probes, isEmpty, reason: 'customer support alone must not start a probe');
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: XbIpCard())),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    probes.single.answer.complete(const XbExitIpResult('1.2.3.4', 'CN'));
    await flushProbe(tester);
    container.read(visible.notifier).state = false;
    await tester.pump();
    expect(ipForChat.value, '1.2.3.4');
    final route = container.read(routeTrackerProvider.notifier) as _Route;
    var updates = 0;
    final sub = container.listen(xbExitIpProvider, (_, _) => updates++);
    route.hostChanged();
    for (var i = 0; i < 100; i++) {
      route.advanceRoute();
    }
    await tester.pump(const Duration(seconds: 2));
    sub.close();
    expect(updates, 1, reason: 'publish the hidden invalidation just once');
    expect(ipForChat.value, isNull, reason: 'never send previous-route data to chat');
    expect(probes, hasLength(1), reason: 'background must not send probes');
    container.read(visible.notifier).state = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(probes, hasLength(2), reason: 'background invalidations need one catch-up');
    expect(container.read(xbExitIpProvider).networkChanged, isTrue);
    probes.last.answer.complete(null);
    await tester.pump();
    expect(container.read(xbExitIpProvider).failed, isTrue);
    container.read(visible.notifier).state = false;
    await tester.pump();
    container.read(visible.notifier).state = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(probes, hasLength(3), reason: 'a failed round must not be cached as valid');
    probes.last.answer.complete(const XbExitIpResult('203.0.113.3', 'US'));
    await flushProbe(tester);
    expect(container.read(xbExitIpProvider).result?.ip, '203.0.113.3');
    await tester.pumpWidget(const SizedBox());
  });

  for (final brand in ['brand_a', 'brand_b']) {
    for (final platform in [
      TargetPlatform.android,
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ]) {
      testWidgets(
        '$brand $platform late route revalidation keeps a labelled last IP',
        (tester) async {
          final connected = StateProvider<bool>((ref) => false);
          final suspended = StateProvider<bool>((ref) => false);
          final visible = StateProvider<bool>((ref) => true);
          final mode = StateProvider<Mode>((ref) => Mode.rule);
          final probes = <_Probe>[];
          final container = ProviderContainer(
            overrides: [
              routeTrackerProvider.overrideWith(_Route.new),
              isStartProvider.overrideWith((ref) => ref.watch(connected)),
              suspendProvider.overrideWith((ref) => ref.watch(suspended)),
              appVisibleProvider.overrideWithBuild(
                (ref, _) => ref.watch(visible),
              ),
              patchClashConfigProvider.overrideWithBuild(
                (ref, _) => PatchClashConfig(mode: ref.watch(mode)),
              ),
              selectedMapProvider.overrideWith((ref) => {}),
              xbExitIpProbeFactoryProvider.overrideWithValue(() {
                final p = _Probe();
                probes.add(p);
                return p;
              }),
            ],
          );
          addTearDown(container.dispose);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                theme: ThemeData(
                  platform: platform,
                  splashFactory: NoSplash.splashFactory,
                ),
                home: const Scaffold(body: XbIpCard()),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          probes.last.answer.complete(
            const XbExitIpResult('203.0.113.1', 'HK'),
          );
          await flushProbe(tester);
          final route = container.read(routeTrackerProvider.notifier) as _Route;
          // Actual applySnapshot changes hostEpoch on first synchronization.
          route.firstSync();
          await tester.pump();
          expect(find.text('203.0.113.1'), findsOneWidget);
          expect(find.text('复核中'), findsOneWidget);
          expect(find.text('正在检测出口'), findsNothing);
          await tester.pump(const Duration(milliseconds: 300));
          probes.last.answer.complete(
            const XbExitIpResult('203.0.113.1', 'HK'),
          );
          await flushProbe(tester);
          final count = probes.length;
          route.repeatSnapshot();
          await tester.pump(const Duration(seconds: 2));
          expect(probes.length, count);
          // A late route version (recording ~18s) must not blank the IP.
          route.advanceRoute();
          await tester.pump();
          expect(find.text('203.0.113.1'), findsOneWidget);
          expect(find.text('复核中'), findsOneWidget);
          expect(find.text('正在检测出口'), findsNothing);
          await tester.pump(const Duration(milliseconds: 300));
          final stale = probes.last;
          route.advanceRoute();
          await tester.pump();
          expect(stale.cancelled, isTrue);
          await tester.pump(const Duration(milliseconds: 300));
          stale.answer.complete(const XbExitIpResult('203.0.113.99', 'US'));
          await flushProbe(tester);
          expect(find.text('203.0.113.99'), findsNothing);
          probes.last.answer.complete(
            const XbExitIpResult('203.0.113.2', 'JP'),
          );
          await flushProbe(tester);
          expect(find.text('203.0.113.2'), findsOneWidget);
          expect(find.textContaining('上次出口'), findsNothing);
          // Revalidation failure cannot present the retained value as fresh.
          route.advanceRoute();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          probes.last.answer.completeError(Exception('probe failure'));
          await flushProbe(tester);
          expect(find.text('203.0.113.2'), findsOneWidget);
          expect(find.text('复核失败'), findsOneWidget);
          await tester.tap(find.byType(TextButton));
          await tester.pump();
          expect(find.text('复核中'), findsOneWidget);
          expect(find.text('203.0.113.2'), findsOneWidget);
          expect(find.text('复核失败'), findsNothing);
          probes.last.answer.complete(
            const XbExitIpResult('203.0.113.3', 'HK'),
          );
          await flushProbe(tester);
          // Explicit changes still invalidate old results, including pause.
          for (final action in [
            route.hostChanged,
            () => container.read(connected.notifier).state = true,
            () => container.read(suspended.notifier).state = true,
            () => container.read(suspended.notifier).state = false,
          ]) {
            action();
            await tester.pump();
            expect(find.text('正在检测新出口'), findsOneWidget);
            expect(find.textContaining('上次出口'), findsNothing);
            await tester.pump(const Duration(milliseconds: 300));
            probes.last.answer.complete(
              const XbExitIpResult('203.0.113.3', 'HK'),
            );
            await flushProbe(tester);
          }
          final beforeMode = probes.length;
          container.read(mode.notifier).state = Mode.global;
          await tester.pump();
          expect(find.text('正在检测新出口'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 600));
          route.advanceRoute();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 399));
          expect(probes.length, beforeMode);
          await tester.pump(const Duration(milliseconds: 1));
          expect(probes.length, beforeMode + 1);
          probes.last.answer.complete(const XbExitIpResult('203.0.113.3', 'HK'));
          await flushProbe(tester);
          // Background/resume cancels a revalidation and isolates its answer.
          route.advanceRoute();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          final hidden = probes.last;
          container.read(visible.notifier).state = false;
          await tester.pump();
          expect(hidden.cancelled, isTrue);
          hidden.answer.complete(const XbExitIpResult('203.0.113.99', 'US'));
          await flushProbe(tester);
          container.read(visible.notifier).state = true;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          probes.last.answer.complete(
            const XbExitIpResult('203.0.113.4', 'HK'),
          );
          await flushProbe(tester);
          expect(find.text('203.0.113.4'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
        },
      );
      testWidgets(
        '$brand $platform manual refresh and route changes isolate stale IP',
        (tester) async {
          final connected = StateProvider<bool>((ref) => false);
          final mode = StateProvider<Mode>((ref) => Mode.rule);
          final picks = StateProvider<Map<String, String>>((ref) => {});
          final visible = StateProvider<bool>((ref) => true);
          final probes = <_Probe>[];
          late ProviderContainer container;
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                routeTrackerProvider.overrideWith(_Route.new),
                isStartProvider.overrideWith((ref) => ref.watch(connected)),
                suspendProvider.overrideWith((ref) => false),
                appVisibleProvider.overrideWithBuild(
                  (ref, _) => ref.watch(visible),
                ),
                patchClashConfigProvider.overrideWithBuild(
                  (ref, _) => PatchClashConfig(mode: ref.watch(mode)),
                ),
                selectedMapProvider.overrideWith((ref) => ref.watch(picks)),
                xbExitIpProbeFactoryProvider.overrideWithValue(() {
                  final p = _Probe();
                  probes.add(p);
                  return p;
                }),
              ],
              child: MaterialApp(
                theme: ThemeData(
                  platform: platform,
                  splashFactory: NoSplash.splashFactory,
                ),
                home: Builder(
                  builder: (context) {
                    container = ProviderScope.containerOf(context);
                    return const Scaffold(body: XbIpCard());
                  },
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(probes.length, 1);
          expect(find.text('正在检测出口'), findsOneWidget);
          probes.last.answer.complete(
            const XbExitIpResult('203.0.113.1', 'CN'),
          );
          await flushProbe(tester);
          expect(find.text('203.0.113.1'), findsOneWidget);
          await tester.tap(find.byType(TextButton));
          await tester.pump();
          expect(find.text('复核中'), findsOneWidget);
          expect(find.text('203.0.113.1'), findsOneWidget);
          final old = probes.last;
          container.read(connected.notifier).state = true;
          await tester.pump();
          expect(old.cancelled, isTrue);
          expect(find.text('203.0.113.1'), findsNothing);
          expect(find.text('正在检测新出口'), findsOneWidget);
          await tester.pump(const Duration(milliseconds: 300));
          old.answer.complete(const XbExitIpResult('203.0.113.9', 'US'));
          await flushProbe(tester);
          expect(find.text('203.0.113.9'), findsNothing);
          probes.last.answer.complete(
            const XbExitIpResult('203.0.113.2', 'HK'),
          );
          await flushProbe(tester);
          expect(find.text('203.0.113.2'), findsOneWidget);
          final beforeSwitch = probes.length;
          container.read(mode.notifier).state = Mode.global;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          container.read(mode.notifier).state = Mode.rule;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 999));
          expect(probes.length, beforeSwitch);
          await tester.pump(const Duration(milliseconds: 1));
          expect(probes.length, beforeSwitch + 1);
          probes.last.answer.complete(null);
          await flushProbe(tester);
          for (final action in [
            () => container.read(picks.notifier).state = {'GLOBAL': 'new-node'},
            () => container.read(connected.notifier).state = false,
          ]) {
            final count = probes.length;
            action();
            await tester.pump();
            expect(find.text('正在检测新出口'), findsOneWidget);
            await tester.pump(const Duration(milliseconds: 300));
            expect(probes.length, count + 1);
            probes.last.answer.complete(null);
            await flushProbe(tester);
            expect(find.text('暂未获取出口地址'), findsOneWidget);
          }
          final stableCount = probes.length;
          container.read(picks.notifier).state = {'GLOBAL': 'new-node'};
          await tester.pump(const Duration(milliseconds: 500));
          expect(
            probes.length,
            stableCount,
          ); // Equal selections are not a route change.
          await tester.tap(find.byType(TextButton));
          await tester.pump();
          final pending = probes.last;
          container.read(visible.notifier).state = false;
          await tester.pump();
          expect(pending.cancelled, isTrue);
          pending.answer.complete(const XbExitIpResult('203.0.113.7', 'JP'));
          await flushProbe(tester);
          expect(find.text('203.0.113.7'), findsNothing);
          container.read(visible.notifier).state = true;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          final closing = probes.last;
          await tester.pumpWidget(const SizedBox());
          await tester.pump();
          expect(closing.cancelled, isTrue);
          closing.answer.complete(const XbExitIpResult('203.0.113.8', 'JP'));
          await flushProbe(tester);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
