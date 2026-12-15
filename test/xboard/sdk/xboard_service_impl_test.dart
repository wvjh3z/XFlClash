/// W2.2 + W2.4 — XboardServiceImpl 注入式 + _mapError 双形态归一单测。
///
/// 覆盖：
/// - 注入式构造（决策 #9）：fake XBoardSDK 注入
/// - SdkResult 形态归一（login）：Success → XbSuccess / Failure → XbFailure(_mapError)
/// - throw 形态归一（getSubscription）：正常 → XbSuccess / 抛 SdkError → 映射
/// - _mapError 7 子类映射正确（经 login Failure 各 SdkError 子类驱动）
/// - 永不抛（Property 1）：任意 SDK 形态 → 返 XbResult
/// - 未填实方法返 XbUnexpected('not_implemented')

library;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fl_clash/xboard/models/xb_domain_error.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import 'package:fl_clash/xboard/models/order_summary.dart';
import 'package:fl_clash/xboard/models/xb_domain_types.dart';
import 'package:fl_clash/xboard/sdk/xboard_service_impl.dart';

import '../../_fixtures/fake_xboard_sdk.dart';
import 'order_http_fixture.dart';

void main() {
  late FakeXBoardSDK sdk;
  late FakeSubApis apis;
  late XboardServiceImpl service;

  setUp(() {
    SharedPreferences.setMockInitialValues({}); // W4.4 getSubscription 缓存写
    sdk = FakeXBoardSDK();
    apis = sdk.setupFor(XbScenario.loggedIn);
    service = XboardServiceImpl(sdk: sdk);
  });

  for (final invalid in [
    orderWireDetail(status: 987),
    orderWireDetail(status: 0.5),
    orderWireDetail(status: null),
    orderWireDetail(tradeNo: 'OTHER'),
    orderWireDetail(planId: 1.5),
    orderWireDetail(period: 'future_unknown_period'),
    orderWireDetail(amount: 0.5),
    orderWireDetail(amount: null),
  ]) {
    test('strict detail never displays or submits malformed order: $invalid', () async {
      final http = OrderFixtureHttp();
      when(() => sdk.httpService).thenReturn(http);
      when(() => http.getRequest(orderDetailPath('T'), extra: orderReadEnvelope))
          .thenAnswer((_) async => invalid);
      expect(await service.getOrder('T'), isA<XbFailure<OrderDetail?>>());
      expect((await service.checkout('T', 'method')).errorOrNull, isA<XbUnconfirmed>());
      expect((await service.cancelOrder('T')).errorOrNull, isA<XbUnconfirmed>());
      verifyNever(() => apis.orderApi.checkoutOrder(any(), any()));
      verifyNever(() => apis.orderApi.cancelOrder(any()));
    });
  }

  test('verified order accepts signed integer channel fees only', () async {
    final http = OrderFixtureHttp();
    when(() => sdk.httpService).thenReturn(http);
    for (final fee in [-100, -0.5, '-100']) {
      final wire = orderWireDetail(amount: 1000, status: 3);
      (wire['data'] as Map)['handling_amount'] = fee;
      when(() => http.getRequest(orderDetailPath('T'), extra: orderReadEnvelope)).thenAnswer((_) async => wire);
      final result = await service.getOrder('T');
      if (fee == -100) {
        expect(result.dataOrNull?.handlingAmountYuan, -1);
      } else {
        expect(result, isA<XbFailure<OrderDetail?>>());
      }
    }
  });

  test('one detail read preserves known zero and exact status', () async {
    final http = OrderFixtureHttp();
    when(() => sdk.httpService).thenReturn(http);
    when(() => http.getRequest(orderDetailPath('T'), extra: orderReadEnvelope))
        .thenAnswer((_) async => orderWireDetail(amount: 0));
    final result = await service.getOrder('T');
    expect(result.dataOrNull?.summary.totalAmountYuan, 0);
    expect(result.dataOrNull?.summary.status, XbOrderStatus.pending);
    verify(() => http.getRequest(orderDetailPath('T'), extra: orderReadEnvelope)).called(1);
    verifyNever(() => apis.orderApi.getOrder(any()));
  });

  test('strict order detail preserves reported surplus credit in cents, never guesses from a legacy key', () async {
    final http = OrderFixtureHttp();
    when(() => sdk.httpService).thenReturn(http);
    for (final credit in <Object?>[null, 0, 725, -1, 0.5, '725']) {
      final wire = orderWireDetail(amount: 0);
      (wire['data'] as Map<String, Object?>).addAll({
        'surplus_amount': 2000, 'discount_amount': 1000,
        'refund_amount': 1900, 'surplus_credit': ?credit,
      });
      when(() => http.getRequest(orderDetailPath('T'), extra: orderReadEnvelope)).thenAnswer((_) async => wire);
      final result = await service.getOrder('T');
      if (credit == null || credit is int && credit >= 0) {
        expect(result.dataOrNull?.surplusAmountYuan, 20);
        expect(result.dataOrNull?.discountAmountYuan, 10);
        expect(result.dataOrNull?.surplusCreditYuan, credit == null ? null : (credit as int) / 100);
      } else {
        expect(result, isA<XbFailure<OrderDetail?>>());
      }
    }
  });

  test('known terminal details render but cannot pay or cancel', () async {
    final http = OrderFixtureHttp();
    when(() => sdk.httpService).thenReturn(http);
    when(() => http.getRequest(orderDetailPath('T'), extra: orderReadEnvelope))
        .thenAnswer((_) async => orderWireDetail(status: 3));
    expect(
      (await service.getOrder('T')).dataOrNull?.summary.status,
      XbOrderStatus.completed,
    );
    expect((await service.checkout('T', 'method')).errorOrNull, isA<XbUnconfirmed>());
    expect((await service.cancelOrder('T')).errorOrNull, isA<XbUnconfirmed>());
    verifyNever(() => apis.orderApi.checkoutOrder(any(), any()));
    verifyNever(() => apis.orderApi.cancelOrder(any()));
  });

  group('login（SdkResult 形态归一）', () {
    test('Success → XbSuccess(token)', () async {
      when(
        () => apis.authApi.loginResult(any(), any()),
      ).thenAnswer((_) async => const Success('bearer-token'));
      final r = await service.login('A@B.com', 'pw');
      expect(r, isA<XbSuccess<String>>());
      expect((r as XbSuccess<String>).data, 'bearer-token');
    });

    test('D69 email 预处理（trim + lowercase）', () async {
      when(
        () => apis.authApi.loginResult(any(), any()),
      ).thenAnswer((_) async => const Success('t'));
      await service.login('  A@B.com  ', 'pw');
      verify(() => apis.authApi.loginResult('a@b.com', 'pw')).called(1);
    });

    test('Failure(UnauthorizedError) → XbFailure(XbUnauthorized)', () async {
      when(
        () => apis.authApi.loginResult(any(), any()),
      ).thenAnswer((_) async => const Failure(UnauthorizedError('未登录')));
      final r = await service.login('a@b.com', 'pw');
      expect((r as XbFailure).error, isA<XbUnauthorized>());
    });

    test('W3.9：成功登录 → 显式 saveToken（F406，loginResult 不自动存）', () async {
      when(
        () => apis.authApi.loginResult(any(), any()),
      ).thenAnswer((_) async => const Success('bearer-token'));
      await service.login('a@b.com', 'pw');
      verify(() => sdk.saveTokenIfSession('bearer-token', 1)).called(1);
    });

    test('W3.9：登录失败 → 不 saveToken', () async {
      when(
        () => apis.authApi.loginResult(any(), any()),
      ).thenAnswer((_) async => const Failure(UnauthorizedError('bad')));
      await service.login('a@b.com', 'pw');
      verifyNever(() => sdk.saveTokenIfSession(any(), any()));
    });

    test('W3.9：saveToken 抛异常 → 返 XbFailure，不能建立僵尸登录态', () async {
      when(
        () => apis.authApi.loginResult(any(), any()),
      ).thenAnswer((_) async => const Success('t'));
      when(() => sdk.saveToken(any())).thenThrow(Exception('storage fail'));
      final r = await service.login('a@b.com', 'pw');
      expect(r, isA<XbFailure<String>>());
    });
  });

  group('_mapError 7 子类映射（经 login Failure 驱动）', () {
    Future<XbDomainError> mapVia(SdkError e) async {
      when(
        () => apis.authApi.loginResult(any(), any()),
      ).thenAnswer((_) async => Failure(e));
      final r = await service.login('a@b.com', 'pw');
      return (r as XbFailure).error;
    }

    test('UnauthorizedError → XbUnauthorized', () async {
      expect(await mapVia(const UnauthorizedError('m')), isA<XbUnauthorized>());
    });
    test('RateLimitError → XbRateLimit(kind, minutes)', () async {
      final e = await mapVia(
        const RateLimitError(
          'm',
          kind: RateLimitKind.login,
          retryAfterMinutes: 5,
        ),
      );
      expect(e, isA<XbRateLimit>());
      expect((e as XbRateLimit).retryAfterMinutes, 5);
      expect(e.kind, RateLimitKind.login);
    });
    test(
      'BusinessError → XbBusiness(kind, validationErrors)（不持 httpStatusCode）',
      () async {
        final e = await mapVia(
          const BusinessError(
            'm',
            httpStatusCode: 422,
            kind: BusinessErrorKind.validationFailed,
            validationErrors: {
              'email': ['invalid'],
            },
          ),
        );
        expect(e, isA<XbBusiness>());
        expect((e as XbBusiness).kind, BusinessErrorKind.validationFailed);
        expect(e.validationErrors, {
          'email': ['invalid'],
        });
      },
    );
    test('NetworkError → XbNetwork(kind)', () async {
      final e = await mapVia(
        const NetworkError('m', kind: NetworkErrorKind.timeout),
      );
      expect((e as XbNetwork).kind, NetworkErrorKind.timeout);
    });
    test('ServerError → XbServer(status)', () async {
      final e = await mapVia(const ServerError('m', httpStatusCode: 503));
      expect((e as XbServer).httpStatusCode, 503);
    });
    test('SecurityError → XbSecurity', () async {
      expect(await mapVia(const SecurityError('m')), isA<XbSecurity>());
    });
    test('UnexpectedError → XbUnexpected(operation)', () async {
      final e = await mapVia(
        const UnexpectedError(
          'm',
          cause: 'x',
          stackTrace: StackTrace.empty,
          operation: 'op',
        ),
      );
      expect((e as XbUnexpected).operation, 'op');
    });
  });

  group('getSubscription（throw 形态归一）', () {
    test('正常 → XbSuccess + R6.8 usedBytes = u + d', () async {
      when(() => apis.subscriptionApi.getSubscription()).thenAnswer(
        (_) async => const SubscriptionModel(
          email: 'a@b.com',
          uuid: 'uid',
          u: 100,
          d: 200,
          transferEnable: 1000,
        ),
      );
      final r = await service.getSubscription();
      expect(r, isA<XbSuccess>());
      final sub = (r as XbSuccess).data;
      expect(sub.usedBytes, 300); // u + d
      expect(sub.totalBytes, 1000);
      expect(sub.remainingBytes, 700);
    });

    test('抛 AuthException → XbFailure(XbUnauthorized)（永不抛）', () async {
      when(
        () => apis.subscriptionApi.getSubscription(),
      ).thenThrow(AuthException('过期'));
      final r = await service.getSubscription();
      expect((r as XbFailure).error, isA<XbUnauthorized>());
    });

    test('抛任意 Object（θ-11 broad catch）→ XbUnexpected，不闪退', () async {
      when(() => apis.subscriptionApi.getSubscription()).thenThrow(TypeError());
      final r = await service.getSubscription();
      expect((r as XbFailure).error, isA<XbUnexpected>());
    });
  });

  group('API 域名故障转移重试（apiFailover）', () {
    test('网络错误 → 调 failover + 重试一次，重试成功则返回成功', () async {
      var failoverCalls = 0;
      var attempt = 0;
      final svc = XboardServiceImpl(
        sdk: sdk,
        apiFailover: () async => failoverCalls++,
      );
      when(() => apis.subscriptionApi.getSubscription()).thenAnswer((_) async {
        attempt++;
        if (attempt == 1) throw NetworkException('timeout'); // 首次网络失败
        return const SubscriptionModel(
          email: 'a@b.com',
          uuid: 'uid',
          u: 1,
          d: 2,
          transferEnable: 100,
        );
      });
      final r = await svc.getSubscription();
      expect(r, isA<XbSuccess>(), reason: '换域名重试后成功');
      expect(failoverCalls, 1, reason: 'failover 恰好调一次');
      expect(attempt, 2, reason: 'body 执行两次（首次+重试）');
    });

    test('业务/鉴权错误 → 不 failover、不重试（换域名也救不了）', () async {
      var failoverCalls = 0;
      var attempt = 0;
      final svc = XboardServiceImpl(
        sdk: sdk,
        apiFailover: () async => failoverCalls++,
      );
      when(() => apis.subscriptionApi.getSubscription()).thenAnswer((_) async {
        attempt++;
        throw AuthException('过期');
      });
      final r = await svc.getSubscription();
      expect((r as XbFailure).error, isA<XbUnauthorized>());
      expect(failoverCalls, 0, reason: '鉴权错误不换域名');
      expect(attempt, 1, reason: 'body 只执行一次');
    });

    test('无 failover 钩子（未注入）→ 网络错误原地返回失败，不崩', () async {
      when(
        () => apis.subscriptionApi.getSubscription(),
      ).thenThrow(NetworkException('down'));
      final r = await service.getSubscription(); // service 无 apiFailover
      expect((r as XbFailure).error, isA<XbNetwork>());
    });

    test('重试仍失败 → 返回重试后的失败（failover 只调一次，不无限重试）', () async {
      var failoverCalls = 0;
      var attempt = 0;
      final svc = XboardServiceImpl(
        sdk: sdk,
        apiFailover: () async => failoverCalls++,
      );
      when(() => apis.subscriptionApi.getSubscription()).thenAnswer((_) async {
        attempt++;
        throw NetworkException('still down');
      });
      final r = await svc.getSubscription();
      expect((r as XbFailure).error, isA<XbNetwork>());
      expect(failoverCalls, 1, reason: 'failover 只调一次');
      expect(attempt, 2, reason: 'body 执行两次后放弃');
    });
  });

  group('未填实方法', () {
    test('fireAllMirrors void 不抛（Property 1 例外）', () {
      expect(
        () => service.fireAllMirrors(['https://m1', 'https://m2']),
        returnsNormally,
      );
    });
  });

  group('W3 反腐层认证方法填实', () {
    test('register（SdkResult）+ D69 email 预处理', () async {
      when(
        () => apis.authApi.registerResult(
          any(),
          any(),
          emailCode: any(named: 'emailCode'),
          inviteCode: any(named: 'inviteCode'),
        ),
      ).thenAnswer((_) async => const Success(true));
      final r = await service.register('  A@B.com ', 'pw', emailCode: '123456');
      expect((r as XbSuccess).data, isTrue);
      verify(
        () => apis.authApi.registerResult(
          'a@b.com',
          'pw',
          emailCode: '123456',
          inviteCode: null,
        ),
      ).called(1);
    });

    test(
      'sendEmailVerifyCode 限流 → XbBusiness(emailVerifyCodeRateLimit)',
      () async {
        when(() => apis.authApi.sendEmailVerifyCodeResult(any())).thenAnswer(
          (_) async => const Failure(
            BusinessError(
              'rate',
              httpStatusCode: 400,
              kind: BusinessErrorKind.emailVerifyCodeRateLimit,
            ),
          ),
        );
        final r = await service.sendEmailVerifyCode('a@b.com');
        final e = (r as XbFailure).error as XbBusiness;
        expect(e.kind, BusinessErrorKind.emailVerifyCodeRateLimit);
      },
    );

    test('forgotPassword（throw 形态）成功 → XbSuccess(true)', () async {
      when(
        () => apis.authApi.forgotPassword(any(), any(), any()),
      ).thenAnswer((_) async => true);
      final r = await service.forgotPassword('a@b.com', '123456', 'newpw');
      expect((r as XbSuccess).data, isTrue);
    });

    test('checkLogin → XbCheckLogin(isLogin)', () async {
      when(
        () => apis.userApi.checkLogin(),
      ).thenAnswer((_) async => const CheckLoginResult(isLogin: true));
      final r = await service.checkLogin();
      expect((r as XbSuccess).data.isLogin, isTrue);
    });

    test('getSubscribeUrl → XbSuccess(url)', () async {
      when(
        () => apis.subscriptionApi.getSubscribeUrl(),
      ).thenAnswer((_) async => 'https://h/sub/tok');
      final r = await service.getSubscribeUrl();
      expect((r as XbSuccess).data, 'https://h/sub/tok');
    });

    test('subscription URL and account lookup preserve explicit HTTP 429', () async {
      when(() => apis.subscriptionApi.getSubscribeUrl())
          .thenThrow(ApiException('Too many requests', 429));
      when(() => apis.subscriptionApi.getSubscription())
          .thenThrow(ApiException('Too many requests', 429));
      for (final result in [await service.getSubscribeUrl(), await service.getSubscription()]) {
        expect((result as XbFailure).error, isA<XbRateLimit>());
      }
    });

    test('logout：条件清本地会话，不调用缺失的服务端撤销接口', () async {
      when(() => sdk.auth).thenReturn(apis.authApi);
      when(() => apis.authApi.logout()).thenThrow(Exception('server down'));
      final r = await service.logout();
      expect(r, isA<XbSuccess<void>>());
      verify(() => sdk.clearTokenIfSession(1)).called(1);
      verifyNever(() => apis.authApi.logout());
    });
  });

  group('getEmailSuffixes（form-a R5.6，throw 形态归一）', () {
    test('返带后缀列表 → XbSuccess(suffixes)', () async {
      when(() => apis.configApi.getConfig()).thenAnswer(
        (_) async =>
            const ConfigModel(emailWhitelistSuffix: ['gmail.com', 'qq.com']),
      );
      final r = await service.getEmailSuffixes();
      expect(r, isA<XbSuccess<List<String>>>());
      expect((r as XbSuccess<List<String>>).data, ['gmail.com', 'qq.com']);
    });

    test('空列表（白名单禁用 F208）→ XbSuccess([])', () async {
      when(
        () => apis.configApi.getConfig(),
      ).thenAnswer((_) async => const ConfigModel());
      final r = await service.getEmailSuffixes();
      expect((r as XbSuccess<List<String>>).data, isEmpty);
    });

    test('getConfig 抛异常 → XbFailure（永不抛，Property 1）', () async {
      when(() => apis.configApi.getConfig()).thenThrow(TypeError());
      final r = await service.getEmailSuffixes();
      expect(r, isA<XbFailure<List<String>>>());
      expect((r as XbFailure).error, isA<XbUnexpected>());
    });
  });
}
