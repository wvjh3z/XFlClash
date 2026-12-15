import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/pages/invite_commission_page.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/invite_provider.dart';
import 'package:fl_clash/xboard/providers/share_link_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Loopback extends HttpOverrides {}

class _Service extends Mock implements XboardService {}

class _Auth extends AuthStateNotifier {
  @override
  AuthState build() => AuthState.authenticated;
}

const _user = '/api/v1/user/info';
const _fetch = '/api/v1/user/invite/fetch';
const _save = '/api/v1/user/invite/save';
const _success = {'status': 'success'};
const _failed = {'success': false};
const _conflict = {'status': 'success', 'success': false};

// Keep both payloads usable. Only the envelope of the selected GET varies.
Future<T> _withPanel<T>(
  String path,
  Map<String, Object?> markers,
  Future<T> Function(XboardServiceImpl, List<String>) run, {
  int status = 200,
}) => HttpOverrides.runWithHttpOverrides(() async {
  SharedPreferences.setMockInitialValues({});
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final calls = <String>[];
  server.listen((request) async {
    await request.drain<void>();
    final endpoint = request.uri.path;
    calls.add('${request.method} $endpoint');
    final data = switch (endpoint) {
      _user => {
        'email': 'fixture@example.test',
        'uuid': 'fixture',
        'commission_balance': 1500,
        'balance': 100,
      },
      _fetch => {
        'codes': [
          if (calls.contains('GET $_save'))
            {
              'user_id': 1,
              'code': 'NEWCODE9',
              'pv': 0,
              'status': false,
              'created_at': 1,
              'updated_at': 1,
            },
        ],
        'stat': [1, 2000, 0, 10, 1500],
      },
      _save => true,
      _ => null,
    };
    request.response.statusCode = endpoint == path ? status : 200;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode({
      ...(endpoint == path ? markers : _success),
      'message': 'fixture',
      'data': data,
    }));
    await request.response.close();
  });
  final instance = sdk.XBoardSDK.instance;
  try {
    final base = 'http://127.0.0.1:${server.port}';
    await instance.initialize(base, customStorage: MemoryTokenStorage());
    await instance.saveToken('fixture');
    instance.httpService.configureEndpointRecovery(
      candidates: () => [base],
      onSuccess: (_) {},
    );
    return await run(XboardServiceImpl(sdk: instance), calls);
  } finally {
    instance.dispose();
    await server.close(force: true);
  }
}, _Loopback());

void main() {
  for (final path in [_user, _fetch]) {
    final rejected = isA<XbBusiness>();
    final invalid = isA<XbServer>();
    for (final (markers, status, error) in <(Map<String, Object?>, int, Matcher?)>[
      (_failed, 200, rejected),
      ({'status': 'fail'}, 200, rejected),
      (_conflict, 200, invalid),
      ({'status': 'fail', 'success': true}, 200, invalid),
      ({'status': null, 'success': true}, 200, invalid),
      ({'status': 'success', 'success': null}, 200, invalid),
      ({'status': 'success', 'success': 'true'}, 200, invalid),
      ({'status': 'unknown', 'success': true}, 200, invalid),
      ({}, 200, invalid),
      (_failed, 400, rejected),
      (_success, 200, null),
      ({'success': true}, 200, null),
      ({'status': 'success', 'success': true}, 200, null),
    ]) {
      test('auto generation: $path HTTP $status ${jsonEncode(markers)}', () async {
        await _withPanel(path, markers, (service, calls) async {
          final container = ProviderContainer(overrides: [
            authStateProvider.overrideWith(_Auth.new),
            xboardServiceProvider.overrideWithValue(service),
          ]);
          try {
            container.listen(inviteInfoProvider, (_, _) {});
            final result = container.read(inviteInfoProvider.future);
            if (error == null) {
              final info = await result;
              expect(info.commissionBalanceYuan, 15);
              expect(info.accountBalanceYuan, 1);
              expect(info.code, 'NEWCODE9');
              expect(calls.where((c) => c == 'GET $_save'), hasLength(1));
            } else {
              await expectLater(result, throwsA(error));
              expect(calls, unorderedEquals(['GET $_fetch', 'GET $_user']));
            }
          } finally {
            container.dispose();
          }
        }, status: status);
      });
    }

    for (final brand in ['brand_a', 'brand_b']) {
      for (final (markers, valid) in [
        (_failed, false),
        (_conflict, false),
        (_success, true),
      ]) {
        final transfer = path == _user;
        testWidgets('$brand $path $markers gates page writes', (tester) async {
          tester.view.physicalSize = const Size(1280, 1100);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          XboardConfig.bind(XboardConfig(
            appName: brand,
            flavorId: brand,
            subscribeUserAgent: 'fixture',
            devApiEndpoint: '',
            devSubscriptionEndpoint: '',
            debug: true,
            kIsTest: true,
            formA: true,
          ));
          addTearDown(XboardConfig.resetForTest);

          // Run real SDK reads outside the widget clock; spy on the page's
          // write boundary and reject a permitted write to avoid a reload.
          final receipt = await tester.runAsync(() => _withPanel(
            path, markers, (service, _) => service.getInviteInfo(),
          ));
          expect(receipt, isNotNull);
          final service = _Service();
          var reads = 0;
          when(service.getInviteInfo).thenAnswer((_) async {
            reads++;
            if (transfer && reads == 1) {
              // A valid earlier snapshot opens the dialog, but must never
              // substitute for a failed latest-balance check.
              return const XbSuccess(XbInviteInfo(
                code: 'OLD_CODE',
                registeredCount: 1,
                pendingYuan: 0,
                totalYuan: 20,
                commissionRate: 10,
                commissionBalanceYuan: 10,
                accountBalanceYuan: 1,
              ));
            }
            return receipt!;
          });
          const refusal = XbBusiness(XbBusinessKind.generic, 'fixture', null);
          when(service.generateInviteCode)
              .thenAnswer((_) async => const XbFailure(refusal));
          when(() => service.transferCommissionToBalance(any()))
              .thenAnswer((_) async => const XbFailure(refusal));
          await tester.pumpWidget(ProviderScope(
            overrides: [
              authStateProvider.overrideWith(_Auth.new),
              xboardServiceProvider.overrideWithValue(service),
              commissionRecordsProvider.overrideWith((_) async => []),
              shareLinkProvider.overrideWith((_) async =>
                  const XbShareLink(enabled: false, primaryUrl: '', backupUrl: '')),
            ],
            child: const MaterialApp(home: InviteCommissionPage()),
          ));
          await tester.pumpAndSettle();
          if (transfer) {
            await tester.tap(find.text('划转到余额'));
            await tester.pumpAndSettle();
            await tester.enterText(find.byType(TextField), '0.29');
            await tester.tap(find.text('确认划转'));
            await tester.pumpAndSettle();
            if (!valid) expect(find.textContaining('未提交划转'), findsOneWidget);
          }
          expect(reads, transfer ? 2 : 1);
          if (transfer && valid) {
            verify(() => service.transferCommissionToBalance(0.29)).called(1);
          } else {
            verifyNever(() => service.transferCommissionToBalance(any()));
          }
          if (!transfer && valid) {
            verify(service.generateInviteCode).called(1);
          } else {
            verifyNever(service.generateInviteCode);
          }
        });
      }
    }
  }
}
