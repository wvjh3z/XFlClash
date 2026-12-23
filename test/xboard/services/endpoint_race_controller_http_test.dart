import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/services/xb_update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('invalid subscription mirrors cannot probe, publish or trigger recovery', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final origin = 'http://127.0.0.1:${server.port}';
    final hits = <String>[], published = <String>[];
    server.listen((request) async {
      hits.add(request.uri.toString());
      await request.drain<void>();
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"data":{}}');
      await request.response.close();
    });
    final invalid = [
      for (final suffix in ['/edge?mode=test', '/edge#part', '/bad/../edge', '/%FF'])
        BootstrapEndpoint(url: '$origin$suffix', region: BootstrapRegion.overseas),
    ];
    var available = 0;
    final race = EndpointRaceController(
      vpnActive: true,
      onSubscriptionSwitch: published.add,
      onSubscriptionAvailable: () => available++,
    );
    addTearDown(race.dispose);
    await race.raceSubscription(invalid);
    await race.failOverSubscription();
    race.captureSubscriptionWinnerRecorder()(invalid.first.url);
    expect(hits, isEmpty);
    expect(published, isEmpty);
    expect(available, 0);
    expect(race.currentSubscriptionEndpoint, isNull);
    final good = BootstrapEndpoint(url: '$origin/valid/');
    await race.raceSubscription([...invalid, good]);
    expect(hits, ['/valid/api/v1/guest/comm/config']);
    expect(published, ['$origin/valid']);
    expect(available, 1);
  });

  for (final mode in ['all', 'partial', 'all fail', 'login route']) {
    test('cancelled first probe after real 503 cooldown: $mode', () async {
      SharedPreferences.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';
      final a = '$base/a', b = '$base/b';
      final pool = [BootstrapEndpoint(url: a), BootstrapEndpoint(url: b)];
      final started = Completer<void>(), release = Completer<void>();
      final login = <String>[], guest = <String>[], versions = <String>[];
      final auth = <String?>[];
      server.listen((request) async {
        await request.drain<void>();
        final path = request.uri.path;
        request.response.headers.contentType = ContentType.json;
        if (path.endsWith('/passport/auth/login')) {
          login.add(path);
          request.response.statusCode = mode == 'login route' ? 405 : 503;
          request.response.write('{}');
        } else if (path.endsWith('/guest/share/url')) {
          request.response.statusCode = 503;
          request.response.write('{}');
        } else if (path.endsWith('/guest/comm/config')) {
          guest.add(path);
          auth.add(request.headers.value(HttpHeaders.authorizationHeader));
          final manual = guest.length <= 2;
          if (guest.length == 2) started.complete();
          if (manual) await release.future;
          final ok = manual || (mode != 'all fail' && path.startsWith('/b/'));
          request.response.write(ok ? '{"data":{}}' : '{"status":"fail"}');
        } else {
          versions.add(path);
          request.response.write('{"status":"success","data":null}');
        }
        await request.response.close();
      });
      final instance = sdk.XBoardSDK.instance;
      await instance.initialize(a, customStorage: MemoryTokenStorage());
      addTearDown(instance.dispose);
      final http = instance.httpService;
      var recoveries = 0;
      final confirmed = <String>[];
      final race = EndpointRaceController(
        applyApi: (url) {
          instance.switchBaseUrl(url);
          return instance.baseUrl == url;
        },
        onVerifiedNetwork: () => recoveries++,
      );
      addTearDown(race.dispose);
      race.beginApiInitialization();
      race.seedEndpoints(pool, []);
      race.apiEndpointAvailable = http.isEndpointAvailable;
      race.onManualApiReachable = (url) {
        confirmed.add(url);
        http.confirmEndpointReachable(url);
      };
      http.configureEndpointRecovery(
        candidates: race.recoveryCandidates, onSuccess: race.acceptRecoveredApi,
      );
      final rejected = await instance.auth.loginResult('fixture@example.invalid', 'test-only');
      expect(rejected, isA<sdk.Failure<String>>());
      if (mode == 'login route') {
        expect(pool.every((e) => http.isEndpointAvailable(e.url)), isTrue);
        await expectLater(http.getRequest('/api/v1/guest/share/url'),
            throwsA(isA<sdk.EndpointException>()));
      }
      expect(pool.every((e) => !http.isEndpointAvailable(e.url)), isTrue);
      if (mode == 'partial') http.confirmEndpointReachable(b);
      final ready = race.waitForApiReady();
      final check = XbUpdateService.check(instance, endpoints: race);
      final cancel = Completer<void>();
      final manual = race.recheckApi(current: () => true, cancelled: cancel.future);
      try {
        await started.future.timeout(const Duration(seconds: 3));
        race.finishApiInitialization();
        cancel.complete();
        expect(await manual, isNull);
        expect(await ready.timeout(const Duration(seconds: 3)), mode != 'all fail');
        final result = await check.timeout(const Duration(seconds: 3));
        expect(result, mode == 'all fail' ? isA<UpdateCheckFailed>() : isA<UpdateNotAvailable>());
        expect(versions, [if (mode != 'all fail') '/b/api/v1/guest/app/version']);
        expect(guest.skip(2), unorderedEquals([
          if (mode != 'partial') '/a/api/v1/guest/comm/config',
          '/b/api/v1/guest/comm/config',
        ]));
        expect(confirmed, [if (mode == 'all' || mode == 'login route') b]);
        expect(http.isEndpointAvailable(a), isFalse);
        expect(http.isEndpointAvailable(b), mode != 'all fail');
        expect(recoveries, 0);
        expect(auth, everyElement(isNull));
        if (mode == 'login route') {
          // Revalidating B's transport did not lift its login-only 405.
          final stillBlocked = await instance.auth.loginResult('fixture@example.invalid', 'test-only');
          expect(stillBlocked, isA<sdk.Failure<String>>());
        }
        expect(login, ['/a/api/v1/passport/auth/login', '/b/api/v1/passport/auth/login']);
      } finally {
        release.complete();
      }
      await pumpEventQueue();
      expect(race.currentApiEndpoint, mode == 'all fail' ? isNull : b);
    });
  }

  for (final (body, accepted) in <(Map<String, dynamic>, bool)>[
    ({'status': 'error', 'data': {}}, false),
    ({'success': 0, 'data': {}}, false),
    ({'status': null, 'data': {}}, false),
    ({'success': null, 'data': {}}, false),
    ({'status': 'success', 'success': false, 'data': {}}, false),
    ({'status': 'fail', 'success': true, 'data': {}}, false),
    ({'status': 'success', 'data': null}, false),
    ({'success': true, 'data': []}, false),
    ({'data': {}}, true),
    ({'success': true, 'data': {}}, true),
    ({'status': 'success', 'success': true, 'data': {}}, true),
  ]) {
    test('SDK and probe agree on guest-config selection: $body', () async {
      SharedPreferences.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';
      const path = '/api/v1/guest/comm/config';
      final hits = <String>[];
      server.listen((request) async {
        await request.drain<void>();
        hits.add(request.uri.path);
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(body));
        await request.response.close();
      });

      final instance = sdk.XBoardSDK.instance;
      await instance.initialize(base, customStorage: MemoryTokenStorage());
      addTearDown(instance.dispose);
      final selected = <String>[];
      instance.httpService.configureEndpointRecovery(
        candidates: () => [base, '$base/unused'],
        onSuccess: selected.add,
      );
      await instance.httpService.getRequest(path);
      expect(selected, [if (accepted) base]);

      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      var notices = 0;
      final race = EndpointRaceController(
        dio: dio,
        onVerifiedNetwork: () => notices++,
      );
      addTearDown(race.dispose);
      race.armExplicitRecovery();
      await race.raceApi([BootstrapEndpoint(url: base)]);
      expect(hits, [path, path]);
      expect(race.currentApiEndpoint, accepted ? base : null);
      expect(race.panelCheck.value?.reachable, accepted);
      expect(notices, accepted ? 1 : 0);
    });
  }

  for (final scenario in [
    'switch',
    'same origin',
    'different probe winner',
    'different probe winner with SDK cooldown',
    'failed probes',
    'new network',
    'new candidates',
  ]) {
    test('SDK selects B before guest-config verification: $scenario', () async {
      SharedPreferences.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';
      final a = '$base/a', b = '$base/b';
      final probesStarted = Completer<void>();
      final release = Completer<void>();
      final probes = <String>[], reads = <String>[];
      const config = '/api/v1/guest/comm/config';
      const read = '/api/v1/guest/share/url';
      server.listen((request) async {
        await request.drain<void>();
        final path = request.uri.path;
        final primary = path.startsWith('/a/');
        final probe = path.endsWith(config);
        if (probe) {
          probes.add(path);
          if (probes.length == 2) probesStarted.complete();
          await release.future;
        } else {
          reads.add(path);
          if (primary) request.response.statusCode = 503;
        }
        final success = probe
            ? scenario != 'failed probes' &&
                  primary == scenario.startsWith('different probe winner')
            : !primary;
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'status': success ? 'success' : 'fail',
            'data': {'enabled': false},
          }));
        await request.response.close();
      });

      final instance = sdk.XBoardSDK.instance;
      final initial = scenario == 'same origin' ? b : a;
      await instance.initialize(initial, customStorage: MemoryTokenStorage());
      addTearDown(instance.dispose);
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      final switches = <String>[], confirmed = <String>[];
      var notices = 0;
      final race = EndpointRaceController(
        dio: dio,
        onApiSwitch: (url) {
          switches.add(url);
          instance.switchBaseUrl(url);
        },
        onVerifiedNetwork: () => notices++,
      )..onManualApiReachable = confirmed.add;
      addTearDown(race.dispose);
      final endpoints = [BootstrapEndpoint(url: a), BootstrapEndpoint(url: b)];
      race.seedEndpoints(endpoints, []);
      race.acceptRecoveredApi(initial);
      switches.clear();
      final http = instance.httpService;
      http.configureEndpointRecovery(
        candidates: race.recoveryCandidates,
        onSuccess: race.acceptRecoveredApi,
      );
      final checkCooldown = scenario == 'different probe winner with SDK cooldown';
      if (checkCooldown) {
        race.apiEndpointAvailable = http.isEndpointAvailable;
        race.onManualApiReachable = (url) {
          confirmed.add(url);
          http.confirmEndpointReachable(url);
        };
      }
      race.resetApiEndpointHealth = http.resetEndpointHealth;
      race.networkChanged(rerace: false);
      race.armNetworkRecovery();
      final pending = race.raceApi(endpoints);
      try {
        await probesStarted.future.timeout(const Duration(seconds: 3));
        await http.getRequest(read);
        expect(reads, [if (initial == a) '/a$read', '/b$read']);
        expect(race.currentApiEndpoint, b);
        if (checkCooldown) expect(http.isEndpointAvailable(a), isFalse);
        expect(notices, 0, reason: 'SDK success alone is not a guest probe');
        expect(race.panelCheck.value, isNull);
        if (scenario == 'new network') {
          race.networkChanged(rerace: false);
          race.armNetworkRecovery();
        } else if (scenario == 'new candidates') {
          race.seedEndpoints([endpoints.last], []);
        }
      } finally {
        release.complete();
        await pending;
      }

      final verified = scenario == 'switch' ||
          scenario == 'same origin' ||
          scenario.startsWith('different probe winner');
      expect(probes, unorderedEquals(['/a$config', '/b$config']));
      expect(notices, verified ? 1 : 0);
      if (checkCooldown) {
        expect(confirmed, isEmpty);
        expect(http.isEndpointAvailable(a), isFalse);
        expect(http.isEndpointAvailable(b), isTrue);
      } else {
        expect(confirmed, [if (verified) scenario == 'different probe winner' ? a : b]);
      }
      expect(race.panelCheck.value?.reachable, verified ? true : null);
      expect(switches, [if (initial == a) b]);
      expect(instance.baseUrl, b);
      expect(race.currentApiEndpoint, b);
      if (scenario == 'switch') {
        await race.raceApi(endpoints);
        expect(notices, 1, reason: 'a verification window publishes once');
      }
    });
  }
}
