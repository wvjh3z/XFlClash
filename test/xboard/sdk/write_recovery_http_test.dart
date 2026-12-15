import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:fl_clash/xboard/models/checkout_outcome_ui.dart';
import 'package:fl_clash/xboard/models/order_summary.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';

void main() {
  const url = 'https://pay.invalid/order';
  for (final (name, response, expected) in <(String, Map<String, dynamic>, Type)>[
    for (final type in [0, 1, -1])
      for (final nested in [false, true])
        (
          'type=$type nested=$nested',
          {
            'status': 'success',
            if (nested)
              'data': {'type': type, 'data': type == -1 ? true : url}
            else ...{
              'type': type,
              'data': type == -1 ? true : url,
            },
          },
          type == -1 ? CheckoutPaid : CheckoutRedirect,
        ),
    ('raw', {'type': 0, 'data': url}, CheckoutRedirect),
    ('raw nested', {'data': {'type': 1, 'data': url}}, CheckoutRedirect),
    ('raw nested free', {'data': {'type': -1, 'data': true}}, CheckoutPaid),
    ('raw nested missing type', {'data': {'data': url}}, XbUnconfirmed),
    ('nested null type must not fall through', {
      'data': {'type': null, 'data': {'type': 1, 'data': url}},
    }, XbUnconfirmed),
    ('explicit success', {'success': true, 'type': 1, 'data': url}, CheckoutRedirect),
    ('missing type', {'success': true, 'data': url}, XbUnconfirmed),
    ('conflicting status', {
      'status': 'success', 'success': false, 'type': 1, 'data': url,
    }, XbUnconfirmed),
    ('pagination hiding type', {
      'current_page': 1, 'per_page': 10, 'type': 0,
      'data': {'type': 1, 'data': url},
    }, XbUnconfirmed),
    ('nested missing type', {'status': 'success', 'data': {'data': url}}, XbUnconfirmed),
    ('invalid type', {'success': true, 'type': '0', 'data': url}, XbUnconfirmed),
    ('conflicting types', {
      'status': 'success', 'type': 0, 'data': {'type': 1, 'data': url},
    }, XbUnconfirmed),
    ('invalid outer type', {
      'success': true, 'type': 1.0, 'data': {'type': 1, 'data': url},
    }, XbUnconfirmed),
    ('contradictory success', {
      'success': true, 'data': {'success': false, 'type': 1, 'data': url},
    }, XbUnconfirmed),
    ('invalid paid', {'type': -1, 'data': url}, XbUnconfirmed),
    ('invalid link', {'type': 0, 'data': true}, XbUnconfirmed),
    ('rejected', {'success': false, 'data': false, 'message': 'rejected'}, XbBusiness),
  ]) {
    test('checkout $name: one POST, only uncertain writes recheck the same order', () async {
      SharedPreferences.setMockInitialValues({});
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final calls = <String>[];
      server.listen((request) async {
        calls.add('${request.method} ${request.uri}');
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(request.method == 'POST' ? response : {
          'status': 'success',
          'data': {
            'trade_no': 'T', 'plan_id': 1, 'total_amount': 100,
            'period': 'month_price', 'status': 0,
          },
        }));
        await request.response.close();
      });
      final instance = sdk.XBoardSDK.instance;
      await instance.initialize('http://127.0.0.1:${server.port}', customStorage: MemoryTokenStorage());
      addTearDown(instance.dispose);
      var failovers = 0;
      final service = XboardServiceImpl(
        sdk: instance,
        apiFailover: () async { failovers++; },
      );
      final result = await service.checkout('T', 'pay');
      expect(failovers, 0);
      final outcome = result.dataOrNull ?? result.errorOrNull;
      expect(outcome.runtimeType, expected);
      if (outcome is CheckoutRedirect) expect(outcome.url, url);
      const detail = 'GET /api/v1/user/order/detail?trade_no=T';
      expect(calls, [
        detail,
        'POST /api/v1/user/order/checkout',
        if (expected == XbUnconfirmed) detail,
      ]);
    });
  }

  test('list preserves unknown wire fields, strict detail fails, disabled channels are excluded', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    final row = {'trade_no':'R-01','plan_id':7,'status':99,'period':'future_period','total_amount':1250};
    server.listen((r) async {
      requests.add(r.method);
      final data = r.uri.path.endsWith('getPaymentMethod') ? [
        {'id':3,'name':'停用','is_available':false}, {'id':4,'name':'可用'},
      ] : r.uri.path.endsWith('/fetch') ? [row] : row;
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode({'status':'success','data':data}));
      await r.response.close();
    });
    final instance = sdk.XBoardSDK.instance;
    await instance.initialize('http://127.0.0.1:${server.port}', customStorage: MemoryTokenStorage());
    addTearDown(instance.dispose);
    final service = XboardServiceImpl(sdk:instance);
    final summary = (await service.getOrders(forceRefresh:true)).dataOrNull!.items.single;
    expect(summary.status, isNull);
    expect(summary.period, isNull);
    expect((await service.getOrder('R-01')).errorOrNull, isNotNull);
    expect((await service.getPaymentMethods()).dataOrNull!.map((m) => m.id), ['4']);
    expect(requests, everyElement('GET'));
  });
  test('list and detail reject invalid identifiers, fractional status and missing total; zero stays payable', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <String>[];
    final common = {'plan_id': 7, 'period': 'month_price', 'status': 0};
    final rows = [
      {...common, 'trade_no':'F', 'status':0.5, 'total_amount':100},
      {...common, 'trade_no':'M'},
      {...common, 'trade_no':'Z_1-a', 'total_amount':0},
      {...common, 'trade_no':'A/B', 'total_amount':100},
    ];
    server.listen((r) async {
      calls.add(r.method);
      final data = r.uri.path.endsWith('/fetch') ? rows : rows.singleWhere((o) => o['trade_no'] == r.uri.queryParameters['trade_no']);
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode({'status':'success', 'data':data}));
      await r.response.close();
    });
    final instance = sdk.XBoardSDK.instance;
    await instance.initialize('http://127.0.0.1:${server.port}', customStorage: MemoryTokenStorage());
    addTearDown(instance.dispose);
    final service = XboardServiceImpl(sdk:instance);
    final items = (await service.getOrders(forceRefresh:true)).dataOrNull!.items;
    expect(items.map((o) => o.status), [null, XbOrderStatus.pending, XbOrderStatus.pending, XbOrderStatus.pending]);
    expect(items.map((o) => o.totalAmountYuan), [1.0, null, 0.0, 1.0]);
    expect(items.where((o) => o.canContinuePayment).map((o) => o.tradeNo), ['Z_1-a']);
    expect((await service.getOrder('F')).errorOrNull, isNotNull);
    expect((await service.getOrder('M')).errorOrNull, isNotNull);
    expect((await service.getOrder('Z_1-a')).dataOrNull?.summary.totalAmountYuan, 0.0);
    final before = calls.length;
    expect(items.last.tradeNo, 'A/B');
    expect(items.last.needsVerification, isTrue);
    expect((await service.getOrder(items.last.tradeNo)).errorOrNull, isNotNull);
    expect(calls, hasLength(before), reason: '非法号应在发送详情请求前拒绝');
    expect(calls, everyElement('GET'));
  });
  test('wire fees reach Flutter in yuan without losing sign or channel type', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requests = <String>[];
    server.listen((r) async {
      requests.add('${r.method} ${r.uri.path}');
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode({'status':'success','data':[
        {'id':1,'name':'渠道一','payment':'AlipayF2F','handling_fee_fixed':100,'handling_fee_percent':'0.5'},
        {'id':2,'name':'渠道二','payment':'Other','handling_fee_fixed':'-100'},
        {'id':3,'name':'渠道三'},
      ]}));
      await r.response.close();
    });
    final instance = sdk.XBoardSDK.instance;
    await instance.initialize('http://127.0.0.1:${server.port}', customStorage: MemoryTokenStorage());
    addTearDown(instance.dispose);
    final methods = (await XboardServiceImpl(sdk:instance).getPaymentMethods()).dataOrNull!;
    expect(methods.map((m)=>m.feeFixedYuan), [1.0,-1.0,0.0]);
    expect(methods.first.feePercent,0.5);
    expect(methods.first.paymentMethod,'AlipayF2F');
    expect(methods.first.id,'1');
    expect(requests,['GET /api/v1/user/order/getPaymentMethod']);
  });
  for (final brand in ['omo', 'ds']) {
    for (final variant in [
      'create',
      'checkout',
      'cancel',
      'createRejected',
      'checkoutRejected',
      'cancelRejected',
    ]) {
      final rejected = variant.endsWith('Rejected');
      final action = variant.replaceAll('Rejected', '');
      test(
        '$brand $variant sends one POST; only confirmation GET may change API',
        () async {
          SharedPreferences.setMockInitialValues({});
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));
          final seen = <String>[];
          server.listen((r) async {
            seen.add('${r.method} ${r.uri.path}');
            final isPreflight = action != 'create' &&
                r.method == 'GET' &&
                r.uri.path.endsWith('/order/detail') &&
                !seen.any((request) => request.startsWith('POST '));
            await r.drain<void>();
            if (rejected && r.method == 'POST') {
              r.response.headers.contentType = ContentType.json;
              r.response.write(
                jsonEncode({
                  'status': 'fail',
                  'message': 'fixture rejection',
                  'data': false,
                }),
              );
            } else if (r.method == 'POST' ||
                (r.uri.path.startsWith('/$brand/a/') && !isPreflight)) {
              r.response.statusCode = 405;
              r.response.write('<html>fixture</html>');
            } else {
              r.response.headers.contentType = ContentType.json;
              r.response.write(
                jsonEncode({
                  'status': 'success',
                  'data': action == 'create'
                      ? []
                      : {
                          'trade_no': 'T',
                          'plan_id': 1,
                          'total_amount': 100,
                          'period': 'month_price',
                           'status': isPreflight ? 0 : action == 'cancel' ? 2 : 3,
                        },
                }),
              );
            }
            await r.response.close();
          });
          final origin = 'http://127.0.0.1:${server.port}/$brand';
          final instance = sdk.XBoardSDK.instance;
          await instance.initialize(
            '$origin/a',
            customStorage: MemoryTokenStorage(),
          );
          addTearDown(instance.dispose);
          instance.httpService.configureEndpointRecovery(
            candidates: () => ['$origin/a', '$origin/b'],
            onSuccess: (_) {},
          );
          final service = XboardServiceImpl(sdk: instance);
          final result = switch (action) {
            'create' => await service.createOrder(1, XbPlanPeriod.monthly),
            'checkout' => await service.checkout('T', 'pay'),
            _ => await service.cancelOrder('T'),
          };
          if (rejected) {
            expect((result as XbFailure).error, isA<XbBusiness>());
          } else if (action == 'create') {
            expect((result as XbFailure).error, isA<XbUnconfirmed>());
          } else {
            expect(result, isA<XbSuccess>());
          }
          expect(seen.where((s) => s.startsWith('POST ')).length, 1);
          expect(
            seen.where((s) => s.startsWith('GET ')).length,
             (action == 'create' ? 0 : 1) + (rejected ? 0 : 2),
          );
          expect(seen.any((s) => s.startsWith('POST /$brand/b/')), isFalse);
        },
      );
    }
  }
}
