/// 形态 A 我的 Tab（spec `xboard-form-a-ui-revamp` / W4.3·W4.4·W4.5 / R6.1-R6.11）。
///
/// 组装：账号卡（W4.3，复用形态 B `userProfileProvider`，F14 先 gate authState）
/// 分流（W4.4，R6.4-R6.6）（流量预警入口已移至首页）+ 设置入口（W4.5，经
/// `XbNativePageAdapter` push 原生 ToolsView，R6.8）+ 退出登录（◇ 复用形态 B logout 编排，R6.11）。
///
/// **复用边界**：账户/套餐/订单/支付/登出全链路 = ◇ **复用形态 B `lib/xboard/`**（自有代码，
/// 不经 adapter，无风险②）；仅设置入口（原生 ToolsView）= ◆ 经 `XbNativePageAdapter`。
library;

import 'dart:async';
import 'dart:io' show Platform;
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/services/crisp_navigation.dart';
import 'package:fl_clash/xboard/widgets/crisp_recovery_dialog.dart';
import 'package:fl_clash/xboard/widgets/xb_network_read_recovery.dart';

import 'package:fl_clash/xboard/widgets/xb_emoji_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/models/xb_result.dart';
import '../../../providers/network_recovery_provider.dart';
import '../../../providers/exit_ip_provider.dart' show supportExitIpProvider;
import '../../../providers/xboard_connectivity_provider.dart';
import 'package:fl_clash/xboard/pages/invite_commission_page.dart';
import 'package:fl_clash/xboard/pages/legal_pages.dart' show PrivacyPage, TermsPage;
import 'package:fl_clash/xboard/pages/order_list_page.dart';
import 'package:fl_clash/xboard/pages/share_friend_page.dart';
import 'package:fl_clash/xboard/pages/tutorial_list_page.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/subscription_expiry.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/crisp_support_service.dart';
import 'package:fl_clash/xboard/widgets/xb_submit_guard.dart';
import 'package:fl_clash/xboard/services/xb_update_service.dart';
import 'package:fl_clash/xboard/util/app_version.dart';
import 'package:fl_clash/xboard/util/format.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart';
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbSecondaryAction, XbGradientAction, XbIconBadge;
import 'package:fl_clash/xboard/widgets/xb_plan_notice_card.dart';
import 'package:fl_clash/xboard/widgets/xb_feedback.dart'
    show xbConfirm, xbBrandColor, xbToast, xbRefreshSuccess, xbRefreshFailure;
import 'package:fl_clash/xboard/providers/account_refresh.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart'
    show xbDialogRoute, xbPush, xbShowDialog, XbTokens;
import 'package:fl_clash/xboard/pages/xb_about_page.dart';
import '../../adapters/xb_layout_adapter.dart';
import '../../widgets/xb_content_header.dart';
import '../../widgets/xb_login_progress.dart';
import '../../../sdk/xboard_service.dart' show XboardDisplayReads;
import '../../widgets/xb_responsive.dart';
import '../../widgets/xb_tab_refresh_indicator.dart';
import 'official_site_dialog.dart';
import 'xb_settings_page.dart';

/// 账号卡用量达到此比例时强调进度；提醒与重置入口位于首页。
const _resetThreshold = 0.90;

// 我的只读取返佣比例。自动生成邀请码仍由邀请返佣详情页负责。
final _rebateRateProvider = FutureProvider.autoDispose<int?>((ref) async {
  if (ref.watch(authStateProvider) != AuthState.authenticated) return null;
  final recovery = retryReadOnRecovery(ref);
  final service = ref.watch(xboardServiceProvider);
  if (service is XboardDisplayReads) {
    final result = await (service as XboardDisplayReads).getCommissionRate();
    if (result case XbFailure(:final error)) recovery(error);
    return result.dataOrNull;
  }
  final result = await service.getInviteInfo();
  if (result case XbFailure(:final error)) recovery(error);
  return result.dataOrNull?.commissionRate;
}, retry: (_, _) => null);

/// 「我的」双栏布局：可用宽 ≥ [XbBreakpoints.desktop] 才双栏（策略见 xb_responsive）。

// Only retain the current session/profile's draft while the account tab needs it.
final _supportDraftProvider = Provider.autoDispose.family<CrispSupportDraft, (int, XbDomainSubscription?)>(
  (_, owner) => CrispSupportService.prepare(owner.$2),
);

/// 我的 Tab。
class MineTab extends ConsumerStatefulWidget {
  const MineTab({super.key, this.onTapLogin, this.active = true, this.now});

  /// 游客点击登录（shell 注入，W5 接线）。
  final VoidCallback? onTapLogin;

  /// 当前是否为可见 Tab（shell 注入 `_tabIndex==2`）：变可见时账号卡播放流量填充动画。
  /// 默认 true（标准/golden 直接渲染场景照常播放并 settle 到终值）。
  final bool active;

  /// 测试注入的固定「当前时刻」（透传给账号卡算到期/重置剩余，保证 golden 不随真实日期漂移）。
  /// 生产为 null，按侧栏共用的到期时钟更新。
  final DateTime? now;

  @override
  ConsumerState<MineTab> createState() => _MineTabState();
}

class _MineTabState extends ConsumerState<MineTab> {
  /// 按钮与下拉共用刷新中状态和 60 秒冷却。
  bool _retrying = false;
  bool _visited = false;

  bool _skeletonLoading(AsyncValue<XbDomainSubscription> profile) =>
      profile.isLoading && !profile.hasValue;

  bool get _accountBusy =>
      ref.read(accountRefreshBusyProvider) || ref.read(userProfileProvider).isLoading;

  // xbRefreshSuccess/Failure check the tab route. A root dialog covers its
  // enclosing shell while the nested navigator still considers the tab current.
  bool get _canShowRefreshFeedback =>
      widget.active && ModalRoute.of(Navigator.of(context).context)?.isCurrent != false;

  Future<void> _retryAccount() => _reload(retry: true);

  Future<void> _onRefresh() => _reload(retry: false);
  Future<void> _reload({required bool retry}) async {
    if (ref.read(authStateProvider) != AuthState.authenticated || _accountBusy) {
      return;
    }
    if (ref.read(interfaceUnavailableProvider)) {
      xbRefreshFailure(context, '未检测到网络连接，请连接网络后重试');
      return;
    }
    if (!retry && ref.read(accountCooldownProvider) > 0) {
      xbToast(context, '信息刚刷新过，请稍后再试');
      return;
    }
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    final release = ref.read(accountRefreshBusyProvider.notifier).acquire();
    if (release == null) return;
    if (retry) setState(() => _retrying = true);
    try {
      ref.invalidate(userProfileProvider);
      await Future.wait<void>([
        ref.read(userProfileProvider.future).then((_) {}),
        if (!retry) _checkAppUpdate(),
      ]);
      if (mounted && ref.read(authStateProvider.notifier).sessionRevision == revision) {
        if (!retry) {
          ref.invalidate(_rebateRateProvider);
          ref.read(accountCooldownProvider.notifier).start();
        }
        if (_canShowRefreshFeedback) xbRefreshSuccess(context, '个人信息已安全更新');
      }
    } catch (_) {
      if (mounted && _canShowRefreshFeedback &&
          ref.read(authStateProvider.notifier).sessionRevision == revision &&
          ref.read(authStateProvider) == AuthState.authenticated && ref.read(userProfileProvider).hasError) {
        xbRefreshFailure(context, '个人信息刷新失败，请稍后重试');
      }
    } finally {
      release();
      if (retry && mounted && ref.read(authStateProvider.notifier).sessionRevision == revision) {
        setState(() => _retrying = false);
      }
    }
  }

  /// 检查应用更新（刷新信息附带）：带 failover，检测到更新写入 provider（点亮徽章 + shell 弹窗）。
  Future<void> _checkAppUpdate() async {
    final sdk = ref.read(xboardSdkProvider);
    if (sdk == null) return;
    final race = ref.read(injectedRaceControllerProvider);
    final result = await XbUpdateService.check(sdk, endpoints: race);
    if (!mounted) return;
    if (result is UpdateAvailable) {
      ref.read(availableUpdateProvider.notifier).set(result.info);
    } else if (result is UpdateNotAvailable) {
      ref.read(availableUpdateProvider.notifier).clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AuthState>(authStateProvider, (previous, next) {
      if (previous != next) {
        setState(() {
          _retrying = false;
          _visited = false;
        });
      }
    });
    final isGuest = ref.watch(authStateProvider) != AuthState.authenticated;
    if (widget.active && !isGuest) _visited = true;
    final rebateRate = _visited && !isGuest
        ? ref.watch(_rebateRateProvider).asData?.value
        : null;
    final profile = isGuest ? null : ref.watch(userProfileProvider);
    // This may be the first tab opened after login, before Home or Nodes.
    if (!isGuest) ref.watch(nodeProfileHoldProvider);
    if (widget.active && CrispSupportService.isEnabled && !CrispSupportService.usesExternalBrowser &&
        (isGuest || (profile?.asData != null && !profile!.isLoading && !profile.hasError))) {
      ref.watch(_supportDraftProvider((ref.read(authStateProvider.notifier).sessionRevision,
        isGuest ? null : profile!.requireValue)));
    }
    final stale = profile != null && (profile.hasError || profile.isLoading)
        ? ref.watch(staleAccountDisplayProvider) : null;
    final skeleton = stale == null && (_retrying || (profile != null && _skeletonLoading(profile)));
    final busy = ref.watch(accountRefreshBusyProvider) || skeleton;

    final content = SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final header = _MineHeader(
            isGuest: isGuest,
            refreshing: busy,
            onRefresh: _onRefresh,
          );
          final isDesktop = xbIsDesktopWidth(constraints.maxWidth);
          final accountBlock = isGuest
              ? _GuestCard(large: isDesktop, onTapLogin: widget.onTapLogin)
              : stale != null
                  ? Semantics(
                      label: '上次同步的账号资料',
                      child: _AccountCard(
                        sub: stale, active: widget.active, now: widget.now, large: isDesktop,
                        stale: true,
                        retryAccount: profile!.hasError && !profile.isLoading ? _retryAccount : null,
                      ),
                    )
              : skeleton
                  ? _AccountSkeleton(large: isDesktop)
                  : profile!.when(
                      loading: () => _AccountSkeleton(large: isDesktop),
                      error: (error, stack) => Container(
                        key: const ValueKey('mine-account-surface'),
                        constraints: _accountCardSize(context, isDesktop),
                        padding: const EdgeInsets.all(XbTokens.s2),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: XbTokens.of(context).card,
                          border: Border.all(color: XbTokens.of(context).line),
                          borderRadius: BorderRadius.circular(XbTokens.rLg),
                        ),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: XbTokens.s2,
                            children: [
                              Icon(Icons.cloud_off_outlined),
                              Text('账号资料同步失败', style: TextStyle(fontWeight: FontWeight.w600)),
                            ],
                          ),
                          const SizedBox(height: XbTokens.s1),
                          const Text('暂未获取账号资料，请刷新重试。', textAlign: TextAlign.center),
                          TextButton(onPressed: _retryAccount, child: const Text('刷新')),
                        ]),
                      ),
                      data: (sub) => _AccountCard(sub: sub, active: widget.active, now: widget.now, large: isDesktop),
                    );

          // 宽窗口左栏放账号、订单与退出，右栏放帮助与应用。
          if (isDesktop) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 桌面固定标题栏（原型 .chd）：标题「我的」+ 右侧刷新信息，带底部分隔线。
                XbContentHeader(
                  title: '我的',
                  trailing: isGuest
                      ? null
                      : _RefreshButton(
                          refreshing: busy,
                          onTap: _onRefresh,
                        ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: xbContentMaxWidth(constraints.maxWidth),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      accountBlock,
                                      const SizedBox(height: 8),
                                      _SettingsSection(
                                        isGuest: isGuest,
                                        rebateRate: rebateRate,
                                        showSupportAndApp: false,
                                        large: true,
                                      ),
                                      if (isGuest) const _GuestTermsFooter(),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 22),
                                Expanded(
                                  child: _SettingsSection(
                                    isGuest: isGuest,
                                    showOrders: false,
                                    large: true,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          // 窄窗口单列（原布局）。
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            children: [
              header,
              const SizedBox(height: 16),
              accountBlock,
              const SizedBox(height: 16),
              _SettingsSection(isGuest: isGuest, rebateRate: rebateRate),
              if (isGuest) const _GuestTermsFooter(),
            ],
          );
        },
      ),
    );
    return isGuest
        ? content
        : XbTabRefreshIndicator(onRefresh: _onRefresh, child: content);
  }
}

class _GuestTermsFooter extends StatelessWidget {
  const _GuestTermsFooter();

  @override
  Widget build(BuildContext context) {
    final ink = XbTokens.of(context).onv;
    final text = TextStyle(color: ink, fontSize: 10);
    final link = TextButton.styleFrom(foregroundColor: ink, textStyle: text,
        padding: const EdgeInsets.symmetric(horizontal: 3), minimumSize: const Size(44, 44));
    return Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text('登录即同意', style: text),
      TextButton(style: link, onPressed: () => xbPush(context, const TermsPage(), brandColor: xbBrandColor()), child: const Text('服务条款')),
      Text('与', style: text),
      TextButton(style: link, onPressed: () => xbPush(context, const PrivacyPage(), brandColor: xbBrandColor()), child: const Text('隐私政策')),
    ]);
  }
}

/// 「我的」头部：左标题 + 右「刷新信息」按钮（已登录才显示）。
class _MineHeader extends StatelessWidget {
  const _MineHeader({
    required this.isGuest,
    required this.refreshing,
    required this.onRefresh,
  });

  final bool isGuest;
  final bool refreshing;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text('我的', style: Theme.of(context).textTheme.headlineSmall),
        const Spacer(),
        if (!isGuest)
          _RefreshButton(
            refreshing: refreshing,
            onTap: onRefresh,
          ),
      ],
    );
  }
}

/// 标题右侧「刷新信息」按钮：刷新中→「刷新中…」置灰；冷却中→「刷新信息 Ns」置灰；正常→品牌色可点。
class _RefreshButton extends ConsumerWidget {
  const _RefreshButton({
    required this.refreshing,
    required this.onTap,
  });

  final bool refreshing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cooldownSec = ref.watch(accountCooldownProvider);
    final scheme = Theme.of(context).colorScheme;
    final coolingDown = cooldownSec > 0;
    final color = coolingDown
        ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
        : scheme.primary;
    final String label;
    if (refreshing) {
      label = '刷新中…';
    } else if (coolingDown) {
      label = '刷新信息 ${cooldownSec}s';
    } else {
      label = '刷新信息';
    }
    // 与节点页「刷新节点」(_NodesRefreshAction) 同款 TextButton.icon → 字体/样式统一。
    return TextButton.icon(
      onPressed: refreshing ? null : onTap,
      icon: refreshing ? null : Icon(Icons.refresh, size: 16, color: color),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: color,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

BoxConstraints _accountCardSize(BuildContext context, bool large) => BoxConstraints(
  minHeight: (large ? XbTokens.desktopAccountCardHeight : XbTokens.accountCardHeight) *
      MediaQuery.textScalerOf(context).scale(14) / 14,
);

/// 账号卡（原型 .plan：品牌渐变卡 + 白字 + 大号流量数字 + 到期/重置两行）。
class _AccountCard extends ConsumerStatefulWidget {
  const _AccountCard({
    required this.sub,
    this.active = true,
    this.now,
    this.large = false,
    this.stale = false,
    this.retryAccount,
  });

  final XbDomainSubscription sub;
  final bool stale;
  final VoidCallback? retryAccount;

  /// 变为可见时播放「流量数字 count-up + 进度条填充」动画（从 0 到终值）。
  final bool active;

  /// 测试可固定到期和重置的计算时刻。
  final DateTime? now;

  /// 桌面放大态（原型 `.dcol .plan`）：padding 22/24、套餐名 17、流量数字 30、进度条 11。
  final bool large;

  @override
  ConsumerState<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends ConsumerState<_AccountCard>
    with SingleTickerProviderStateMixin {
  bool _copyingEmail = false;

  Future<void> _copyEmail() async {
    if (_copyingEmail || widget.stale || !widget.active) return;
    final sub = widget.sub;
    _copyingEmail = true;
    var copied = false;
    try {
      await Clipboard.setData(ClipboardData(text: sub.email));
      copied = true;
    } on Exception {
      // The OS may deny clipboard access. Keep the original action available.
    } finally {
      _copyingEmail = false;
    }
    if (!mounted || !widget.active || widget.stale ||
        sub.uuid != widget.sub.uuid || sub.email != widget.sub.email ||
        ModalRoute.isCurrentOf(context) == false) {
      return;
    }
    xbToast(context, copied ? '已复制邮箱' : '邮箱复制失败，请重试');
  }

  /// 填充进度 0→1：同时驱动已用流量数字 count-up、已用百分比、进度条填充。
  /// 在卡片变可见（active=true）时从 0 重放；reduce-motion 时直接置 1（无动画）。
  late final AnimationController _fill = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    value: widget.active ? 0.0 : 1.0,
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _play();
      });
    }
  }

  @override
  void didUpdateWidget(_AccountCard old) {
    super.didUpdateWidget(old);
    // Tab 变为可见（不可见→可见）→ 重放填充。
    if (widget.active && !old.active) _play();
  }

  void _play() {
    if (_reduced) {
      _fill.value = 1.0;
    } else {
      _fill.forward(from: 0);
    }
  }

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sub = widget.sub;
    final large = widget.large;
    final scheme = Theme.of(context).colorScheme;
    final usedPct = sub.totalBytes == 0
        ? 0.0
        : (sub.usedBytes / sub.totalBytes).clamp(0.0, 1.0);
    final hot = usedPct >= _resetThreshold;
    const white = Colors.white;
    final white70 = Colors.white.withValues(alpha: 0.88);
    final usedGb = sub.usedBytes / (1024 * 1024 * 1024);
    final lines = XbLoginProgress.foldedOf(context);
    final retry = widget.stale ? widget.retryAccount : lines?.retry;
    final status = widget.stale
        ? retry == null ? '正在同步账号资料…' : '当前显示上次资料，请刷新重试。'
        : lines?.title;
    final reset = sub.hasNoPlan ? null : _resetText(sub, now: widget.now);
    final expiry = sub.hasNoPlan ? null : _expireText(sub.expiredAt);

    return Container(
      key: const ValueKey('mine-account-surface'),
      constraints: _accountCardSize(context, large),
      padding: EdgeInsets.fromLTRB(
        large ? XbTokens.s5 : XbTokens.s4, XbTokens.s2,
        large ? XbTokens.s5 : XbTokens.s4, 0,
      ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(XbTokens.rLg),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(
              Colors.white.withValues(alpha: 0.18),
              scheme.primary,
            ),
            scheme.primary,
            Color.alphaBlend(
              Colors.black.withValues(alpha: 0.22),
              scheme.primary,
            ),
          ],
          stops: const [0, 0.55, 1],
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.45),
            blurRadius: 40,
            offset: const Offset(0, 20),
            spreadRadius: -16,
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 短名按内容占宽，长名为邮箱及复制按钮留出空间。
          LayoutBuilder(
            builder: (context, constraints) => Row(
              children: [
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.6),
                  child: XbEmojiText(
                    xbAccountPlanTitle(sub),
                    style: TextStyle(
                      fontSize: large ? 17 : 15,
                      fontWeight: FontWeight.w600,
                      color: white,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    sub.email,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 12, color: white70),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: widget.stale ? null : _copyEmail,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(Icons.content_copy, size: 15, color: white70),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: XbTokens.s1),
          // 流量行：数字与总量按可用空间换行，百分比保留在右侧。
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: [
                    // 已用流量随 _fill 从0增长，保持原始值和字号。
                    AnimatedBuilder(
                      animation: _fill,
                      builder: (context, _) => Text(
                        (usedGb * _fill.value).toStringAsFixed(1),
                        style: TextStyle(
                          fontSize: large ? 30 : 23,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          color: white,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Text(
                      '/ ${_gb(sub.totalBytes)} GB',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: white70,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedBuilder(
                animation: _fill,
                builder: (context, _) => Text(
                  '已用 ${((usedPct * 1000 * _fill.value).floor() / 10).toStringAsFixed(1)}%',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: hot ? const Color(0xFFFFE1DA) : white70,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: XbTokens.s1),
          // 进度条（白色填充）：随 _fill 从 0 填充到终值（变可见时重放，golden settle 后不变）。
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: AnimatedBuilder(
              animation: _fill,
              builder: (context, _) => LinearProgressIndicator(
                value: usedPct * _fill.value,
                minHeight: 6,
                backgroundColor: Colors.white.withValues(alpha: 0.25),
                valueColor: AlwaysStoppedAnimation(
                  hot ? const Color(0xFFFFD9D2) : Colors.white,
                ),
              ),
            ),
          ),
          if (reset != null && expiry != null) ...[
            const SizedBox(height: XbTokens.s2),
            _InfoRow(icon: Icons.event, text: expiry, color: white70),
          ],
          // Keep the original line in layout even when it wraps on a small
          // display. The transient status never contributes to card height.
          Stack(children: [
            Visibility(
              visible: status == null && expiry != null,
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: Padding(
                padding: EdgeInsets.only(
                  top: reset == null ? XbTokens.s2 : XbTokens.s1 / 2,
                  bottom: XbTokens.s2,
                ),
                child: _InfoRow(
                  icon: reset == null ? Icons.event : Icons.autorenew,
                  text: reset ?? expiry ?? '',
                  color: white70,
                ),
              ),
            ),
            if (status != null)
              Positioned.fill(
                child: InkWell(
                  onTap: retry,
                  borderRadius: BorderRadius.circular(8),
                  child: _AccountStatus(
                    label: status,
                    busy: widget.stale ? retry == null : lines!.busy,
                    action: retry == null ? null : widget.stale ? '刷新' : '重试',
                  ),
                ),
              ),
          ]),
        ],
      ),
    );
  }

  static String _gb(int bytes) => xbGb(bytes);

  String _expireText(DateTime? deadline) {
    final now = widget.now;
    final expiry = now == null
        ? ref.watch(subscriptionExpiryProvider(deadline))
        : homeExpiry(deadline, now);
    if (deadline == null) return expiry.label;
    final ymd = xbDateMinute(deadline);
    return expiry.expired ? '已过期 $ymd' : '到期 $ymd（${expiry.remaining}）';
  }

  /// 流量重置行：有重置日才显示（一次性套餐无）。`每月N号HH:mm分（剩余N天）`。
  static String? _resetText(XbDomainSubscription sub, {DateTime? now}) {
    final d = sub.nextResetAt;
    if (d != null) return xbResetText(d, now: now);
    // reset_day is the remaining duration, not a day of the month.
    final remaining = sub.resetDay;
    if (remaining == null || remaining < 0) return null;
    return remaining == 0 ? '流量重置 已到重置时间' : '流量重置 剩余 $remaining 天';
  }
}

/// 账号卡内信息行（图标 + 文案，白字半透明）。
class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 12, color: color)),
        ),
      ],
    );
  }
}

/// 加载骨架（已登录未就绪，R6.9），不附加刷新横幅。
class _AccountSkeleton extends StatelessWidget {
  const _AccountSkeleton({required this.large});
  final bool large;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 白底骨架卡（原型 .plancmp.plan-skel，紧凑无头像）。
        Container(
          key: const ValueKey('mine-account-surface'),
          constraints: _accountCardSize(context, large),
          padding: const EdgeInsets.symmetric(horizontal: XbTokens.s4, vertical: XbTokens.s2),
          decoration: BoxDecoration(
            color: t.card,
            borderRadius: BorderRadius.circular(XbTokens.rCard),
            border: Border.all(color: t.line),
            boxShadow: t.shadow1,
          ),
          child: const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 套餐名行（无头像）。
              Text('正在同步账号资料…', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              SizedBox(height: XbTokens.s1),
              // 流量数字行。
              XbSkeletonBar(widthFactor: 0.46, height: 22),
              SizedBox(height: XbTokens.s1),
              // 进度条。
              XbSkeletonBar(widthFactor: 1, height: 6, radius: 6),
              SizedBox(height: XbTokens.s2),
              // 到期行。
              XbSkeletonBar(widthFactor: 0.68, height: 13),
              SizedBox(height: XbTokens.s1),
              // 重置行。
              XbSkeletonBar(widthFactor: 0.62, height: 13),
            ],
          ),
        ),
      ],
    );
  }
}

const _accountInfoIcon = Icons.info_outline;

class _AccountStatus extends StatelessWidget {
  const _AccountStatus({required this.label, required this.busy, this.action});
  final String label;
  final bool busy;
  final String? action;

  @override
  Widget build(BuildContext context) {
    const text = TextStyle(color: Colors.white, fontSize: 12);
    return Semantics(
      key: const ValueKey('login-mine-progress'),
      liveRegion: true,
      child: Row(children: [
        if (busy) const XbSpinner(color: Colors.white, size: 14, stroke: 1.8)
        else const Icon(_accountInfoIcon, color: Colors.white, size: 15),
        const SizedBox(width: 6),
        Expanded(child: Text(label, style: text, maxLines: 1, overflow: TextOverflow.ellipsis)),
        if (action != null) ...[
          const SizedBox(width: 6),
          Text(action!, style: text.copyWith(fontWeight: FontWeight.w700)),
          const Icon(Icons.refresh, color: Colors.white, size: 15),
        ],
      ]),
    );
  }
}

/// 游客只有登录入口，不提前读取或推测账号资料。
class _GuestCard extends ConsumerWidget {
  const _GuestCard({required this.large, this.onTapLogin});

  final bool large;
  final VoidCallback? onTapLogin;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final t = XbTokens.of(context);
    final card = Container(
      key: const ValueKey('mine-account-surface'),
      constraints: _accountCardSize(context, large),
      padding: const EdgeInsets.symmetric(horizontal: XbTokens.s4, vertical: XbTokens.s3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(XbTokens.rLg),
        color: t.actionSurface,
        border: Border.all(color: t.line),
        boxShadow: t.shadow1,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Row(children: [
            XbIconBadge(
              icon: Icons.person_outline, size: 46, iconSize: 24,
              background: scheme.primary.withValues(alpha: .09),
              iconColor: t.alertInk,
            ),
            const SizedBox(width: 13),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('未登录', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: t.on)),
              const SizedBox(height: 4),
              Text('登录后查看套餐、线路和订单', style: TextStyle(fontSize: 12, color: t.onv)),
            ])),
          ]),
          const SizedBox(height: XbTokens.s3),
          SizedBox(
            width: double.infinity,
            child: XbGradientAction(
              onPressed: onTapLogin,
              height: 44,
              child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.login, size: 18),
                SizedBox(width: 7),
                Flexible(child: Text('登录 / 注册')),
              ]),
            ),
          ),
        ],
      ),
    );
    if (!ref.watch(logoutCleanupWarningProvider)) return card;
    // Keep this on the guest page: another dialog can cover it without being
    // dismissed or consuming a transient toast while the user cannot see it.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: XbPlanNoticeCard(
            title: '已退出当前会话，部分清理未完成',
            desc: '请检查本机的连接、订阅配置及登录状态。',
            icon: _accountInfoIcon,
            urgent: false,
            actionLabel: '知道了',
            onTap: () => ref.read(logoutCleanupWarningProvider.notifier).dismiss(),
          ),
        ),
        card,
      ],
    );
  }
}

/// 移动端单列展示三组入口；桌面按订单、帮助与应用分栏。
class _SettingsSection extends ConsumerWidget {
  const _SettingsSection({
    required this.isGuest,
    this.rebateRate,
    this.showOrders = true,
    this.showSupportAndApp = true,
    this.large = false,
  });

  final bool isGuest;

  final int? rebateRate;
  final bool showOrders;
  final bool showSupportAndApp;

  /// 桌面放大态（原型 `.minelist .li` 桌面精修）：列表行更高、图标更大、字号更大。
  final bool large;

  /// 退出登录二次确认（破坏性操作，原型 15b）：destructive 红确认键。确认后执行登出编排
  /// （清本地凭据、归属配置和缓存）并等待清理；Xboard 没有服务端注销端点。
  Future<void> _confirmLogout(BuildContext context, WidgetRef ref) async {
    final auth = ref.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final ok = await xbConfirm(
      context,
      title: '退出登录',
      message: '退出时将尝试断开使用本账号配置的连接，并清理本设备上该账号的订阅配置。重新登录后可再次同步。确定退出吗？',
      confirmLabel: '退出登录',
      centered: true,
      destructive: true,
    );
    if (!ok || !context.mounted ||
        ref.read(authStateProvider) != AuthState.authenticated ||
        !identical(ref.read(authStateProvider.notifier), auth) ||
        auth.sessionRevision != revision) {
      return;
    }
    // 退出会立即切换游客布局并卸载本设置区，不能再靠旧 context 关闭根弹窗。
    // 保存本次路由，只移除自己；清理期间有其他弹窗时也不误关栈顶。
    final navigator = Navigator.of(context, rootNavigator: true);
    final loadingRoute = xbDialogRoute<void>(
      context: context,
      brandColor: xbBrandColor(),
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    unawaited(navigator.push(loadingRoute));
    try {
      await auth.logout();
    } finally {
      if (navigator.mounted && loadingRoute.isActive) {
        navigator.removeRoute(loadingRoute);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rebateRate = this.rebateRate;
    Widget memberRow(XbListRow row) =>
        isGuest ? Opacity(opacity: 0.45, child: row) : row;
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showOrders) ...[
          const XbGroupLabel('订单与返佣'),
          XbListCard(
            rows: [
              memberRow(XbListRow(
                plainIcon: true,
                icon: Icons.receipt_long,
                label: '我的订单',
                large: large,
                badge: isGuest ? '登录后可见' : null,
                showChevron: !isGuest,
                onTap: isGuest
                    ? null
                    : () => xbPush(
                        context,
                        const OrderListPage(),
                        brandColor: xbBrandColor(),
                      ),
              )),
              // 游客不可点；后台下发有效比例时才显示品牌色角标。
              memberRow(XbListRow(
                plainIcon: true,
                icon: Icons.redeem,
                label: '邀请返佣',
                large: large,
                trailing: rebateRate != null && rebateRate > 0
                    ? _RebateBadge(rebateRate)
                    : null,
                badge: isGuest ? '登录后可见' : null,
                showChevron: !isGuest,
                onTap: isGuest
                    ? null
                    : () => xbPush(
                        context,
                        const InviteCommissionPage(),
                        brandColor: xbBrandColor(),
                      ),
              )),
            ],
          ),
        ],
        if (showSupportAndApp) ...[
          const XbGroupLabel('帮助与支持'),
          XbListCard(
            rows: [
              // 使用教程（form-a）：需登录（知识库是 user 接口，带 token）。游客显示「登录后可见」、
              // 不可点；登录态 push 教程列表（仅后端「官方客户端」分类）。
              memberRow(XbListRow(
                plainIcon: true,
                icon: Icons.menu_book,
                label: '使用教程',
                large: large,
                badge: isGuest ? '登录后可见' : null,
                showChevron: !isGuest,
                onTap: isGuest
                    ? null
                    : () => xbPush(
                        context,
                        const TutorialListPage(),
                        brandColor: xbBrandColor(),
                      ),
              )),
              // 在线客服（D9 Crisp）：不登录也可用（游客匿名会话）。
              // websiteId 未配置（XboardConfig.crispWebsiteId 空）→ 隐藏入口，不暴露空会话。
              if (CrispSupportService.isEnabled)
                _SupportRow(isGuest: isGuest, large: large),
              _OfficialSiteRow(large: large),
            ],
          ),
          // ── 应用组 ──
          const XbGroupLabel('应用'),
          XbListCard(
            rows: [
              // 「设置」入口：仅在无独立设置 Tab 时显示（移动端）。桌面有独立设置 Tab → 隐藏去重。
              if (!large && ref.watch(xbIsMobileViewProvider))
                XbListRow(
                  plainIcon: true,
                  icon: Icons.settings,
                  label: '设置',
                  large: large,
                  // 设置 → 形态 A 风格设置页（组件库列表 → FlClash 原生子页，R6.8）。
                  onTap: () => xbPush(
                    context,
                    const XbSettingsPage(),
                    brandColor: xbBrandColor(),
                  ),
                ),
              // 分享好友（form-a 分享功能）：免登录（ShareLink 是 guest 接口）—— 游客也可点，
              // 打开仅展示下载落地页主/备地址供分享，无邀请码 / 无佣金。
              XbListRow(
                plainIcon: true,
                icon: Icons.share,
                label: '分享好友',
                large: large,
                onTap: () => xbPush(
                  context,
                  const ShareFriendPage(),
                  brandColor: xbBrandColor(),
                ),
              ),
              _AboutRow(large: large),
            ],
          ),
        ],
        if (showOrders && !isGuest) ...[
          SizedBox(height: large ? 24 : 18),
          XbSecondaryAction(
            height: large ? 48 : 46,
            onPressed: () => _confirmLogout(context, ref),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.logout, size: 18, color: accent),
                const SizedBox(width: 9),
                Text('退出登录', style: TextStyle(color: accent)),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// 「邀请返佣」行尾部展示后台下发的比例。
class _RebateBadge extends StatelessWidget {
  const _RebateBadge(this.rate);

  final int rate;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final brand = Theme.of(context).colorScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '返 $rate%',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: brand,
          ),
        ),
        const SizedBox(width: 6),
        Icon(Icons.chevron_right, color: t.onv, size: 20),
      ],
    );
  }
}

/// 「关于」条目：显示 MyClient 自有产品版本 + 有新版本时显示「可更新」绿色标签。
/// 点击进入自定义关于页（含检查更新按钮）。
class _AboutRow extends ConsumerWidget {
  const _AboutRow({this.large = false});

  final bool large;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasUpdate = ref.watch(availableUpdateProvider) != null;
    return XbListRow(
      plainIcon: true,
      icon: Icons.info_outline,
      label: '关于',
      large: large,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            xbDisplayVersionLabel(),
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          if (hasUpdate) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0x1E2E8B57),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                '可更新',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF2E8B57),
                ),
              ),
            ),
          ],
          const SizedBox(width: 6),
          Icon(
            Icons.chevron_right,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            size: 20,
          ),
        ],
      ),
      onTap: () =>
          xbPush(context, const XbAboutPage(), brandColor: xbBrandColor()),
    );
  }
}

final officialSiteLauncherProvider = Provider<Future<bool> Function(Uri)>((_) =>
    (uri) => launchUrl(uri, mode: LaunchMode.externalApplication));

class _OfficialSiteRow extends ConsumerStatefulWidget {
  const _OfficialSiteRow({required this.large});
  final bool large;
  @override
  ConsumerState<_OfficialSiteRow> createState() => _OfficialSiteRowState();
}

class _OfficialSiteRowState extends ConsumerState<_OfficialSiteRow> with XbSubmitGuard<_OfficialSiteRow> {
  DialogRoute<void>? _dialog;

  void _dismiss() {
    final route = _dialog;
    if (route == null) return;
    _dialog = null;
    scheduleMicrotask(() {
      if (route.isActive) route.navigator?.removeRoute(route);
    });
  }

  @override
  void dispose() {
    _dismiss();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) _dismiss();
  }

  Future<void> _open() async {
    final auth = ref.read(authStateProvider);
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    final parent = ModalRoute.of(context);
    if (parent?.isCurrent == false) return;
    try {
      final service = ref.read(xboardServiceProvider);
      final navigator = Navigator.of(context, rootNavigator: true);
      late final DialogRoute<void> route;
      bool current() => mounted && identical(_dialog, route) && route.isCurrent &&
          parent?.isActive != false && (parent?.navigator == navigator || parent?.isCurrent != false) &&
          ref.read(authStateProvider) == auth &&
          ref.read(authStateProvider.notifier).sessionRevision == revision &&
          identical(service, ref.read(xboardServiceProvider));
      final launch = ref.read(officialSiteLauncherProvider);
      route = xbDialogRoute<void>(
        context: context,
        brandColor: xbBrandColor(),
        barrierDismissible: false,
        builder: (_) => OfficialSiteDialog(
          service: service, quickLogin: auth == AuthState.authenticated,
          current: current, launch: launch,
        ),
      );
      _dialog = route;
      await navigator.push(route);
    } catch (_) {
      if (mounted) xbToast(context, '官网暂时无法打开，请稍后重试');
    } finally {
      _dialog = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authStateProvider, (_, _) => _dismiss());
    if (submitting) ref.listen(xboardServiceProvider, (_, _) => _dismiss());
    return XbListRow(
      plainIcon: true,
      icon: Icons.language, label: submitting ? '正在打开官网…' : '打开官网', large: widget.large,
      showChevron: !submitting, onTap: submitting ? null : () => runSubmit(_open),
    );
  }
}

final _resumeChatProvider = NotifierProvider<_ResumeChat, bool>(_ResumeChat.new);

class _ResumeChat extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(authStateProvider);
    return false;
  }

  void setVisible(bool visible) => state = visible;
}

class AndroidResumeChat extends ConsumerWidget {
  const AndroidResumeChat({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!Platform.isAndroid || !CrispSupportService.isEnabled ||
        !ref.watch(_resumeChatProvider)) {
      return const SizedBox.shrink();
    }
    return _SupportRow(
      isGuest: ref.watch(authStateProvider) != AuthState.authenticated,
      large: false,
      floating: true,
    );
  }
}

class _SupportRow extends ConsumerStatefulWidget {
  const _SupportRow({required this.isGuest, required this.large, this.floating = false});
  final bool floating;
  final bool isGuest;
  final bool large;
  @override
  ConsumerState<_SupportRow> createState() => _SupportRowState();
}

class _SupportRowState extends ConsumerState<_SupportRow>
    with XbSubmitGuard<_SupportRow> {
  int? _pendingSessionRevision;
  /// 在线客服：AppImage 使用隔离环境的系统浏览器；内嵌模式透传账号资料，游客匿名。
  /// 永不抛（失败 toast）。
  Future<void> _openSupport(BuildContext context, WidgetRef ref) async {
    final notifier = ref.read(authStateProvider.notifier);
    final revision = notifier.sessionRevision;
    final guest = widget.isGuest;
    final container = ProviderScope.containerOf(context, listen: false);
    _pendingSessionRevision = null;
    // The SDK may save a new session before the UI observes a revision change.
    // The IP listener outlives this row, so its guard must not depend on ref.
    bool accountCurrent() => notifier.isSessionCurrent(revision) &&
        identical(container.read(authStateProvider.notifier), notifier);
    bool current() => context.mounted && (guest
        ? notifier.sessionRevision == revision &&
            identical(ref.read(authStateProvider.notifier), notifier) &&
            ref.read(authStateProvider) != AuthState.authenticated
        : accountCurrent());
    if (!current()) return;
    try {
      if (CrispSupportService.usesExternalBrowser) {
        var launched = false;
        try {
          launched = await CrispSupportService.openAppImageBrowser(
            crispVisitorUri(XboardConfig.current.crispWebsiteId),
          ).timeout(const Duration(seconds: 10));
        } catch (_) {
          // Native start errors and a bounded wait share actionable feedback.
        }
        if (!launched && context.mounted && current()) {
          xbToast(context, '浏览器未能启动或未及时响应，请重试');
        }
        return;
      }
      XbDomainSubscription? sub;
      if (!guest) {
        try {
          final profile = ref.read(userProfileProvider);
          if (profile.hasError && !profile.isLoading) ref.invalidate(userProfileProvider);
          sub = !profile.isLoading && !profile.hasError ? profile.asData?.value : null;
          sub ??= await ref.read(userProfileProvider.future).timeout(const Duration(seconds: 10));
        } catch (error) {
          if (!current()) return;
          if (xbIsRecoverableReadError(error) || error is TimeoutException) _pendingSessionRevision = revision;
          if (context.mounted) {
            xbToast(context, _pendingSessionRevision == null
                ? '账号资料暂时无法加载，请稍后再打开客服' : '网络暂不可用，恢复后将重试打开客服');
          }
          return;
        }
      }
      if (!context.mounted || !current()) return;
      while (context.mounted && current()) {
        final result = await CrispSupportService.openPrepared(
          ref.read(_supportDraftProvider((revision, sub))),
          isCurrent: current,
          clientIp: sub == null ? null : ref.read(supportExitIpProvider),
          ipOwnerCurrent: accountCurrent,
        );
        if (!context.mounted || !current()) return;
        if (result.opened) {
          if (Platform.isAndroid) ref.read(_resumeChatProvider.notifier).setVisible(true);
          return;
        }
        if (!await _showSupportFailure(context, result.failure, current)) {
          return;
        }
      }
    } on TimeoutException {
      if (context.mounted && current()) {
        _pendingSessionRevision = revision;
        xbToast(context, '客服连接超时，网络恢复后将重试');
      }
    } catch (_) {
      if (context.mounted && current()) xbToast(context, '客服暂时无法打开，请稍后再试');
    }
  }

  Future<bool> _showSupportFailure(
    BuildContext context,
    CrispChatFailure? failure,
    bool Function() current,
  ) async {
    if (!context.mounted || !current()) return false;
    if ((Platform.isWindows || Platform.isMacOS || Platform.isLinux) &&
        failure != CrispChatFailure.cancelled &&
        failure != CrispChatFailure.notConfigured &&
        failure != CrispChatFailure.windowClosed) {
      final site = XboardConfig.current.crispWebsiteId;
      final action = await xbShowDialog<CrispRecovery>(
        context: context,
        brandColor: xbBrandColor(),
        builder: (_) => CrispRecoveryDialog(failure: failure, sessionIsCurrent: current),
      );
      if (!context.mounted || !current()) return false;
      if (action == CrispRecovery.retry) return true;
      if (action == CrispRecovery.browser || action == CrispRecovery.runtime) {
        final uri = action == CrispRecovery.browser
            ? crispVisitorUri(site)
            : Uri.parse(
                'https://developer.microsoft.com/microsoft-edge/webview2/',
              );
        try {
          final launched = await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
          ).timeout(const Duration(seconds: 10));
          if (!launched && context.mounted && current()) {
            xbToast(context, '浏览器无法打开，请稍后重试');
          }
        } catch (_) {
          if (context.mounted && current()) xbToast(context, '浏览器无法打开，请稍后重试');
        }
      }
      return false;
    }
    switch (failure) {
      case CrispChatFailure.cancelled:
      case CrispChatFailure.notConfigured:
      case CrispChatFailure.windowClosed:
        return false;
      case CrispChatFailure.webView2Unavailable:
        final download = await xbConfirm(
          context,
          title: '需要安装客服运行组件',
          message:
              '在线客服需要 Microsoft Edge WebView2 Runtime。'
              '请前往微软官网下载并安装，然后重新打开客服。',
          confirmLabel: '前往下载',
          icon: Icons.download_rounded,
        );
        if (!download || !context.mounted || !current()) return false;
        try {
          final launched = await launchUrl(
            Uri.parse(
              'https://developer.microsoft.com/microsoft-edge/webview2/',
            ),
            mode: LaunchMode.externalApplication,
          ).timeout(const Duration(seconds: 10));
          if (!launched && context.mounted && current()) {
            xbToast(context, '下载页面无法打开，请使用浏览器访问微软 WebView2 官网');
          }
        } catch (_) {
          if (context.mounted && current()) {
            xbToast(context, '下载页面无法打开，请使用浏览器访问微软 WebView2 官网');
          }
        }
        return false;
      default:
        if (failure == CrispChatFailure.sessionNotReady || failure == CrispChatFailure.startupTimeout) {
          _pendingSessionRevision = ref.read(authStateProvider.notifier).sessionRevision;
        }
        final message = switch (failure) {
          CrispChatFailure.webViewUnavailable => '当前系统的客服组件不可用，请检查应用安装是否完整',
          CrispChatFailure.profileUnavailable => '客服数据无法保存，请检查应用的存储权限或可用空间后重试',
          CrispChatFailure.startupFailed => '客服窗口无法启动，请重新打开应用后再试',
          CrispChatFailure.startupTimeout => '客服启动时间较长，请稍后重试',
          CrispChatFailure.sessionNotReady => '客服加载失败，请检查网络后重试',
          CrispChatFailure.sessionDataFailed => '客服账号资料未能同步，请稍后重新打开客服',
          CrispChatFailure.resetFailed => '客服会话未能重置，请重新打开应用后再试',
          CrispChatFailure.closeFailed => '上一次客服窗口未能关闭，请关闭窗口后重试',
          _ => '客服暂时无法打开，请稍后再试',
        };
        xbToast(context, message);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    xbListenForReadRecovery(context, ref, () {
      final revision = _pendingSessionRevision;
      if (revision == null || submitting) return;
      _pendingSessionRevision = null;
      if (revision == ref.read(authStateProvider.notifier).sessionRevision) {
        runSubmit(() => _openSupport(context, ref));
      }
    });
    final open = submitting ? null : () => runSubmit(() => _openSupport(context, ref));
    if (widget.floating) {
      final t = XbTokens.of(context);
      return Material(
        color: t.card,
        elevation: 3,
        shadowColor: const Color(0x14081529),
        shape: StadiumBorder(side: BorderSide(color: t.line)),
        clipBehavior: Clip.antiAlias,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: open,
              style: TextButton.styleFrom(
                foregroundColor: t.on,
                disabledForegroundColor: t.onv,
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.forum, color: xbBrandColor(), size: 18),
                  const SizedBox(width: 7),
                  Text(submitting ? '正在打开客服…' : '继续聊天'),
                ],
              ),
            ),
            Container(width: 1, height: 18, color: t.line),
            IconButton(
              tooltip: '隐藏聊天入口',
              icon: Icon(Icons.close, color: t.onv, size: 18),
              onPressed: submitting
                  ? null
                  : () => ref.read(_resumeChatProvider.notifier).setVisible(false),
            ),
          ],
        ),
      );
    }
    return XbListRow(
    plainIcon: true,
    icon: Icons.support_agent,
    label: submitting ? '正在打开客服…' : '在线客服',
    large: widget.large,
    showChevron: !submitting,
    onTap: open,
    );
  }
}
