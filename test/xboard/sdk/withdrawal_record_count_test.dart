import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import '../../_fixtures/fake_xboard_sdk.dart';
import 'order_http_fixture.dart';

void main() {
  for (final (name, payload, expected) in <(String, Map<String, dynamic>, int?)>[
    ('zero', {'data': {'commission_balance': 0, 'balance': 99999}}, 0),
    ('below threshold', {'data': {'commission_balance': 19999}}, 19999),
    ('numeric string', {'data': {'commission_balance': '20000'}}, 20000),
    ('missing', {'data': {'balance': 20000}}, null),
    ('null', {'data': {'commission_balance': null}}, null),
    ('negative', {'data': {'commission_balance': -1}}, null),
    ('fractional cents', {'data': {'commission_balance': 1.5}}, null),
    ('failed', {'success': false, 'data': {'commission_balance': 20000}}, null),
  ]) {
    test('withdrawal balance: $name', () async {
      final sdk = FakeXBoardSDK()..setupFor(XbScenario.loggedIn);
      final http = OrderFixtureHttp();
      when(() => sdk.httpService).thenReturn(http);
      when(() => http.getRequest('/api/v1/user/info')).thenAnswer((_) async => payload);
      final result = await XboardServiceImpl(sdk: sdk).getWithdrawalBalanceCents();
      expect(result.isSuccess, expected != null);
      expect(result.dataOrNull, expected);
    });
  }
  const path = '/api/v1/user/invite/details?current=1&page_size=10';
  List<Map<String, int>> rows(int n) => List.generate(n, (i) => {'id': i+1, 'get_amount': 100});
  for (final (name, payload, expected) in <(String, Map<String,dynamic>, int?)>[
    ('empty', {'data': [], 'total': 0}, 0),
    ('nine', {'data': rows(9), 'total': 9}, 9),
    ('ten', {'data': rows(10), 'total': 10}, 10),
    ('more pages', {'data': rows(10), 'total': 27}, 10),
    ('nested', {'data': {'data': rows(9), 'total': 9}}, 9),
    ('missing', {'total': 0}, null),
    ('inconsistent', {'data': [], 'total': 10}, null),
    ('error', {'success':false, 'data': []}, null),
    ('duplicate', {'data': [...rows(9), ...rows(1)]}, null),
  ]) {
    test('withdrawal count: $name', () async {
      final sdk = FakeXBoardSDK()..setupFor(XbScenario.loggedIn);
      final http = OrderFixtureHttp();
      when(() => sdk.httpService).thenReturn(http);
      when(() => http.getRequest(path)).thenAnswer((_) async => payload);
      final result = await XboardServiceImpl(sdk:sdk).getWithdrawalRecordCount();
      expect(result.isSuccess, expected != null);
      expect(result.dataOrNull,expected);
      verify(() => http.getRequest(path)).called(1);
    });
  }
}
