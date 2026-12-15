import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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
                  primary == (scenario == 'different probe winner')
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
      race.resetApiEndpointHealth = http.resetEndpointHealth;
      race.networkChanged(rerace: false);
      race.armNetworkRecovery();
      final pending = race.raceApi(endpoints);
      try {
        await probesStarted.future.timeout(const Duration(seconds: 3));
        await http.getRequest(read);
        expect(reads, [if (initial == a) '/a$read', '/b$read']);
        expect(race.currentApiEndpoint, b);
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
          scenario == 'different probe winner';
      expect(probes, unorderedEquals(['/a$config', '/b$config']));
      expect(notices, verified ? 1 : 0);
      expect(confirmed, [if (verified) scenario == 'different probe winner' ? a : b]);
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
