import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/models/confirmed_order.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:fl_clash/xboard/util/error_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _quote = ConfirmedOrderQuote(
  planId: 7,
  planName: 'current plan',
  period: XbPlanPeriod.monthly,
  catalogCents: 1000,
  estimatedCents: 1000,
);
const _save = 'POST /api/v1/user/order/save';
const _checkout = 'POST /api/v1/user/order/checkout';
const _cancel = 'POST /api/v1/user/order/cancel';
const _fetch = 'GET /api/v1/user/order/fetch';
const _detail = 'GET /api/v1/user/order/detail?trade_no=OLD';
const _newDetail = 'GET /api/v1/user/order/detail?trade_no=NEW';
const _plan = 'GET /api/v1/user/plan/fetch?id=7';
const _catalog = 'GET /api/v1/user/plan/fetch';
const _subscription = 'GET /api/v1/user/getSubscribe';

Map<String, dynamic> _ok(Object? data) => {'status': 'success', 'data': data};

/// Exercise both the SDK envelope decoder and the shared order session. The
/// old order is already cancelled on the server when creation is attempted.
class _Orders {
  final calls = <String>[];
  final instance = sdk.XBoardSDK.instance;
  var cancelled = false;
  var active = true;

  Future<void> start({
    required Map<String, dynamic> save,
    int saveStatus = 200,
    Map<String, dynamic>? cancel,
    String? rejectAt,
    Future<void> Function(String call)? beforeReply,
    Object Function(String call, Map<String, dynamic> body)? readReply,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      final call = '${request.method} ${request.uri}';
      calls.add(call);
      if (call == _cancel && rejectAt != _cancel) cancelled = true;
      final old = {
        'trade_no': 'OLD',
        'status': cancelled ? 2 : 0,
        'plan_id': 5,
        'period': 'month_price',
        'total_amount': 1000,
      };
      final response = switch (call) {
        _fetch => _ok([old]),
        _detail => _ok(old),
        _plan => _ok({'id': 7, 'month_price': 1000}),
        _catalog => _ok([{'id': 7, 'reset_price': 1000}]),
        _subscription => _ok({'plan_id': 7, 'transfer_enable': 100, 'expired_at': null}),
        _cancel => cancel ?? _ok(true),
        _save || _checkout => save,
        _newDetail =>
          _ok({...old, 'trade_no': 'NEW', 'plan_id': 7, 'status': 0}),
        _ => throw StateError('Unexpected order request: $call'),
      };
      if (call == rejectAt || call == _save || call == _checkout) {
        request.response.statusCode = saveStatus;
      }
      if (beforeReply != null) await beforeReply(call);
      request.response.headers.contentType = ContentType.json;
      final body = request.method == 'GET' && readReply != null
          ? readReply(call, response)
          : response;
      request.response.write(jsonEncode(call == rejectAt ? save : body));
      await request.response.close();
    });
    await instance.initialize(
      'http://127.0.0.1:${server.port}',
      customStorage: MemoryTokenStorage(),
    );
    addTearDown(instance.dispose);
    await instance.saveToken('fixture');
  }

  // Rebuild the service for every tap, retaining the same authenticated SDK.
  Future<XbResult<String?>> submit([ConfirmedOrderQuote quote = _quote]) =>
      XboardServiceImpl(sdk: instance).confirmOrder(
        quote,
        isActive: () => active,
        confirm: (_) async => true,
      );
}

void main() {
  for (final (name, body) in <(String, Object)>[
    ('bare array', []),
    ('unmarked object', {'data': []}),
    ('conflicting success', {..._ok([]), 'success': false}),
    ('conflicting failure', {'status': 'fail', 'success': true, 'data': []}),
    ('null flag', {..._ok([]), 'success': null}),
    ('numeric flag', {..._ok([]), 'success': 1}),
    ('null status', {'status': null, 'success': true, 'data': []}),
    ('null total', {..._ok([]), 'total': null}),
    ('short page', {..._ok([]), 'total': 1}),
    ('hidden page', {..._ok([]), 'current_page': 1, 'last_page': 2}),
    ('hidden cursor', {..._ok([]), 'next_cursor': 'more'}),
  ]) {
    test('incomplete order evidence stops before save: $name', () async {
      final orders = _Orders();
      await orders.start(save: _ok('NEW'), readReply: (call, original) => call == _fetch ? body : original);
      expect((await orders.submit()).errorOrNull, isA<XbUnconfirmed>());
      expect(orders.calls, [_fetch]);
    });
  }

  for (final markers in [
    {'status': 'success', 'message': 'ok', 'error': null},
    {'success': true},
    {'status': 'success', 'success': true},
  ]) {
    test('explicit consistent success authorizes one verified save: $markers', () async {
      final orders = _Orders();
      await orders.start(
        save: _ok('NEW'),
        readReply: (call, body) => {
          ...markers,
          'data': call == _fetch ? [] : body['data'],
          if (call == _fetch) 'total': 0,
        },
      );
      expect((await orders.submit()).dataOrNull, 'NEW');
      expect(orders.calls, [_fetch, _plan, _save, _newDetail]);
    });
  }

  for (final target in [_detail, _plan, _fetch, _newDetail]) {
    for (final afterCancel in [false, true]) {
      if (target == _newDetail && !afterCancel) continue;
      test('conflict at $target (after cancel: $afterCancel) cannot prove the next step', () async {
        final orders = _Orders();
        await orders.start(
          save: _ok('NEW'),
          readReply: (call, body) => call == target && orders.cancelled == afterCancel
              ? {...body, 'success': false}
              : body,
        );
        expect((await orders.submit()).errorOrNull, isNotNull);
        if (target == _newDetail) {
          expect((await orders.submit()).errorOrNull, isA<XbUnconfirmed>());
          expect(orders.calls.where((c) => c == _newDetail), hasLength(2));
        }
        expect(orders.calls.where((c) => c.startsWith('POST ')), [
          if (afterCancel) _cancel,
          if (target == _newDetail) _save,
        ]);
      });
    }
  }

  test('conflicting pending detail cannot authorize checkout or direct cancellation', () async {
    final orders = _Orders();
    await orders.start(save: _ok('NEW'), readReply: (_, body) => {...body, 'success': false});
    final service = XboardServiceImpl(sdk: orders.instance);
    expect((await service.getOrder('OLD')).errorOrNull, isNotNull);
    expect((await service.checkout('OLD', 'pay')).errorOrNull, isA<XbUnconfirmed>());
    expect((await service.cancelOrder('OLD')).errorOrNull, isA<XbUnconfirmed>());
    expect(orders.calls, [_detail, _detail, _detail]);
  });

  for (final target in [_subscription, _catalog]) {
    test('reset quote cannot authorize cancellation using contradictory $target', () async {
      final orders = _Orders();
      await orders.start(
        save: _ok('NEW'),
        readReply: (call, body) => call == target ? {...body, 'success': false} : body,
      );
      final result = await orders.submit(ConfirmedOrderQuote(
        planId: 7, planName: 'reset', period: XbPlanPeriod.resetTraffic,
        catalogCents: 1000, estimatedCents: 1000,
        expectedSubscription: ConfirmedOrderSubscription(planId: 7, totalBytes: 100, expiredAt: null),
      ));
      expect(result.errorOrNull, isA<XbBusiness>());
      expect(orders.calls, contains(target));
      expect(orders.calls, everyElement(startsWith('GET ')));
    });
  }

  for (final status in [422, 429]) {
    test('HTTP $status rejects save without blocking the next explicit order', () async {
      final orders = _Orders();
      const fields = {'plan_id': ['invalid']};
      await orders.start(
        save: status == 422 ? {'errors': fields} : {'message': 'Too Many Requests'},
        saveStatus: status,
      );
      final first = await orders.submit();
      expect(
        first.errorOrNull,
        status == 429
            ? isA<XbRateLimit>()
                .having((e) => e.kind, 'kind', sdk.RateLimitKind.generic)
                .having((e) => e.message, 'reason', contains('Too Many Requests'))
            : isA<XbUnconfirmed>(),
      );
      expect(first.errorOrNull?.message, contains('旧单已取消，新单未创建'));
      if (status == 429) {
        expect(resolveErrorText(first.errorOrNull!), '旧单已取消，新单未创建。请求过于频繁，请稍后重试');
      }
      expect(orders.calls.where((c) => c.startsWith('POST ')), [_cancel, _save]);
      expect(orders.calls.last, _save);

      final second = await orders.submit();
      expect(
        second.errorOrNull,
        status == 422
            ? isA<XbBusiness>().having((e) => e.validationErrors, 'fields', fields)
            : isA<XbRateLimit>(),
      );
      expect(orders.calls.where((c) => c.startsWith('POST ')), [_cancel, _save, _save]);
      expect(orders.calls.last, _save);
      if (status == 429) {
        expect(resolveErrorText(second.errorOrNull!), '请求过于频繁，请稍后重试');
      }
    });
  }

  for (final status in [422, 429]) {
    test('cancel HTTP $status never authorizes a replacement', () async {
      final orders = _Orders();
      await orders.start(
        save: {'message': 'Too Many Requests'},
        saveStatus: status,
        rejectAt: _cancel,
      );
      final result = await orders.submit();
      expect(orders.cancelled, isFalse);
      expect(orders.calls.where((c) => c.startsWith('POST ')), [_cancel]);
      if (status == 429) {
        expect(result.errorOrNull, isA<XbRateLimit>());
        expect(resolveErrorText(result.errorOrNull!), '请求过于频繁，请稍后重试');
        expect(orders.calls.last, _cancel);
        final next = await orders.submit();
        expect(next.errorOrNull, isA<XbRateLimit>());
        expect(orders.calls.where((c) => c.startsWith('POST ')), [_cancel, _cancel]);
      } else {
        expect(result.errorOrNull, isA<XbUnconfirmed>());
        expect(orders.calls.last, _detail);
      }
    });
  }

  test('only verified replacement can add order state to rate-limit text', () {
    const ordinary = XbRateLimit(sdk.RateLimitKind.generic, 5, '旧单已取消，新单未创建。<html>bad</html>');
    expect(resolveErrorText(ordinary), '请求过于频繁，请 5 分钟后重试');
    final replacement = XbRateLimit.afterOrderCancellation(ordinary);
    expect(resolveErrorText(replacement), '旧单已取消，新单未创建。请求过于频繁，请 5 分钟后重试');
  });

  for (final call in [_fetch, _cancel, _save, _detail, _checkout]) {
    test('current 401 at $call survives session expiry, stops all follow-up', () async {
      final orders = _Orders();
      await orders.start(save: {'message': 'expired'}, saveStatus: 401, rejectAt: call);
      final sdkInstance = orders.instance;
      final original = sdkInstance.authSession.revision;
      final service = XboardServiceImpl(sdk: sdkInstance);
      // Mirror the page's captured client revision and authenticated state.
      // Passive expiry invalidates both before the request future completes.
      var sessionRevision = 1;
      final pageRevision = sessionRevision;
      var signedIn = true;
      bool current() => orders.active && sessionRevision == pageRevision && signedIn;
      final listener = sdkInstance.authSessionChanges.listen((change) {
        if (change.reason == sdk.AuthSessionChangeReason.expired) {
          service.invalidateSessionRequests();
          sessionRevision++;
          signedIn = false;
        }
      });
      addTearDown(listener.cancel);
      final result = call == _detail || call == _checkout
          ? await service.checkout('OLD', '1')
          : await service.confirmOrder(
              _quote,
              isActive: current,
              confirm: (_) async => true,
            );
      expect(current(), isFalse);
      expect(sessionRevision, pageRevision + 1);
      expect(signedIn, isFalse);
      expect(result.errorOrNull, isA<XbUnauthorized>());
      expect(result.errorOrNull?.message, contains('expired'));
      expect(resolveErrorText(result.errorOrNull!), '登录已过期，请重新登录');
      expect(sdkInstance.authSession.state, sdk.AuthState.unauthenticated);
      expect(sdkInstance.authSession.revision, isNot(original));
      expect(orders.calls.last, call);
      expect(orders.calls.where((c) => c == call), hasLength(1));
      expect(orders.calls.where((c) => c.startsWith('POST ')), [
        if (call == _cancel || call == _save) _cancel,
        if (call == _save) _save,
        if (call == _checkout) _checkout,
      ]);
    });
  }

  for (final (message, auth) in [('未登录或登陆已过期', true), ('Forbidden', false)]) {
    test('protected checkout 403: $message', () async {
      final orders = _Orders();
      await orders.start(save: {'message': message}, saveStatus: 403);
      final result = await XboardServiceImpl(sdk: orders.instance).checkout('OLD', '1');
      expect(result.errorOrNull, auth ? isA<XbUnauthorized>() : isA<XbBusiness>());
      expect(orders.instance.authSession.state,
          auth ? sdk.AuthState.unauthenticated : sdk.AuthState.authenticated);
      expect(orders.calls, [_detail, _checkout]);
    });
  }

  for (final stop in ['switch', 'logout', 'invalidate', 'other expiry']) {
    test('late checkout 401 after $stop remains cancelled', () async {
      final orders = _Orders();
      late XboardServiceImpl service;
      await orders.start(
        save: {'message': 'expired'},
        saveStatus: 401,
        beforeReply: (call) async {
          if (call != _checkout) return;
          switch (stop) {
            case 'switch':
              await orders.instance.saveToken('other');
            case 'logout':
              await orders.instance.clearTokenIfSession(orders.instance.authSession.revision);
            case 'invalidate':
              service.invalidateSessionRequests();
            case 'other expiry':
              await expectLater(
                orders.instance.httpService.getRequest('/api/v1/user/order/fetch'),
                throwsA(isA<sdk.AuthException>()),
              );
          }
        },
        rejectAt: stop == 'other expiry' ? _fetch : null,
      );
      service = XboardServiceImpl(sdk: orders.instance);
      final result = await service.checkout('OLD', '1');
      expect(result.errorOrNull,
          isA<XbNetwork>().having((e) => e.kind, 'kind', sdk.NetworkErrorKind.cancelled));
      if (stop == 'switch') expect(await orders.instance.getToken(), 'other');
      expect(orders.calls, [_detail, _checkout, if (stop == 'other expiry') _fetch]);
    });
  }

  for (final stop in ['switch', 'inactive']) {
    test('late replacement 401 after $stop stays silent', () async {
      final orders = _Orders();
      await orders.start(
        save: {'message': 'expired'},
        saveStatus: 401,
        beforeReply: (call) async {
          if (call != _save) return;
          if (stop == 'switch') {
            await orders.instance.saveToken('other');
          } else {
            orders.active = false;
          }
        },
      );
      final service = XboardServiceImpl(sdk: orders.instance);
      final original = orders.instance.authSession.revision;
      final listener = orders.instance.authSessionChanges.listen((change) {
        if (change.reason == sdk.AuthSessionChangeReason.expired) {
          service.invalidateSessionRequests();
        }
      });
      addTearDown(listener.cancel);
      final result = await service.confirmOrder(
        _quote,
        isActive: () => orders.active && orders.instance.authSession.revision == original,
        confirm: (_) async => true,
      );
      expect(result, isA<XbSuccess<String?>>().having((r) => r.data, 'data', isNull));
      if (stop == 'switch') expect(await orders.instance.getToken(), 'other');
      if (stop == 'inactive') {
        expect(orders.instance.authSession.state, sdk.AuthState.unauthenticated);
      }
      expect(orders.calls.where((c) => c.startsWith('POST ')), [_cancel, _save]);
      expect(orders.calls.last, _save);
    });
  }

  for (final status in [400, 429]) {
    test('checkout HTTP $status preserves classification with one POST', () async {
      final orders = _Orders();
      const message = 'Too Many Requests';
      await orders.start(save: {'message': message}, saveStatus: status);
      final result = await XboardServiceImpl(sdk: orders.instance).checkout('OLD', '1');
      expect(
        result.errorOrNull,
        status == 429
            ? isA<XbRateLimit>().having((e) => e.kind, 'kind', sdk.RateLimitKind.generic)
            : isA<XbBusiness>(),
      );
      expect(result.errorOrNull?.message, message);
      expect(orders.calls, [_detail, _checkout]);
    });
  }

  for (final (name, receipt) in <(String, Map<String, dynamic>)>[
    ('null field errors', {'errors': {'plan_id': null}}),
    ('malformed fields with message', {
      'message': 'validation failed',
      'errors': {'plan_id': [null]},
    }),
    ('null status', {'status': null, 'data': null}),
    ('missing trade number', _ok(null)),
    ('unrecognized status', {'status': 'pending', 'data': 'NEW'}),
    ('conflict', {'status': 'success', 'success': false, 'data': 'NEW'}),
    ('reverse conflict', {'status': 'fail', 'success': true, 'data': 'NEW'}),
    ('null marker alongside refusal', {'status': null, 'success': false}),
    ('malformed success', {'success': 1, 'data': 'NEW'}),
    ('unmarked', {'data': 'NEW'}),
  ]) {
    for (final status in [200, 400, 422]) {
      test('replacement HTTP $status $name: one save, then only list reads', () async {
        final orders = _Orders();
        await orders.start(save: receipt, saveStatus: status);
        final first = await orders.submit();
        final second = await orders.submit();
        for (final result in [first, second]) {
          expect(result.errorOrNull, isA<XbUnconfirmed>());
          expect(result.errorOrNull?.message, contains('旧单已取消，新单结果尚未确认'));
        }
        expect(orders.calls.where((c) => c.startsWith('POST ')), [_cancel, _save]);
        expect(orders.calls.skipWhile((c) => c != _save), [_save, _fetch, _fetch]);
      });
    }
  }

  for (final (status, body) in <(int, Map<String, dynamic>)>[
    (400, {'status': 'fail', 'message': 'fixture rejection'}),
    (400, {'success': false, 'message': 'fixture rejection'}),
    (400, {'message': 'fixture rejection'}),
    (422, {'message': 'fixture rejection', 'errors': {'plan_id': ['invalid']}}),
    (401, {'status': 'success', 'success': false}),
    (429, {'status': 'success', 'success': false}),
  ]) {
    test('HTTP $status retains explicit rejection or auth policy: $body', () async {
      final orders = _Orders();
      await orders.start(save: body, saveStatus: status);
      await expectLater(
        orders.instance.order.createOrder(7, 'month_price'),
        throwsA(switch (status) {
          401 => isA<sdk.AuthException>(),
          422 => isA<sdk.ApiException>()
              .having((e) => e.code, 'status', 422)
              .having((e) => e.validationErrors?['plan_id'], 'field', ['invalid']),
          _ => isA<sdk.ApiException>().having((e) => e.code, 'status', status),
        }),
      );
      expect(orders.calls, [_save]);
    });
  }

  for (final receipt in [
    _ok('NEW'),
    {'success': true, 'data': 'NEW'},
    {'status': 'success', 'success': true, 'data': 'NEW'},
  ]) {
    test('confirmed replacement verifies the returned number: $receipt', () async {
      final orders = _Orders();
      await orders.start(save: receipt);
      expect((await orders.submit()).dataOrNull, 'NEW');
      expect(orders.calls.where((c) => c.startsWith('POST ')), [_cancel, _save]);
      expect(orders.calls.last, 'GET /api/v1/user/order/detail?trade_no=NEW');
    });
  }

  for (final refusal in [
    {'status': 'fail'},
    {'success': false},
    {'status': 'fail', 'success': false},
  ]) {
    test('explicit refusal retains the reason without a retry: $refusal', () async {
      final orders = _Orders();
      await orders.start(save: {...refusal, 'message': 'fixture rejection'});
      final result = await orders.submit();
      expect(result.errorOrNull?.message, contains('旧单已取消，新单未创建。fixture rejection'));
      expect(orders.calls.where((c) => c.startsWith('POST ')), [_cancel, _save]);
      expect(orders.calls.last, _save);
    });

    test('direct creation reports business rejection: $refusal', () async {
      final orders = _Orders();
      await orders.start(save: {...refusal, 'message': 'fixture rejection'});
      final direct = await XboardServiceImpl(sdk: orders.instance).createOrder(
        7,
        XbPlanPeriod.monthly,
      );
      expect(direct.errorOrNull, isA<XbBusiness>());
      expect(direct.errorOrNull?.message, 'fixture rejection');
      expect(orders.calls, [_save]);
    });
  }

  test('conflicting cancellation cannot authorize creating a replacement', () async {
    final orders = _Orders();
    await orders.start(
      cancel: {'status': 'success', 'success': false, 'data': true},
      save: _ok('NEW'),
    );
    final result = await orders.submit();
    expect(result.errorOrNull, isA<XbUnconfirmed>());
    expect(result.errorOrNull?.message, contains('旧单已取消，本次没有创建新订单'));
    expect(orders.calls.skipWhile((c) => c != _cancel), [_cancel, _detail]);
  });
}
