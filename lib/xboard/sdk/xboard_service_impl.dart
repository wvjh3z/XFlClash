/// 反腐层实现：在此消费 SDK 面板业务接口并映射为客户端领域模型。
/// 基础设施 provider 可通过 show 限定导入已登记的公共会话类型。
///
/// **注入式构造（决策 #9）**：`XboardServiceImpl({required XBoardSDK sdk})` —— 生产端从
/// `xboardSdkProvider` 读 `XBoardSDK.instance`，测试端注入 fake（W0.3）。conventions §2.2
/// 「反腐层不接 SDK 单例」+ design 决策 #9「测试可替换性」双重约束。
///
/// **双形态归一（DD-3）**：SDK 部分方法返 `SdkResult`（switch 解构），部分 throw 旧异常
/// （try/catch 归一），统一吸收为 `XbResult<T>`。`_mapError` 是 SdkError → XbDomainError 唯一翻译入口。
///
/// **永不抛（Property 1 / NFR-7 / R11.5）**：17 个返结果方法在任何 SDK 形态下都返 XbResult，
/// 绝不向 UI 抛异常（含 SDK 内部 `fromJson` 的 TypeError，θ-11 broad catch）。`fireAllMirrors`
/// 是 void fire-and-forget 例外。
///
/// 会话结束永久封住旧实例；每次请求还核对 SDK revision，拒绝旧响应与跨账号重试。
library;

import 'dart:async';

import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart';

import '../config/xboard_config.dart';
import '../models/checkout_outcome_ui.dart' as ui;
import '../models/confirmed_order.dart';
import '../models/order_summary.dart';
import '../models/plan_item.dart';
import '../models/xb_domain_error.dart';
import '../models/xb_domain_subscription.dart';
import '../models/xb_domain_types.dart';
import '../models/xb_invite.dart';
import '../models/xb_notice.dart';
import '../models/xb_result.dart';
import '../models/xb_tutorial.dart';
import '../services/sentry_bootstrap.dart';
import '../services/withdraw_eligibility.dart' show CommissionPageTally, maxCommissionInteger, withdrawMinimumPaidRecords;
import '../util/pii_mask.dart';
import '../util/subscription_cache.dart';
import '../util/tutorial_resource_base.dart';
import 'guest_catalog.dart';
import 'xboard_service.dart';
import '../util/money_input.dart';

part 'confirmed_order_decision.dart';

class _OfficialSiteFailure implements Exception {
  const _OfficialSiteFailure(this.reason);
  final OfficialSiteFailureReason reason;
}

/// 使用教程取自知识库的「官方客户端」分类（用户确认的确切分类名）。
const String _kTutorialCategory = '官方客户端';
const String _ipTutorialCategory = '改IP教程';

class _LoginRead {
  Future<SubscriptionModel>? pending;
  String? endpoint;
  bool profile = false;
}

// A service can be rebuilt without changing the SDK session. Order all
// successful cache submissions, including direct reads, across those instances.
class _SubscriptionWrites {
  int issued = 0;
  int accepted = 0;
}

class XboardServiceImpl
    implements
        XboardService,
        XboardDisplayReads,
        XboardSessionLifecycle,
        XboardTutorialRequestControl,
        XboardInviteRequestControl,
        XboardAuthenticationRequestControl,
        XboardGuestCatalogControl,
        XboardProgressOrderControl {
  XboardServiceImpl({
    required XBoardSDK sdk,
    SubscriptionCache? subscriptionCache,
    Future<void> Function()? apiFailover,
    bool Function(String)? isApiCandidate,
  }) : _sdk = sdk,
       _isApiCandidate = isApiCandidate,
       _subscriptionCache = subscriptionCache ?? SubscriptionCache(),
       _apiFailover = apiFailover {
    _boundSdkRevision = _sdkRevision;
  }

  final XBoardSDK _sdk;
  final bool Function(String)? _isApiCandidate;
  String? _tutorialResourceBase;

  Future<String?> _readTutorialResourceBase() async {
    final configured = tutorialResourceBase(
      XboardConfig.current.tutorialBaseUrl,
    )?.toString();
    if (configured != null) return configured;
    if (_tutorialResourceBase != null) return _tutorialResourceBase;
    var active = true;
    try {
      // This auxiliary request has its own lifetime inside the article scope.
      final config = await _withValidity(
        () => active,
        () => _sdk.config.getConfig(),
      ).timeout(const Duration(seconds: 3));
      return _tutorialResourceBase = tutorialResourceBase(
        config.appUrl,
      )?.toString();
    } catch (_) {
      return null;
    } finally {
      active = false;
    }
  }

  /// R6 离线缓存（决策 #11 success-write，W4.4）。
  final SubscriptionCache _subscriptionCache;

  /// API 域名故障转移钩子（注入 `EndpointRaceController.failOverApi`）：
  /// API 请求遇网络/服务端错误时调一次，切到候选里可达的域名，再重试一次（统一收口，
  /// 所有 17 个 API 方法自动受益，UI 的「重新加载」天然走到换域名重试）。null = 未注入
  /// （测试 / SDK 未就绪）→ 退化为不重试（行为同旧版）。
  final Future<void> Function()? _apiFailover;

  bool _isLoggingOut = false;
  int? _invalidatedAtRevision;
  int _operationEpoch = 0;
  late final int? _boundSdkRevision;
  final _expiryRevisions = Expando<int>();

  int? get _sdkRevision {
    try {
      return _sdk.authSession.revision;
    } catch (_) {
      // 未初始化 SDK / 旧测试替身没有会话快照；生产 bootstrap 后总有 revision。
      return null;
    }
  }

  bool _isCurrent(int epoch, int? revision) =>
      !_isLoggingOut &&
      _operationEpoch == epoch &&
      _boundSdkRevision == revision &&
      _sdkRevision == revision;

  // Only surface the error that caused this exact transition. The session
  // listener may already have sealed the service by the time Dio returns.
  bool _ownsExpiry(XbDomainError? error) {
    if (error is! XbUnauthorized) return false;
    final expired = _expiryRevisions[error];
    return expired != null &&
        (!_isLoggingOut || _invalidatedAtRevision == expired) &&
        _sdkRevision == expired &&
        _sdk.authSession.state == AuthState.unauthenticated;
  }

  XbResult<T> _stale<T>([XbDomainError? error]) => XbResult.failure(
    _ownsExpiry(error)
        ? error!
        : XbDomainError.network(NetworkErrorKind.cancelled, '请求所属会话已结束'),
  );

  @override
  void invalidateSessionRequests() {
    if (!_isLoggingOut) _invalidatedAtRevision = _sdkRevision;
    endLoginRead();
    _operationEpoch++;
    _isLoggingOut = true;
  }

  @override
  Future<void> endSession({
    required String? ownerHash,
    required int? sdkRevision,
    required bool expired,
    bool tolerateTokenFailure = false,
  }) async {
    invalidateSessionRequests();
    // SDK 已自动失效时不再清 Token；手动退出只清被捕获的 revision。
    // 不能在慢 Profile/cache 清理完成后无条件清当前 Token。
    try {
      if (!expired && sdkRevision != null) {
        await _sdk.clearTokenIfSession(sdkRevision);
      }
    } catch (error, stack) {
      if (!tolerateTokenFailure) rethrow;
      SentryBootstrap.captureException(error, stackTrace: stack, where: 'auth token delete');
    } finally {
      // Still clear the account snapshot if secure storage failed. The caller
      // records the failure and can warn the guest without restoring auth.
      if (ownerHash != null && ownerHash != 'anon') {
        await _subscriptionCache.clearForOwner(ownerHash);
      }
    }
  }

  // ───────── _mapError：SdkError sealed → XbDomainError（DD-3/D26/D67，唯一翻译入口）─────────
  //
  // 🟡 C37：XbBusiness 故意不持 SDK BusinessError.httpStatusCode（业务层不暴露 HTTP 细节）；
  // ServerError.httpStatusCode 仅给 XbServer（"服务端故障"语义，UI 不分 4xx/5xx 细分）。
  XbDomainError _mapError(SdkError e) => switch (e) {
    UnauthorizedError() => XbDomainError.unauthorized(e.message),
    RateLimitError(:final kind, :final retryAfterMinutes) =>
      XbDomainError.rateLimit(kind, retryAfterMinutes, e.message),
    BusinessError(:final kind, :final validationErrors) =>
      XbDomainError.business(kind, e.message, validationErrors),
    NetworkError(:final kind) => XbDomainError.network(kind, e.message),
    ServerError(:final httpStatusCode) => XbDomainError.server(
      httpStatusCode,
      e.message,
    ),
    SecurityError() => XbDomainError.security(e.message),
    UnexpectedError(:final operation) => XbDomainError.unexpected(
      operation,
      e.message,
    ),
  };

  /// throw 形态归一（design L797-833 + C37）：旧异常体系 3 子类 + catch-all 兜底。
  ///
  /// broad catch（θ-11）拦截 SDK 内部 `fromJson` 的 `TypeError` 等，走 XbUnexpected 不闪退。
  Future<T> _withValidity<T>(
    bool Function() current,
    Future<T> Function() body,
  ) {
    try {
      return _sdk.httpService.withRequestValidity(current, body);
    } catch (_) {
      return body();
    } // Legacy test adapters have no HTTP service.
  }

  @override
  Future<T> withInviteRequestValidity<T>(
    bool Function() isActive,
    Future<T> Function() body,
  ) => _withValidity(isActive, body);

  static const _writeOperations = {
    'register',
    'sendEmailVerifyCode',
    'forgotPassword',
    'createOrder',
    'checkout',
    'cancelOrder',
    'generateInviteCode',
    'withdrawCommission',
    'transferCommissionToBalance',
  };
  final Set<String> _writesInFlight = {};
  // Only for adapters without the SDK's session-wide creation status.
  Object? _pendingInviteRead;

  // Service instances can be rebuilt without a new authenticated session.
  // Keep the order lock and uncertainty across those replacements, not across
  // SDK auth revisions. Never persist an order number or guess a missing one.
  static final _orderSessions = Expando<_OrderDecisionSession>();

  _OrderDecisionSession _orderSession(int? revision) {
    final existing = _orderSessions[_sdk];
    if (existing != null && existing.revision == revision) return existing;
    final next = _OrderDecisionSession(revision);
    _orderSessions[_sdk] = next;
    return next;
  }

  bool _uncertain(XbDomainError error) =>
      error is XbServer ||
      error is XbUnexpected ||
      (error is XbNetwork && error.kind != NetworkErrorKind.cancelled);

  Future<XbResult<T>> _write<T>(
    String operation,
    Future<XbResult<T>> Function() body, {
    String? tradeNo,
    Future<XbResult<void>> Function()? preflight,
  }) async {
    final epoch = _operationEpoch;
    final revision = _sdkRevision;
    bool current() => _isCurrent(epoch, revision);
    if (!current()) return _stale<T>();
    // Checkout and cancel cannot overlap, even from separate page instances.
    final key = switch (operation) {
      'createOrder' || 'checkout' || 'cancelOrder' => 'orders',
      'withdrawCommission' || 'transferCommissionToBalance' => 'commission',
      _ => operation,
    };
    final locks = key == 'orders'
        ? _orderSession(revision).writes
        : _writesInFlight;
    if (!locks.add(key)) {
      return const XbFailure(
        XbBusiness(BusinessErrorKind.generic, '上一项操作仍在处理或核对，请勿重复提交。', null),
      );
    }
    try {
      if (preflight != null) {
        final ready = await preflight();
        if (!current()) return _stale<T>(ready.errorOrNull);
        if (ready case XbFailure<void>(:final error)) return XbFailure(error);
      }
      var legacyInvite = false;
      var queryOnly = false;
      if (operation == 'generateInviteCode') {
        try {
          if (_sdk.invite case final InviteCreationStatus status) {
            queryOnly = status.inviteQueryOnly;
          } else {
            legacyInvite = true;
            queryOnly = _pendingInviteRead != null;
          }
        } catch (_) {
          return XbFailure(XbDomainError.unexpected(operation, '邀请服务未就绪'));
        }
      }
      var result = queryOnly
          ? XbResult<T>.failure(
              const XbUnconfirmed('generateInviteCode', '正在核对邀请码'),
            )
          : await body();
      if (!current()) return _stale<T>(result.errorOrNull);
      // Defensive boundary for legacy/custom SDK adapters returning false.
      if (result is XbSuccess<T> && result.data == false) {
        result = XbResult<T>.failure(XbUnconfirmed(operation, '操作结果尚未确认'));
      }
      if (result is! XbFailure<T> ||
          (!_uncertain(result.error) && result.error is! XbUnconfirmed)) {
        return result;
      }
      if (legacyInvite) _pendingInviteRead ??= Object();
      String advice;
      switch (operation) {
        case 'createOrder':
          final orders = await getOrders(forceRefresh: true);
          if (!current()) return _stale<T>(orders.errorOrNull);
          advice = orders is XbSuccess
              ? '已刷新订单列表，请前往“我的订单”核对，勿重复下单。'
              : '暂时无法查询订单，请稍后到“我的订单”核对，勿重复下单。';
        case 'checkout':
        case 'cancelOrder':
          final detail = await getOrder(tradeNo!);
          if (!current()) return _stale<T>(detail.errorOrNull);
          final order = detail is XbSuccess<OrderDetail?> ? detail.data : null;
          if (order != null && order.summary.tradeNo == tradeNo) {
            if (operation == 'checkout' &&
                order.summary.status == XbOrderStatus.completed) {
              return XbSuccess(const ui.CheckoutPaid() as T);
            }
            if (operation == 'cancelOrder' &&
                order.summary.status == XbOrderStatus.cancelled) {
              return XbSuccess(true as T);
            }
          }
          advice = '请检测该订单的最新状态，勿重复支付或取消。';
        case 'generateInviteCode':
          final info = await _guard(
            'getInviteInfo',
            () => _sdk.invite.getInviteInfo(),
          );
          if (!current()) return _stale<T>(info.errorOrNull);
          if (info is XbSuccess<InviteInfoModel>) {
            final usable = info.data.codes.where(
              (c) => c.isActive && c.code.trim().isNotEmpty,
            );
            if (usable.isNotEmpty) {
              return XbSuccess(usable.first.code as T);
            }
          }
          advice = '请刷新邀请码核对；本次会话不会自动重复生成。';
        case 'withdrawCommission':
        case 'transferCommissionToBalance':
          final info = await getInviteInfo();
          if (!current()) return _stale<T>(info.errorOrNull);
          advice = '请核对余额及相关申请记录，勿重复提交；余额变化不能单独证明本次操作成功。';
        case 'register':
          advice = '请尝试登录确认账号是否已注册，勿立即重复注册。';
        case 'sendEmailVerifyCode':
          advice = '请先检查邮箱及垃圾邮件，稍后再申请验证码。';
        case 'forgotPassword':
          advice = '请尝试使用新密码登录确认，勿立即重复修改。';
        default:
          advice = '请先核对操作结果，勿重复提交。';
      }
      if (!current()) return _stale<T>();
      return XbFailure(
        XbUnconfirmed(operation, '操作结果尚未确认。$advice 如问题持续，请向客服反馈此问题。'),
      );
    } finally {
      locks.remove(key);
    }
  }

  Future<XbResult<T>> _guard<T>(
    String operation,
    Future<T> Function() body, {
    bool Function()? isActive,
  }) => _writeOperations.contains(operation)
      ? _write(
          operation,
          () => _guardOnce(operation, body, isActive: isActive),
        )
      : _guardOnce(operation, body, isActive: isActive);

  Future<XbResult<T>> _guardOnce<T>(
    String operation,
    Future<T> Function() body, {
    bool Function()? isActive,
  }) async {
    final epoch = _operationEpoch;
    final revision = _sdkRevision;
    bool current() => _isCurrent(epoch, revision) && (isActive?.call() ?? true);
    if (!current()) return _stale<T>();
    final first = await _runGuarded(
      operation,
      () => _withValidity(current, body),
    );
    if (!current()) return _stale<T>(first.errorOrNull);
    // 失败且可换域名挽救（网络/服务端类）→ failOver 切域名后重试一次。业务/鉴权类换域名无用，不重试。
    if (first case XbFailure(
      :final error,
    ) when _mayLegacyFailover(operation) && _shouldFailover(error)) {
      final hook = _apiFailover;
      if (hook != null) {
        try {
          await hook();
        } catch (_) {
          // failOver 内部永不抛；保险吞错。
        }
        if (!current()) return _stale<T>();
        final retry = await _runGuarded(
          operation,
          () => _withValidity(current, body),
        );
        return current() ? retry : _stale<T>(retry.errorOrNull);
      }
    }
    return first;
  }

  /// 单次执行 + 异常归一（原 _guard 主体，拆出来供 failover 重试复用）。
  Future<XbResult<T>> _runGuarded<T>(
    String operation,
    Future<T> Function() body,
  ) async {
    try {
      return XbResult.success(await body());
    } on _OfficialSiteFailure catch (failure) {
      final reason = failure.reason;
      if (reason == OfficialSiteFailureReason.noWinner) {
        return const XbFailure(XbNetwork(NetworkErrorKind.unknown, '未找到可用官网'));
      }
      SentryBootstrap.recordOfficialSiteFailure(reason);
      return XbFailure(XbSecurity(switch (reason) {
        OfficialSiteFailureReason.invalidConfig => '官网地址未配置或无效',
        OfficialSiteFailureReason.untrustedSelection => '未找到可用官网',
        _ => '官网快捷登录链接无效',
      }));
    } on AuthException catch (e) {
      final error = XbUnauthorized(e.message);
      final revision = _sdkRevision;
      if (revision != null && _boundSdkRevision != null &&
          revision != _boundSdkRevision &&
          _sdk.authSession.state == AuthState.unauthenticated) {
        final expiry = _sdk.httpService.sessionExpiryFor(e);
        if (expiry != null && expiry.from == _boundSdkRevision && expiry.to == revision) {
          _expiryRevisions[error] = expiry.to;
        }
      }
      return XbFailure(error);
    } on EndpointException catch (e) {
      return XbResult.failure(XbDomainError.server(e.code ?? 0, e.message));
    } on RequestNotDispatchedException catch (e) {
      return XbResult.failure(
        XbDomainError.network(NetworkErrorKind.cancelled, e.message),
      );
    } on NetworkException catch (e) {
      return XbResult.failure(
        XbDomainError.network(NetworkErrorKind.unknown, e.message),
      );
    } on ApiException catch (e) {
      // These rejections belong to the public display only, never to checkout.
      if (operation == 'getPlanNodes' && const {403, 404, 422}.contains(e.code)) {
        final message = e.code == 422 ? '套餐信息无效，请返回商店刷新后再试' : '此套餐暂未提供公开节点列表';
        return XbFailure(XbBusiness(BusinessErrorKind.planNotFound, message, null));
      }
      if (e.code == 429 &&
          (_writeOperations.contains(operation) ||
              operation == 'getSubscribeUrl' ||
              operation == 'getSubscription' ||
              operation == 'getPlanNodes')) {
        return XbResult.failure(XbDomainError.rateLimit(RateLimitKind.generic, null, e.message));
      }
      return XbResult.failure(
        XbDomainError.business(BusinessErrorKind.generic, e.message, e.validationErrors),
      );
    } catch (e, s) {
      // #1 监测：θ-11 catch-all = SDK 抛了未预期异常（fromJson TypeError / 后端结构变更等）。
      // 「本不该发生」的盲区 → 上报 Sentry（带 operation 上下文）。预期错（auth/network/business
      // 已在上面分流）不报，零噪音；dsn 空 → no-op。
      SentryBootstrap.captureException(
        e,
        stackTrace: s,
        where: 'api:$operation',
      );
      return XbResult.failure(
        XbDomainError.unexpected(operation, e.toString()),
      );
    }
  }

  /// 该错误是否值得「换域名重试」：仅网络不可达 / 服务端故障（当前域名被墙或挂了，换一个可能通）。
  /// 鉴权失效、业务错误（如优惠码无效）、安全错误换域名也救不了 → 不重试，避免无谓延迟。
  bool _mayLegacyFailover(String operation) {
    try {
      if (_sdk.httpService.endpointRecoveryEnabled) return false;
    } catch (_) {
      /* Legacy test adapters do not expose HTTP infrastructure. */
    }
    return const {
      'login',
      'getEmailSuffixes',
      'getSubscription',
      'getSubscribeUrl',
      'getPlans',
      'getPlanNodes',
      'getOrders',
      'getOrder',
      'checkCoupon',
      'getPaymentMethods',
      'getInviteInfo',
      'getCommissionRecords',
      'getWithdrawalRecordCount',
      'getWithdrawalBalanceCents',
      'getWithdrawMethods',
      'getShareLink',
      'getTutorials',
      'getTutorialDetail',
      'getNotices',
    }.contains(operation);
  }

  static bool _shouldFailover(XbDomainError error) => switch (error) {
    XbNetwork(:final kind) => kind != NetworkErrorKind.cancelled,
    XbServer() => true,
    _ => false,
  };

  /// SdkResult 形态归一（switch 解构，Success/Failure 非 Ok/Err，F410）。
  XbResult<R> _fromSdkResult<S, R>(SdkResult<S> r, R Function(S data) map) =>
      switch (r) {
        Success(:final data) => XbResult.success(map(data)),
        Failure(:final error) => XbResult.failure(_mapError(error)),
      };

  /// SdkResult 形态 + 异常防御（Property 1）：SDK adapter 理论上返 SdkResult 不抛，但若意外
  /// 抛（panel TypeError / 未预期）也归一为 XbUnexpected，绝不向 UI 抛（θ-11）。
  Future<XbResult<R>> _guardSdkResult<S, R>(
    String operation,
    Future<SdkResult<S>> Function() body,
    R Function(S data) map,
  ) => _writeOperations.contains(operation)
      ? _write(operation, () => _guardSdkResultOnce(operation, body, map))
      : _guardSdkResultOnce(operation, body, map);

  Future<XbResult<R>> _guardSdkResultOnce<S, R>(
    String operation,
    Future<SdkResult<S>> Function() body,
    R Function(S data) map,
  ) async {
    final epoch = _operationEpoch;
    final revision = _sdkRevision;
    if (!_isCurrent(epoch, revision)) return _stale<R>();
    final first = await _runGuardedSdk(
      operation,
      () => _withValidity(() => _isCurrent(epoch, revision), body),
      map,
    );
    if (!_isCurrent(epoch, revision)) return _stale<R>();
    if (first case XbFailure(
      :final error,
    ) when _mayLegacyFailover(operation) && _shouldFailover(error)) {
      final hook = _apiFailover;
      if (hook != null) {
        try {
          await hook();
        } catch (_) {}
        if (!_isCurrent(epoch, revision)) return _stale<R>();
        final retry = await _runGuardedSdk(
          operation,
          () => _withValidity(() => _isCurrent(epoch, revision), body),
          map,
        );
        return _isCurrent(epoch, revision) ? retry : _stale<R>();
      }
    }
    return first;
  }

  Future<XbResult<R>> _runGuardedSdk<S, R>(
    String operation,
    Future<SdkResult<S>> Function() body,
    R Function(S data) map,
  ) async {
    try {
      return _fromSdkResult(await body(), map);
    } catch (e, s) {
      // #1 监测：SDK adapter 理论返 SdkResult 不抛，真抛 = 未预期（panel TypeError 等）→ 上报。
      SentryBootstrap.captureException(
        e,
        stackTrace: s,
        where: 'api:$operation',
      );
      return XbResult.failure(
        XbDomainError.unexpected(operation, e.toString()),
      );
    }
  }

  // ───────── 18 方法（逐 wave 填实；fireAllMirrors 是 void 例外）─────────

  @override
  Future<XbResult<String>> login(String email, String password) =>
      loginForRequest(email, password, isActive: () => true);

  @override
  Future<XbResult<String>> loginForRequest(
    String email,
    String password, {
    required bool Function() isActive,
    Future<bool> Function(String token)? establish,
  }) async {
    if (!isActive()) return _stale<String>();
    final epoch = _operationEpoch;
    final revision = _sdkRevision;
    // SdkResult 形态 + Property 1 异常防御（D69 email 预处理 trim+lowercase）。
    final result = await _guardSdkResult<String, String>(
      'login',
      () => _withValidity(isActive,
          () => _sdk.auth.loginResult(email.toLowerCase().trim(), password)),
      (token) => token, // data 已是鉴权 token（F406）
    );
    // 🔴 W3.9（F406 致命语义）：SDK `auth.loginResult` **不自动存 token**（只有便捷方法
    // `loginWithCredentials` 才存）；反腐层必须显式 saveToken，否则后续 API 无 Authorization。
    if (result case XbSuccess(:final data)) {
      try {
        if (!isActive()) return _stale<String>();
        if (revision == null) {
          return XbResult.failure(XbDomainError.unexpected('login', '认证服务未就绪'));
        }
        final saved = await _sdk.saveTokenIfSession(data, revision);
        if (saved == null) return _stale<String>();
        if (_operationEpoch != epoch || _isLoggingOut || !isActive()) {
          // 慢 save 已入队，退出未必能清其新 revision。只撤销本次保存，保留后来的 B。
          await _sdk.clearTokenIfSession(saved.revision);
          return _stale<String>();
        }
        if (_sdkRevision != saved.revision) return _stale<String>();
        if (establish != null) {
          // Retain the exact saved revision across client establishment. Token
          // text alone cannot identify ownership when a later login saves the
          // same credentials again.
          final bool established;
          try {
            established = await establish(data);
          } catch (_) {
            await _sdk.clearTokenIfSession(saved.revision);
            rethrow;
          }
          if (!established) {
            await _sdk.clearTokenIfSession(saved.revision);
            return _stale<String>();
          }
        }
      } catch (e, s) {
        SentryBootstrap.captureException(
          e,
          stackTrace: s,
          where: 'auth token save',
        );
        return XbResult.failure(
          XbDomainError.unexpected('login', '登录信息保存失败，请重试'),
        );
      }
    }
    return result;
  }

  @override
  Future<XbResult<bool>> register(
    String email,
    String password, {
    String? emailCode,
    String? inviteCode,
  }) async {
    // SdkResult 形态 + Property 1 异常防御。register 不返 token（F407），DD-9 由 UI 层二步调 login。
    return _guardSdkResult<bool, bool>(
      'register',
      () => _sdk.auth.registerResult(
        email.toLowerCase().trim(),
        password,
        emailCode: emailCode,
        inviteCode: inviteCode,
      ),
      (ok) => ok,
    );
  }

  @override
  Future<XbResult<bool>> sendEmailVerifyCode(String email) async {
    // SdkResult 形态 + Property 1。失败可能含 BusinessError(emailVerifyCodeRateLimit) 60s 限流（F359，HTTP 400）。
    return _guardSdkResult<bool, bool>(
      'sendEmailVerifyCode',
      () => _sdk.auth.sendEmailVerifyCodeResult(email.toLowerCase().trim()),
      (ok) => ok,
    );
  }

  @override
  Future<XbResult<bool>> forgotPassword(
    String email,
    String code,
    String newPassword,
  ) async {
    // throw 形态（SDK forgotPassword 无 Result 变体）。
    return _guard(
      'forgotPassword',
      () => _sdk.auth.forgotPassword(
        email.toLowerCase().trim(),
        code,
        newPassword,
      ),
    );
  }

  @override
  Future<XbResult<void>> logout() async {
    try {
      final snapshot = _sdk.authSession;
      String? owner;
      try {
        owner = userIdHashFromToken(await _sdk.getToken());
      } catch (e, s) {
        SentryBootstrap.captureException(
          e,
          stackTrace: s,
          where: 'logout owner',
        );
      }
      await endSession(
        ownerHash: owner,
        sdkRevision: snapshot.revision,
        expired: false,
        // Legacy logout reports whether the in-memory session ended. The
        // lifecycle path above also surfaces persistence failures to the UI.
        tolerateTokenFailure: true,
      );
      return XbResult.success(null);
    } catch (e, s) {
      SentryBootstrap.captureException(
        e,
        stackTrace: s,
        where: 'logout local cleanup',
      );
      return XbResult.failure(
        XbDomainError.unexpected('logout', '部分本地会话数据清理失败'),
      );
    }
  }

  @override
  Future<XbResult<List<String>>> getEmailSuffixes() async =>
      // form-a R5.6：取注册白名单后缀。throw 形态（getConfig 抛异常）→ _guard 归一。
      // 空列表 = 白名单禁用（F208 语义，UI 据此放开任意后缀输入）。
      _guard('getEmailSuffixes', () async {
        final cfg = await _sdk.config.getConfig();
        return cfg.emailWhitelistSuffix;
      });

  // Only the two complementary reads of one login may share a pending GET.
  // A second read from either side starts fresh, even before the first returns.
  _LoginRead? _loginRead;
  int _displayGeneration = 0;
  static final _subscriptionWrites = Expando<_SubscriptionWrites>();

  @override
  void Function() beginLoginRead() {
    final round = _loginRead = _LoginRead();
    return () {
      if (identical(round, _loginRead)) endLoginRead();
    };
  }

  @override
  void endLoginRead() {
    _loginRead?.pending = null;
    _loginRead = null;
  }

  Future<SubscriptionModel> _metadata(_LoginRead? round, {required bool profile}) {
    if (round == null || !identical(round, _loginRead)) {
      return _sdk.subscription.getSubscription();
    }
    final pending = round.pending;
    if (pending != null) {
      endLoginRead();
      if (round.profile != profile && round.endpoint == _sdk.baseUrl) return pending;
      return _sdk.subscription.getSubscription();
    }
    round.profile = profile;
    round.endpoint = _sdk.baseUrl;
    return round.pending = Future.sync(_sdk.subscription.getSubscription).whenComplete(() {
      if (identical(round, _loginRead)) endLoginRead();
    });
  }

  @override
  Future<XbResult<XbDomainSubscription>> getSubscription() => _subscription(display: false);

  @override
  Future<XbResult<XbDomainSubscription>> getDisplaySubscription() => _subscription(display: true);

  Future<XbResult<XbDomainSubscription>> _subscription({required bool display}) async {
    final writes = _subscriptionWrites[_sdk] ??= _SubscriptionWrites();
    final ticket = ++writes.issued;
    final generation = display ? ++_displayGeneration : null;
    final round = display ? _loginRead : null;
    final epoch = _operationEpoch;
    final revision = _sdkRevision;
    String? token;
    try {
      token = await _sdk.getToken();
    } catch (_) {
      // 缓存不可用不影响在线错误归一。
    }
    bool current() => _isCurrent(epoch, revision) &&
        (generation == null || generation == _displayGeneration);
    if (!current()) return _stale<XbDomainSubscription>();
    // 网络发起前捕获原归属，不能响应后读取新账号 Token。
    final result = await _guard('getSubscription', () async {
      final m = await _metadata(round, profile: true);
      return XbDomainSubscription(
        email: m.email ?? '',
        uuid: m.uuid ?? '',
        planName: m.planName,
        totalBytes: m.transferEnable ?? 0, // 字节（F408）
        usedBytes: (m.u ?? 0) + (m.d ?? 0), // R6.8 已用 = u + d（字节）
        expiredAt: m.expiredAt,
        nextResetAt: m.nextResetAt,
        resetDay: m.resetDay,
        planId: m.planId,
      );
    });
    if (!current()) {
      return _stale<XbDomainSubscription>(
        generation == null || generation == _displayGeneration ? result.errorOrNull : null,
      );
    }
    // R6 离线缓存 success 即写（决策 #11 / W4.4）：θ-8 守卫 logout 期间丢弃。
    // 缓存写失败绝不影响返回结果（Property 1 永不抛）—— 整体 try/catch 吞掉。
    if (result case XbSuccess(:final data)) {
      // Check at admission, not when disk I/O completes: SubscriptionCache
      // serializes accepted writes by owner and handles logout compensation.
      if (ticket < writes.accepted) return result;
      writes.accepted = ticket;
      Future<void> persist() async {
        try {
          await _subscriptionCache.write(
            data,
            token: token,
            isSessionCurrent: () => _isCurrent(epoch, revision),
          );
        } catch (_) {
          // Display cache failures must not turn a live response into an error.
        }
      }
      if (display) {
        unawaited(persist());
      } else {
        await persist();
      }
    }
    return current() ? result : _stale<XbDomainSubscription>();
  }

  @override
  Future<XbResult<String>> getSubscribeUrl() {
    final round = _loginRead;
    return _guard('getSubscribeUrl', () async {
      if (round == null || !identical(round, _loginRead)) {
        return _sdk.subscription.getSubscribeUrl();
      }
      return (await _metadata(round, profile: false)).subscribeUrl ?? '';
    });
  }

  @override
  Future<XbResult<XbCheckLogin>> checkLogin() async =>
      _guard('checkLogin', () async {
        final r = await _sdk.user.checkLogin();
        return XbCheckLogin(isLogin: r.isLogin);
      });

  @override
  Future<XbResult<List<PlanNodeItem>>> getPlanNodes(int planId) =>
      _guard('getPlanNodes', () => _sdk.plan.getPlanNodes(planId));

  @override
  Future<XbResult<List<PlanItem>>> getGuestCatalog() =>
      loadGuestCatalog(_sdk.baseUrl, _mapPlan, isApiCandidate: _isApiCandidate);

  @override
  Future<XbResult<List<PlanItem>>> getPlans() async =>
      _guard('getPlans', () async {
        final plans = await _sdk.plan.getPlans();
        return plans.map(_mapPlan).toList();
      });

  // The generic reader can infer success for a bare array, overwrite a
  // conflicting flag and drop pagination. None of those reads proves intent.
  Future<Object?> _readOrderEvidence(String path) async {
    final envelope = await _sdk.httpService.getRequest(
      path,
      extra: {
        '_preserve_envelope': true,
        if (path == '/api/v1/user/getSubscribe') '_skip_retry': true,
      },
    );
    final hasStatus = envelope.containsKey('status');
    final hasSuccess = envelope.containsKey('success');
    final data = envelope['data'];
    final total = envelope['total'];
    if ((!hasStatus && !hasSuccess) ||
        (hasStatus && envelope['status'] != 'success') ||
        (hasSuccess && envelope['success'] != true) ||
        _paginationMarkers.any(envelope.containsKey) ||
        (envelope.containsKey('total') &&
            (data is! List || total is! int || total != data.length))) {
      _unknownOrderResponse();
    }
    return data;
  }

  @override
  Future<XbResult<String?>> confirmOrder(
    ConfirmedOrderQuote quote, {
    required bool Function() isActive,
    required Future<bool> Function(ConfirmedOrderConflict) confirm,
    void Function(ConfirmedOrderStage stage)? onStage,
  }) async {
    final epoch = _operationEpoch;
    final revision = _sdkRevision;
    bool current() =>
        revision != null &&
        _isCurrent(epoch, revision) &&
        _sdk.authSession.state == AuthState.authenticated &&
        isActive();
    if (!current()) return const XbSuccess(null);
    final session = _orderSession(revision);
    if (!session.writes.add('orders')) {
      return const XbFailure(
        XbBusiness(BusinessErrorKind.generic, '订单正在处理，请勿重复提交。', null),
      );
    }
    try {
      final result = await _sdk.httpService.withRequestValidity(
        current,
        () => _decideConfirmedOrder(session, quote, current, confirm, onStage),
      );
      // The SDK captured page validity before the expiry listener changed
      // the page's client revision. Only recheck receipt ownership here.
      if (result.errorOrNull is XbUnauthorized && !_ownsExpiry(result.errorOrNull)) {
        return const XbSuccess(null);
      }
      return result;
    } finally {
      session.writes.remove('orders');
    }
  }

  @override
  Future<XbResult<String>> createOrder(
    int planId,
    XbPlanPeriod period, {
    String? couponCode,
  }) async =>
      // SDK createOrder 收 String（PlanPeriod.value，旧版 *_price 命名 F338）→ 返 tradeNo。
      _guard(
        'createOrder',
        () => _sdk.order.createOrder(
          planId,
          _toSdkPeriod(period).value,
          couponCode: couponCode,
        ),
      );

  @override
  Future<XbResult<ui.CheckoutOutcomeUi>> checkout(
    String tradeNo,
    String method,
  ) => _write(
    'checkout',
    () => _guardOnce('checkout', () async {
      final outcome = await _withKnownWriteRejection(
        () => _sdk.order.checkoutOrder(tradeNo, method),
      );
      final mapped = _mapCheckout(outcome);
      if (mapped is ui.CheckoutFailed) {
        throw EndpointException('结算响应无法确认', 200);
      }
      return mapped;
    }),
    tradeNo: tradeNo,
    preflight: () => _preflightOrderWrite(tradeNo, 'checkout'),
  );

  @override
  Future<XbResult<XbPagedList<OrderSummary>>> getOrders({
    int page = 1,
    int pageSize = 20,
    bool forceRefresh = false,
  }) async => _guard('getOrders', () async {
    final paged = await _sdk.order.getOrders(
      page: page,
      pageSize: pageSize,
      forceRefresh: forceRefresh,
    );
    return XbPagedList<OrderSummary>(
      items: paged.data
          .map(_mapOrderSummary)
          .toList(), // PaginatedList.data（第12轮）
      page: page,
      pageSize: pageSize,
      total: paged.total,
    );
  });

  @override
  Future<XbResult<OrderDetail?>> getOrder(String tradeNo) =>
      _guardOnce('getOrder', () => _verifiedOrderDetail(tradeNo));

  @override
  Future<XbResult<bool>> cancelOrder(String tradeNo) => _write(
    'cancelOrder',
    () => _guardOnce(
      'cancelOrder',
      () => _withKnownWriteRejection(() => _sdk.order.cancelOrder(tradeNo)),
    ),
    tradeNo: tradeNo,
    preflight: () => _preflightOrderWrite(tradeNo, 'cancelOrder'),
  );

  @override
  Future<XbResult<CouponInfo?>> checkCoupon(
    String code,
    int planId,
    XbPlanPeriod period,
  ) async =>
      // SDK checkCoupon 收 SDK PlanPeriod（非 String，第12轮非对称）。
      _guard('checkCoupon', () async {
        final m = await _sdk.order.checkCoupon(
          code,
          planId,
          _toSdkPeriod(period),
        );
        if (m == null) return null;
        // A case-insensitive panel may return the stored spelling. Use it for
        // both replacement validation and creation, never a different coupon.
        final canonical = m.code ?? code;
        if (canonical.toLowerCase() != code.toLowerCase()) return null;
        return CouponInfo(
          code: canonical,
          type: m.type ?? 0, // CouponModel.type int? → 兜底（第12轮）
          value: m.value ?? 0,
          endedAt: m.endedAt,
        );
      });

  @override
  Future<XbResult<List<PaymentMethodItem>>> getPaymentMethods() async =>
      // payment adapter 无参 getPaymentMethods（非 order.getPaymentMethods(tradeNo)，第12轮）。
      _guard('getPaymentMethods', () async {
        final methods = await _sdk.payment.getPaymentMethods();
        return methods.where((m) => m.isAvailable && m.id.trim().isNotEmpty).map(_mapPaymentMethod).toList();
      });

  @override
  Future<XbResult<IpMirrorConfigUi>> fetchMirrorList() async =>
      _guard('fetchMirrorList', () async {
        final cfg = await _sdk.ipMirror.fetchMirrorList();
        return IpMirrorConfigUi(
          enabled: cfg.enabled,
          urls: cfg.urls,
          throttle: cfg.throttle,
          fetchTimeout: cfg.fetchTimeout,
        );
      });

  @override
  void fireAllMirrors(List<String> urls) {
    // R7.13.bis fire-and-forget；Property 1 例外（void 不返结果）。
    try {
      _sdk.ipMirror.fireAllMirrors(urls);
    } catch (_) {
      // fire-and-forget：错误静默（全部不可达也不影响功能，用户 2026-05-27 锁定）。
    }
  }

  // ───────── 邀请返佣 + 分享好友（form-a 邀请功能）─────────

  @override
  Future<XbResult<int>> getCommissionRate() =>
      _guard('getInviteInfo', () async => (await _sdk.invite.getInviteInfo()).commissionRate);

  @override
  Future<XbResult<XbInviteInfo>> getInviteInfo() async {
    final pending = _pendingInviteRead;
    // Both reads must succeed before a separate refresh can settle a pending write.
    final result = await _guard('getInviteInfo', () async {
      final results = await Future.wait([
        _sdk.invite.getInviteInfo(),
        _sdk.user.getUserInfo(),
      ]);
      final info = results[0] as InviteInfoModel;
      final user = results[1] as UserModel;
      final active = info.codes.where((c) => c.isActive && c.code.trim().isNotEmpty);
      return XbInviteInfo(
        code: active.firstOrNull?.code,
        registeredCount: info.totalInvites,
        pendingYuan: info.pendingCommission / 100,
        totalYuan: info.totalCommission / 100,
        commissionRate: info.commissionRate,
        commissionBalanceYuan: user.commissionBalanceInYuan,
        accountBalanceYuan: user.balanceInYuan,
      );
    });
    if (pending != null && identical(pending, _pendingInviteRead) &&
        result.dataOrNull?.hasCode == true) {
      _pendingInviteRead = null;
    }
    return result;
  }

  @override
  Object get officialSiteContext {
    try {
      final http = _sdk.httpService;
      return (http, http.currentBaseUrl, http.endpointRevision, _operationEpoch, _sdkRevision);
    } on ConfigException {
      // Disposal may race the final frame. Never match a prior operation.
      return Object();
    }
  }

  @override
  Future<XbResult<Uri>> getOfficialSiteUrl({
    required bool quickLogin,
    required bool Function() isActive,
    Future<XbOfficialSite?> Function(List<XbOfficialSite>)? select,
  }) {
    final epoch = _operationEpoch;
    final revision = _sdkRevision;
    Object? panel;
    bool current() => isActive() && _isCurrent(epoch, revision) &&
        (panel == null || panel == officialSiteContext) &&
        (!quickLogin || _sdk.authSession.state == AuthState.authenticated);
    return _guard('getOfficialSiteUrl', () async {
      // Capture before the initial config GET. The same predicate also runs
      // in the SDK's final dispatch guard after asynchronous interceptors.
      panel = officialSiteContext;
      Uri? webUrl(String value) {
        final uri = Uri.tryParse(value.trim());
        return uri != null && uri.isScheme('https') && uri.host.isNotEmpty &&
            !uri.authority.contains('@') && !value.contains('\\') &&
            uri.port > 0 && uri.port <= 65535 ? uri : null;
      }
      Uri directory(Uri base) => base.replace(path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/');
      Uri? site;
      if (quickLogin || select == null) {
        site = webUrl((await _sdk.config.getConfig()).appUrl);
        if (!current()) throw RequestNotDispatchedException('官网配置已变化');
        if (site == null || site.hasQuery || site.hasFragment) {
          throw const _OfficialSiteFailure(OfficialSiteFailureReason.invalidConfig);
        }
      }
      if (!current()) throw RequestNotDispatchedException('登录状态已变化');
      Uri? target;
      if (select != null) {
        List<OfficialSiteModel> entries;
        try {
          entries = quickLogin
              ? await _sdk.shareLink.getLoginSites()
              : await _sdk.shareLink.getOfficialSites();
        } on Exception {
          entries = const [];
        }
        if (!current()) throw RequestNotDispatchedException('官网配置已变化');
        final seen = <Uri>{};
        final candidates = <XbOfficialSite>[
          for (final entry in entries)
            if ((!quickLogin || entry.base.isScheme('https')) && seen.add(directory(entry.base)))
              _officialSite(entry, base: directory(entry.base)),
        ];
        if (candidates.isEmpty) {
          site ??= webUrl((await _sdk.config.getConfig()).appUrl);
          if (!current()) throw RequestNotDispatchedException('官网配置已变化');
          if (site == null || site.hasQuery || site.hasFragment) {
            throw const _OfficialSiteFailure(OfficialSiteFailureReason.invalidConfig);
          }
          candidates.add(XbOfficialSite(region: XbSiteRegion.overseas, name: '默认官网', base: directory(site)));
        }
        final chosen = await select(List.unmodifiable(candidates));
        if (!current()) throw RequestNotDispatchedException('官网检测已结束');
        if (chosen == null) {
          throw const _OfficialSiteFailure(OfficialSiteFailureReason.noWinner);
        }
        if (!candidates.any((entry) => identical(entry, chosen))) {
          throw const _OfficialSiteFailure(OfficialSiteFailureReason.untrustedSelection);
        }
        target = chosen.base;
      }
      if (!quickLogin) return target ?? site!;
      if (!current()) throw RequestNotDispatchedException('登录状态已变化');
      final response = await _sdk.httpService.postRequest(
        '/api/v1/user/getQuickLoginUrl', {'redirect': 'dashboard'},
        extra: const {'_preserve_envelope': true},
      );
      if (!current()) throw RequestNotDispatchedException('登录状态已变化');
      if ((response.containsKey('success') && response['success'] != true) ||
          (response.containsKey('status') && response['status'] != 'success')) {
        throw const _OfficialSiteFailure(OfficialSiteFailureReason.envelope);
      }
      final raw = response['data'];
      if (raw is! String || raw.trim().isEmpty) {
        throw const _OfficialSiteFailure(OfficialSiteFailureReason.missingUrl);
      }
      final link = webUrl(raw);
      if (link == null) throw const _OfficialSiteFailure(OfficialSiteFailureReason.invalidUrl);
      if (link.origin != site!.origin) {
        throw const _OfficialSiteFailure(OfficialSiteFailureReason.originMismatch);
      }
      final route = Uri.tryParse(link.fragment);
      if (route == null || route.hasScheme || route.hasAuthority || route.path != '/login') {
        throw const _OfficialSiteFailure(OfficialSiteFailureReason.loginRoute);
      }
      try {
        if (route.queryParametersAll['verify']?.length != 1 ||
            (route.queryParameters['verify'] ?? '').trim().isEmpty) {
          throw const _OfficialSiteFailure(OfficialSiteFailureReason.verifyParameter);
        }
        if (route.queryParametersAll['redirect']?.length != 1 ||
            route.queryParameters['redirect'] != 'dashboard') {
          throw const _OfficialSiteFailure(OfficialSiteFailureReason.redirectParameter);
        }
      } on FormatException {
        throw const _OfficialSiteFailure(OfficialSiteFailureReason.invalidEncoding);
      }
      if (target == null) return link;
      // Only carry the two validated fields to this tap's trusted HTTPS winner.
      // Never use a URL from a redirect, the widget or the invitation cache.
      final fragment = Uri(path: '/login', queryParameters: {
        'verify': route.queryParameters['verify']!,
        'redirect': 'dashboard',
      });
      return target.replace(fragment: fragment.toString());
    }, isActive: current);
  }

  @override
  Future<XbResult<String>> generateInviteCode() async =>
      // throw 形态。SDK 两步（save + fetch）返回新邀请码 code 字符串。
      _guard('generateInviteCode', () => _sdk.invite.generateInviteCode());

  @override
  Future<XbResult<List<XbCommissionRecord>>> getCommissionRecords({
    int page = 1,
    int pageSize = 20,
  }) async => _guard('getCommissionRecords', () async {
    final rows = await _commissionPage(page: page, pageSize: pageSize);
    return rows.map((row) {
      final detail = CommissionDetailModel.fromJson(row);
      return XbCommissionRecord(
        id: detail.id,
        amountCents: detail.getAmount,
        createdAt: detail.createdAt,
      );
    }).toList();
  });

  // Panel amounts are integer cents, sometimes transported as decimal digits.
  // Never truncate fractional values or interpret hexadecimal strings as IDs.
  static int? _panelInteger(Object? raw) {
    final value = raw is num && raw.isFinite && raw == raw.truncateToDouble()
        ? raw.toInt()
        : raw is String && RegExp(r'^\d+$').hasMatch(raw) ? int.tryParse(raw) : null;
    return value != null && value >= 0 && value <= maxCommissionInteger ? value : null;
  }

  // The generic reader derives success from status and can hide a conflicting
  // success flag. These reads authorize a withdrawal; verify both wire flags.
  static const _commissionEnvelope = {'_preserve_envelope': true};

  static bool _validCommissionEnvelope(Map<Object?, Object?> envelope) =>
      (!envelope.containsKey('status') || envelope['status'] == 'success') &&
      (!envelope.containsKey('success') || envelope['success'] == true);

  @override
  Future<XbResult<int>> getWithdrawalBalanceCents() => _guard('getWithdrawalBalanceCents', () async {
    final response = await _sdk.httpService.getRequest(
      '/api/v1/user/info',
      extra: _commissionEnvelope,
    );
    final data = response.containsKey('data') ||
            response.containsKey('status') || response.containsKey('success')
        ? response['data']
        : response;
    final raw = data is Map ? data['commission_balance'] : null;
    final cents = _panelInteger(raw);
    if (!_validCommissionEnvelope(response) || cents == null) {
      throw const FormatException('可用佣金响应无效');
    }
    return cents;
  });

  @override
  Future<XbResult<int>> getWithdrawalRecordCount() => _guard('getWithdrawalRecordCount', () async {
    final rows = await _commissionPage(page: 1, pageSize: withdrawMinimumPaidRecords);
    return rows.length;
  });

  // Validate before SDK DTO conversion can truncate fractions or fold missing
  // data into an empty page. Only the ledger needs the remaining DTO fields.
  Future<List<Map<String, dynamic>>> _commissionPage({
    required int page,
    required int pageSize,
  }) async {
    if (page < 1 || pageSize < 1) throw ParameterException('返佣记录分页参数无效');
    final response = await _sdk.httpService.getRequest(
      '/api/v1/user/invite/details?current=$page&page_size=$pageSize',
      extra: _commissionEnvelope,
    );
    final data = response['data'];
    final rows = data is Map ? data['data'] : data;
    if (!_validCommissionEnvelope(response) ||
        (data is Map && !_validCommissionEnvelope(data)) ||
        rows is! List || rows.length > pageSize) {
      throw const FormatException('返佣记录分页响应无效');
    }
    int? total;
    for (final envelope in [response, if (data is Map) data]) {
      if (!envelope.containsKey('total')) continue;
      final value = envelope['total'];
      if (value is! int || value < 0 || value > maxCommissionInteger ||
          (total != null && value != total)) {
        throw const FormatException('返佣记录总数无效');
      }
      total = value;
    }
    if (total != null) {
      final remaining = page - 1 > total ~/ pageSize ? 0 : total - (page - 1) * pageSize;
      if (rows.length != remaining.clamp(0, pageSize)) {
        throw const FormatException('返佣记录分页响应无效');
      }
    }
    final tally = CommissionPageTally();
    final verified = <Map<String, dynamic>>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic>) throw const FormatException('返佣记录格式无效');
      final id = _panelInteger(row['id']);
      final cents = _panelInteger(row['get_amount']);
      if (id == null || cents == null || !tally.add(id, cents)) {
        throw const FormatException('返佣记录标识或发放金额无效');
      }
      verified.add({...row, 'id': id, 'get_amount': cents});
    }
    return verified;
  }

  @override
  Future<XbResult<bool>> withdrawCommission({
    required String method,
    required String account,
  }) async =>
      // throw 形态。后端整笔提现工单制；门槛 / 收款方式白名单校验在后端（失败 → BusinessError）。
      _guard(
        'withdrawCommission',
        () => _sdk.invite.withdrawCommission(method: method, account: account),
      );

  @override
  Future<XbResult<bool>> transferCommissionToBalance(double yuan) async {
    final cents = yuan.isFinite ? parseYuanCents(yuan.toString()) : null;
    if (cents == null) {
      return const XbFailure(
        XbBusiness(BusinessErrorKind.generic, '请输入有效的划转金额，最多两位小数', null),
      );
    }
    return _guard(
      'transferCommissionToBalance',
      () => _sdk.invite.transferCommissionToBalance(cents.toDouble()),
    );
  }

  @override
  Future<XbResult<List<String>>> getWithdrawMethods() async =>
      // throw 形态。后端 /api/v1/user/comm/config 的收款方式白名单；失败 → UI 回退本地默认。
      _guard('getWithdrawMethods', () => _sdk.invite.getWithdrawMethods());

  static XbOfficialSite _officialSite(OfficialSiteModel site, {Uri? base}) => XbOfficialSite(
    region: switch (site.region) {
      OfficialSiteRegion.china => XbSiteRegion.china,
      OfficialSiteRegion.hongKong => XbSiteRegion.hongKong,
      OfficialSiteRegion.overseas => XbSiteRegion.overseas,
    },
    name: site.name,
    base: base ?? site.base,
  );

  @override
  Future<XbResult<List<XbOfficialSite>>> getOfficialSites({required bool Function() isActive}) =>
      _guard('getOfficialSites', () async {
        final sites = await _sdk.shareLink.getOfficialSites();
        return sites.map(_officialSite).toList(growable: false);
      }, isActive: isActive);

  @override
  Future<XbResult<XbShareLink>> getShareLink() async =>
      // throw 形态。免登录 guest 接口；关闭/未配置时 SDK 返 enabled=false 的 model（不抛）。
      _guard('getShareLink', () async {
        final m = await _sdk.shareLink.getShareLink();
        return XbShareLink(
          enabled: m.enabled,
          primaryUrl: m.primaryUrl,
          backupUrl: m.backupUrl,
        );
      });

  @override
  Future<XbResult<List<XbTutorial>>> getTutorials() => _getTutorials();

  @override
  Future<XbResult<List<XbTutorial>>> getTutorialsForRequest({
    required bool Function() isActive,
  }) => _getTutorials(isActive: isActive);

  Future<XbResult<List<XbTutorial>>> _getTutorials({
    bool Function()? isActive,
  }) =>
      // KnowledgeList 只拉目录；只收录两种精确分类，不回退到含正文的旧列表。
      _guard('getTutorials', () async {
        final items = await _sdk.knowledgeList.getKnowledgeList();
        return [
          for (final it in items)
            if (it.category == _kTutorialCategory || it.category == _ipTutorialCategory)
              XbTutorial(
                requiresIpPlan: it.category == _ipTutorialCategory,
                id: it.id,
                title: it.title,
                updatedAt: _epochToDate(it.updatedAt),
              ),
        ];
      }, isActive: isActive);

  @override
  Future<XbResult<XbTutorialDetail>> getTutorialDetail(int id) =>
      _getTutorialDetail(id);

  @override
  Future<XbResult<XbTutorialDetail>> getTutorialDetailForRequest(
    int id, {
    required bool Function() isActive,
  }) => _getTutorialDetail(id, isActive: isActive);

  Future<XbResult<XbTutorialDetail>> _getTutorialDetail(
    int id, {
    bool Function()? isActive,
  }) => _guard('getTutorialDetail', () async {
    var active = true;
    try {
      return await _withValidity(() => active, () async {
        final baseFuture = _readTutorialResourceBase();
        final a = await _sdk.knowledge.getKnowledgeDetail(id);
        return XbTutorialDetail(
          requiresIpPlan: a.category == _ipTutorialCategory,
          id: a.id,
          title: a.title,
          body: a.body,
          resourceBase: await baseFuture,
          updatedAt: _epochToDate(a.updatedAt),
        );
      });
    } finally {
      // A failed article must not leave its auxiliary recovery round alive.
      active = false;
    }
  }, isActive: isActive);

  @override
  Future<XbResult<List<XbNotice>>> getNotices() =>
      // 后端 /user/notice/fetch 固定返 ≤5 条；过滤 show==true（领域组装，§2.2）。
      _guard('getNotices', () async {
        final list = await _sdk.notice.getNoticesPaged(current: 1);
        return [
          for (final n in list)
            if (n.show)
              XbNotice(
                id: n.id,
                title: n.title,
                content: n.content,
                createdAt: _epochToDate(n.createdAt),
                updatedAt: n.updatedAt,
              ),
        ];
      });

  @override
  Future<String> currentUserIdHash() async {
    // 不向 UI 暴露原始 token：在反腐层内取 token → 派生 hash（公告已读本地存储 key 用）。
    try {
      return userIdHashFromToken(await _sdk.getToken());
    } catch (_) {
      return 'anon'; // storage 异常兜底（Property 1 永不抛）。
    }
  }

  // ───────── W7 SDK model → 领域模型映射 ─────────

  /// XbPlanPeriod → SDK PlanPeriod（值序一一对应：monthly..resetTraffic）。
  PlanPeriod _toSdkPeriod(XbPlanPeriod p) => PlanPeriod.values[p.index];

  /// SDK PlanPeriod → XbPlanPeriod。
  XbPlanPeriod _toXbPeriod(PlanPeriod p) => XbPlanPeriod.values[p.index];

  /// 后端 Unix 秒时间戳 → DateTime（本地时区）。0 / 缺失 → 取当前时间兜底。
  DateTime _epochToDate(int epochSeconds) => epochSeconds > 0
      ? DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000)
      : DateTime.now();

  double? _centsToYuan(double? cents) => cents == null ? null : cents / 100;

  PlanItem _mapPlan(PlanModel m) {
    final prices = <PricePlan>[];
    for (final sdkPeriod in PlanPeriod.values) {
      final yuan = m.priceForPeriod(sdkPeriod);
      if (yuan != null &&
          orderQuoteCents(yuan) != null &&
          (yuan > 0 || sdkPeriod == PlanPeriod.resetTraffic)) {
        prices.add(PricePlan(period: _toXbPeriod(sdkPeriod), amountYuan: yuan));
      }
    }
    return PlanItem(
      id: m.id,
      name: m.name,
      description: m.content,
      renewable: m.renew,
      transferEnableGb: m.transferEnable.toInt(), // 第12轮：transfer_enable 单位 GB
      prices: prices,
    );
  }

  OrderSummary _mapOrderSummary(OrderModel m) => OrderSummary(
    tradeNo: m.tradeNo ?? '',
    planName: m.orderPlan?.name,
    period: switch (PlanPeriod.fromValue(m.period)) {
      final period? => _toXbPeriod(period),
      null => null,
    },
    totalAmountYuan: m.totalAmountInYuan,
    status: _mapOrderStatus(OrderStatus.fromRaw(m.status)),
    createdAt: m.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
  );

  XbOrderStatus? _mapOrderStatus(OrderStatus? s) => switch (s) {
    OrderStatus.pending => XbOrderStatus.pending,
    OrderStatus.processing => XbOrderStatus.processing,
    OrderStatus.cancelled => XbOrderStatus.cancelled,
    OrderStatus.completed => XbOrderStatus.completed,
    OrderStatus.discounted => XbOrderStatus.discounted,
    null => null,
  };

  PaymentMethodItem _mapPaymentMethod(PaymentMethodModel m) {
    bool isNetworkUrl(Uri url) =>
        (url.isScheme('https') || url.isScheme('http')) &&
        url.host.isNotEmpty &&
        !url.authority.contains('@') &&
        (!url.hasPort || (url.port > 0 && url.port <= 65535));

    String? iconUrl() {
      final raw = m.icon?.trim();
      if (raw == null ||
          raw.isEmpty ||
          RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(raw) ||
          RegExp(r'^\w+://[^/?#]*@').hasMatch(raw)) {
        return null;
      }
      final icon = Uri.tryParse(raw);
      if (icon == null) return null;
      if (icon.hasScheme) return isNetworkUrl(icon) ? icon.toString() : null;
      if (icon.hasAuthority ||
          icon.path.isEmpty ||
          icon.path == '/' ||
          icon.pathSegments.any(
            (segment) =>
                segment.contains('/') ||
                segment.contains('\\') ||
                RegExp(r'%[0-9a-fA-F]{2}').hasMatch(segment),
          )) {
        return null;
      }

      final base = Uri.tryParse(_sdk.baseUrl ?? '');
      if (base == null || !isNetworkUrl(base)) return null;
      final prefix = base.path.endsWith('/') ? base.path : '${base.path}/';
      final directory = Uri(
        scheme: base.scheme,
        host: base.host,
        port: base.hasPort ? base.port : null,
        path: prefix,
      );
      // A leading slash from the panel is still relative to the branded API
      // directory, unless the reference already includes that directory.
      final relative = raw.startsWith('/') && !icon.path.startsWith(prefix)
          ? raw.substring(1)
          : raw;
      final resolved = directory.resolve(relative);
      return resolved.origin == directory.origin &&
              resolved.path.startsWith(prefix) &&
              !resolved.pathSegments.any((part) => part == '.' || part == '..')
          ? resolved.toString()
          : null;
    }

    String? icon;
    try {
      icon = iconUrl();
    } on FormatException {
      // Invalid optional artwork must not fail the payment-method response.
    }
    return PaymentMethodItem(
      id: m.id,
      name: m.name,
      icon: icon,
      paymentMethod: m.paymentMethod,
      feeFixedYuan: _centsToYuan(m.handlingFeeFixed), // cents/100（第12轮）
      feePercent: m.handlingFeePercent, // 百分比原值
    );
  }

  /// 两种面板链接都交给外部支付入口；旧通道的非链接数据不能直接打开。
  ui.CheckoutOutcomeUi _mapCheckout(CheckoutOutcome o) => switch (o) {
    CheckoutRedirect(:final url) => ui.CheckoutRedirect(url),
    CheckoutQrCode(:final qrCodeUrl) => ui.CheckoutRedirect(qrCodeUrl),
    CheckoutPaid() => const ui.CheckoutPaid(),
    CheckoutCanceled(:final message) => ui.CheckoutCanceled(message),
    CheckoutFailed(:final message) => ui.CheckoutFailed(message),
  };
}
