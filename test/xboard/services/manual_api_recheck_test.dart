import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/xboard/config/bootstrap_constants.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';

void main() {
  const api = BootstrapEndpoint(url: 'https://panel.test/api');
  const sub = BootstrapEndpoint(url: 'https://panel.test/sub');
  for (final end in ['empty', 'offline', 'dispose', 'session', 'newest']) {
    testWidgets('pending first-probe handoff is bounded: $end', (tester) async {
      final manual = Completer<bool>(), extra = Completer<bool>(), latest = Completer<bool>();
      final cancel = Completer<void>();
      var calls = 0;
      final c = EndpointRaceController(probe: (_) => [manual, extra, latest][calls++].future);
      addTearDown(c.dispose);
      c.beginApiInitialization();
      c.seedEndpoints([api], []);
      bool? ready;
      final wait = c.waitForApiReady().then((value) => ready = value);
      final check = c.recheckApi(current: () => true, cancelled: cancel.future);
      c.finishApiInitialization();
      cancel.complete();
      await tester.pump();
      expect(await check, isNull);
      expect(calls, 2);
      c.networkChanged(rerace: false);
      extra.complete(true);
      await tester.pump();
      expect(ready, isNull);
      switch (end) {
        case 'empty':
          c.seedEndpoints([], []);
        case 'offline':
          await tester.pump(kBootstrapPerMirrorTimeout - const Duration(milliseconds: 1));
          c.networkChanged(rerace: false);
          expect(ready, isNull);
          await tester.pump(const Duration(milliseconds: 1));
        case 'dispose':
          c.dispose();
        case 'session':
          c.cancelInitialApiProbe();
        case 'newest':
          c.seedEndpoints([const BootstrapEndpoint(url: 'https://panel.test/b')], []);
          c.seedEndpoints([const BootstrapEndpoint(url: 'https://panel.test/c')], []);
          final next = c.raceStartup(current: () => true, parallel: false);
          await tester.pump(kBootstrapPerMirrorTimeout);
          expect(ready, isNull, reason: 'dispatch cancels the handoff timer');
          latest.complete(true);
          await tester.pump();
          await next;
          expect(c.currentApiEndpoint, 'https://panel.test/c');
      }
      manual.complete(true);
      await tester.pump();
      expect(ready, end == 'newest');
      expect(calls, end == 'newest' ? 3 : 2);
      await wait;
    });
  }
  for (final duringFallback in [false, true]) {
    test('ending the session invalidates handoff: fallback=$duringFallback', () async {
      final blocked = Completer<bool>();
      final cancelled = Completer<void>();
      var calls = 0;
      final c = EndpointRaceController(probe: (_) {
        calls++;
        return blocked.future;
      });
      addTearDown(c.dispose);
      c.beginApiInitialization();
      c.seedEndpoints([api], []);
      final ready = c.waitForApiReady();
      final checking = c.recheckApi(current: () => true, cancelled: cancelled.future);
      if (!duringFallback) c.cancelInitialApiProbe();
      cancelled.complete();
      expect(await checking, isNull);
      if (duringFallback) c.cancelInitialApiProbe();
      c.finishApiInitialization();
      expect(await ready.timeout(const Duration(seconds: 2)), isFalse);
      blocked.complete(true);
      await pumpEventQueue();
      expect(calls, duringFallback ? 2 : 1);
      expect(c.currentApiEndpoint, isNull);
      expect(c.panelCheck.value, isNull);
    });
  }

  test('a second abandoned manual owner inherits one outstanding first probe', () async {
    final old = Completer<bool>();
    final second = Completer<bool>();
    var firstActive = true, secondActive = true, calls = 0;
    final selected = <String>[];
    final c = EndpointRaceController(
      probe: (_) => switch (++calls) {
        1 => old.future,
        2 => second.future,
        _ => Future.value(true),
      },
      onApiSwitch: selected.add,
    );
    addTearDown(c.dispose);
    c.beginApiInitialization();
    c.seedEndpoints([api], []);
    final first = c.recheckApi(current: () => firstActive);
    firstActive = false;
    final next = c.recheckApi(current: () => secondActive);
    c.finishApiInitialization();
    old.complete(true);
    expect(await first, isNull);
    expect(calls, 2);
    secondActive = false;
    second.complete(false);
    expect(await next, isNull);
    expect(await c.waitForApiReady().timeout(const Duration(seconds: 2)), isTrue);
    expect(calls, 3);
    expect(selected, [api.url]);
  });

  test('a genuine manual timeout is not a cancellation', () async {
    final blocked = Completer<bool>();
    var calls = 0;
    final c = EndpointRaceController(probe: (_) {
      calls++;
      return blocked.future;
    });
    addTearDown(c.dispose);
    c.beginApiInitialization();
    c.seedEndpoints([api], []);
    expect(await c.recheckApi(current: () => true, timeout: Duration.zero), isFalse);
    c.finishApiInitialization();
    blocked.complete(true);
    await pumpEventQueue();
    expect(calls, 1);
    expect(await c.waitForApiReady(), isFalse);
  });
  for (final timing in ['before', 'during', 'after bootstrap']) {
    test('abandoned $timing startup recheck automatically probes only the API', () async {
      final manual = Completer<bool>();
      final original = Completer<bool>();
      final replacement = Completer<bool>();
      final calls = <String>[], published = <String>[], cleared = <String>[];
      var owner = true;
      final c = EndpointRaceController(
        probe: (url) {
          calls.add(url);
          if (url == sub.url) return Future.value(true);
          final n = calls.where((item) => item == api.url).length;
          if (timing == 'during' && n == 1) return original.future;
          return n == (timing == 'during' ? 2 : 1) ? manual.future : replacement.future;
        },
        onApiSwitch: published.add,
      )..onManualApiReachable = cleared.add;
      addTearDown(c.dispose);
      c.beginApiInitialization();
      c.seedEndpoints([api], [sub]);
      final ready = c.waitForApiReady();
      final boot = timing == 'during'
          ? c.raceStartup(current: () => true, parallel: true)
          : null;
      final check = c.recheckApi(current: () => owner);
      if (timing == 'after bootstrap') {
        await c.raceStartup(current: () => true, parallel: false);
        c.finishApiInitialization();
      }
      owner = false;
      manual.complete(true);
      expect(await check, isNull);
      await pumpEventQueue();
      expect(published, isEmpty, reason: 'the cancelled probe must not select');
      expect(cleared, isEmpty);
      expect(calls.where((url) => url == api.url), hasLength(timing == 'during' ? 3 : 2));
      if (timing == 'during') {
        original.complete(true);
        await boot;
      } else if (timing == 'before') {
        await c.raceStartup(current: () => true, parallel: false);
      }
      c.finishApiInitialization();
      expect(published, isEmpty);
      replacement.complete(true);
      expect(await ready.timeout(const Duration(seconds: 2)), isTrue);
      expect(published, [api.url]);
      expect(calls.where((url) => url == sub.url), hasLength(1));
      expect(c.currentSubscriptionEndpoint, sub.url);
    });
  }

  test('abandoned first check has one bounded fallback; failure releases waiters', () async {
    final first = Completer<bool>();
    var calls = 0, owner = true;
    final c = EndpointRaceController(
      probe: (_) => ++calls == 1 ? first.future : Future.value(false),
    );
    addTearDown(c.dispose);
    c.beginApiInitialization();
    c.seedEndpoints([api], []);
    final ready = c.waitForApiReady();
    final manual = c.recheckApi(current: () => owner);
    c.finishApiInitialization();
    owner = false;
    first.complete(true);
    expect(await manual, isNull);
    expect(await ready.timeout(const Duration(seconds: 2)), isFalse);
    await pumpEventQueue();
    expect(calls, 2);
    expect(c.currentApiEndpoint, isNull);
    expect(c.panelCheck.value?.reachable, isFalse);
  });

  for (final reason in ['success', 'failure', 'selected', 'network', 'pool', 'SDK', 'disposed', 'new manual']) {
    test('no redundant automatic probe after $reason', () async {
      final first = Completer<bool>();
      var owner = true, calls = 0;
      final c = EndpointRaceController(
        probe: (_) => ++calls == 1 ? first.future : Future.value(true),
      );
      addTearDown(c.dispose);
      c.beginApiInitialization();
      c.seedEndpoints([api], []);
      if (reason == 'selected') c.acceptRecoveredApi(api.url);
      final manual = c.recheckApi(current: () => owner);
      owner = reason == 'success' || reason == 'failure';
      switch (reason) {
        case 'network':
          c.networkChanged(rerace: false);
        case 'pool':
          c.seedEndpoints([const BootstrapEndpoint(url: 'https://new.test')], []);
        case 'SDK':
          c.acceptRecoveredApi(api.url);
        case 'disposed':
          c.dispose();
        case 'new manual':
          expect(await c.recheckApi(current: () => true), isTrue);
      }
      first.complete(reason != 'failure');
      await manual;
      c.finishApiInitialization();
      await pumpEventQueue();
      expect(calls, reason == 'new manual' ? 2 : 1);
    });
  }

  test(
    'manual probe uses guest GET, no credentials, rejects HTML success',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            requests.add(o);
            h.resolve(
              Response(
                requestOptions: o,
                statusCode: 200,
                data: o.uri.host == 'good.test'
                    ? {'data': {}}
                    : '<html>blocked</html>',
              ),
            );
          },
        ),
      );
      final c = EndpointRaceController(dio: dio);
      c.seedEndpoints([
        const BootstrapEndpoint(url: 'https://bad.test/prefix'),
        const BootstrapEndpoint(url: 'https://good.test/prefix'),
      ], []);
      expect(await c.recheckApi(current: () => true), isTrue);
      expect(c.currentApiEndpoint, 'https://good.test/prefix');
      expect(requests, hasLength(2));
      for (final request in requests) {
        expect(request.method, 'GET');
        expect(request.path, endsWith('/prefix/api/v1/guest/comm/config'));
        expect(request.data, isNull);
        expect(
          request.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('authorization')),
        );
      }
      c.dispose();
      dio.close();
    },
  );
  for (final brand in ['brand_a', 'brand_b']) {
    for (final invalidation in ['owner', 'network', 'candidates']) {
      for (final oldFirst in [true, false]) {
        test(
          '$brand round replacement $invalidation oldFirst=$oldFirst',
          () async {
            final probes = [Completer<bool>(), Completer<bool>()];
            var calls = 0;
            var owner = true;
            final switched = <String>[];
            final c = EndpointRaceController(
              probe: (_) => probes[calls++].future,
              onApiSwitch: switched.add,
            );
            c.seedEndpoints([
              const BootstrapEndpoint(url: 'https://a.test'),
            ], []);
            final old = c.recheckApi(current: () => owner);
            if (invalidation == 'owner') {
              owner = false;
            }
            if (invalidation == 'network') {
              c.networkChanged(rerace: false);
            }
            if (invalidation == 'candidates') {
              c.seedEndpoints([
                const BootstrapEndpoint(url: 'https://b.test'),
              ], []);
            }
            final next = c.recheckApi(current: () => true);
            expect(calls, 2);
            if (oldFirst) {
              probes[0].complete(true);
              expect(await old, isNull);
              expect(await c.recheckApi(current: () => true), isNull);
              expect(calls, 2);
              expect(switched, isEmpty);
              probes[1].complete(true);
              expect(await next, isTrue);
            } else {
              probes[1].complete(true);
              expect(await next, isTrue);
              probes[0].complete(true);
              expect(await old, isNull);
            }
            expect(switched, [
              invalidation == 'candidates'
                  ? 'https://b.test'
                  : 'https://a.test',
            ]);
            c.dispose();
          },
        );
      }
    }

    for (final change in [
      'none',
      'network',
      'candidates',
      'disposed',
      'owner',
      'timeout',
    ]) {
      test('$brand manual recheck $change', () async {
        final probe = Completer<bool>();
        var calls = 0;
        var owner = true;
        final switched = <String>[], reachable = <String>[];
        final c = EndpointRaceController(
          probe: (_) {
            calls++;
            return probe.future;
          },
          onApiSwitch: switched.add,
        );
        c.seedEndpoints([const BootstrapEndpoint(url: 'https://a.test')], []);
        c.apiEndpointAvailable = (_) => false;
        c.onManualApiReachable = reachable.add;
        final pending = c.recheckApi(
          current: () => owner,
          timeout: const Duration(milliseconds: 20),
        );
        expect(await c.recheckApi(current: () => owner), isNull);
        expect(calls, 1);
        if (change == 'network') {
          c.networkChanged(rerace: false);
        }
        if (change == 'candidates') {
          c.seedEndpoints([const BootstrapEndpoint(url: 'https://b.test')], []);
        }
        if (change == 'disposed') {
          c.dispose();
        }
        if (change == 'owner') {
          owner = false;
        }
        if (change == 'timeout') {
          expect(await pending, isFalse);
          probe.complete(true);
          await Future<void>.delayed(Duration.zero);
        } else {
          probe.complete(true);
          expect(await pending, change == 'none' ? isTrue : isNull);
        }
        expect(switched, change == 'none' ? ['https://a.test'] : isEmpty);
        expect(reachable, change == 'none' ? ['https://a.test'] : isEmpty);
        if (change != 'disposed') {
          c.dispose();
        }
      });
    }
    test(
      '$brand all fail preserves selected API; next check recovers',
      () async {
        var ok = true;
        final c = EndpointRaceController(probe: (_) async => ok);
        c.seedEndpoints([const BootstrapEndpoint(url: 'https://a.test')], []);
        expect(await c.recheckApi(current: () => true), isTrue);
        ok = false;
        expect(await c.recheckApi(current: () => true), isFalse);
        expect(c.currentApiEndpoint, 'https://a.test');
        ok = true;
        expect(await c.recheckApi(current: () => true), isTrue);
        c.dispose();
      },
    );
  }
}
