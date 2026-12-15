import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/bootstrap_payload.dart';
import 'package:fl_clash/xboard/models/tutorial_package.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/models/xb_tutorial.dart';
import 'package:fl_clash/xboard/pages/tutorial_detail_page.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/display_snapshot.dart';
import 'package:fl_clash/xboard/providers/tutorial_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/services/endpoint_race_controller.dart';
import 'package:fl_clash/xboard/services/xb_update_probe.dart';
import 'package:fl_clash/xboard/widgets/tutorial_download_dialog.dart';
import 'package:fl_clash/xboard/widgets/tutorial_html_fallback.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' show XBoardSDK;
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../_fixtures/fake_token_storage.dart';

class _Auth extends AuthStateNotifier {
  @override
  AuthState build() => AuthState.authenticated;
}

class _Service extends Mock implements XboardService {}
class _Probe extends Mock implements XbUpdateSourceProbe {}

class _Plan extends IpTutorialPlanAccess {
  _Plan(this.allowed);
  final bool allowed;
  @override
  bool build() => allowed;

  void revoke() => state = false;
}

const _first = 'https://a.example.invalid';
const _second = 'https://b.example.invalid';
const _package = 'https://files.example.invalid/client.apk';
const _body = '<p><a data-client-download="android" data-apk-download="arm64-v8a" '
    'href="downloads/demo.apk">Install</a></p>';

class _Transport implements HttpClientAdapter {
  _Transport(this.mode);
  final String mode;
  final requests = <Uri>[];
  final release = Completer<void>();

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream,
      Future<void>? cancelFuture) async {
    requests.add(options.uri);
    if (mode == 'timeout' || mode == 'closed') await release.future;
    if (options.uri.origin == _first) {
      return ResponseBody.fromString('unavailable', 503);
    }
    return ResponseBody.fromString(jsonEncode({
      'status': 'success',
      'data': {
        'version_code': 1,
        'version_name': '1',
        'region': 'cn',
        'downloads': [{'url': _package, 'region': 'cn'}],
        'sha256': 'a' * 64,
      },
    }), 200, headers: {Headers.contentTypeHeader: ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  for (final mode in [
    'backup', 'direct-changed', 'same-slot-edited', 'different-slot', 'empty',
    'denied', 'no-plan', 'stale-same', 'stale-changed', 'stale-base', 'stale-fast-changed',
    'logout', 'closed', 'timeout',
    'fast-same', 'fast-changed', 'fast-denied', 'fast-timeout', 'fast-logout',
    'fast-dismiss', 'fast-covered', 'fast-covered-changed', 'fast-plan-revoked',
  ]) {
    testWidgets('tutorial download SDK recovery: $mode', (t) async {
      XboardConfig.bind(const XboardConfig(
        subscribeUserAgent: 'test',
        devApiEndpoint: _first,
        devSubscriptionEndpoint: 'https://sub.example.invalid',
        debug: false,
        kIsTest: true,
        flavorId: 'brand_a',
        formA: true,
      ));
      addTearDown(XboardConfig.resetForTest);
      final sdk = XBoardSDK.instance;
      await sdk.initialize(_first, customStorage: FakeTokenStorage());
      addTearDown(sdk.dispose);
      final transport = _Transport(mode);
      // Exercise the real SDK retry and selection path with deterministic I/O.
      // ignore: deprecated_member_use
      sdk.httpService.dio.httpClientAdapter = transport;
      final service = _Service();
      final stale = mode.startsWith('stale-');
      final fast = mode.startsWith('fast-');
      final replaced = const {
        'direct-changed', 'same-slot-edited', 'different-slot', 'empty',
        'denied', 'no-plan', 'stale-changed', 'fast-changed', 'fast-denied',
        'stale-fast-changed', 'fast-covered-changed',
      }.contains(mode);
      final opens = const {'backup', 'stale-same', 'stale-base', 'fast-same'}.contains(mode);
      final refresh = Completer<void>();
      XbTutorialDetail article(String body, {bool restricted = false, String? base}) => XbTutorialDetail(
        id: 7, title: 'fixture', body: body, updatedAt: DateTime(2026),
        requiresIpPlan: restricted,
        resourceBase: base,
      );
      if (stale) {
        final partition = sha256.convert(utf8.encode(_second));
        SharedPreferences.setMockInitialValues({
          'fixture_${partition}_article_7': jsonEncode([
            DateTime.now().subtract(const Duration(hours: 25)).millisecondsSinceEpoch,
            articleSnapshots.encode(article(_body)),
          ]),
        });
        addTearDown(() => SharedPreferences.setMockInitialValues({}));
      }
      var reads = 0;
      when(() => service.getTutorialDetail(7)).thenAnswer((_) async {
        reads++;
        if (reads == 1) return XbSuccess(article(_body, restricted: mode == 'fast-plan-revoked'));
        if (stale || fast) await refresh.future;
        if (mode == 'denied' || mode == 'fast-denied') {
          return XbFailure(XbDomainError.unauthorized('denied'));
        }
        return XbSuccess(article(switch (mode) {
          'same-slot-edited' => '<p>edited</p>$_body',
          'different-slot' => _body.replaceFirst('arm64-v8a', 'armeabi-v7a'),
          'empty' => ' ',
          _ when mode.endsWith('-changed') => '<p>replacement</p>',
          _ => _body,
        }, restricted: mode == 'no-plan' || mode == 'fast-plan-revoked',
            base: mode == 'stale-base' ? _second : null));
      });
      final probe = _Probe();
      final checked = Completer<List<String>>();
      // Already completed at the time of the manifest response, before the
      // endpoint change necessarily has a chance to rebuild the reader.
      if (fast || mode == 'stale-fast-changed') checked.complete([_package]);
      when(() => probe.run(any())).thenAnswer((_) => checked.future);
      when(() => probe.hasConfirmedSource).thenReturn(true);
      final launched = <Uri>[];
      final container = ProviderContainer(overrides: [
        authStateProvider.overrideWith(_Auth.new),
        ipTutorialPlanAccessProvider.overrideWith(() => _Plan(mode != 'no-plan')),
        xboardServiceProvider.overrideWithValue(service),
        displaySnapshotKeyProvider.overrideWithValue(stale ? 'fixture' : null),
        xbUpdateSourceProbeFactoryProvider.overrideWithValue(() => probe),
        tutorialLaunchProvider.overrideWithValue((uri) async {
          launched.add(uri);
          return true;
        }),
      ]);
      addTearDown(container.dispose);
      container.read(xboardSdkProvider.notifier).set(sdk);
      container.read(apiEndpointProvider.notifier).set(_first);
      final switched = <String>[];
      final race = EndpointRaceController(
        probe: (_) async => true,
        onApiSwitch: (url) {
          switched.add(url);
          sdk.switchBaseUrl(url);
          container.read(apiEndpointProvider.notifier).set(url);
        },
      );
      addTearDown(race.dispose);
      race.seedEndpoints(const [
        BootstrapEndpoint(url: _first),
        BootstrapEndpoint(url: _second),
        BootstrapEndpoint(url: 'https://c.example.invalid'),
        BootstrapEndpoint(url: 'https://d.example.invalid'),
      ], []);
      container.read(injectedRaceControllerProvider.notifier).set(race);
      sdk.httpService.configureEndpointRecovery(
        candidates: race.recoveryCandidates, onSuccess: race.acceptRecoveredApi,
      );
      await t.pumpWidget(UncontrolledProviderScope(container: container,
        child: const MaterialApp(home: TutorialDetailPage(id: 7))));
      await t.pumpAndSettle();
      final reader = t.widget<TutorialHtmlFallback>(find.byType(TutorialHtmlFallback));
      final link = '${TutorialPackage.linkPrefix}${TutorialPackage.android64.slot}';
      expect(reader.html, contains(link));
      Future<bool>? opening;
      if (const {'backup', 'stale-same', 'stale-changed', 'logout', 'closed', 'timeout'}.contains(mode)) {
        opening = reader.onOpenLink(link);
      } else {
        final text = find.textContaining('Install', findRichText: true);
        expect(text, findsOneWidget);
        await t.tapAt(t.getTopLeft(text) + const Offset(14, 12));
      }
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      expect(transport.requests.first.path, '/api/v1/guest/app/download');
      if (mode == 'closed' || mode == 'timeout') {
        if (mode == 'closed') {
          await t.tap(find.text('返回教程'));
          await t.pump();
        } else {
          for (var i = 0; i < 3; i++) {
            await t.pump(const Duration(seconds: 5));
          }
          expect(find.text('重新获取'), findsOneWidget);
        }
        final count = transport.requests.length;
        transport.release.complete();
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(transport.requests, hasLength(count));
        expect(switched, isEmpty);
        verifyNever(() => probe.run(any()));
        if (mode == 'timeout') await t.tap(find.text('返回教程'));
      } else {
        expect(transport.requests.map((u) => u.origin), [_first, _second]);
        expect(switched, [_second]);
        await t.pump();
        await t.pump();
        if (fast) {
          expect(container.read(tutorialDetailProvider(7)).isLoading, isTrue);
          verify(() => probe.run(any())).called(1);
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          expect(launched, isEmpty);
          expect(find.text('正在检测下载线路…'), findsOneWidget);
          if (mode == 'fast-timeout') {
            await t.pump(const Duration(seconds: 31));
            await t.pump();
            expect(find.byType(TutorialDownloadDialog), findsNothing);
          } else if (mode == 'fast-logout') {
            container.read(authStateProvider.notifier).markUnauthenticated();
          } else if (mode == 'fast-plan-revoked') {
            (container.read(ipTutorialPlanAccessProvider.notifier) as _Plan).revoke();
            await t.pump();
            await t.pump();
            expect(find.byType(TutorialDownloadDialog), findsNothing);
            verify(() => probe.cancel()).called(1);
          } else if (mode == 'fast-dismiss') {
            await t.tap(find.text('返回教程'));
          } else if (mode.startsWith('fast-covered')) {
            unawaited(showDialog<void>(
              context: t.element(find.byType(TutorialDownloadDialog)),
              builder: (_) => const AlertDialog(title: Text('新弹窗')),
            ));
            await t.pump();
          }
          refresh.complete();
          await t.pump();
          await t.pump();
          await t.pump();
          if (mode.startsWith('fast-covered')) {
            expect(find.text('新弹窗'), findsOneWidget);
            Navigator.of(t.element(find.text('新弹窗'))).pop();
            await t.pumpAndSettle();
            if (!replaced) {
              expect(find.text('线路 1'), findsOneWidget);
              await t.tap(find.text('返回教程'));
            }
          }
        } else if (stale) {
          final fallback = find.byType(TutorialHtmlFallback);
          final snapshot = t.widget<TutorialHtmlFallback>(fallback);
          expect(snapshot.resourceBase.origin, _second);
          expect(snapshot.html, contains(link));
          String nonce(String html) => RegExp(r'<script nonce="([^"]+)"').firstMatch(html)!.group(1)!;
          expect(nonce(snapshot.html), isNot(nonce(reader.html)));
          expect(launched, isEmpty);
          expect(container.read(tutorialDetailProvider(7)).isLoading, isTrue);
          expect(find.text('正在检测下载线路…'), findsOneWidget);
          refresh.complete();
          await t.pump();
          await t.pump();
          await t.pump();
          expect(container.read(tutorialDetailProvider(7)).isLoading, isFalse);
          expect(container.read(tutorialDetailProvider(7)).hasError, isFalse);
          if (mode == 'stale-same') expect(t.widget<TutorialHtmlFallback>(fallback).html, snapshot.html);
          if (mode == 'stale-base') {
            expect(nonce(t.widget<TutorialHtmlFallback>(fallback).html), isNot(nonce(snapshot.html)));
          }
        }
        expect(reads, 2, reason: 'article caches remain endpoint-specific');
        if (replaced) {
          if (mode.endsWith('-changed')) {
            expect(t.widget<TutorialHtmlFallback>(find.byType(TutorialHtmlFallback)).html,
                contains('<p>replacement</p>'));
          }
          if (mode == 'no-plan') expect(find.text('当前套餐无法查看这篇教程'), findsOneWidget);
          expect(find.byType(TutorialDownloadDialog), findsNothing);
          verify(() => probe.cancel()).called(1);
        } else if (!fast) {
          expect(find.text('正在检测下载线路…'), findsOneWidget);
        }
        if (mode == 'logout') {
          container.read(authStateProvider.notifier).markUnauthenticated();
          await t.pump();
          await t.pump();
          expect(find.byType(TutorialDownloadDialog), findsNothing);
        }
        if (!checked.isCompleted) checked.complete([_package]);
        await t.pump();
        if (opens) {
          expect(find.text('打开下载链接'), findsOneWidget);
          await t.tap(find.text('返回教程'));
        }
      }
      await t.pumpAndSettle();
      if (opening != null) expect(await opening, mode != 'logout' && !replaced);
      expect(launched, [if (opens) Uri.parse(_package)]);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox.shrink());
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  }
}
