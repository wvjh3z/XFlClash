import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/models/plan_item.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';
import 'package:fl_clash/xboard/models/xb_notice.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/catalog_read_cache.dart';
import 'package:fl_clash/xboard/providers/display_snapshot.dart';
import 'package:fl_clash/xboard/providers/notice_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/guest_catalog.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/services/xboard_release_dio.dart';
import 'package:fl_clash/xboard/shell/tabs/shop/shop_tab.dart';
import 'package:fl_clash/xboard/util/subscription_cache.dart';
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
  test('failed notice reads preserve cached notices; successful empty reads clear them', () async {
    const invalid = [
      '{"status":"fail","data":[]}',
      '{"status":"success"}',
      '{"status":"success","data":"unexpected"}',
      '{"status":"success","data":{"total":0}}',
      '{"status":"success","data":{"success":false,"data":[]}}',
      '{"status":"success","data":{"status":"fail","data":[]}}',
    ];
    var body = invalid.first;
    await _panel((request) {
      request.response.write(body);
    }, (instance, origin, hits) async {
      await instance.saveToken('fixture');
      const key = 'fixture-account';
      final c = ProviderContainer(overrides: [displaySnapshotKeyProvider.overrideWithValue(key)]);
      addTearDown(c.dispose);
      c.read(xboardSdkProvider.notifier).set(instance);
      c.read(bootstrapReadyProvider.notifier).set(true);
      c.read(authStateProvider.notifier).markAuthenticated();
      c.read(noticeReadGateProvider).setVisible(Object(), true);
      final store = c.read(noticeReadStoreProvider);
      await store.saveSnapshot(key, [
        XbNotice(id: 7, title: 'fixture', content: 'cached', createdAt: DateTime(2026), updatedAt: 1),
      ], 'owner');
      c.listen(noticeStateProvider, (_, _) {});
      for (final (index, reply) in invalid.indexed) {
        body = reply;
        if (index != 0) c.invalidate(noticeStateProvider);
        await expectLater(c.read(noticeStateProvider.future), throwsA(isNotNull));
        expect((await store.loadSnapshot(key))!.notices.single.id, 7);
      }
      body = '{"status":"success","data":[]}';
      expect((await c.refresh(noticeStateProvider.future)).notices, isEmpty);
      expect(await store.loadSnapshot(key), isNull);
      expect(hits, List.filled(invalid.length + 1, 'GET /a/api/v1/user/notice/fetch'));
    });
  });

  test('failed and empty subscription replies cannot supply a link or overwrite a plan', () async {
    var body = '{"status":"success","data":{"plan_id":7,"transfer_enable":1024}}';
    await _panel((request) => request.response.write(body), (instance, origin, hits) async {
      await instance.saveToken('fixture');
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(xboardSdkProvider.notifier).set(instance);
      final service = c.read(xboardServiceProvider);
      final cache = SubscriptionCache();
      expect((await service.getSubscription()).dataOrNull?.planId, 7);
      const failures = [
        '{"status":"fail","data":{"plan_id":19,"subscribe_url":"https://fixture.invalid/sub/test"}}',
        '{"status":"success","data":{}}',
        '{"status":"success","data":{"extra":"fixture"}}',
        '{"status":"success","data":{"status":"fail","data":{}}}',
        '{"status":"success","data":{"success":false,"plan_id":19}}',
      ];
      for (final invalid in failures) {
        body = invalid;
        expect((await service.getSubscription()).errorOrNull, isNotNull);
        expect((await service.getSubscribeUrl()).errorOrNull, isNotNull);
        expect((await cache.read(token: 'fixture'))?.planId, 7);
      }
      body = '{"status":"success","data":{"plan_id":null,"transfer_enable":0}}';
      expect((await service.getSubscription()).dataOrNull?.hasNoPlan, isTrue);
      expect(hits, List.filled(2 * failures.length + 2, 'GET /a/api/v1/user/getSubscribe'));
    });
  });

  test('login switches between same-host API paths without sending a prior bearer', () async {
    const login = '/api/v1/passport/auth/login';
    final hasAuth = <bool>[];
    await _panel((request) {
      hasAuth.add(request.headers.value(HttpHeaders.authorizationHeader) != null);
      if (request.uri.path == '/dsapi$login') {
        request.response.statusCode = 503;
        request.response.write('{}');
      } else {
        request.response.write('{"status":"success","data":{"auth_data":"login-receipt"}}');
      }
    }, (instance, origin, hits) async {
      final a = '$origin/dsapi', b = '$origin/tenant/dsapi';
      final race = EndpointRaceController(onApiSwitch: instance.switchBaseUrl);
      addTearDown(race.dispose);
      race.seedEndpoints([BootstrapEndpoint(url: a), BootstrapEndpoint(url: b)], []);
      instance.switchBaseUrl(a);
      instance.httpService.configureEndpointRecovery(
        candidates: race.recoveryCandidates,
        onSuccess: race.acceptRecoveredApi,
      );
      await instance.saveToken('test-session');
      final result = await instance.auth.loginResult('fixture@example.invalid', 'test-only');
      expect(result, isA<sdk.Success<String>>());
      expect(hits, ['POST /dsapi$login', 'POST /tenant/dsapi$login']);
      expect(hasAuth, [false, false]);
      expect(race.currentApiEndpoint, b);
      expect(instance.baseUrl, b);
    });
  });
  for (final prefix in ['/dsapi', '/omoapi', '/tenant%20one/dsapi', '/tenant%3Aone/omoapi']) {
    test('same-origin HTTPS switch preserves API prefix and auth: $prefix', () async {
      const login = '/api/v1/passport/auth/login';
      const subscription = '/api/v1/user/getSubscribe';
      const version = '/api/v1/guest/app/version';
      const notice = '/api/v1/user/notice/fetch';
      const order = '/api/v1/user/order/save';
      final backup = '$prefix-backup';
      final authenticated = <bool>[];
      final queries = <Map<String, String>>[];
      await _panel((request) {
        final path = request.uri.path;
        final auth = request.headers.value(HttpHeaders.authorizationHeader);
        authenticated.add(auth != null);
        if (auth != null) expect(auth, 'Bearer test-session');
        queries.add(request.uri.queryParameters);
        if (path == '$prefix$subscription' || path.endsWith(order)) {
          request.response.statusCode = 503;
          request.response.write('{}');
        } else {
          final data = path.endsWith(login)
              ? '{"auth_data":"login-receipt"}'
              : path.endsWith(version)
                  ? 'null'
                  : path.endsWith(_catalog) || path.endsWith(notice)
                      ? '[]'
                      : '{"plan_id":7}';
          request.response.write('{"status":"success","data":$data}');
        }
      }, (instance, origin, hits) async {
        final a = '$origin$prefix';
        final b = '$origin$backup';
        final race = EndpointRaceController(onApiSwitch: instance.switchBaseUrl);
        addTearDown(race.dispose);
        final http = instance.httpService;
        http.configureEndpointRecovery(
          candidates: race.recoveryCandidates, onSuccess: race.acceptRecoveredApi,
        );
        race.apiEndpointAvailable = http.isEndpointAvailable;
        await instance.saveToken('test-session');
        await race.raceApi([BootstrapEndpoint(url: '$a///')]);
        expect(instance.baseUrl, a);
        race.seedEndpoints([BootstrapEndpoint(url: a), BootstrapEndpoint(url: '$b/')], []);
        await instance.auth.loginResult('fixture@example.invalid', 'test-only');
        await instance.subscription.getSubscription();
        expect(instance.baseUrl, b);
        expect(http.isEndpointAvailable(a), isFalse);
        expect(http.isEndpointAvailable(b), isTrue);
        await instance.notice.getNoticesPaged(current: 3);
        await instance.appUpdate.checkUpdate(platform: 'android', abi: 'arm64-v8a', currentVersionCode: 63);
        final catalog = await loadGuestCatalog(instance.baseUrl, (_) => throw StateError('empty'));
        expect(catalog, isA<XbSuccess<List<PlanItem>>>());
        await expectLater(http.postRequest(order, {'plan_id': 7}), throwsA(isA<sdk.EndpointException>()));
        expect(hits, [
          'GET $prefix$_config', 'POST $prefix$login',
          'GET $prefix$subscription', 'GET $backup$subscription',
          'GET $backup$notice', 'GET $backup$version',
          'GET $backup$_catalog', 'POST $backup$order',
        ]);
        expect(authenticated, [false, false, true, true, true, false, false, true]);
        expect(queries[4]['current'], '3');
        expect(queries[5]['current'], '63');
      });
    });
  }

  test('malformed catalog prefix fails without throwing or sending', () async {
    final result = await loadGuestCatalog('https://127.0.0.1/%FF', (_) => throw StateError('empty'));
    expect(result, isA<XbFailure<List<PlanItem>>>());
  });

  test('misconfigured prefixes cannot pass a guest probe at the wrong route', () async {
    await _panel((request) => request.response.write('{"data":{}}'), (instance, origin, hits) async {
      final race = EndpointRaceController(onApiSwitch: instance.switchBaseUrl);
      addTearDown(race.dispose);
      final invalid = [
        '$origin/dsapi?tenant=1', '$origin/omoapi#fragment',
        '$origin/prefix/../wrong', '$origin/a//b', '$origin/%FF',
      ];
      await race.raceApi([for (final url in invalid) BootstrapEndpoint(url: url)]);
      expect(hits, isEmpty);
      expect(race.currentApiEndpoint, isNull);
      expect(race.recoveryCandidates(), isEmpty);
    });
  });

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
