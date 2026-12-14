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
  const detail = {
    'order_amount': 5000,
    'trade_no': 'fixture',
    'created_at': 1700000000,
  };
  List<Map<String, Object>> rows(int n) => List.generate(
    n, (i) => {...detail, 'id': i + 1, 'get_amount': 100},
  );
  Map<String, dynamic> withLast(Map<String, Object?> last) => {
    'data': [...rows(9), {...detail, ...last}],
    'total': 10,
  };
  XboardServiceImpl serviceFor(OrderFixtureHttp http) {
    final sdk = FakeXBoardSDK()..setupFor(XbScenario.loggedIn);
    when(() => sdk.httpService).thenReturn(http);
    return XboardServiceImpl(sdk: sdk);
  }

  for (final (name, payload, expected) in <(String, Map<String,dynamic>, int?)>[
    ('empty', {'data': [], 'total': 0}, 0),
    ('nine', {'data': rows(9), 'total': 9}, 9),
    ('ten', {'data': rows(10), 'total': 10}, 10),
    ('more pages', {'data': rows(10), 'total': 27}, 10),
    ('nested', {'data': {'data': rows(9), 'total': 9}}, 9),
    ('missing', {'total': 0}, null),
    ('missing nested data', {'data': {'total': 0}}, null),
    ('not a record', {'data': [...rows(9), null]}, null),
    ('oversized page', {'data': rows(11)}, null),
    ('inconsistent', {'data': [], 'total': 10}, null),
    ('error', {'success':false, 'data': []}, null),
    ('duplicate', {'data': [...rows(9), ...rows(1)]}, null),
    ('one cent as digits', withLast({'id': '10', 'get_amount': '1'}), 10),
    ('integral number', withLast({'id': 10, 'get_amount': 29.0}), 10),
    ('duplicate numeric string', withLast({'id': '01', 'get_amount': 5}), null),
    ('hex id', withLast({'id': '0xA', 'get_amount': 5}), null),
    ('missing paid amount', withLast({'id': 10, 'order_amount': 5000}), null),
    ('missing id', withLast({'get_amount': 5}), null),
    ('unsafe sum', withLast({'id': 10, 'get_amount': 9007199254740991}), null),
    for (final value in <Object?>[
      null, false, 0, '0', -1, 0.1, 100.5, '1.5', '0x10', '1e3',
      double.nan, double.infinity, 9007199254740992, '9007199254740992',
    ]) ...[
      ('invalid id ${value.runtimeType}: $value',
        withLast({'id': value, 'get_amount': 5}), null),
      ('invalid paid amount ${value.runtimeType}: $value',
        withLast({'id': 10, 'get_amount': value}), null),
    ],
  ]) {
    test('withdrawal and commission ledger agree: $name', () async {
      final http = OrderFixtureHttp();
      final service = serviceFor(http);
      when(() => http.getRequest(path)).thenAnswer((_) async => payload);
      final result = await service.getWithdrawalRecordCount();
      expect(result.isSuccess, expected != null);
      expect(result.dataOrNull, expected);
      final ledger = await service.getCommissionRecords(pageSize: 10);
      expect(ledger.isSuccess, expected != null);
      expect(ledger.dataOrNull?.length, expected);
      verify(() => http.getRequest(path)).called(2);
    });
  }

  test('ledger keeps exact cents, SDK timestamp and non-first page boundaries', () async {
    final http = OrderFixtureHttp();
    final service = serviceFor(http);
    const second = '/api/v1/user/invite/details?current=2&page_size=20';
    const third = '/api/v1/user/invite/details?current=3&page_size=20';
    when(() => http.getRequest(second)).thenAnswer((_) async => {
      'data': {
        'data': [
          {...detail, 'id': '9007199254740991', 'get_amount': '9007199254740990'},
          {...detail, 'id': 2, 'get_amount': '1'},
        ],
        'total': 22,
      },
    });
    when(() => http.getRequest(third)).thenAnswer((_) async => {'data': [], 'total': 22});
    final records = (await service.getCommissionRecords(page: 2)).dataOrNull!;
    expect(records.map((row) => row.id), [9007199254740991, 2]);
    expect(records.map((row) => row.amountCents), [9007199254740990, 1]);
    expect(records.first.createdAt.millisecondsSinceEpoch, 1700000000000);
    expect((await service.getCommissionRecords(page: 3)).dataOrNull, isEmpty);
    verify(() => http.getRequest(second)).called(1);
    verify(() => http.getRequest(third)).called(1);
  });

  test('withdrawal counts verified payments without requiring ledger-only fields', () async {
    final http = OrderFixtureHttp();
    final service = serviceFor(http);
    when(() => http.getRequest(path)).thenAnswer((_) async => {
      'data': [{'id': 1, 'get_amount': 29}],
    });
    expect((await service.getWithdrawalRecordCount()).dataOrNull, 1);
    expect((await service.getCommissionRecords(pageSize: 10)).isSuccess, isFalse);
  });

  test('invalid pagination never dispatches an SDK request', () async {
    final http = OrderFixtureHttp();
    final service = serviceFor(http);
    expect((await service.getCommissionRecords(page: 0)).isSuccess, isFalse);
    expect((await service.getCommissionRecords(pageSize: 0)).isSuccess, isFalse);
    verifyNever(() => http.getRequest(any()));
  });
}
