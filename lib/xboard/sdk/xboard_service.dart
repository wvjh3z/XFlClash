/// 客户端反腐层抽象接口（conventions §2.1 / DD-3）。
///
/// **What**：UI / Provider 唯一依赖的 Xboard 操作面，屏蔽 SDK 类型与双返回形态。
/// **Why**：SDK 重构 / 换实现 / 加加密层都不动 UI 一行（conventions §2.1）。
/// **How**：业务适配集中在 `xboard_service_impl.dart`；基础设施的公共类型使用限定导入。
///
/// **18 个领域方法**（概念区分：SDK 是 11 个 adapter getter，本接口在其上聚合 18 个领域方法）：
/// 5 认证 + 3 账号订阅 + 7 套餐订单 + 1 支付 + 2 IpMirror。全部返 `Future<XbResult<T>>`
/// （DD-3 双形态归一），唯一例外 `fireAllMirrors` 返 void（fire-and-forget，Property 1 例外）。
library;

import '../models/checkout_outcome_ui.dart';
import '../models/confirmed_order.dart';
import '../models/order_summary.dart';
import '../models/plan_item.dart';
import '../models/xb_domain_subscription.dart';
import '../models/xb_domain_types.dart';
import '../models/xb_invite.dart';
import '../models/xb_notice.dart';
import '../models/xb_result.dart';
import '../models/xb_tutorial.dart';

/// Optional display-only operations. Transactional reads never join these.
abstract interface class XboardDisplayReads {
  void Function() beginLoginRead();
  void endLoginRead();
  Future<XbResult<XbDomainSubscription>> getDisplaySubscription();
  Future<XbResult<int>> getCommissionRate();
}

/// 会话结束所需的本地生命周期能力，独立于面板业务接口。
/// 归属和 SDK revision 必须在清 Token 前捕获，旧会话不能清理新会话。
abstract interface class XboardSessionLifecycle {
  void invalidateSessionRequests();

  Future<void> endSession({
    required String? ownerHash,
    required int? sdkRevision,
    required bool expired,
  });
}

/// 可按单次教程请求有效性门控恢复动作；不扩展旧 XboardService 的实现要求。
abstract interface class XboardTutorialRequestControl {
  Future<XbResult<XbTutorialDetail>> getTutorialDetailForRequest(
    int id, {
    required bool Function() isActive,
  });

  Future<XbResult<List<XbTutorial>>> getTutorialsForRequest({
    required bool Function() isActive,
  });
}

/// Optional request scope for invite-page reads and automatic creation.
abstract interface class XboardInviteRequestControl {
  Future<T> withInviteRequestValidity<T>(
    bool Function() isActive,
    Future<T> Function() body,
  );
}

/// Interactive login validity extends through credential persistence, without
/// requiring legacy service implementations to support request-scoped login.
abstract interface class XboardAuthenticationRequestControl {
  Future<XbResult<String>> loginForRequest(
    String email,
    String password, {
    required bool Function() isActive,
    Future<bool> Function(String token)? establish,
  });
}

/// Authoritative order preflight and confirmation. Never falls back to the
/// presentation list or to an unconditional save on older implementations.
abstract interface class XboardConfirmedOrderControl {
  Future<XbResult<String?>> confirmOrder(
    ConfirmedOrderQuote quote, {
    required bool Function() isActive,
    required Future<bool> Function(ConfirmedOrderConflict) confirm,
  });
}

/// Optional phase reporting; existing order-control implementations keep the
/// original contract. Stages are descriptive and never authorize an action.
abstract interface class XboardProgressOrderControl implements XboardConfirmedOrderControl {
  @override
  Future<XbResult<String?>> confirmOrder(
    ConfirmedOrderQuote quote, {
    required bool Function() isActive,
    required Future<bool> Function(ConfirmedOrderConflict) confirm,
    void Function(ConfirmedOrderStage stage)? onStage,
  });
}

/// 反腐层抽象：UI / providers 与 SDK 之间的唯一桥梁。
abstract interface class XboardService {
  // ───────── 认证（R1/R2/R3/R4，5 方法）─────────

  /// 登录 → 返鉴权 token（F406：auth_data 优先）。
  Future<XbResult<String>> login(String email, String password);

  /// 注册 → 返是否成功（SDK register 不返 token，DD-9 后续二步 login）。
  Future<XbResult<bool>> register(
    String email,
    String password, {
    String? emailCode,
    String? inviteCode,
  });

  /// 发送邮箱验证码。
  Future<XbResult<bool>> sendEmailVerifyCode(String email);

  /// 忘记密码（验证码 + 新密码重置）。
  Future<XbResult<bool>> forgotPassword(
    String email,
    String code,
    String newPassword,
  );

  /// 退出本地登录会话；Xboard 当前无服务端 logout 端点。
  Future<XbResult<void>> logout();

  // ───────── 站点配置（form-a R5.6，1 方法）─────────

  /// 邮箱注册白名单后缀（form-a 注册/忘记密码 sheet 用，R5.6 / 决策 10）。
  ///
  /// 内部调 SDK `ConfigApi.getConfig().emailWhitelistSuffix`。**仅 v2.0（formA）启用**：
  /// 形态 B 的 F240「v0.1 SHALL NOT 调 getConfig」约束在 v2.0 已解除（站点配置仍优先走
  /// Bootstrap JSON，本入口仅为 form-a 注册流程取白名单后缀）。
  /// 返回空列表 = 白名单禁用（任意后缀可注册，F208 语义）。
  Future<XbResult<List<String>>> getEmailSuffixes();

  // ───────── 账号 / 订阅（R6/R7，3 方法）─────────

  /// 拉账号订阅信息（/getSubscribe 单端点，D27）。
  Future<XbResult<XbDomainSubscription>> getSubscription();

  /// 拉完整订阅 URL（含订阅 token，F406）。
  Future<XbResult<String>> getSubscribeUrl();

  /// IpAuth 兜底登录态检查（R7.4，_skip_retry + 5s）。
  Future<XbResult<XbCheckLogin>> checkLogin();

  // ───────── 套餐 / 订单 / 支付（R8/R9，7 方法）─────────

  /// 套餐列表。
  Future<XbResult<List<PlanItem>>> getPlans();

  /// Anonymous display-only nodes for the selected catalog plan.
  Future<XbResult<List<PlanNodeItem>>> getPlanNodes(int planId);

  /// 创建订单 → 返 tradeNo（反腐层把 XbPlanPeriod→String 传 SDK）。
  Future<XbResult<String>> createOrder(
    int planId,
    XbPlanPeriod period, {
    String? couponCode,
  });

  /// 结算 → 外部跳转、已支付、取消或失败（零金额 method=''）。
  Future<XbResult<CheckoutOutcomeUi>> checkout(String tradeNo, String method);

  /// 订单列表（SDK PaginatedList.data → items，第 12 轮）。
  /// [forceRefresh] true 绕过 SDK 客户端缓存强制重拉（取消/支付后刷新待支付状态用）。
  Future<XbResult<XbPagedList<OrderSummary>>> getOrders({
    int page = 1,
    int pageSize = 20,
    bool forceRefresh = false,
  });

  /// 订单详情。已知订单号、状态与金额是显示和写入的前置，不走列表的展示兜底。
  Future<XbResult<OrderDetail?>> getOrder(String tradeNo);

  /// 取消订单。
  Future<XbResult<bool>> cancelOrder(String tradeNo);

  /// 校验优惠券（必传 period，F360）。
  Future<XbResult<CouponInfo?>> checkCoupon(
    String code,
    int planId,
    XbPlanPeriod period,
  );

  /// 支付方式列表（SDK payment.getPaymentMethods 无参，含 handlingFee*）。
  Future<XbResult<List<PaymentMethodItem>>> getPaymentMethods();

  // ───────── IpMirror 异步预热（R7.13.bis / F386，2 方法）─────────

  /// 拉镜像配置。
  Future<XbResult<IpMirrorConfigUi>> fetchMirrorList();

  /// 多出口预热 fire-and-forget（不返结果，Property 1 例外）。
  void fireAllMirrors(List<String> urls);

  // ───────── 邀请返佣 + 分享好友（form-a 邀请功能）─────────

  /// 拉邀请返佣汇总（合并 SDK invite 统计 + user 余额，cents→yuan 换算）。
  Future<XbResult<XbInviteInfo>> getInviteInfo();

  /// Opaque identity for one panel and session, including browser handoff.
  Object get officialSiteContext;

  /// Resolve the public site, or mint a fresh browser login link for this tap.
  Future<XbResult<Uri>> getOfficialSiteUrl({
    required bool quickLogin,
    required bool Function() isActive,
    Future<XbOfficialSite?> Function(List<XbOfficialSite>)? select,
  });

  /// 生成邀请码（无码时 UI 进页面自动调）→ 返新邀请码字符串。
  Future<XbResult<String>> generateInviteCode();

  /// 拉返佣记录（分页；只含已发放成功流水）。
  Future<XbResult<List<XbCommissionRecord>>> getCommissionRecords({
    int page = 1,
    int pageSize = 20,
  });

  /// 已发放返佣首批记录数，上限为提现所需条数。失败与成功空页分开。
  Future<XbResult<int>> getWithdrawalRecordCount();

  /// 本次用户信息响应中明确返回的可用佣金（分），不以默认零值代替缺失字段。
  Future<XbResult<int>> getWithdrawalBalanceCents();

  /// 佣金提现（整笔；后端工单制，门槛 + 收款方式校验在后端）。
  Future<XbResult<bool>> withdrawCommission({
    required String method,
    required String account,
  });

  /// 佣金划转到账户余额（[yuan] 元，反腐层 *100 转 cents 传 SDK）。
  Future<XbResult<bool>> transferCommissionToBalance(double yuan);

  /// 提现收款方式白名单（后端 `/api/v1/user/comm/config`；提现弹窗下拉项来源）。
  /// 失败 / 空 → UI 回退本地默认白名单。
  Future<XbResult<List<String>>> getWithdrawMethods();

  /// 拉分享落地页地址（免登录；ShareLink 插件，主/备地址）。
  Future<XbResult<XbShareLink>> getShareLink();

  /// OfficialSiteList public bases, without account-specific data.
  Future<XbResult<List<XbOfficialSite>>> getOfficialSites({required bool Function() isActive});

  /// 使用教程列表（后端知识库「官方客户端」分类；需登录）。
  /// 失败 → XbFailure；空分类 → 成功返回空列表。
  Future<XbResult<List<XbTutorial>>> getTutorials();

  /// 单篇使用教程详情（含正文；需登录）。
  Future<XbResult<XbTutorialDetail>> getTutorialDetail(int id);

  // ───────── 公告（form-a 首页公告，需登录）─────────

  /// 站内公告列表（后端 `/user/notice/fetch`，固定返 ≤5 条，已过滤 `show==true`）。
  /// 失败 → XbFailure；无公告 → 成功返回空列表。
  Future<XbResult<List<XbNotice>>> getNotices();

  /// 当前登录用户的 userIdHash（公告已读状态本地存储 key 用；不暴露原始 token）。
  /// 未登录 / 无 token → `'anon'`。
  Future<String> currentUserIdHash();
}
