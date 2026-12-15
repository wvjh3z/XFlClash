/// 形态 A 首页 Tab（spec `xboard-form-a-ui-revamp` / W3.6 / R2·R3·R5.4）。
///
/// 组装：连接球、套餐双胶囊或登录入口、速度卡、当前线路卡或商店入口、
/// 代理模式段（W3.4）。进入时纠偏 direct 模式（adapter，design 风险②）。
///
/// **适配层铁律**：全部内核交互经 adapters；游客态读形态 B `authStateProvider`（◇）。
library;

import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import '../../../providers/subscription_expiry.dart';
import '../../../providers/user_profile_provider.dart';
import '../../../providers/notice_provider.dart';
import '../../../widgets/xb_plan_notice_card.dart';
import '../../../widgets/xb_panel_notice.dart';
import '../../../providers/xboard_connectivity_provider.dart';
import '../../../services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/widgets/xb_center_toast.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import 'package:fl_clash/xboard/widgets/xb_announcement.dart';
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbIconBadge;
import 'package:fl_clash/xboard/widgets/xb_update_dialog.dart';

import '../../adapters/xb_mode_adapter.dart';
import '../../adapters/xb_connect_adapter.dart';
import '../../adapters/xb_nodes_adapter.dart';
import '../../adapters/xb_takeover_adapter.dart';
import '../../widgets/xb_content_header.dart';
import '../../widgets/xb_login_progress.dart';
import '../../widgets/xb_responsive.dart';
import 'xb_connect_orb.dart';
import 'xb_home_quota.dart';
import 'home_latency_provider.dart';
import 'xb_ip_card.dart';
import 'xb_line_card.dart';
import 'xb_mode_segment.dart';
import 'mode_info_dialog.dart';
import 'takeover_info_sheet.dart';
import 'xb_speed_card.dart';

/// 只采信本会话明确的拒绝。资料未返回或刷新失败时，不用展示缓存推断权限。
final _homeSubscriptionProvider = Provider.autoDispose((ref) {
  if (ref.watch(authStateProvider) != AuthState.authenticated ||
      !ref.watch(bootstrapReadyProvider)) {
    return (deadline: null, denial: null);
  }
  return ref.watch(nodeSubscriptionProvider);
});

/// 首页 Tab。
class HomeTab extends ConsumerStatefulWidget {
  const HomeTab({
    super.key,
    this.onTapToNodes,
    this.onTapLogin,
    this.onTapAccount,
    this.onTapShop,
    this.onTapRenew,
  });

  /// 点击线路卡 → 切节点 Tab（shell 注入）。带上选中节点的所属分组 + 节点名供定位。
  final void Function(String? group, String? node)? onTapToNodes;

  /// 登录、查看账号和浏览商店均由壳层注入。
  final VoidCallback? onTapLogin;
  final VoidCallback? onTapAccount;
  final VoidCallback? onTapShop;

  /// 点击到期卡「去续费」时可注入替代回调；默认请求外壳打开商店。
  final VoidCallback? onTapRenew;

  @override
  ConsumerState<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends ConsumerState<HomeTab> {
  int _sampleView = 0;
  bool _sampleScheduled = false;
  bool _blockedWithoutNodes = false;

  @override
  void initState() {
    super.initState();
    // 进入首页纠偏 direct（formA 二选一无法表达，design 风险②）。下一帧执行（避免 build 期改 provider）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(xbModeAdapterProvider).normalizeDirectIfNeeded(ref);
    });
  }

  bool _hasConnectRoutes({bool listen = false}) {
    final resolve = listen ? ref.watch : ref.read;
    if (XbLoginProgress.of(context) != null &&
        resolve(loginProfileKindProvider) == LoginProfileKind.unconfirmed) {
      return false;
    }
    return resolve(xbNodesAdapterProvider).hasConnectRoutes(ref, listen: listen);
  }

  /// 连接球只在启动方向调用。点击可能早于到期计时器或账号切换后的重绘。
  Future<XbConnectBlock?> _checkConnectBlock() async {
    if (!mounted) return XbConnectBlock.preparing;
    final block = _checkHomeState();
    if (block != null) return block;
    final auth = ref.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final confirmed = await ref.read(xbNodesAdapterProvider).confirmConnectProfile(ref);
    if (!mounted || !auth.isSessionCurrent(revision)) return XbConnectBlock.preparing;
    // The local check can outlive a plan update, route change or expiry.
    final latest = _checkHomeState();
    if (latest != null || confirmed) return latest;
    return _preparingRoutes();
  }

  XbConnectBlock? _checkHomeState() {
    // Authentication may change before the previous frame is repainted.
    if (ref.read(authStateProvider) != AuthState.authenticated) {
      XbCenterToast.show(
        context,
        '请先登录账号后再连接',
        icon: Icons.info_outline_rounded,
      );
      return XbConnectBlock.notLoggedIn;
    }
    final subscription = ref.read(_homeSubscriptionProvider);
    final expired = subscription.deadline?.isAfter(ref.read(expiryClockProvider)()) == false;
    if (expired || subscription.denial != null) {
      if (!_blockedWithoutNodes) setState(() => _blockedWithoutNodes = true);
      return XbConnectBlock.noNodes;
    }
    if (_hasConnectRoutes()) return null;
    // 无线路：区分「正在准备」与「确实无可用」。
    bool syncing = false;
    try {
      syncing = ref.read(subscriptionServiceProvider).isSyncing;
    } catch (_) {
      // provider 未就绪 → 当作非加载中。
    }
    if (syncing) return _preparingRoutes();
    if (!_blockedWithoutNodes) setState(() => _blockedWithoutNodes = true);
    return XbConnectBlock.noNodes;
  }

  XbConnectBlock _preparingRoutes() {
    XbCenterToast.show(
      context,
      '正在准备线路，请稍候…',
      icon: Icons.hourglass_top_rounded,
    );
    return XbConnectBlock.preparing;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authStateProvider, (old, next) {
      if (old != next && _blockedWithoutNodes) {
        setState(() => _blockedWithoutNodes = false);
      }
    });
    final isGuest = ref.watch(authStateProvider) != AuthState.authenticated;
    final subscription = ref.watch(_homeSubscriptionProvider);
    final expired = subscription.denial == XbSyncOutcome.subscriptionExpired ||
        ref.watch(subscriptionExpiryProvider(subscription.deadline)).expired;
    final blocked = !isGuest && _blockedWithoutNodes &&
        (expired || subscription.denial != null || !_hasConnectRoutes(listen: true));
    final scheme = Theme.of(context).colorScheme;
    // 首页延迟：读独立的 homeLatencyProvider（仅「连接/切换节点」时由 measureCurrentNodeBest
    // 现测 3 次取最低写入），不读节点列表的全局延迟表。游客 → null（显示「--」）。
    final homeLatency = ref.watch(homeLatencyProvider);
    final active = !isGuest && TickerMode.valuesOf(context).enabled &&
        XbLineCard.routeVisible(context) &&
        ref.watch(xbConnectAdapterProvider).isConnected(ref) &&
        ref.watch(homeSampleReadyProvider);
    if (!active) {
      _sampleView++;
    } else if (!homeLatency.attempted && !_sampleScheduled) {
      final nodes = ref.watch(xbNodesAdapterProvider);
      // Restored groups can belong to a previous account. Share the node
      // list's local proof only while a visible, connected home needs a sample.
      if (nodes.currentSelection(ref).node != null && nodes.canUseNodes(ref, listen: true)) {
        final view = _sampleView;
        _sampleScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _sampleScheduled = false;
          if (mounted && _sampleView == view) {
            unawaited(nodes.measureVisibleHome(ref, () => mounted && _sampleView == view));
          }
        });
      }
    }
    final latencyMs = isGuest ? null : homeLatency.ms;

    // C-分支：按「内容区自身可用宽度」决定单列/双栏（而非全局 isMobileView）——
    // 桌面内容区 = 窗口宽 − 左侧 NavRail，窄窗口（或窄桌面窗）自动退回单列，避免拥挤溢出。
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final twoColumn = xbIsDesktopWidth(constraints.maxWidth);
          return twoColumn
              ? _buildDesktopBody(
                  isGuest: isGuest,
                  expired: expired,
                  blocked: blocked,
                  latencyMs: latencyMs,
                  availWidth: constraints.maxWidth,
                )
              : _buildMobileBody(
                  isGuest: isGuest,
                  expired: expired,
                  blocked: blocked,
                  latencyMs: latencyMs,
                  scheme: scheme,
                );
        },
      ),
    );
  }

  Widget _quota(bool guest, bool preparing) => XbHomeQuota(
    guest: guest,
    preparing: preparing,
    onTapLogin: widget.onTapLogin,
    onTapAccount: widget.onTapAccount,
    onTapRenew: widget.onTapRenew,
  );

  String? _connectedWarning({required bool desktop}) => switch (ref.watch(_homeSubscriptionProvider).denial) {
    XbSyncOutcome.trafficExhausted => desktop ? '流量已用尽，连接尚未断开' : '流量已用尽',
    XbSyncOutcome.authExpired => '登录已过期',
    XbSyncOutcome.noSubscription => '暂无可用套餐',
    _ => null,
  };

  Widget _lineCard(bool expired, bool blocked, {bool embedded = false}) {
    final denial = ref.watch(_homeSubscriptionProvider).denial;
    final outerTap = embedded && blocked && widget.onTapToNodes != null;
    final line = XbLineCard(
      embedded: embedded,
      expired: expired,
      onTapToNodes: outerTap ? null : widget.onTapToNodes,
      blockedWithoutNodes: blocked,
      blockedReason: switch (denial) {
        XbSyncOutcome.trafficExhausted => '流量已用尽，去节点页查看',
        XbSyncOutcome.authExpired => '登录已过期，请重新登录',
        XbSyncOutcome.noSubscription => '暂无可用套餐，去节点页查看',
        _ => null,
      },
    );
    if (!embedded) return line;
    final card = _DesktopInfoCard(
      icon: Icons.lan_outlined,
      title: '当前线路',
      child: line,
    );
    if (!outerTap) return card;
    return InkWell(
      onTap: () => widget.onTapToNodes!(null, null),
      borderRadius: BorderRadius.circular(XbTokens.rLg),
      child: card,
    );
  }

  /// 移动端单列。
  Widget _buildMobileBody({
    required bool isGuest,
    required bool expired,
    required bool blocked,
    required int? latencyMs,
    required ColorScheme scheme,
  }) {
    final preparing = !ref.watch(bootstrapReadyProvider);
    final short = MediaQuery.sizeOf(context).height <= 680;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // AppBar 标题「MyClient」+ 右侧更新提示（有新版时）。
          const _HomeHeader(),
          const XbProxyFailureNotice(),
          XbPanelNotice(child: isGuest ? null : const XbHomeSyncNotice()),
          SizedBox(height: short ? 12 : 24),
          Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 品牌红光晕（原型 `.aura`）：球后径向辉光，未连接也显示（与桌面 hero 一致）。
                if (Theme.of(context).platform != TargetPlatform.android)
                  Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            scheme.primary.withValues(alpha: 0.20),
                            scheme.primary.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                XbConnectOrb(
                  showLock: isGuest && !preparing,
                  guest: isGuest,
                  expired: expired,
                  connectedWarning: _connectedWarning(desktop: false),
                  blockedWithoutNodes: blocked,
                  onBlocked: _checkConnectBlock,
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _quota(isGuest, preparing),
          const SizedBox(height: 12),
          XbSpeedCard(latencyMs: latencyMs),
          const SizedBox(height: 12),
          if (isGuest)
            _GuestStore(onTap: widget.onTapShop)
          else
            _lineCard(expired, blocked),
          SizedBox(height: short ? 8 : 20),
          const XbModeSegment(),
          // 出口 IP 卡（原型 .ipcard，代理模式段下方）。所有态显示（与登录无关）。
          const XbIpCard(),
        ],
      ),
    );
  }

  /// 桌面双栏：左侧连接球、套餐与速率，右侧线路、代理模式和出口信息。
  Widget _buildDesktopBody({
    required bool isGuest,
    required bool expired,
    required bool blocked,
    required int? latencyMs,
    required double availWidth,
  }) {
    final preparing = !ref.watch(bootstrapReadyProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 固定标题栏（原型 .chd）：标题「首页」+ 右侧更新胶囊，底部分隔线。
        XbContentHeader(
          title: '首页',
          trailing: _HomeUpdatePill(
            large: true,
            noticeInset: ((availWidth - 56 - xbContentMaxWidth(availWidth)) / 2).clamp(0.0, double.infinity),
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 24, 28, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: xbContentMaxWidth(availWidth),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const XbProxyFailureNotice(centered: true),
                    XbPanelNotice(
                      centered: true,
                      child: isGuest ? null : const XbHomeSyncNotice(centered: true),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 左栏在所有连接状态下保持相同结构。
                        Expanded(
                          flex: 56,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _HomeHeroCard(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Center(
                                      child: XbConnectOrb(
                                        size: 196,
                                        showLock: isGuest && !preparing,
                                        guest: isGuest,
                                        expired: expired,
                                        connectedWarning: _connectedWarning(desktop: true),
                                        blockedWithoutNodes: blocked,
                                        statusBelow: true,
                                        onBlocked: _checkConnectBlock,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    _quota(isGuest, preparing),
                                    const SizedBox(height: 20),
                                    XbSpeedCard(latencyMs: latencyMs, desktop: true),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 22),
                        // 右栏：当前线路（已登录）/ 代理模式 / 出口信息，各自成「带标题卡」。
                        Expanded(
                          flex: 44,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (isGuest)
                                _DesktopInfoCard(
                                  icon: Icons.storefront,
                                  title: '套餐',
                                  child: _GuestStore(onTap: widget.onTapShop, embedded: true),
                                )
                              else
                                _lineCard(expired, blocked, embedded: true),
                              const SizedBox(height: 14),
                              _DesktopInfoCard(
                                icon: Icons.tune,
                                title: '代理模式',
                                onInfo: () => showModeInfoDialog(context),
                                child: const XbModeSegment(showTitle: false),
                              ),
                              const SizedBox(height: 14),
                              const _DesktopInfoCard(
                                icon: Icons.public,
                                title: '出口信息',
                                child: XbIpCard(embedded: true),
                              ),
                              const SizedBox(height: 14),
                              // 网络接管方式（桌面专属）：系统代理 / 虚拟网卡(TUN) 两个独立开关。
                              _DesktopInfoCard(
                                icon: Icons.settings_ethernet,
                                title: '网络接管方式',
                                onInfo: () => showTakeoverInfoSheet(context),
                                child: const _TakeoverOptions(),
                              ),
                            ],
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
}

class XbProxyFailureNotice extends ConsumerWidget {
  const XbProxyFailureNotice({super.key, this.centered = false});
  final bool centered;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(xbProxyQueueProvider);
    if (queue == null) return const SizedBox.shrink();
    return ValueListenableBuilder<SystemProxyResult?>(
      valueListenable: queue.result,
      builder: (_, result, _) {
        final enabling = result == SystemProxyResult.enableFailed;
        if (!enabling && result != SystemProxyResult.disableFailed) {
          return const SizedBox.shrink();
        }
        return XbPlanNoticeCard(
          centered: centered,
          urgent: true,
          icon: Icons.warning_amber_rounded,
          title: enabling ? '系统代理设置未完成' : '系统代理关闭未完成',
          desc: enabling ? '部分应用可能未使用代理' : '部分应用可能仍在使用代理',
          actionLabel: '重试',
          onTap: () => ref.read(xbTakeoverAdapterProvider).retrySystemProxy(ref),
        );
      },
    );
  }
}

/// One notice for independent account and announcement reads. The underlying
/// providers still own recovery, and a successful source is never retried here.
class XbHomeSyncNotice extends ConsumerWidget {
  const XbHomeSyncNotice({super.key, this.centered = false});
  final bool centered;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(userProfileProvider);
    final notice = ref.watch(noticeStateProvider);
    if (!account.hasError && !notice.hasError) return const SizedBox.shrink();
    final both = account.hasError && notice.hasError;
    final offline = ref.watch(interfaceUnavailableProvider);
    final busy = (account.hasError && account.isLoading) || (notice.hasError && notice.isLoading);
    return XbPlanNoticeCard(
      centered: centered, urgent: false, icon: Icons.access_time,
      title: both ? '资料暂未更新' : account.hasError ? '账号资料暂未更新' : '公告暂未更新',
      desc: offline ? '请连接网络后刷新' : both ? '账号资料和公告未能同步' : '未能同步，可稍后刷新',
      actionLabel: busy ? '刷新中' : '刷新',
      onTap: offline || busy ? null : () {
        final a = ref.read(userProfileProvider);
        final n = ref.read(noticeStateProvider);
        if (a.hasError && !a.isLoading) ref.invalidate(userProfileProvider);
        if (n.hasError && !n.isLoading) ref.invalidate(noticeStateProvider);
      },
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader();

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsetsDirectional.only(start: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // 左侧品牌名；右侧由更新与公告共用。
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(7),
                  child: Image.asset('assets/images/icon.png', width: 26, height: 26,
                      fit: BoxFit.contain, excludeFromSemantics: true),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    XboardConfig.current.appName,
                    style: Theme.of(context).textTheme.headlineSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          // 右：更新可用时优先展示版本提示。
          const _HomeUpdatePill(),
        ],
      ),
    );
  }
}

/// 有更新时打开更新弹窗，否则显示公告入口。
/// 桌面 [large]=true：字号 13 + 更大内距（PC 空间充裕，提示更醒目，原型 .update-pill）。
class _HomeUpdatePill extends StatelessWidget {
  const _HomeUpdatePill({this.large = false, this.noticeInset = 0});

  final bool large;
  final double noticeInset;

  @override
  Widget build(BuildContext context) {
    return Consumer(
      builder: (ctx, r, _) {
        final update = r.watch(availableUpdateProvider);
        if (update == null) {
          return Padding(padding: EdgeInsetsDirectional.only(end: noticeInset), child: XbNoticePill(large: large));
        }
        final ink = XbTokens.of(ctx).onOk;
        return TextButton.icon(
          onPressed: () => showXbUpdateDialog(ctx, update),
          icon: Icon(Icons.circle, size: 6, color: ink),
          label: Text(
            '有新版本啦',
            style: TextStyle(fontSize: large ? 13 : 12, fontWeight: FontWeight.w500, color: ink),
          ),
        );
      },
    );
  }
}

class _GuestStore extends StatelessWidget {
  const _GuestStore({this.onTap, this.embedded = false});
  final VoidCallback? onTap;
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final body = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(XbTokens.rCard),
      child: Padding(
        padding: embedded
            ? const EdgeInsets.symmetric(vertical: 2)
            : const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        child: Row(children: [
          Icon(Icons.storefront_outlined, color: t.onv),
          const SizedBox(width: XbTokens.s3),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('查看套餐', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.on)),
              const SizedBox(height: 2),
              Text('无需登录即可浏览', style: TextStyle(fontSize: 12, color: t.onv)),
            ],
          )),
          Icon(Icons.chevron_right, color: t.onv),
        ]),
      ),
    );
    return embedded ? body : Card(color: t.card, elevation: 0, child: body);
  }
}

/// 桌面首页左栏连接球 hero 卡（原型 `.herocard`）：渐变面 + 细边 + 强阴影，连接球居中其中。
class _HomeHeroCard extends StatelessWidget {
  const _HomeHeroCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [t.sf2, t.card],
        ),
        borderRadius: BorderRadius.circular(XbTokens.rLg),
        border: Border.all(color: t.line),
        boxShadow: t.shadow2,
      ),
      child: Stack(
        children: [
          // 品牌红径向光晕（原型 `.herocard .glow`）：球后顶部居中淡红辉光，营造「泛红」科技感。
          Positioned(
            top: -26,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                width: 380,
                height: 380,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      scheme.primary.withValues(alpha: 0.13),
                      scheme.primary.withValues(alpha: 0.0),
                    ],
                    stops: const [0.0, 0.64],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 30, 24, 26),
            child: Center(child: child),
          ),
        ],
      ),
    );
  }
}


/// 桌面右栏「带标题信息卡」（原型 `.icard` + `.ttl`）：标题行（图标 + 标签）+ 内容。
class _DesktopInfoCard extends StatelessWidget {
  const _DesktopInfoCard({
    required this.icon,
    required this.title,
    required this.child,
    this.onInfo,
  });

  final IconData icon;
  final String title;
  final Widget child;

  /// 非空 → 标题右侧显示 ⓘ 说明按钮（如代理模式说明，参考移动端）。
  final VoidCallback? onInfo;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(XbTokens.rLg),
        border: Border.all(color: t.line),
        boxShadow: t.shadow1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: t.onv),
              const SizedBox(width: 6),
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: t.onv,
                  letterSpacing: 0.3,
                ),
              ),
              if (onInfo != null)
                InkWell(
                  onTap: onInfo,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: Icon(Icons.help_outline, size: 15, color: t.onv),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

/// 网络接管方式选项（桌面专属）：系统代理 / 虚拟网卡(TUN) 两个独立开关，
/// 经 [xbTakeoverAdapterProvider] 收口读写（适配层铁律）。两者互不互斥、可同时开。
class _TakeoverOptions extends ConsumerWidget {
  const _TakeoverOptions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adapter = ref.watch(xbTakeoverAdapterProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _TakeoverRow(
          icon: Icons.shuffle,
          label: '系统代理',
          value: adapter.systemProxyEnabled(ref),
          onChanged: (v) => adapter.setSystemProxy(ref, v),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Divider(height: 1, color: XbTokens.of(context).hair),
        ),
        _TakeoverRow(
          icon: Icons.lan_outlined,
          label: '虚拟网卡 (TUN)',
          value: adapter.tunEnabled(ref),
          onChanged: (v) => adapter.setTun(ref, v),
        ),
      ],
    );
  }
}

/// 单个接管开关行：方形图标徽标 + 名称 + Switch（原型 .tkrow）。
class _TakeoverRow extends StatelessWidget {
  const _TakeoverRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          XbIconBadge(
            icon: icon,
            size: 36,
            radius: XbTokens.rMd,
            background: t.sfc,
            iconColor: t.onv,
            iconSize: 19,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: t.on,
              ),
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ],
      ),
    );
  }
}
