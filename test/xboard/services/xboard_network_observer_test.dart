import 'dart:async';
import 'dart:ui' show AppLifecycleState;
import 'package:flutter/foundation.dart' show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show MethodChannel, PlatformException, StandardMethodCodec;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/services/xboard_network_observer.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import '../../_fixtures/fake_connectivity.dart';

class _Race extends EndpointRaceController {
  int refreshes = 0;
  _Race() : super(probe: (_) async => true);
  @override
  void refreshRaceInBackground() {
    refreshes++;
  }
}

class _UnknownConnectivity extends FakeConnectivity {
  @override
  Future<List<ConnectivityResult>> checkConnectivity() async =>
      throw StateError('unavailable platform query');
}

class _NetworkStream extends FakeConnectivity {
  _NetworkStream() : super(initial: const [ConnectivityResult.none]);

  var events = StreamController<List<ConnectivityResult>>.broadcast();
  int subscriptions = 0;
  int checks = 0;
  Completer<List<ConnectivityResult>>? pendingCheck;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() {
    checks++;
    return pendingCheck?.future ?? super.checkConnectivity();
  }

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged {
    subscriptions++;
    return events.stream;
  }

  @override
  Future<void> close() async {
    await events.close();
    await super.close();
  }
}

void main() {
  testWidgets('initial interface refresh cannot shorten the five-second warning buffer', (tester) async {
    final hardware = FakeConnectivity();
    final container = ProviderContainer(overrides: [
      isStartProvider.overrideWith((_) => false),
      suspendProvider.overrideWith((_) => false),
      xboardConnectivityClientProvider.overrideWithValue(hardware),
    ]);
    var calls = 0;
    final race = EndpointRaceController(probe: (_) async {
      calls++;
      return false;
    })..debugSetClock(tester.binding.clock.now);
    final observer = XboardNetworkObserver(container, race);
    final stop = race.watchPanelRecovery();
    try {
      await tester.pump();
      race.beginApiInitialization();
      race.seedEndpoints([const BootstrapEndpoint(url: 'https://a.test')], []);
      await race.raceStartup(current: () => true, parallel: false);
      race.finishApiInitialization();
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls, 2);
      expect(race.showPanelWarning, isFalse);
      await tester.pump(const Duration(milliseconds: 4699));
      expect(calls, 2);
      expect(race.showPanelWarning, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      expect(calls, 3);
      expect(race.showPanelWarning, isTrue);
    } finally {
      stop();
      observer.dispose();
      race.dispose();
      container.dispose();
      await hardware.close();
    }
  });

  testWidgets('an old first probe cannot release readiness during the network debounce', (tester) async {
    final hardware = FakeConnectivity();
    final container = ProviderContainer(overrides: [
      isStartProvider.overrideWith((_) => false),
      suspendProvider.overrideWith((_) => false),
      xboardConnectivityClientProvider.overrideWithValue(hardware),
    ]);
    final old = Completer<bool>(), extra = Completer<bool>(), latest = Completer<bool>();
    var probes = 0;
    final race = EndpointRaceController(probe: (_) => [old, extra, latest][probes++].future);
    final observer = XboardNetworkObserver(container, race);
    try {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 301));
      race.beginApiInitialization();
      race.seedEndpoints([const BootstrapEndpoint(url: 'https://a.test')], []);
      bool? ready;
      final wait = race.waitForApiReady().then((value) => ready = value);
      final cancel = Completer<void>();
      final checking = race.recheckApi(current: () => true, cancelled: cancel.future);
      race.finishApiInitialization();
      cancel.complete();
      await tester.pump();
      expect(await checking, isNull);
      hardware.goMobile();
      await tester.pump();
      extra.complete(true);
      await tester.pump(const Duration(milliseconds: 299));
      expect(ready, isNull);
      expect(probes, 2);
      await tester.pump(const Duration(milliseconds: 1));
      expect(probes, 3);
      old.complete(true);
      await tester.pump();
      expect(ready, isNull);
      latest.complete(true);
      await tester.pump();
      expect(ready, isTrue);
      await wait;
    } finally {
      observer.dispose();
      race.dispose();
      container.dispose();
      await hardware.close();
    }
  });
  testWidgets('confirmed offline again after a stream error cancels pending VPN probes', (tester) async {
    final stream = StreamController<List<ConnectivityResult>>.broadcast();
    var running = false;
    final c = ProviderContainer(overrides: [
      isStartProvider.overrideWith((_) => running),
      suspendProvider.overrideWith((_) => false),
      xboardConnectivityProvider.overrideWith((_) => stream.stream),
    ]);
    final race = _Race();
    final observer = XboardNetworkObserver(c, race);
    try {
      stream.add(const [ConnectivityResult.none]);
      await tester.pump();
      stream.addError(StateError('unknown'));
      await tester.pump();
      running = true;
      c.invalidate(isStartProvider);
      await tester.pump();
      stream.add(const [ConnectivityResult.none]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 301));
      expect(c.read(interfaceUnavailableProvider), isTrue);
      expect(race.refreshes, 0);
    } finally {
      observer.dispose();
      race.dispose();
      c.dispose();
      unawaited(stream.close());
      await tester.pump();
    }
  });
  testWidgets('Windows: failed EventChannel activation recovers without stream error or done', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final messenger = tester.binding.defaultBinaryMessenger;
    const channel = MethodChannel('dev.fluttercommunity.plus/connectivity_status');
    const query = MethodChannel('dev.fluttercommunity.plus/connectivity');
    final calls = <String>[];
    var network = 'none';
    messenger.setMockMethodCallHandler(query, (call) async {
      calls.add(call.method);
      return [network];
    });
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (calls.length == 2 && call.method == 'listen') {
        throw PlatformException(code: '0', message: 'NetworkManager::StartListen');
      }
      return null;
    });
    final container = ProviderContainer();
    try {
      container.listen(xboardConnectivityProvider, (_, _) {});
      await tester.pump();
      expect((tester.takeException() as PlatformException).message, 'NetworkManager::StartListen');
      expect(container.read(isOfflineProvider), isTrue);
      network = 'wifi';
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 1));
      expect(calls, ['check', 'listen', 'cancel', 'check', 'listen']);
      expect(container.read(isOfflineProvider), isFalse);
      Future<void> emit(String value) async {
        await messenger.handlePlatformMessage(channel.name,
            const StandardMethodCodec().encodeSuccessEnvelope([value]), (_) {});
        await tester.pump();
      }
      await emit('wifi');
      await tester.pump(const Duration(minutes: 2));
      expect(calls.length, 5, reason: 'a healthy quiet interface must stay subscribed');
      await emit('none');
      expect(container.read(isOfflineProvider), isTrue);
    } finally {
      container.dispose();
      await tester.pump();
    }
    expect(calls.last, 'cancel');
  });

  testWidgets('Windows: silent activation retries are bounded and a late first event still works', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final hardware = _NetworkStream();
    final container = ProviderContainer(overrides: [
      xboardConnectivityClientProvider.overrideWithValue(hardware),
    ]);
    try {
      container.listen(xboardConnectivityProvider, (_, _) {});
      await tester.pump();
      for (var i = 0; i < 65; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(hardware.subscriptions, 4);
      expect(hardware.checks, 5);
      expect(hardware.events.hasListener, isTrue);
      hardware.goWifi();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(hardware.checks, 6);
      expect(container.read(isOfflineProvider), isFalse);
      final delayed = hardware.pendingCheck = Completer<List<ConnectivityResult>>();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      hardware.events.add(const [ConnectivityResult.none]);
      await tester.pump();
      delayed.complete(const [ConnectivityResult.wifi]);
      await tester.pump();
      expect(container.read(isOfflineProvider), isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(minutes: 1));
      expect(hardware.checks, 7, reason: 'native event retires the resume fallback');
      expect(hardware.subscriptions, 4);
    } finally {
      container.dispose();
      await hardware.close();
    }
  });

  testWidgets('Windows: disposing before the initial event cancels its deadline', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final hardware = _NetworkStream();
    final container = ProviderContainer(overrides: [
      xboardConnectivityClientProvider.overrideWithValue(hardware),
    ]);
    container.listen(xboardConnectivityProvider, (_, _) {});
    await tester.pump();
    container.dispose();
    await tester.pump(const Duration(minutes: 1));
    expect(hardware.subscriptions, 1);
    expect(hardware.events.hasListener, isFalse);
    await hardware.close();
  });

  testWidgets('stream errors do not lose offline or the next Wi-Fi event', (tester) async {
    final hardware = _NetworkStream();
    final race = _Race();
    var running = false;
    final container = ProviderContainer(overrides: [
      isStartProvider.overrideWith((_) => running),
      suspendProvider.overrideWith((_) => false),
      xboardConnectivityClientProvider.overrideWithValue(hardware),
    ]);
    final observer = XboardNetworkObserver(container, race);
    try {
      await tester.pump();
      expect(container.read(interfaceUnavailableProvider), isTrue);
      hardware.events.addError(StateError('transient event'));
      await tester.pump();
      hardware.events.add(const [ConnectivityResult.none]);
      await tester.pump();
      running = true;
      container.invalidate(isStartProvider);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(container.read(interfaceUnavailableProvider), isTrue);
      expect(race.refreshes, 0);
      hardware.events.add(const [ConnectivityResult.wifi]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(container.read(interfaceUnavailableProvider), isFalse);
      expect(race.refreshes, 1);
      expect(hardware.subscriptions, 1);
    } finally {
      observer.dispose();
      container.dispose();
      race.dispose();
      await hardware.close();
    }
  });

  testWidgets('closed stream rechecks hardware; disposal cancels reconnect', (tester) async {
    final hardware = _NetworkStream();
    final container = ProviderContainer(overrides: [
      xboardConnectivityClientProvider.overrideWithValue(hardware),
    ]);
    try {
      container.listen(xboardConnectivityProvider, (_, _) {});
      await tester.pump();
      final first = hardware.events;
      hardware.events = StreamController<List<ConnectivityResult>>.broadcast();
      hardware.goWifi();
      await first.close();
      await tester.pump();
      expect(hardware.subscriptions, 1);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(hardware.subscriptions, 2);
      expect(container.read(xboardConnectivityProvider).requireValue, [ConnectivityResult.wifi]);
      await hardware.events.close();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(hardware.subscriptions, 2, reason: 'repeat closure backs off');
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(hardware.subscriptions, 3);
    } finally {
      container.dispose();
      await hardware.close();
    }
    await tester.pump(const Duration(minutes: 1));
    expect(hardware.subscriptions, 3);
  });

  test('last reader can detach before the platform closes', () async {
    final hardware = _NetworkStream();
    final container = ProviderContainer(overrides: [
      xboardConnectivityClientProvider.overrideWithValue(hardware),
    ]);
    addTearDown(container.dispose);
    final reader = container.listen(xboardConnectivityProvider, (_, _) {});
    await container.read(xboardConnectivityProvider.future);
    expect(hardware.events.hasListener, isTrue);
    reader.close();
    await hardware.close().timeout(const Duration(seconds: 2));
  });

  testWidgets('cold start online snapshot preserves reads already in flight', (tester) async {
    final hardware = FakeConnectivity();
    final race = _Race();
    var invalidations = 0;
    race.resetApiEndpointHealth = () => invalidations++;
    final container = ProviderContainer(overrides: [
      isStartProvider.overrideWith((_) => false),
      suspendProvider.overrideWith((_) => false),
      xboardConnectivityClientProvider.overrideWithValue(hardware),
    ]);
    final observer = XboardNetworkObserver(container, race);
    try {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 301));
      expect(invalidations, 0, reason: 'first Wi-Fi sample is not a switch');
      expect(race.refreshes, 1, reason: 'still verify the initial API');
      hardware.goMobile();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 301));
      expect(invalidations, 1);
      expect(race.refreshes, 2);
    } finally {
      observer.dispose();
      race.dispose();
      container.dispose();
      await hardware.close();
    }
  });
  test('接口变化、门户失败均不算恢复；同一地址成功每代只发布一次', () async {
    var reachable = true, recovered = 0, switched = 0;
    final race = EndpointRaceController(probe: (_) async => reachable,
        onVerifiedNetwork: () => recovered++, onApiSwitch: (_) => switched++);
    addTearDown(race.dispose);
    const endpoints = [BootstrapEndpoint(url: 'https://fixture.invalid')];
    await race.raceApi(endpoints);
    race.networkChanged(rerace: false);
    expect(recovered, 0);
    race.armNetworkRecovery();
    reachable = false;
    await race.raceApi(endpoints);
    expect(recovered, 0);
    reachable = true;
    await race.raceApi(endpoints);
    await race.raceApi(endpoints);
    expect(switched, 1);
    expect(recovered, 1);
    race.networkChanged(rerace: false);
    await race.raceApi(endpoints);
    expect(recovered, 1);
    race.armNetworkRecovery();
    await race.raceApi(endpoints);
    expect(recovered, 2);
    // Portal login or Wi-Fi A -> Wi-Fi B may not notify connectivity_plus.
    // A foreground round alone is not success; repeat races consume it once.
    race.armExplicitRecovery();
    reachable = false;
    await race.raceApi(endpoints);
    expect(recovered, 2);
    reachable = true;
    await race.raceApi(endpoints);
    await race.raceApi(endpoints);
    expect(recovered, 3);
    expect(await race.recheckApi(current: () => true), isTrue);
    expect(recovered, 4);
    race.setVpnActive(true, rerace: false);
    await race.raceApi(endpoints);
    expect(recovered, 4);
    race.armNetworkRecovery();
    await race.raceApi(endpoints);
    expect(recovered, 5);
  });
  for (final brand in ['brand_a', 'brand_b']) {
    testWidgets('$brand unknown platform status does not block VPN rerace', (
      tester,
    ) async {
      var running = false;
      final hardware = _UnknownConnectivity();
      final race = _Race();
      final container = ProviderContainer(
        overrides: [
          isStartProvider.overrideWith((_) => running),
          suspendProvider.overrideWith((_) => false),
          xboardConnectivityClientProvider.overrideWithValue(hardware),
        ],
      );
      final observer = XboardNetworkObserver(container, race);
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(container.read(xboardConnectivityProvider).requireValue, isEmpty);
      running = true;
      container.invalidate(isStartProvider);
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 300));
      expect(race.vpnActive, true);
      expect(race.refreshes, 1);
      hardware.goMobile();
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 300));
      expect(race.refreshes, 2);
      observer.dispose();
      race.dispose();
      container.dispose();
      await hardware.close();
      await tester.pump(Duration.zero);
    });

    testWidgets(
      '$brand physical events debounce, pause, recovery and disposal',
      (tester) async {
        var running = false;
        var suspended = false;
        var healthResets = 0;
        final race = _Race()
          ..resetApiEndpointHealth = () {
            healthResets++;
          };
        final hardware = FakeConnectivity();
        final container = ProviderContainer(
          overrides: [
            isStartProvider.overrideWith((_) => running),
            suspendProvider.overrideWith((_) => suspended),
            xboardConnectivityClientProvider.overrideWithValue(hardware),
          ],
        );
        final states = <bool>[];
        final observer = XboardNetworkObserver(
          container,
          race,
          onEffectiveVpnChanged: (_, active) => states.add(active),
        );
        await tester.pump(Duration.zero);
        await tester.pump(Duration.zero);
        await tester.pump(const Duration(milliseconds: 299));
        expect(race.refreshes, 0);
        await tester.pump(const Duration(milliseconds: 1));
        expect(race.refreshes, 1);
        hardware.emit([ConnectivityResult.vpn, ConnectivityResult.wifi]);
        hardware.emit([ConnectivityResult.wifi, ConnectivityResult.wifi]);
        await tester.pump(Duration.zero);
        await tester.pump(const Duration(milliseconds: 300));
        expect(race.refreshes, 1);
        hardware.goMobile();
        hardware.goWifi();
        hardware.goMobile();
        await tester.pump(Duration.zero);
        await tester.pump(const Duration(milliseconds: 300));
        expect(race.refreshes, 2);
        hardware.goWifi();
        await tester.pump(Duration.zero);
        hardware.goOffline();
        await tester.pump(Duration.zero);
        await tester.pump(const Duration(seconds: 1));
        expect(race.refreshes, 2);
        hardware.goMobile();
        await tester.pump(Duration.zero);
        await tester.pump(const Duration(milliseconds: 300));
        expect(race.refreshes, 3);
        running = true;
        container.invalidate(isStartProvider);
        await tester.pump(Duration.zero);
        expect(race.vpnActive, true);
        await tester.pump(const Duration(milliseconds: 300));
        expect(race.refreshes, 4);
        suspended = true;
        container.invalidate(suspendProvider);
        await tester.pump(Duration.zero);
        expect(race.vpnActive, false);
        await tester.pump(const Duration(milliseconds: 300));
        expect(race.refreshes, 5);
        suspended = false;
        container.invalidate(suspendProvider);
        await tester.pump(Duration.zero);
        expect(race.vpnActive, true);
        await tester.pump(const Duration(milliseconds: 300));
        expect(race.refreshes, 6);
        expect(states, [false, true, false, true]);
        expect(healthResets, greaterThan(3));
        hardware.goWifi();
        await tester.pump(Duration.zero);
        observer.dispose();
        observer.dispose();
        await tester.pump(const Duration(seconds: 1));
        expect(race.refreshes, 6);
        hardware.goMobile();
        await tester.pump(Duration.zero);
        expect(race.refreshes, 6);
        race.dispose();
        container.dispose();
        await hardware.close();
        await tester.pump(Duration.zero);
      },
    );
    for (final sub in [false, true]) {
      test(
        '$brand old failover $sub cannot select after network change',
        () async {
          var pendingPhase = false;
          final delayed = Completer<bool>();
          final race = EndpointRaceController(
            probe: (url) => pendingPhase
                ? delayed.future
                : Future.value(url.endsWith('/first')),
          );
          final entries = [
            const BootstrapEndpoint(url: 'https://candidate.invalid/first'),
            const BootstrapEndpoint(url: 'https://candidate.invalid/second'),
          ];
          await (sub ? race.raceSubscription(entries) : race.raceApi(entries));
          pendingPhase = true;
          final pending = sub
              ? race.failOverSubscription()
              : race.failOverApi();
          race.networkChanged(rerace: false);
          delayed.complete(true);
          await pending;
          expect(
            sub ? race.currentSubscriptionEndpoint : race.currentApiEndpoint,
            sub ? isNull : entries.first.url,
          );
          race.dispose();
        },
      );
    }
    for (final sub in [false, true]) {
      test(
        '$brand old ${sub ? 'subscription' : 'API'} probe cannot win after physical change',
        () async {
          final old = Completer<bool>();
          var fresh = false;
          final race = EndpointRaceController(
            probe: (_) => fresh ? Future.value(true) : old.future,
          );
          final entries = [
            const BootstrapEndpoint(url: 'https://candidate.invalid'),
          ];
          final pending = sub
              ? race.raceSubscription(entries)
              : race.raceApi(entries);
          race.networkChanged(rerace: false);
          old.complete(true);
          await pending;
          expect(
            sub ? race.currentSubscriptionEndpoint : race.currentApiEndpoint,
            isNull,
          );
          fresh = true;
          await (sub ? race.raceSubscription(entries) : race.raceApi(entries));
          expect(
            sub ? race.currentSubscriptionEndpoint : race.currentApiEndpoint,
            entries.single.url,
          );
          race.dispose();
        },
      );
    }
  }
}
