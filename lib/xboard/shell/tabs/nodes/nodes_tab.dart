/// 形态 A 节点 Tab（spec `xboard-form-a-ui-revamp` / W4.1·W4.2 / R4.1-R4.7）。
///
/// 组装：刷新按钮（R4.5，重拉订阅）+ 自绘分组/节点行（[XbNodeGroup]，原型 `.node` 列表行）+
/// 空态引导续费（R4.6）+ 游客引导（R4.7）。
///
/// **加而不改**：不再复用 FlClash `ProxyGroupView`/`ProxyCard`（网格卡），改自绘列表行；
/// 内核数据（延迟/选中/选择/测速）经 [XbNodesAdapter] 收口（适配层铁律），不直接碰 `lib/views/**`。
library;

import 'dart:async';
import '../../../providers/subscription_sync_status.dart';
import '../../../providers/xboard_connectivity_provider.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/models/xb_domain_subscription.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/navigation/plan_navigation.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart';
import 'package:fl_clash/xboard/widgets/xb_feedback.dart' show xbToast, xbRefreshSuccess, xbRefreshFailure;
import 'package:fl_clash/xboard/widgets/xb_refresh_throttle_guard.dart';
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import 'package:prism_ui/prism_ui.dart' show AppRadius, AppTextStyle;
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbGradientAction;

import '../../../../ui/icons/icons.dart'
    show AppGlyphs, Glyph, GlyphIcon, GlyphPolyline, GlyphRole, GlyphVertex;
import '../../adapters/xb_nodes_adapter.dart';
import '../../adapters/xb_group_tabs.dart';
import '../../widgets/xb_responsive.dart';
import '../../widgets/xb_tab_refresh_indicator.dart';
import 'xb_node_group.dart';
import 'xb_group_delay_action.dart';
import 'xb_node_capsule_action.dart';

/// 节点 Tab。
class NodesTab extends ConsumerStatefulWidget {
  const NodesTab({
    super.key,
    this.onTapRenew,
    this.onTapLogin,
    this.targetGroup,
    this.targetNode,
    this.targetNonce = 0,
  });

  /// 空态点击续费（可注入；默认请求所在外壳的商店）。
  final VoidCallback? onTapRenew;

  /// 游客点击登录（shell 注入）。
  final VoidCallback? onTapLogin;

  /// 从首页「当前线路」进入时的目标分组名（打开即切到该分组）。null = 不定向。
  final String? targetGroup;

  /// 目标节点名（在分组内滚动到该节点并尽量上下居中）。
  final String? targetNode;

  /// 定向请求序号（shell 每次点线路卡自增）：用于即便目标相同也能再次触发定位。
  final int targetNonce;

  @override
  ConsumerState<NodesTab> createState() => _NodesTabState();
}

class _NodesTabState extends ConsumerState<NodesTab>
    with XbRefreshThrottleGuard {
  /// 正在刷新节点（重拉订阅 + 解密 + 写入新 profile）。期间刷新按钮禁用并显示忙态；
  /// 旧节点保留显示（不清空），写入成功后 profile 重载自动覆盖。
  bool _refreshing = false;
  int _refreshGeneration = 0;
  Object? _readOwner;
  Timer? _waitTimer;
  Completer<void>? _uiWait;

  void _releaseReadWait() {
    _waitTimer?.cancel();
    _waitTimer = null;
    final wait = _uiWait;
    _uiWait = null;
    if (wait != null && !wait.isCompleted) wait.complete();
  }

  @override
  void dispose() {
    _readOwner = null;
    _releaseReadWait();
    super.dispose();
  }

  /// 当前选中的分组名（顶部 tab）。null = 用首个可见分组。
  String? _selectedGroup;
  bool? _lastGlobalMode;
  PageStorageBucket _groupScrollStorage = PageStorageBucket();

  /// 待定位到的节点名（传给 XbNodeGroup 滚动居中）；消费后清空（只定位一次）。
  String? _pendingScrollNode;

  /// 已处理的定向请求序号（避免重复定位）。
  int _handledNonce = 0;

  @override
  void initState() {
    super.initState();
    _applyTarget();
  }

  @override
  void didUpdateWidget(covariant NodesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.targetNonce != _handledNonce) {
      setState(_applyTarget);
    }
  }

  /// 应用首页传入的定向：切到目标分组 + 记录待滚动节点。
  void _applyTarget() {
    _handledNonce = widget.targetNonce;
    if (widget.targetGroup != null) {
      _selectedGroup = widget.targetGroup;
      _pendingScrollNode = widget.targetNode;
    }
  }

  /// 刷新 = 重拉订阅并解密写入新节点（2-A）。await sync(force) 拿状态码：
  /// ok=写入新 profile；subscriptionExpired/noSubscription/trafficExhausted/authExpired=
  /// 加密订阅端点的服务端真相（插件 40304/40305/40307/4030x）。据此出文案并发布共享结果，
  /// A successful sync only rechecks account data when a local denial still blocks the list.
  Future<void> _refreshNodes() {
    if (_readOwner != null) {
      if (!_refreshing) xbToast(context, '线路同步仍在后台进行，请稍候');
      return Future.value();
    }
    final owner = _readOwner = Object();
    final wait = _uiWait = Completer<void>();
    _waitTimer = Timer(const Duration(seconds: 20), () {
      if (!mounted || !identical(owner, _readOwner)) return;
      _releaseReadWait();
      setState(() => _refreshing = false);
      xbToast(context, '网络响应较慢，线路将在后台继续同步');
    });
    unawaited(_runRefreshNodes().whenComplete(() {
      if (identical(owner, _readOwner)) {
        _readOwner = null;
        _releaseReadWait();
      }
    }));
    return wait.future;
  }

  Future<void> _runRefreshNodes() async {
    if (ref.read(authStateProvider) != AuthState.authenticated) return;
    if (_refreshing) return;
    if (ref.read(interfaceUnavailableProvider)) {
      xbRefreshFailure(context, '未检测到网络连接，请连接网络后重试');
      return;
    }
    if (throttled) {
      xbToast(context, '节点刚刷新过，请稍后再试');
      return;
    }
    final auth = ref.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final ticket = ++_refreshGeneration;
    bool ownsPage() => mounted && ticket == _refreshGeneration &&
        identical(ref.read(authStateProvider.notifier), auth) && auth.sessionRevision == revision &&
        ref.read(authStateProvider) == AuthState.authenticated;
    setState(() => _refreshing = true);
    var outcome = XbSyncOutcome.failed;
    final status = ref.read(subscriptionSyncStatusProvider.notifier);
    final before = status.completion;
    XboardSubscriptionService? sync;
    try {
      final currentSync = ref.read(subscriptionServiceProvider);
      sync = currentSync;
      outcome = await currentSync.sync(force: true);
    } catch (_) {
      // 永不抛（Property 1）；当作失败处理。
    }
    try {
      if (!ownsPage()) return;
      if (sync != null && !identical(sync, ref.read(subscriptionServiceProvider))) return;
      final latest = ref.read(subscriptionSyncStatusProvider);
      if (outcome != XbSyncOutcome.ok || status.completion == before || latest?.outcome == XbSyncOutcome.ok) {
        status.publish(outcome, revision);
      }
      if (outcome == XbSyncOutcome.ok && ref.read(subscriptionSyncStatusProvider)?.outcome == XbSyncOutcome.ok) {
        final hold = ref.read(nodeProfileHoldProvider.notifier);
        final sub = hold.forRevision(revision) ?? ref.read(userProfileProvider).asData?.value;
        if (sub != null && (_isExpired(sub) || _isExhausted(sub))) {
          hold.hold(sub);
          final accountService = ref.read(xboardServiceProvider);
          bool ownsRecheck() => ownsPage() &&
              identical(sync, ref.read(subscriptionServiceProvider)) &&
              identical(accountService, ref.read(xboardServiceProvider));
          try {
            ref.invalidate(userProfileProvider);
            await ref.read(userProfileProvider.future);
            if (!ownsRecheck()) return;
          } catch (_) {
            if (!ownsRecheck()) return;
            if (mounted && ref.read(subscriptionSyncStatusProvider)?.outcome == XbSyncOutcome.ok) {
              xbRefreshFailure(context, '账号资料未能更新，请稍后重试');
            }
            return;
          }
        }
      }
      if (!ownsPage() || (sync != null && !identical(sync, ref.read(subscriptionServiceProvider)))) return;
      if (outcome == XbSyncOutcome.ok) {
        startThrottle();
        if (mounted && ref.read(subscriptionSyncStatusProvider)?.outcome == XbSyncOutcome.ok) {
          xbRefreshSuccess(context, '节点信息已安全更新');
        }
      }
    } finally {
      if (mounted && ticket == _refreshGeneration) setState(() => _refreshing = false);
    }
    if (mounted && outcome == XbSyncOutcome.refreshQueued) {
      xbToast(context, '刷新已排队，旧配置清理完成后会自动继续');
      return;
    }
    if (mounted && outcome == XbSyncOutcome.waitingForCore) {
      xbToast(context, ref.read(subscriptionCoreDisconnectedProvider)
          ? '代理内核未连接，请先重启内核'
          : '正在启动代理内核，就绪后会自动更新线路');
      return;
    }
    if (mounted && outcome == XbSyncOutcome.confirmationPending) {
      xbToast(context, '线路已写入，账号归属待确认');
      return;
    }
    if (mounted && outcome != XbSyncOutcome.ok) {
      final msg = switch (outcome) {
        XbSyncOutcome.coreUnavailable => '本机代理内核未就绪，暂时无法校验线路',
        XbSyncOutcome.subscriptionExpired => '套餐已过期，请前往续费 / 购买',
        XbSyncOutcome.trafficExhausted => '本周期流量已用尽，请重置流量或更改套餐',
        XbSyncOutcome.noSubscription => '当前套餐无可用线路，请购买套餐',
        XbSyncOutcome.authExpired => '登录已过期，请重新登录',
        _ => '节点信息刷新失败，请稍后重试',
      };
      xbRefreshFailure(context, msg);
    }
  }

  /// 套餐是否已过期（expiredAt 非空且不在未来）。expiredAt==null = 长期有效（不算过期）。
  bool _isExpired(XbDomainSubscription sub) =>
      sub.expiredAt != null && !sub.expiredAt!.isAfter(DateTime.now());
  bool _isExhausted(XbDomainSubscription sub) =>
      !sub.hasNoPlan && sub.totalBytes > 0 && sub.usedBytes >= sub.totalBytes;

  /// 决定是否渲染空态及哪一种（清空节点）。综合两路信号，取「更差」者，优先级 过期 > 无套餐 > 用尽：
  /// ① 当前会话共享同步结果：加密订阅端点的服务端真相（手动或后台）；
  /// ② 本地 [sub]（userProfile）：冷启动尚无刷新结果、或「我的」页刚刷新过账号信息时的兜底。
  /// 返回 null = 不强制空态（交给 nodesView：有节点则展示，无则走通用空态）。
  Widget? _resolveEmptyBody(XbDomainSubscription? sub) {
    final status = ref.watch(subscriptionSyncStatusProvider);
    final o = status?.revision == ref.read(authStateProvider.notifier).sessionRevision
        ? status?.outcome : null;
    final localExpired = sub != null && _isExpired(sub);
    // 用尽判定带 totalBytes>0 守卫：避免「不限量套餐 totalBytes==0」被误判为用尽。
    final localExhausted = sub != null && _isExhausted(sub);

    // 过期（最高优先）：服务端 40304 或本地过期。
    if (o == XbSyncOutcome.authExpired) {
      return const XbEmptyState(icon: Icons.lock_outline, title: '登录已过期', description: '请重新登录后同步线路。');
    }
    if (o == XbSyncOutcome.subscriptionExpired || o == XbSyncOutcome.noSubscription) {
      return _EmptyNodes(onTapRenew: _openShop);
    }
    // 流量用尽：服务端 40307 或本地用尽。
    if (o == XbSyncOutcome.trafficExhausted) return _exhaustedBody();
    if (localExpired) return _EmptyNodes(onTapRenew: _openShop);
    if (localExhausted) {
      return _exhaustedBody();
    }
    return null;
  }

  void _openShop() =>
      (widget.onTapRenew ?? () => openCurrentPlanRenew(context, ref))();

  /// 流量用尽空态体；重置包点击时读取本账户套餐。
  Widget _exhaustedBody() {
    return _ExhaustedNodes(
      onBuyResetPack: () => openCurrentTrafficReset(context, ref),
      onBuyPlan: _openShop,
    );
  }

  /// 空态外壳：顶部标题栏（含刷新节点）+ 居中空态体。
  /// 无可用线路 / 套餐过期 / 流量用尽三种空态共用（结构一致，仅 body 不同）。
  Widget _emptyShell(Widget body) {
    return Column(
      children: [
        _NodesHeader(
          onRefresh: _refreshNodes,
          refreshing: _refreshing,
          cooldownSec: cooldownSeconds,
        ),
        Expanded(
          child: XbTabRefreshIndicator(
            onRefresh: _refreshNodes,
            // 空态自身已有滚动容器：只调整其物理规则，不再嵌套另一层滚动。
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                physics: const AlwaysScrollableScrollPhysics(),
              ),
              child: body,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AuthState>(authStateProvider, (previous, next) {
      if (previous != next) {
        setState(() {
          _refreshGeneration++;
          _readOwner = null;
          _releaseReadWait();
          _refreshing = false;
          _groupScrollStorage = PageStorageBucket();
          ref.read(subscriptionSyncStatusProvider.notifier).clear();
        });
        resetThrottle();
      }
    });
    final isGuest = ref.watch(authStateProvider) != AuthState.authenticated;
    if (isGuest) {
      final android = Theme.of(context).platform == TargetPlatform.android;
      return LayoutBuilder(
        builder: (context, constraints) {
          final mobile = android && !xbIsDesktopWidth(constraints.maxWidth);
          return ColoredBox(
            color: XbTokens.of(context).sf,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (mobile)
                  const _NodesHeader()
                else
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 14, 20, 10),
                    child: XbScreenTitle('选择线路'),
                  ),
                Expanded(
                  child: _GuestNodes(
                    onTapLogin: widget.onTapLogin,
                    mobile: mobile,
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    // 节点可用性以当前会话的共享同步结果为准，辅以本地 userProfile。
    // 兜底（冷启动尚无刷新结果时）。取两者「更差」的信号 → 任一指示过期/无套餐/用尽即清空节点。
    final profile = ref.watch(userProfileProvider);
    ref.watch(nodeProfileHoldProvider);
    final sub = ref.read(nodeProfileHoldProvider.notifier)
            .forRevision(ref.read(authStateProvider.notifier).sessionRevision) ??
        profile.asData?.value;
    final emptyBody = _resolveEmptyBody(sub);
    if (emptyBody != null) return _emptyShell(emptyBody);

    final adapter = ref.watch(xbNodesAdapterProvider);
    final view = adapter.nodesView(ref);

    final brandB = XboardConfig.current.flavorId == 'brand_b';
    final policy = !brandB ? XbGroupPolicy.normal :
        view.isGlobal ? XbGroupPolicy.global : XbGroupPolicy.rule;
    if (_lastGlobalMode != view.isGlobal) {
      if (!brandB && view.isGlobal && (_lastGlobalMode != null || _selectedGroup == null)) {
        _selectedGroup = view.preferredGroupName;
      }
      _lastGlobalMode = view.isGlobal;
    }

    // 无节点时保留空态，刷新状态由顶部按钮表达。
    final groups = policy == XbGroupPolicy.rule
        ? view.groups.where((group) => group.name != 'GLOBAL').toList()
        : view.groups;
    if (groups.isEmpty) {
      final phase = ref.watch(nodeReadPhaseProvider);
      if ((phase == NodeReadPhase.waitingForCore || phase == NodeReadPhase.coreUnavailable) &&
          ref.watch(subscriptionCoreDisconnectedProvider)) {
        return _emptyShell(const XbEmptyState(
          icon: Icons.link_off,
          title: '代理内核未连接',
          description: '请先重启代理内核，连接后会自动继续同步线路。',
        ));
      }
      if (phase == NodeReadPhase.refreshQueued) {
        return _emptyShell(const XbEmptyState(
          icon: Icons.hourglass_empty,
          title: '线路刷新已排队',
          description: '旧配置清理完成后会自动继续。',
        ));
      }
      if (phase == NodeReadPhase.waitingForCore) {
        return _emptyShell(const XbEmptyState(
          icon: Icons.hourglass_empty,
          title: '正在启动代理内核',
          description: '内核就绪后会自动继续同步线路。',
        ));
      }
      if (phase == NodeReadPhase.coreUnavailable) {
        return _emptyShell(const XbEmptyState(
          icon: Icons.hourglass_empty,
          title: '本机代理内核未就绪',
          description: '内核就绪后会继续同步线路。',
        ));
      }
      if (phase != NodeReadPhase.idle || ref.watch(interfaceUnavailableProvider) ||
          profile.hasError || profile.isLoading) {
        final loading = phase == NodeReadPhase.loading || (phase != NodeReadPhase.failed && profile.isLoading);
        return _emptyShell(XbEmptyState(
          icon: loading ? Icons.sync : Icons.cloud_off,
          title: loading ? '正在获取线路' : '线路暂未同步',
          description: loading ? '请稍候，正在获取当前账号的线路。' : '请检查网络后刷新节点。',
        ));
      }
      if (sub != null && sub.planId == null && sub.totalBytes == 0) {
        return _emptyShell(_EmptyNodes(onTapRenew: _openShop));
      }
      return _emptyShell(const XbEmptyState(
        icon: Icons.hourglass_empty,
        title: '线路准备中',
        description: '当前还没有可显示的节点，请稍候或刷新线路。',
      ));
    }

    // Preserve browsing, then use the upstream entry if the selected group disappeared.
    if (policy == XbGroupPolicy.global && !groups.any((group) => group.name == 'GLOBAL')) {
      return _emptyShell(const XbEmptyState(icon: Icons.hourglass_empty,
        title: '线路准备中', description: '正在等待全局策略组。'));
    }
    final preferred = groups.firstWhere(
      (g) => g.name == view.preferredGroupName,
      orElse: () => groups.first,
    );
    final current = groups.firstWhere(
      (g) => g.name == (policy == XbGroupPolicy.global ? 'GLOBAL' : _selectedGroup),
      orElse: () => preferred,
    );

    // Preserve home-to-node navigation after switching groups.
    final scrollNode =
        (_pendingScrollNode != null &&
            current.nodes.any((n) => n.name == _pendingScrollNode))
        ? _pendingScrollNode
        : null;
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    final android = Theme.of(context).platform == TargetPlatform.android;
    return LayoutBuilder(
      builder: (context, bounds) {
        final desktop = !android;
        // With the rail removed, two 240px cards also fit beside a desktop sidebar.
        const twoCardsWidth = 20 * 2 + 240 * 2 + 9;
        final gridFits = desktop
            ? bounds.maxWidth >= twoCardsWidth
            : xbIsDesktopWidth(bounds.maxWidth);
        final columns = gridFits ? 2 : 1;
        final singleToolbar = desktop && bounds.maxWidth >= 380;
        final pager = XbGroupTabs(
          key: ValueKey((revision, view.isGlobal)),
          groups: groups,
          policy: policy,
          selected: current.name,
          targetNonce: _handledNonce,
          toolbarBuilder: singleToolbar
              ? (context, group, strip) => _NodesHeader(
                  onRefresh: _refreshNodes,
                  refreshing: _refreshing,
                  cooldownSec: cooldownSeconds,
                  group: group,
                  strip: strip,
                )
              : null,
          headerBuilder: (context, group) => _NodesHeader(
            onRefresh: _refreshNodes,
            refreshing: _refreshing,
            cooldownSec: cooldownSeconds,
            group: group,
          ),
          onSelected: (name) {
            if (!mounted ||
                ref.read(authStateProvider) != AuthState.authenticated ||
                ref.read(authStateProvider.notifier).sessionRevision !=
                    revision) {
              return;
            }
            setState(() => _selectedGroup = name);
          },
          groupBuilder: (context, group) => PageStorage(
            bucket: _groupScrollStorage,
            child: KeyedSubtree(
              key: PageStorageKey((revision, group.name)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (desktop)
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 10, 20, 6),
                      child: Text(
                        '节点列表',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  Expanded(
                    child: XbTabRefreshIndicator(
                      onRefresh: _refreshNodes,
                      child: XbNodeGroup(
                        key: ValueKey(group.name),
                        group: group,
                        columns: group.kind == XbGroupKind.relay ? 1 : columns,
                        showDelayAction: false,
                        scrollToNode: group.name == current.name
                            ? scrollNode
                            : null,
                        scrollNonce: _handledNonce,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: xbContentMaxWidth(bounds.maxWidth),
            ),
            child: pager,
          ),
        );
      },
    );
  }
}

/// 「选择线路」标题栏：游客态没有操作，移动有分组时显示双操作胶囊。
class _NodesHeader extends StatelessWidget {
  const _NodesHeader({
    this.onRefresh,
    this.refreshing = false,
    this.cooldownSec = 0,
    this.group,
    this.strip,
  });

  final VoidCallback? onRefresh;
  final bool refreshing;
  final int cooldownSec;
  final XbGroupSummary? group;
  final Widget? strip;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final group = this.group;
    final onRefresh = this.onRefresh;
    final title = Text(
      '选择线路',
      style: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: t.on,
      ),
    );

    return Container(
      constraints: const BoxConstraints(minHeight: 58),
      decoration: strip == null
          ? null
          : BoxDecoration(
              color: t.card,
              border: Border(bottom: BorderSide(color: t.hair)),
            ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            if (strip != null) ...[
              title,
              const SizedBox(width: 8),
              Expanded(child: strip!),
            ] else
              Expanded(child: title),
            if (group != null &&
                group.nodes.isNotEmpty &&
                onRefresh != null) ...[
              const SizedBox(width: 8),
              Stack(
                key: const ValueKey('nodes-action-capsule'),
                alignment: Alignment.center,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    child: Container(
                      key: const ValueKey('nodes-action-capsule-face'),
                      height: 36,
                      decoration: BoxDecoration(
                        color: t.card,
                        borderRadius: AppRadius.xl,
                        border: strip == null
                            ? null
                            : Border.all(color: t.line),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        XbGroupDelayAction(group: group, compact: true),
                        SizedBox(
                          key: const ValueKey('nodes-action-divider'),
                          width: 1,
                          height: 16,
                          child: ColoredBox(color: t.line),
                        ),
                        _NodesRefreshAction(
                          onRefresh: onRefresh,
                          refreshing: refreshing,
                          cooldownSec: cooldownSec,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ] else if (onRefresh != null)
              _NodesRefreshAction(
                onRefresh: onRefresh,
                refreshing: refreshing,
                cooldownSec: cooldownSec,
              ),
          ],
        ),
      ),
    );
  }
}

/// 「刷新节点」操作按钮（移动端标题行 / 桌面 .chd 标题栏共用）。
/// 刷新中独立转圈禁用，冷却仍可点；倒计时替换图标并保留操作名。
class _NodesRefreshAction extends StatelessWidget {
  const _NodesRefreshAction({
    required this.onRefresh,
    this.refreshing = false,
    this.cooldownSec = 0,
  });

  final VoidCallback onRefresh;
  final bool refreshing;
  final int cooldownSec;
  @override
  Widget build(BuildContext context) {
    final cooling = !refreshing && cooldownSec > 0;
    return XbNodeCapsuleAction(
      surfaceKey: const ValueKey('node-refresh-press-surface'),
      glyph: AppGlyphs.refresh,
      iconSize: 19,
      label: refreshing && Theme.of(context).platform != TargetPlatform.android
          ? '刷新中'
          : '刷新节点',
      description: refreshing
          ? '刷新中…'
          : cooling
          ? '刷新节点 ${cooldownSec}s'
          : '刷新节点',
      onTap: refreshing ? null : onRefresh,
      busy: refreshing,
      cooling: cooling,
      countdownSeconds: cooling ? cooldownSec : null,
    );
  }
}

/// 空态：无可用分组 → 引导续费 + 刷新重试（R4.6，复用 XbEmptyState）。
class _EmptyNodes extends StatelessWidget {
  const _EmptyNodes({this.onTapRenew});

  final VoidCallback? onTapRenew;

  @override
  Widget build(BuildContext context) {
    return _NodeAvailabilityPrompt(
      icon: Icons.cloud_off,
      title: '当前无可用线路',
      description: '套餐可能已到期或未生效，\n续费 / 购买套餐后即可同步线路。',
      actionLabel: '前往续费 / 购买',
      actionIcon: Icons.shopping_cart,
      onAction: onTapRenew,
    );
  }
}

/// 游客态：移动版对照 `.guestcta`，其他空态与桌面照旧。
class _GuestNodes extends _NodePrompt {
  const _GuestNodes({required super.mobile, VoidCallback? onTapLogin})
      : super(
          title: '登录后查看专属线路',
          description: '高速节点由服务端下发，\n登录账号即可同步全部线路。',
          icon: Icons.public,
          actionLabel: '立即登录',
          onAction: onTapLogin,
        );
}

class _NodePrompt extends StatelessWidget {
  const _NodePrompt({
    required this.mobile, required this.title, required this.description,
    required this.icon, required this.actionLabel, this.actionIcon, this.onAction,
    this.secondaryLabel, this.onSecondary,
  });
  final bool mobile;
  final String title, description, actionLabel;
  final String? secondaryLabel;
  final IconData icon;
  final IconData? actionIcon;
  final VoidCallback? onAction, onSecondary;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final brand = Theme.of(context).colorScheme.primary;
    final accent = secondaryLabel != null ? XbTokens.warn : brand;
    final action = _NodePromptButton(label: actionLabel, icon: actionIcon, onPressed: onAction);
    const headline = AppTextStyle.headline;

    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          // The prototype centers the guest block in the upper 78% of the
          // body. Let it grow and scroll when fonts are large or space is short.
          constraints: BoxConstraints(minHeight: mobile ? constraints.maxHeight * 0.78 : 0),
          child: Center(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 32, vertical: mobile ? 14 : 54),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DecoratedBox(
                    key: actionIcon == null
                        ? ValueKey(mobile ? 'nodes-guest-badge' : 'nodes-desktop-guest-badge')
                        : null,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(XbTokens.rLg),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.alphaBlend(accent.withValues(alpha: 0.14), t.sfc),
                          t.sfc,
                        ],
                      ),
                    ),
                    child: SizedBox.square(
                      dimension: mobile ? 80 : 74,
                      child: Icon(icon, size: 36, color: accent),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: mobile ? headline.size : 18,
                      fontWeight: headline.weight,
                      color: t.on,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    description,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: AppTextStyle.footnote.size,
                      height: 1.65,
                      color: t.onv,
                    ),
                  ),
                  SizedBox(height: mobile ? 14 : 22),
                  if (secondaryLabel == null)
                    action
                  else
                    IntrinsicWidth(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          action,
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 50),
                              backgroundColor: Color.alphaBlend(brand.withValues(alpha: .09), t.card),
                              side: BorderSide(color: brand.withValues(alpha: .30)),
                            ),
                            icon: const Icon(Icons.shopping_cart, size: 18),
                            onPressed: onSecondary,
                            label: Text(secondaryLabel!),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NodePromptButton extends StatelessWidget {
  const _NodePromptButton({required this.label, required this.onPressed, this.icon});

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  static const _loginGlyph = Glyph([
    GlyphPolyline([
      GlyphVertex(12, 4),
      GlyphVertex(20, 4, 1.6),
      GlyphVertex(20, 20, 1.6),
      GlyphVertex(12, 20),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(3.5, 12),
      GlyphVertex(14.5, 12),
    ], role: GlyphRole.line),
    GlyphPolyline([
      GlyphVertex(10.5, 8),
      GlyphVertex(14.5, 12, 0.4),
      GlyphVertex(10.5, 16),
    ], role: GlyphRole.line),
  ], matchTextDirection: true);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final brand = theme.colorScheme.primary;
    const buttonText = AppTextStyle.subheadline;

    return XbGradientAction(
        key: icon == null ? const ValueKey('nodes-guest-login-gradient') : null,
        onPressed: onPressed,
        height: 50,
        padding: const EdgeInsets.symmetric(horizontal: 30, vertical: 12),
        keepMaterialDisabled: true,
        shadow: BoxShadow(
          color: brand.withValues(alpha: 0.32),
          offset: const Offset(0, 6),
          blurRadius: 16,
          spreadRadius: -8,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null)
              Icon(icon, size: 18)
            else const GlyphIcon(
              _loginGlyph,
              size: 18,
              fill: 1,
            ),
            const SizedBox(width: 7),
            Flexible(child: Text(label, textAlign: TextAlign.center,
                style: TextStyle(fontSize: buttonText.size, fontWeight: buttonText.emphasizedWeight))),
          ],
        ),
    );
  }
}

/// 流量用尽空态（原型桌面屏26b / 移动屏10a）：套餐流量已用尽 → 清空节点，引导
/// 购买流量包恢复本周期流量，或购买 / 更改套餐。复用 XbEmptyState（主+次按钮）。
class _ExhaustedNodes extends StatelessWidget {
  const _ExhaustedNodes({this.onBuyResetPack, this.onBuyPlan});

  /// 购买流量包（恢复本周期流量）。
  final VoidCallback? onBuyResetPack;

  /// 购买 / 更改套餐。
  final VoidCallback? onBuyPlan;

  @override
  Widget build(BuildContext context) {
    return _NodeAvailabilityPrompt(
      icon: Icons.warning_amber_rounded,
      title: '当前套餐流量已用尽',
      description: '流量用尽后线路暂不可用。\n可重置流量恢复本周期流量，或购买 / 更改其他套餐。',
      actionLabel: '重置流量',
      actionIcon: Icons.bolt,
      onAction: onBuyResetPack,
      secondaryLabel: '购买 / 更改套餐',
      onSecondary: onBuyPlan,
    );
  }
}

/// Narrow Android prompts share the guest panel's geometry; other surfaces
/// retain their existing empty-state layout and pull-to-refresh scroll view.
class _NodeAvailabilityPrompt extends StatelessWidget {
  const _NodeAvailabilityPrompt({
    required this.icon, required this.title, required this.description,
    required this.actionLabel, required this.actionIcon, this.onAction,
    this.secondaryLabel, this.onSecondary,
  });
  final IconData icon, actionIcon;
  final String title, description, actionLabel;
  final String? secondaryLabel;
  final VoidCallback? onAction, onSecondary;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      if (Theme.of(context).platform == TargetPlatform.android &&
          !xbIsDesktopWidth(constraints.maxWidth)) {
        return _NodePrompt(
          mobile: true, title: title, description: description, icon: icon,
          actionLabel: actionLabel, actionIcon: actionIcon, onAction: onAction,
          secondaryLabel: secondaryLabel, onSecondary: onSecondary,
        );
      }
      return XbEmptyState(
        icon: icon, title: title, description: description,
        actionLabel: actionLabel, actionIcon: actionIcon, onAction: onAction,
        secondaryLabel: secondaryLabel, secondaryIcon: Icons.shopping_cart,
        onSecondary: onSecondary,
      );
    },
  );
}
