import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/models/plan_item.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/catalog_read_cache.dart';
import 'package:fl_clash/xboard/providers/display_snapshot.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/guest_catalog.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/services/xboard_release_dio.dart';
import 'package:fl_clash/xboard/shell/tabs/shop/shop_tab.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _config = '/api/v1/guest/comm/config';
const _catalog = '/api/v1/guest/plan/fetch';
const _share = '/api/v1/guest/share/url';

class _Loopback extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.host != '127.0.0.1') throw StateError('Non-loopback URL');
          return 'DIRECT';
        };
}

Future<void> _panel(
  FutureOr<void> Function(HttpRequest) respond,
  Future<void> Function(sdk.XBoardSDK, String, List<String>) check,
) => HttpOverrides.runWithHttpOverrides(() async {
  SharedPreferences.setMockInitialValues({});
  final server = await HttpServer.bindSecure(
    InternetAddress.loopbackIPv4,
    0,
    SecurityContext()
      ..useCertificateChain('test/_fixtures/update_routing/localhost.crt')
      ..usePrivateKey('test/_fixtures/update_routing/localhost.key'),
  );
  final origin = 'https://127.0.0.1:${server.port}';
  final hits = <String>[];
  server.listen((request) async {
    await request.drain<void>();
    hits.add('${request.method} ${request.uri.path}');
    request.response.headers.contentType = ContentType.json;
    await respond(request);
    await request.response.close();
  });
  final instance = sdk.XBoardSDK.instance;
  try {
    await instance.initialize(
      '$origin/a',
      customStorage: MemoryTokenStorage(),
      httpConfig: XboardReleaseHttp.sdkHttpConfig(),
    );
    await check(instance, origin, hits);
  } finally {
    instance.dispose();
    await server.close(force: true);
  }
}, _Loopback());

class _Guest extends AuthStateNotifier {
  @override
  AuthState build() => AuthState.unauthenticated;
}

class _ShopService extends Mock
    implements XboardService, XboardGuestCatalogControl {}

void main() {
  for (final manual in [true, false]) {
    for (final redirect in [true, false]) {
      test(
        'config probe manual=$manual redirect=$redirect checks only the configured URL',
        () async {
          await _panel(
            (request) {
              // _panel owns and closes each response after this callback.
              // ignore: close_sinks
              final response = request.response;
              if (request.uri.path == '/a$_share') {
                response
                  ..statusCode = 503
                  ..write('{}');
              } else if (redirect && request.uri.path == '/a$_config') {
                response.statusCode = HttpStatus.movedPermanently;
                response.headers.set(
                  HttpHeaders.locationHeader,
                  '/moved$_config',
                );
              } else {
                // Even a perfectly valid response at the redirected URL is not proof.
                response.write('{"status":"success","data":{}}');
              }
            },
            (instance, origin, hits) async {
              final a = '$origin/a';
              final http = instance.httpService;
              var notices = 0;
              final switches = <String>[];
              final race = EndpointRaceController(
                onVerifiedNetwork: () => notices++,
                onApiSwitch: switches.add,
              );
              try {
                final endpoints = [BootstrapEndpoint(url: a)];
                http.configureEndpointRecovery(
                  candidates: race.recoveryCandidates,
                  onSuccess: race.acceptRecoveredApi,
                );
                race.onManualApiReachable = http.confirmEndpointReachable;
                race.apiEndpointAvailable = http.isEndpointAvailable;
                race.seedEndpoints(endpoints, []);
                await expectLater(
                  http.getRequest(_share),
                  throwsA(
                    isA<sdk.EndpointException>().having(
                      (e) => e.code,
                      'status',
                      503,
                    ),
                  ),
                );
                expect(http.isEndpointAvailable(a), isFalse);
                if (manual) {
                  expect(await race.recheckApi(current: () => true), !redirect);
                } else {
                  race.armNetworkRecovery();
                  await race.raceApi(endpoints);
                }
                expect(hits, ['GET /a$_share', 'GET /a$_config']);
                expect(race.panelCheck.value?.reachable, !redirect);
                expect(http.isEndpointAvailable(a), !redirect);
                expect(race.currentApiEndpoint, redirect ? null : a);
                expect(switches, [if (!redirect) a]);
                expect(notices, redirect ? 0 : 1);
              } finally {
                race.dispose();
              }
            },
          );
        },
      );
    }
  }

  for (final mode in ['failed', 'ready', 'queued', 'in flight']) {
    test('guest catalog rejects retired A, replacement B: $mode', () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      await _panel(
        (request) async {
          final path = request.uri.path;
          if (path == '/b$_config' && mode != 'ready') {
            request.response
              ..statusCode = 503
              ..write('{}');
          } else if (path.endsWith(_config)) {
            request.response.write('{"data":{}}');
          } else if (path.endsWith(_catalog)) {
            if (mode == 'in flight') {
              entered.complete();
              await release.future;
            }
            request.response.write(
              jsonEncode({
                'status': 'success',
                'data': [
                  {
                    'id': 42,
                    'group_id': 2,
                    'name': 'Offer',
                    'transfer_enable': 180,
                    'show': true,
                    'sell': true,
                    'renew': true,
                    'month_price': path.startsWith('/a/') ? 1200 : 3400,
                  },
                ],
              }),
            );
          } else {
            request.response.statusCode = 404;
          }
        },
        (instance, origin, hits) async {
          final a = '$origin/a', b = '$origin/b';
          final container = ProviderContainer();
          final race = EndpointRaceController(
            onApiSwitch: (endpoint) {
              instance.switchBaseUrl(endpoint);
              container.read(apiEndpointProvider.notifier).set(endpoint);
            },
          );
          try {
            container.read(xboardSdkProvider.notifier).set(instance);
            container.read(injectedRaceControllerProvider.notifier).set(race);
            final http = instance.httpService;
            http.configureEndpointRecovery(
              candidates: race.recoveryCandidates,
              onSuccess: race.acceptRecoveredApi,
            );
            race.onApiCandidatesChanged = () {
              http.endpointCandidatesChanged();
              refreshPanelCandidates(container, race);
            };
            await race.raceApi([BootstrapEndpoint(url: a)]);
            final oldScope = container.read(shopPanelScopeProvider);
            final service =
                container.read(xboardServiceProvider)
                    as XboardGuestCatalogControl;
            final pending = mode == 'queued' || mode == 'in flight'
                ? service.getGuestCatalog()
                : null;
            if (mode == 'in flight') {
              await entered.future.timeout(const Duration(seconds: 5));
            }
            final next = [BootstrapEndpoint(url: b)];
            race.seedEndpoints(next, []);
            expect(container.read(apiEndpointProvider), isEmpty);
            expect(instance.baseUrl, a);
            release.complete();
            await race.raceApi(next);
            final result = await (pending ?? service.getGuestCatalog());
            expect(container.read(shopPanelScopeProvider), isNot(oldScope));
            expect(race.currentApiEndpoint, mode == 'ready' ? b : null);
            if (mode == 'ready') {
              expect(result.dataOrNull?.single.prices.single.amountYuan, 34);
            } else {
              expect(result, isA<XbFailure<List<PlanItem>>>());
            }
            expect(hits, [
              'GET /a$_config',
              if (mode == 'in flight') 'GET /a$_catalog',
              'GET /b$_config',
              if (mode == 'ready') 'GET /b$_catalog',
            ]);
          } finally {
            if (!release.isCompleted) release.complete();
            race.dispose();
            container.dispose();
          }
        },
      );
    });
  }

  for (final samePool in [false, true]) {
    testWidgets(
      'guest shop retains an offer only across mirrors: samePool=$samePool',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        const a = 'https://a.example.invalid', b = 'https://b.example.invalid';
        final service = _ShopService();
        final container = ProviderContainer(
          overrides: [
            authStateProvider.overrideWith(_Guest.new),
            xboardServiceProvider.overrideWithValue(service),
            xboardConnectivityProvider.overrideWith(
              (_) => Stream.value([ConnectivityResult.wifi]),
            ),
          ],
        );
        addTearDown(container.dispose);
        var selected = a;
        final race =
            EndpointRaceController(
                probe: (url) async => url == selected,
                onApiSwitch: (url) =>
                    container.read(apiEndpointProvider.notifier).set(url),
              )
              ..onApiCandidatesChanged = () =>
                  container.invalidate(shopPanelScopeProvider);
        addTearDown(race.dispose);
        container.read(bootstrapReadyProvider.notifier).set(true);
        container.read(injectedRaceControllerProvider.notifier).set(race);
        final reads = <String>[];
        when(service.getGuestCatalog).thenAnswer((_) async {
          final source = container.read(apiEndpointProvider) == a ? 'A' : 'B';
          reads.add(source);
          return XbSuccess([
            PlanItem(
              id: 1,
              name: 'Offer $source',
              transferEnableGb: 1,
              prices: const [
                PricePlan(period: XbPlanPeriod.monthly, amountYuan: 12),
              ],
            ),
          ]);
        });
        const both = [BootstrapEndpoint(url: a), BootstrapEndpoint(url: b)];
        await race.raceApi(samePool ? both : [both.first]);
        final oldKey = container.read(displaySnapshotKeyProvider);
        expect(oldKey, isNotNull);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Scaffold(
                body: ShopTab(active: true, mobile: true, onTapLogin: () {}),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        Finder offer(String source) =>
            find.text('Offer $source', findRichText: true);
        expect(offer('A'), findsOneWidget);
        selected = samePool ? b : '';
        final next = samePool ? both : [both.last];
        await race.raceApi(next);
        await tester.pumpAndSettle();
        expect(
          container.read(displaySnapshotKeyProvider),
          samePool ? oldKey : null,
        );
        expect(offer('A'), samePool ? findsOneWidget : findsNothing);
        expect(reads, ['A']);
        if (!samePool) {
          selected = b;
          await race.raceApi(next);
          await tester.pumpAndSettle();
          expect(offer('B'), findsOneWidget);
          expect(reads, ['A', 'B']);
        }
      },
    );
  }
}
