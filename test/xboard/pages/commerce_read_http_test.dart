import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/models/checkout_outcome_ui.dart';
import 'package:fl_clash/xboard/models/order_summary.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';
import 'package:fl_clash/xboard/models/xb_invite.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/pages/invite_commission_page.dart';
import 'package:fl_clash/xboard/pages/order_list_page.dart';
import 'package:fl_clash/xboard/pages/order_payment_page.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/invite_provider.dart';
import 'package:fl_clash/xboard/providers/share_link_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbErrorRetry;
import 'package:fl_clash/xboard/widgets/xb_copy_action.dart';
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbGradientAction;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' as sdk;
import 'package:flutter_xboard_sdk/src/core/auth/memory_token_storage.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Loopback extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.host != '127.0.0.1') throw StateError('Non-loopback request');
          return 'DIRECT';
        };
}

class _SignedIn extends AuthStateNotifier {
  @override
  AuthState build() => AuthState.authenticated;
}

// Keep real sockets outside the widget test clock. All reads and writes go
// through the production service, including preflight and session checks.
class _Service extends XboardServiceImpl {
  _Service(this.io, sdk.XBoardSDK instance) : super(sdk: instance);
  final Zone io;
  int active = 0;

  @override
  Future<XbResult<List<XbOfficialSite>>> getOfficialSites({required bool Function() isActive}) =>
      bridge(() => super.getOfficialSites(isActive: isActive));

  Future<T> bridge<T>(Future<T> Function() body) {
    active++;
    return io.run(body).whenComplete(() {
      active--;
    });
  }

  @override
  Future<XbResult<XbPagedList<OrderSummary>>> getOrders({
    int page = 1,
    int pageSize = 20,
    bool forceRefresh = false,
  }) => bridge(() => super.getOrders(page: page, pageSize: pageSize, forceRefresh: forceRefresh));

  @override
  Future<XbResult<OrderDetail?>> getOrder(String tradeNo) => bridge(() => super.getOrder(tradeNo));

  @override
  Future<XbResult<List<PaymentMethodItem>>> getPaymentMethods() => bridge(super.getPaymentMethods);

  @override
  Future<XbResult<CheckoutOutcomeUi>> checkout(String tradeNo, String method) =>
      bridge(() => super.checkout(tradeNo, method));

  @override
  Future<T> withInviteRequestValidity<T>(bool Function() current, Future<T> Function() body) =>
      bridge(() => super.withInviteRequestValidity(current, body));
}

const _ok = {'status': 'success'};
const _orders = 'order/fetch';
const _payment = 'order/getPaymentMethod';
const _config = 'comm/config';

enum _Reply {
  ok,
  failed,
  conflict,
  httpError,
  empty,
  closed;

  bool get rejected => this == failed || this == conflict || this == httpError;
}

const _official = '/api/v1/guest/official-sites';

class _Panel {
  _Panel(this.target, this.reply, {this.cents = 850});
  final String target;
  final _Reply reply;
  final int cents;
  final instance = sdk.XBoardSDK.instance;
  late final HttpServer server;
  late final _Service service;
  final calls = <String>[];
  final siteHeaders = <String?>[];
  final posts = <String, List<Map<String, dynamic>>>{};
  int hits(String path) => calls.where((v) => v == path).length;

  Future<void> start() => HttpOverrides.runWithHttpOverrides(() async {
    SharedPreferences.setMockInitialValues({});
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(serve);
    final base = 'http://127.0.0.1:${server.port}';
    await instance.initialize(base, customStorage: MemoryTokenStorage());
    await instance.saveToken('fixture');
    instance.httpService.configureEndpointRecovery(candidates: () => [base], onSuccess: (_) {});
    service = _Service(Zone.current, instance);
  }, _Loopback());

  Future<void> stop() async {
    instance.dispose();
    await server.close(force: true);
  }

  Future<void> serve(HttpRequest req) async {
    final path = req.uri.path.replaceFirst('/api/v1/user/', '');
    final raw = await utf8.decoder.bind(req).join();
    calls.add(path);
    if (path == _official) siteHeaders.add(req.headers.value(HttpHeaders.authorizationHeader));
    if (req.method == 'POST') {
      (posts[path] ??= []).add(jsonDecode(raw) as Map<String, dynamic>);
    }
    // Only the first target read varies. A later order read can see an order.
    final first = path == target && hits(path) == 1;
    final mode = first ? reply : _Reply.ok;
    final order = {
      'trade_no': 'ORDER',
      'plan_id': 7,
      'period': 'month_price',
      'status': cents == 0 && posts.containsKey('order/checkout') ? 1 : 0,
      'total_amount': cents,
      'created_at': 1700000000,
      'plan': {'id': 7, 'name': 'Fixture plan'},
    };
    final data = switch (path) {
      _official => {
        'enabled': true,
        'sites': {
          'china': [
            {'name': '国内站', 'url': 'https://site.test/daishu///'},
          ],
          'hong_kong': [],
          'overseas': [
            {'name': '全球站', 'url': 'https://world.test'},
          ],
        },
      },
      _orders => [if (!first) order],
      'order/detail' => order,
      _payment => [
        if (mode != _Reply.empty)
          {'id': 8, 'name': 'FixturePay', 'payment': 'Epay', 'handling_fee_percent': '2.90'},
      ],
      'info' => {'commission_balance': 20000, 'balance': 0},
      'invite/details' => [
        for (var i = 1; i <= 10; ++i) {'id': i, 'get_amount': 100},
      ],
      _config => {
        'withdraw_methods': [if (mode != _Reply.empty) 'USDT-TRC20'],
        'withdraw_close': mode == _Reply.closed ? 1 : 0,
        'currency': 'CNY',
        'currency_symbol': '¥',
      },
      'ticket/withdraw' || 'order/checkout' => true,
      _ => null,
    };
    // Exercise a nonzero checkout without opening any real gateway.
    final rejected =
        mode == _Reply.httpError || data == null || (path == 'order/checkout' && cents > 0);
    final markers = switch (mode) {
      _Reply.failed => path == _payment ? {'success': false} : {'status': 'fail'},
      _Reply.conflict => {'status': 'success', 'success': false},
      _ => _ok,
    };
    final body = rejected
        ? {'status': 'fail', 'message': 'Rejected', 'data': null}
        : switch (path) {
            'order/checkout' => {'type': -1, 'data': true},
            'invite/details' => {'data': data, 'total': 10},
            _ => {...markers, 'data': data},
          };
    req.response.statusCode = rejected ? 400 : 200;
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(body));
    await req.response.close();
  }

  Future<void> settle(WidgetTester t) async {
    for (var n = 0; n < 500; n++) {
      await t.pump(const Duration(milliseconds: 5));
      if (service.active == 0) {
        await t.pump(const Duration(milliseconds: 350));
        if (service.active == 0) return;
      }
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    }
    fail('Unfinished loopback calls: $calls');
  }
}

Future<void> _ui(
  WidgetTester t,
  String brand,
  _Panel p,
  Widget page,
  Future<void> Function() check,
) async {
  t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(brand == 'brand_a' ? 390 : 1120, 1150);
  addTearDown(t.view.reset);
  XboardConfig.bind(
    XboardConfig(
      appName: brand,
      flavorId: brand,
      subscribeUserAgent: 'fixture',
      devApiEndpoint: '',
      devSubscriptionEndpoint: '',
      debug: true,
      kIsTest: true,
      formA: true,
    ),
  );
  addTearDown(XboardConfig.resetForTest);
  await t.runAsync(p.start);
  try {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          authStateProvider.overrideWith(_SignedIn.new),
          isOfflineProvider.overrideWith((_) => false),
          if (p.target == _official) bootstrapReadyProvider.overrideWithBuild((_, _) => true),
          xboardServiceProvider.overrideWithValue(p.service),
          // Only seed the landing page. Eligibility and methods use real HTTP.
          inviteInfoProvider.overrideWith(
            (_) async => const XbInviteInfo(
              code: 'FIXTURE',
              registeredCount: 10,
              pendingYuan: 0,
              totalYuan: 200,
              commissionRate: 10,
              commissionBalanceYuan: 200,
              accountBalanceYuan: 0,
            ),
          ),
          commissionRecordsProvider.overrideWith((_) async => <XbCommissionRecord>[]),
          shareLinkProvider.overrideWith(
            (_) async => const XbShareLink(enabled: false, primaryUrl: '', backupUrl: ''),
          ),
        ],
        child: MaterialApp(home: page),
      ),
    );
    await p.settle(t);
    await check();
    expect(t.takeException(), isNull);
  } finally {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 1));
    await t.runAsync(p.stop);
  }
}

void main() {
  for (final brand in ['brand_a', 'brand_b']) {
    testWidgets('$brand official site retry through SDK to clipboard', (t) async {
      final panel = _Panel(_official, _Reply.conflict);
      final writes = <String>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          writes.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await _ui(t, brand, panel, const InviteCommissionPage(), () async {
        final retry = find.text('官网邀请链接加载失败 · 重试');
        expect(retry, findsOneWidget);
        expect(find.text('国内站'), findsNothing);
        await t.ensureVisible(retry);
        await t.tap(retry);
        await panel.settle(t);
        for (final (name, root) in [('国内站', 'site.test/daishu'), ('全球站', 'world.test')]) {
          final row = find.byWidgetPredicate((w) => w is XbCopyAction && w.label == '$name邀请链接和邀请语');
          final button = find.descendant(of: row, matching: find.byType(Icon)).first;
          await t.ensureVisible(button);
          await t.tap(button);
          await t.pump();
          expect(writes.last, 'https://$root/account/create/?code=FIXTURE\n\n邀您使用，登录注册，然后下载APP即可用');
        }
        expect(writes, hasLength(2));
        expect(panel.siteHeaders, [null, null]);
        expect(panel.posts, isEmpty);
      });
    });

    for (final reply in _Reply.values) {
      if (reply == _Reply.ok || reply.rejected) {
        testWidgets('$brand orders $reply: only a successful empty list is cached', (t) async {
          final p = _Panel(_orders, reply);
          await _ui(t, brand, p, const OrderListPage(), () async {
            expect(find.text('暂无订单记录'), reply.rejected ? findsNothing : findsOneWidget);
            expect(find.byType(XbErrorRetry), reply.rejected ? findsOneWidget : findsNothing);
            expect(p.hits(_orders), 1);
            final next = await t.runAsync(() => p.service.getOrders());
            expect(p.hits(_orders), reply.rejected ? 2 : 1);
            expect(next?.dataOrNull?.total, reply.rejected ? 1 : 0);
            final fresh = await t.runAsync(() => p.service.getOrders(forceRefresh: true));
            expect(fresh?.dataOrNull?.items.single.tradeNo, 'ORDER');
            expect(p.posts, isEmpty);
          });
        });
      }

      if (reply != _Reply.closed) {
        for (final cents in [0, 850]) {
          testWidgets('$brand payment $reply ($cents cents)', (t) async {
            final p = _Panel(_payment, reply, cents: cents);
            await _ui(t, brand, p, const OrderPaymentPage(tradeNo: 'ORDER'), () async {
              expect(p.hits(_payment), 1);
              final pay = find.widgetWithText(XbGradientAction, '立即支付');
              final enabled = t.widget<XbGradientAction>(pay).onPressed != null;
              if (enabled) {
                await t.ensureVisible(pay);
                await t.tap(pay);
                await p.settle(t);
              }
              expect(enabled, reply == _Reply.ok);
              if (reply == _Reply.ok) {
                final post = p.posts['order/checkout']!.single;
                expect(post['trade_no'], 'ORDER');
                expect(post['method'].toString(), '8');
                expect(p.hits('order/detail'), greaterThanOrEqualTo(cents == 0 ? 3 : 2));
              } else {
                expect(find.text('FixturePay'), findsNothing);
                expect(find.text(reply.rejected ? '支付方式暂时无法加载' : '暂无可用支付方式'), findsOneWidget);
                expect(p.posts, isEmpty);
              }
            });
          });
        }
      }

      testWidgets('$brand withdrawal $reply', (t) async {
        final p = _Panel(_config, reply);
        await _ui(t, brand, p, const InviteCommissionPage(), () async {
          await t.tap(find.text('佣金提现'));
          await p.settle(t);
          final next = find.widgetWithText(FilledButton, '提交提现申请');
          expect(t.widget<FilledButton>(next).onPressed, isNotNull);
          await t.tap(next);
          await p.settle(t);
          expect(p.hits(_config), 1);
          final methods = find.byType(DropdownButton<String>);
          final submit = find.widgetWithText(FilledButton, '提交申请');
          if (reply == _Reply.ok) {
            await t.tap(methods);
            await t.pumpAndSettle();
            await t.tap(find.text('USDT-TRC20').last);
            await t.pumpAndSettle();
            await t.enterText(find.byType(TextField), 'fixture-account');
            await t.pump();
            await t.tap(find.byType(CheckboxListTile));
            await t.pumpAndSettle();
            expect(t.widget<FilledButton>(submit).onPressed, isNotNull);
            await t.tap(submit);
            await p.settle(t);
            expect(p.posts['ticket/withdraw']!.single, {
              'withdraw_account': 'fixture-account',
              'withdraw_method': 'USDT-TRC20',
            });
          } else {
            expect(methods, findsNothing);
            expect(t.widget<FilledButton>(submit).onPressed, isNull);
            expect(p.posts, isEmpty);
          }
          expect(p.hits('info'), reply == _Reply.ok ? 2 : 1);
          expect(p.hits('invite/details'), reply == _Reply.ok ? 2 : 1);
        });
      });
    }
  }
}
