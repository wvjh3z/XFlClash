import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/models/confirmed_order.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _coupon = {
  'id': 1,
  'code': 'LIMIT1',
  'type': 1,
  'value': 100,
  'limit_use': 1,
  'limit_plan_ids': ['7'],
  'limit_period': ['month_price'],
  'ended_at': 4102444800,
};
Map<String, dynamic> _ok(Object? data) => {'status': 'success', 'data': data};

class _Panel {
  final instance = sdk.XBoardSDK.instance;
  late final service = XboardServiceImpl(sdk: instance);
  final events = <String>[];
  final checks = <Map<String, dynamic>>[];
  final writes = <Map<String, dynamic>>[];
  var active = true;
  var cancelled = false;
  var price = 1000;
  var coupon = _coupon;
  var checkStatus = 200;
  Map<String, dynamic>? checkReply;
  Map<String, dynamic> saveReply = _ok('NEW');
  Future<void> Function()? duringRecheck;

  Future<void> start() async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final path = request.uri.path.replaceFirst('/api/v1/user/', '');
      final raw = await utf8.decoder.bind(request).join();
      if (request.method == 'POST') {
        events.add(path);
        final body = jsonDecode(raw) as Map<String, dynamic>;
        if (path == 'coupon/check') {
          checks.add(body);
          if (checks.length == 2) await duringRecheck?.call();
          request.response.statusCode = checkStatus;
        } else {
          writes.add(body);
          if (path == 'order/cancel') cancelled = true;
        }
      }
      final old = {
        'trade_no': 'OLD',
        'status': cancelled ? 2 : 0,
        'plan_id': 5,
        'period': 'month_price',
        'total_amount': 1000,
      };
      final reply = switch (path) {
        'coupon/check' => checkReply ?? _ok(coupon),
        'getSubscribe' => _ok({'plan_id': 5, 'transfer_enable': 1000, 'expired_at': null}),
        'plan/fetch' => _ok({'id': 7, 'month_price': price}),
        'order/fetch' => _ok([old]),
        'order/detail' => _ok(request.uri.queryParameters['trade_no'] == 'OLD'
            ? old
            : {...old, 'trade_no': 'NEW', 'plan_id': 7, 'status': 0}),
        'order/cancel' => _ok(true),
        'order/save' => saveReply,
        _ => throw StateError('Unexpected request: $path'),
      };
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode(reply));
      await request.response.close();
    });
    await instance.initialize(
      'http://127.0.0.1:${server.port}',
      customStorage: MemoryTokenStorage(),
    );
    addTearDown(instance.dispose);
    await instance.saveToken('fixture');
  }

  Future<ConfirmedOrderQuote> validate({int estimate = 900, String code = 'LIMIT1'}) async {
    final result = await service.checkCoupon(code, 7, XbPlanPeriod.monthly);
    final applied = result.dataOrNull!;
    return ConfirmedOrderQuote(
      planId: 7,
      planName: 'Fixture plan',
      period: XbPlanPeriod.monthly,
      catalogCents: price,
      estimatedCents: estimate,
      couponCode: applied.code,
      couponEndsAt: applied.endedAt,
      expectedSubscription: ConfirmedOrderSubscription(
        planId: 5, totalBytes: 1000, expiredAt: null,
      ),
    );
  }

  Future<XbResult<String?>> submit(ConfirmedOrderQuote quote, {bool accept = true}) =>
      service.confirmOrder(
        quote,
        isActive: () => active,
        confirm: (conflict) async {
          expect(conflict.existingTradeNo, 'OLD');
          events.add('confirm');
          return accept;
        },
      );

  void expectPreserved() {
    expect(events, ['coupon/check', 'confirm', 'coupon/check']);
    expect(writes, isEmpty);
    expect(cancelled, isFalse);
  }
}

void main() {
  test('replacement rechecks and saves the spelling returned by the panel', () async {
    final panel = _Panel();
    await panel.start();
    final quote = await panel.validate(code: 'limit1');
    expect(quote.couponCode, 'LIMIT1');
    expect((await panel.submit(quote)).dataOrNull, 'NEW');
    expect(panel.checks.map((request) => request['code']), ['limit1', 'LIMIT1']);
    expect(panel.writes.last['coupon_code'], 'LIMIT1');
  });

  test('initial validation does not substitute a different coupon', () async {
    final panel = _Panel();
    await panel.start();
    final result = await panel.service.checkCoupon('OTHER', 7, XbPlanPeriod.monthly);
    expect(result, isA<XbSuccess<CouponInfo?>>());
    expect(result.dataOrNull, isNull);
    expect(panel.writes, isEmpty);
  });

  for (final (label, type, value, price, estimate) in [
    ('fixed', 1, 100, 1000, 900),
    ('percentage truncates fractional cents', 2, 10, 1009, 909),
    ('capped fixed discount', 1, 1100, 1000, 0),
  ]) {
    test('rechecks $label after consent, then replaces exactly once', () async {
      final panel = _Panel()
        ..price = price
        ..coupon = {..._coupon, 'type': type, 'value': value};
      await panel.start();
      final quote = await panel.validate(estimate: estimate);
      XbResult<String?>? duplicate;
      panel.duringRecheck = () async {
        duplicate = await panel.submit(quote);
      };
      expect((await panel.submit(quote)).dataOrNull, 'NEW');
      expect(duplicate?.errorOrNull, isA<XbBusiness>());
      expect(panel.events, ['coupon/check', 'confirm', 'coupon/check', 'order/cancel', 'order/save']);
      for (final check in panel.checks) {
        expect(check['code'], 'LIMIT1');
        expect(check['plan_id'], 7);
        expect(check['period'], 'month_price');
      }
      expect(panel.writes.first['trade_no'], 'OLD');
      expect(panel.writes.last['coupon_code'], 'LIMIT1');
    });
  }

  for (final (name, status, reply) in <(String, int, Map<String, dynamic>)>[
    ('spent before consent', 400, {'status': 'fail', 'message': 'This coupon is no longer available'}),
    ('inapplicable', 422, {'status': 'fail', 'message': 'Wrong plan period'}),
    ('server error', 500, {'message': 'Unavailable'}),
    ('no coupon', 200, _ok(null)),
    ('failed with data', 200, {'status': 'fail', 'data': _coupon}),
    ('conflicting markers', 200, {..._ok(_coupon), 'success': false}),
    ('missing verdict', 200, {'data': _coupon}),
    ('different code', 200, _ok({..._coupon, 'code': 'OTHER'})),
    ('exhausted', 200, _ok({..._coupon, 'limit_use': 0})),
    ('hidden', 200, _ok({..._coupon, 'show': false})),
    ('other plan', 200, _ok({..._coupon, 'limit_plan_ids': ['8']})),
    ('other period', 200, _ok({..._coupon, 'limit_period': ['year_price']})),
    ('expired', 200, _ok({..._coupon, 'ended_at': 1})),
    ('lost expiry', 200, _ok({..._coupon, 'ended_at': null})),
    ('not started', 200, _ok({..._coupon, 'started_at': 4102444700})),
    ('changed discount', 200, _ok({..._coupon, 'value': 99})),
    ('changed type', 200, _ok({..._coupon, 'type': 2})),
    ('fractional discount', 200, _ok({..._coupon, 'value': 100.5})),
    ('unknown type', 200, _ok({..._coupon, 'type': 3})),
  ]) {
    test('preserves pending order when coupon recheck returns $name', () async {
      final panel = _Panel();
      await panel.start();
      final quote = await panel.validate();
      panel.checkStatus = status;
      panel.checkReply = reply;
      expect((await panel.submit(quote)).errorOrNull, isA<XbBusiness>());
      panel.expectPreserved();
    });
  }

  test('declining replacement does not recheck or write', () async {
    final panel = _Panel();
    await panel.start();
    final quote = await panel.validate();
    expect((await panel.submit(quote, accept: false)).errorOrNull, isNull);
    expect(panel.events, ['coupon/check', 'confirm']);
    expect(panel.writes, isEmpty);
  });

  for (final stop in ['expired login', 'new login', 'inactive page']) {
    test('coupon recheck stops at $stop', () async {
      final panel = _Panel();
      await panel.start();
      final quote = await panel.validate();
      panel.checkStatus = 401;
      panel.checkReply = {'message': 'expired'};
      panel.duringRecheck = () async {
        if (stop == 'new login') await panel.instance.saveToken('other');
        if (stop == 'inactive page') panel.active = false;
      };
      final result = await panel.submit(quote);
      if (stop == 'expired login') {
        expect(result.errorOrNull, isA<XbUnauthorized>());
      } else {
        expect(result, isA<XbSuccess<String?>>());
        expect(result.dataOrNull, isNull);
        // Leaving the page silences its receipt, not the current session's
        // conditional expiry. Only a newer login survives this old 401.
        if (stop == 'new login') {
          expect(panel.instance.authSession.state, sdk.AuthState.authenticated);
          expect(await panel.instance.getToken(), 'other');
        } else {
          expect(panel.instance.authSession.state, sdk.AuthState.unauthenticated);
        }
      }
      panel.expectPreserved();
    });
  }

  test('unconfirmed creation after coupon replacement stays read-only', () async {
    final panel = _Panel()..saveReply = {'data': 'NEW'};
    await panel.start();
    final quote = await panel.validate();
    for (var tap = 0; tap < 2; tap++) {
      expect((await panel.submit(quote)).errorOrNull, isA<XbUnconfirmed>());
    }
    expect(panel.events, ['coupon/check', 'confirm', 'coupon/check', 'order/cancel', 'order/save']);
  });
}
