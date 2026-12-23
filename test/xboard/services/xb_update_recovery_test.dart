import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart' as dio;
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/services/xb_update_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' show XBoardSDK;
import 'package:shared_preferences/shared_preferences.dart';

import '../../_fixtures/fake_token_storage.dart';

const _a = 'https://a.example.invalid';
const _b = 'https://b.example.invalid';
const _next = int.fromEnvironment('XB_BUILD_NUMBER', defaultValue: 0) + 1;
const _pool = [BootstrapEndpoint(url: _a), BootstrapEndpoint(url: _b)];

// Keep the real SDK, recovery runner, decoder and onSuccess callback.
class _Versions implements dio.HttpClientAdapter {
  final hits = <String>[];
  bool timeoutA = true;
  bool noUpdate = false;
  final entered = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<dio.ResponseBody> fetch(
    dio.RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    hits.add('${options.method} ${uri.origin}${uri.path}');
    if (uri.origin == _a) {
      entered.complete();
      await resume.future;
      if (timeoutA) {
        throw dio.DioException(
          requestOptions: options,
          type: dio.DioExceptionType.receiveTimeout,
        );
      }
    }
    final limited = hits.length > 2;
    final response = limited
        ? {'status': 'fail', 'message': 'rate limited'}
        : {
            'status': 'success',
            'data': noUpdate
                ? null
                : {
                    'version_code': uri.origin == _a ? _next + 1 : _next,
                    'version_name': 'next',
                    'region': 'cn',
                    'downloads': [
                      {
                        'url': 'https://files.example.invalid/client.AppImage',
                        'region': 'cn',
                      },
                    ],
                    'sha256': 'a' * 64,
                    'force': false,
                    'changelog': 'test',
                  },
          };
    return dio.ResponseBody.fromString(
      jsonEncode(response),
      limited ? 429 : 200,
      headers: {
        dio.Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const path = '/api/v1/guest/app/version';
  const pair = ['GET $_a$path', 'GET $_b$path'];
  final sdk = XBoardSDK.instance;
  late ProviderContainer container;
  late EndpointRaceController race;
  late _Versions wire;
  late List<Stopwatch> clocks;
  late List<int?> publications;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    container = ProviderContainer();
    addTearDown(container.dispose);
    clocks = [];
    XbUpdateService.debugSetStopwatchFactory(() {
      final clock = Stopwatch();
      clocks.add(clock);
      return clock;
    });
    addTearDown(() => XbUpdateService.debugSetStopwatchFactory(null));
    await sdk.initialize(_a, customStorage: FakeTokenStorage());
    addTearDown(sdk.dispose);
    wire = _Versions();
    // ignore: deprecated_member_use
    sdk.httpService.dio.httpClientAdapter = wire;
    container.read(xboardSdkProvider.notifier).set(sdk);
    race = EndpointRaceController(
      probe: (endpoint) async => endpoint == _a,
      onApiSwitch: (endpoint) {
        sdk.switchBaseUrl(endpoint);
        container.read(apiEndpointProvider.notifier).set(endpoint);
        XbUpdateService.onApiAvailable(container);
      },
    );
    addTearDown(race.dispose);
    container.read(injectedRaceControllerProvider.notifier).set(race);
    sdk.httpService.configureEndpointRecovery(
      candidates: race.recoveryCandidates,
      onSuccess: race.acceptRecoveredApi,
    );
    race.onApiCandidatesChanged = sdk.httpService.endpointCandidatesChanged;
    race.resetApiEndpointHealth = sdk.httpService.resetEndpointHealth;
    await race.raceApi(_pool);
    publications = [];
    container.listen(
      availableUpdateProvider,
      (_, value) => publications.add(value?.versionCode),
    );
  });

  test('manual check after a switch does not join the stale request', () async {
    wire.timeoutA = false;
    final old = XbUpdateService.check(sdk, endpoints: race);
    await wire.entered.future;
    race.acceptRecoveredApi(_b);
    final fresh = XbUpdateService.check(sdk, endpoints: race);
    final joined = XbUpdateService.check(sdk, endpoints: race);
    await Future<void>.delayed(Duration.zero);
    wire.resume.complete();
    expect(await old, isA<UpdateCheckFailed>());
    expect(await fresh, isA<UpdateAvailable>());
    expect(await joined, isA<UpdateAvailable>());
    expect(wire.hits, pair);
  });

  test('late automatic check cannot re-arm recovery after a newer manual success', () async {
    wire.timeoutA = false;
    final old = XbUpdateService.autoCheckThrottled(container);
    await wire.entered.future;
    race.acceptRecoveredApi(_b);
    final fresh = XbUpdateService.check(sdk, endpoints: race);
    try {
      expect(await fresh.timeout(const Duration(seconds: 2)), isA<UpdateAvailable>());
    } finally {
      wire.resume.complete();
    }
    await old;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(wire.hits, pair);
    expect(publications, isEmpty);
    expect(clocks, isEmpty);
  });

  for (final mode in ['manual', 'foreground', 'joined', 'no update']) {
    test(
      '$mode consumes the first successful SDK failover without a third GET',
      () async {
        wire.noUpdate = mode == 'no update';
        final manual = mode == 'manual';
        final automatic = manual
            ? null
            : XbUpdateService.autoCheckThrottled(container);
        final check = manual || mode == 'joined'
            ? XbUpdateService.check(sdk, endpoints: race)
            : null;
        final cold = mode == 'joined'
            ? XbUpdateService.autoCheck(container)
            : null;
        wire.resume.complete();
        await automatic;
        await cold;
        if (check != null) {
          expect((await check as UpdateAvailable).info.versionCode, _next);
        }
        if (!manual) await XbUpdateService.autoCheckThrottled(container);
        await Future<void>.delayed(Duration.zero);
        expect(sdk.baseUrl, _b);
        expect(wire.hits, pair);
        expect(clocks.where((s) => s.isRunning), hasLength(manual ? 0 : 1));
        final prompt = container
            .read(availableUpdateProvider.notifier)
            .pendingPrompt;
        expect(prompt?.versionCode, manual || wire.noUpdate ? null : _next);
        if (!wire.noUpdate) expect(publications, [if (!manual) _next]);
      },
    );
  }

  test(
    'another SDK read selecting B cannot relabel a late success from A',
    () async {
      wire.timeoutA = false;
      final pending = XbUpdateService.autoCheckThrottled(container);
      await wire.entered.future;
      race.acceptRecoveredApi(_b);
      final recovered = Completer<void>();
      container.listen(availableUpdateProvider, (_, value) {
        if (value?.versionCode == _next && !recovered.isCompleted) {
          recovered.complete();
        }
      });
      wire.resume.complete();
      await pending;
      await recovered.future.timeout(const Duration(seconds: 5));
      expect(wire.hits, pair);
      expect(publications, [_next]);
      expect(clocks, hasLength(1));
    },
  );

  for (final reset in ['reset', 'network', 'candidates', 'switch back']) {
    test('late SDK success is ignored after $reset', () async {
      wire.timeoutA = false;
      final pending = XbUpdateService.autoCheckThrottled(container);
      await wire.entered.future;
      switch (reset) {
        case 'reset':
          XbUpdateService.resetThrottle();
        case 'network':
          race.networkChanged(rerace: false);
        case 'candidates':
          race.seedEndpoints(_pool.reversed.toList(), []);
        case 'switch back':
          race.acceptRecoveredApi(_b);
          race.acceptRecoveredApi(_a);
      }
      wire.resume.complete();
      await pending;
      await Future<void>.delayed(Duration.zero);
      expect(wire.hits, [pair.first]);
      expect(publications, isEmpty);
      expect(clocks, isEmpty);
    });
  }
}
