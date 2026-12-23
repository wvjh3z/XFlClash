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
import 'package:flutter/foundation.dart' show defaultTargetPlatform, ValueListenable;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/providers/subscription_expiry.dart';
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
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbGradientAction, XbSecondaryAction;

import '../../../../ui/icons/icons.dart'
    show AppGlyphs, Glyph, GlyphIcon, GlyphPolyline, GlyphRole, GlyphVertex;
import '../../adapters/xb_nodes_adapter.dart';
import '../../adapters/xb_layout_adapter.dart' show xbWindowVisibleProvider;
import '../../adapters/xb_group_tabs.dart';
import '../../widgets/xb_responsive.dart';
import '../../widgets/xb_login_progress.dart';
import 'xb_node_group.dart';
import 'xb_node_art.dart';
import 'xb_group_delay_action.dart';
import 'xb_node_capsule_action.dart';

final _coreRecoveryActiveProvider = Provider.autoDispose<bool>((ref) =>
    defaultTargetPlatform == TargetPlatform.windows && ref.watch(xbCoreRefreshBlockedProvider));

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
  PageStorageBucket _groupScrollStorage = PageStorageBucket();

  /// Resolve once per home tap; later selection changes must not move the list.
  ({String group, String node})? _scrollTarget;
  int? _handledNonce;

  void _applyTarget(
    XbNodesAdapter adapter,
    XbNodesView view,
    ({String group, String node})? route,
  ) {
    if (_handledNonce == widget.targetNonce) return;
    final initial = _handledNonce == null;
    _handledNonce = widget.targetNonce;
    _scrollTarget = null;
    final group = widget.targetGroup;
    final node = widget.targetNode;
    if (group == null) {
      if (initial && !view.isGlobal) _selectedGroup = route?.group;
      return;
    }
    if (node == null) {
      if (!view.isGlobal) _selectedGroup = group;
      return;
    }
    // A home target can name a hidden leaf or a default candidate. Prefer
    // the visible readback; a candidate is only a navigation hint.
    if (view.isGlobal && route == null) {
      final hint = adapter.currentSelection(ref, firstHopOnly: true);
      if (hint case (group: final root?, node: final member?)) {
        _scrollTarget = (group: root, node: member);
      }
      return;
    }
    final target = route ?? (group: group, node: node);
    _scrollTarget = target;
    if (!view.isGlobal) _selectedGroup = target.group;
  }

  /// 刷新 = 重拉订阅并解密写入新节点（2-A）。await sync(force) 拿状态码：
  /// ok=写入新 profile；subscriptionExpired/noSubscription/trafficExhausted/authExpired=
  /// 加密订阅端点的服务端真相（插件 40304/40305/40307/4030x）。据此出文案并发布共享结果，
  /// A successful sync only rechecks account data when a local denial still blocks the list.
  Future<void> _refreshNodes() {
    // A tap on the previous frame can arrive before the header rebuilds.
    if (ref.read(_coreRecoveryActiveProvider)) return Future.value();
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
        final restriction = ref.read(nodeSubscriptionProvider);
        if (restriction.denial != null ||
            restriction.deadline?.isAfter(ref.read(expiryClockProvider)()) == false) {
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
        XbSyncOutcome.storageFull => '存储空间不足，请释放空间后刷新节点',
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

  /// 服务端拒绝优先；本会话的资料限制与首页共用，刷新失败也不能展示旧节点。
  Widget? _resolveEmptyBody() {
    final restriction = ref.watch(nodeSubscriptionProvider);
    final denial = restriction.denial;
    if (denial == XbSyncOutcome.authExpired) {
      return const XbEmptyState(icon: Icons.lock_outline, title: '登录已过期', description: '请重新登录后同步线路。');
    }
    if (denial == XbSyncOutcome.subscriptionExpired ||
        denial == XbSyncOutcome.noSubscription ||
        ref.watch(subscriptionExpiryProvider(restriction.deadline)).expired) {
      return _EmptyNodes(onTapRenew: _openShop);
    }
    if (denial == XbSyncOutcome.trafficExhausted) return _exhaustedBody();
    return null;
  }

  void _openShop() =>
      (widget.onTapRenew ?? () => openCurrentPlanRenew(context, ref))();

  /// 流量用尽空态体；重置包点击时读取本账户套餐。
  Widget _exhaustedBody() {
    return _ExhaustedNodes(
      onBuyResetPack: () => openCurrentTrafficReset(context, ref, fromNodes: true),
      onBuyPlan: _openShop,
    );
  }

  /// 空态外壳：顶部标题栏（含刷新节点）+ 居中空态体。
  /// 无可用线路 / 套餐过期 / 流量用尽三种空态共用（结构一致，仅 body 不同）。
  Widget _emptyShell(Widget body, {bool showHeaderRestart = true}) {
    return Column(
      children: [
        _NodesHeader(
          showRestart: showHeaderRestart,
          onRefresh: _refreshNodes,
          refreshing: _refreshing,
          cooldownSec: cooldownSeconds,
        ),
        Expanded(child: body),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    setThrottleVisible(TickerMode.valuesOf(context).enabled && ref.watch(xbWindowVisibleProvider));
    ref.listen<AuthState>(authStateProvider, (previous, next) {
      if (previous != next) {
        setState(() {
          _refreshGeneration++;
          _readOwner = null;
          _releaseReadWait();
          _refreshing = false;
          _selectedGroup = null;
          _scrollTarget = null;
          _handledNonce = widget.targetNonce;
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

    final emptyBody = _resolveEmptyBody();
    if (emptyBody != null) return _emptyShell(emptyBody);

    // The login session already owns the request and its retry. Never enqueue
    // a second forced sync just because the user switched to this tab.
    final adapter = ref.watch(xbNodesAdapterProvider);
    final progress = XbLoginProgress.nodesPanel(context);
    if (progress != null && !adapter.hasManualRoutes(ref)) {
      return Column(children: [
        const _NodesHeader(showRestart: false),
        Expanded(child: progress),
      ]);
    }

    final view = adapter.nodesView(ref);

    final policy = view.isGlobal ? XbGroupPolicy.global : XbGroupPolicy.rule;

    // 无节点时保留空态，刷新状态由顶部按钮表达。
    final entries = view.entryGroups;
    final groups = view.isGlobal ? view.groups : entries;
    if (groups.isEmpty || !adapter.canUseNodes(ref, listen: true)) {
      final profile = ref.watch(userProfileProvider);
      final phase = ref.watch(nodeReadPhaseProvider);
      if (phase == NodeReadPhase.storageFull) {
        return _emptyShell(const XbEmptyState(
          glyph: AppGlyphs.dns,
          title: '本机存储空间不足',
          description: '请释放空间后刷新节点。若仍失败，请完全退出客户端后重新打开。',
        ));
      }
      if (ref.watch(_coreRecoveryActiveProvider)) {
        final restarting = ref.watch(xbCoreResumingProvider);
        return _emptyShell(
          XbEmptyState(
            glyph: AppGlyphs.wifiOff,
            title: restarting ? '正在重启代理内核' : '代理内核未连接',
            description: restarting ? '请稍候，恢复后即可刷新线路。' : '请重启代理内核，恢复后即可刷新线路。',
            action: const XbCoreRestartAction(primary: true),
          ),
          showHeaderRestart: false,
        );
      }
      if ((phase == NodeReadPhase.waitingForCore || phase == NodeReadPhase.coreUnavailable) &&
          ref.watch(subscriptionCoreDisconnectedProvider)) {
        return _emptyShell(const XbEmptyState(
          glyph: AppGlyphs.wifiOff,
          title: '代理内核未连接',
          description: '请重启代理内核，恢复后即可刷新线路。',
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
          description: '如未自动恢复，请在内核就绪后刷新节点。',
        ));
      }
      if (phase == NodeReadPhase.applying) {
        return _emptyShell(const XbEmptyState(
          glyph: AppGlyphs.sync,
          title: '正在应用线路配置',
          description: '线路就绪后即可连接。',
        ));
      }
      if (phase != NodeReadPhase.idle || ref.watch(interfaceUnavailableProvider) ||
          profile.hasError || profile.isLoading) {
        final loading = phase == NodeReadPhase.loading || (phase != NodeReadPhase.failed && profile.isLoading);
        return _emptyShell(XbEmptyState(
          glyph: loading ? AppGlyphs.sync : AppGlyphs.cloudSync,
          title: loading ? '正在获取线路' : '线路暂未同步',
          description: loading ? '请稍候，正在获取当前账号的线路。' : '请检查网络后刷新节点。',
        ));
      }
      return _emptyShell(const XbEmptyState(
        icon: Icons.hourglass_empty,
        title: '线路准备中',
        description: '当前还没有可显示的节点，请稍候或刷新线路。',
      ));
    }

    if (entries.isEmpty) {
      return _emptyShell(const XbEmptyState(icon: Icons.hourglass_empty,
        title: '线路准备中', description: '正在等待全局策略组。'));
    }
    if (view.isGlobal && entries.single.nodes.isEmpty) {
      return _emptyShell(const XbEmptyState(
        glyph: AppGlyphs.cloudDownload,
        title: '当前无可用线路',
        description: '请刷新线路后重试。',
      ));
    }
    // Resolve every change, independently of the one-shot scroll request.
    final route = adapter.confirmedRoute(ref, isGlobal: view.isGlobal, entries: entries);
    _applyTarget(adapter, view, route);
    // Preserve browsing, then use the upstream entry if the selected group disappeared.
    final current = entries.firstWhere(
      (g) => g.name == _selectedGroup,
      orElse: () => entries.firstWhere(
        (g) => g.name == view.preferredGroupName,
        orElse: () => entries.first,
      ),
    );

    // Do not replay an old home tap when returning to a page or mode.
    final target = _scrollTarget;
    if (target != null && (current.name != target.group ||
        !current.nodes.any((n) => n.name == target.node))) {
      _scrollTarget = null;
    }
    final scrollNode = _scrollTarget?.node;
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    final android = Theme.of(context).platform == TargetPlatform.android;
    final updating = _refreshing || (_readOwner == null &&
        ref.watch(nodeReadPhaseProvider).syncing);
    return LayoutBuilder(
      builder: (context, bounds) {
        final desktop = !android;
        // With the rail removed, two 240 dp cards also fit beside a desktop sidebar.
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
          targetNonce: widget.targetNonce,
          toolbarBuilder: singleToolbar
              ? (context, group, strip) => _NodesHeader(
                  onRefresh: _refreshNodes,
                  refreshing: updating,
                  cooldownSec: cooldownSeconds,
                  group: group,
                  strip: strip,
                )
              : null,
          headerBuilder: (context, group) => _NodesHeader(
            onRefresh: _refreshNodes,
            refreshing: updating,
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
                    child: XbNodeGroup(
                      key: ValueKey(group.name),
                      group: group,
                      currentNode: group.name == route?.group ? route?.node : null,
                      columns: group.kind == XbGroupKind.relay ? 1 : columns,
                      showDelayAction: false,
                      scrollToNode: group.name == current.name
                          ? scrollNode
                          : null,
                      scrollNonce: widget.targetNonce,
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
class _NodesHeader extends ConsumerWidget {
  const _NodesHeader({
    this.showRestart = true,
    this.onRefresh,
    this.refreshing = false,
    this.cooldownSec,
    this.group,
    this.strip,
  });

  final bool showRestart;
  final VoidCallback? onRefresh;
  final bool refreshing;
  final ValueListenable<int>? cooldownSec;
  final XbGroupSummary? group;
  final Widget? strip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = XbTokens.of(context);
    final group = this.group;
    final onRefresh = ref.watch(_coreRecoveryActiveProvider) ? null : this.onRefresh;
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
            if (showRestart) const XbCoreRestartAction(),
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
                          cooldownSec: cooldownSec!,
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
                cooldownSec: cooldownSec!,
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
    required this.cooldownSec,
  });

  final VoidCallback onRefresh;
  final bool refreshing;
  final ValueListenable<int> cooldownSec;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: cooldownSec,
    builder: (context, seconds, _) => _button(context, seconds),
  );

  Widget _button(BuildContext context, int seconds) {
    final cooling = !refreshing && seconds > 0;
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
          ? '刷新节点 ${seconds}s'
          : '刷新节点',
      onTap: refreshing ? null : onRefresh,
      busy: refreshing,
      cooling: cooling,
      countdownSeconds: cooling ? seconds : null,
    );
  }
}

/// 空态内只提供续费入口，刷新沿用标题栏。
class _EmptyNodes extends StatelessWidget {
  const _EmptyNodes({this.onTapRenew});

  final VoidCallback? onTapRenew;

  @override
  Widget build(BuildContext context) {
    return _NodeAvailabilityPrompt(
      art: XbNodeArt.empty,
      title: '当前无可用线路',
      description: '套餐可能已到期或尚未生效。\n已购买套餐？请先刷新节点。',
      actionLabel: '前往续费 / 购买',
      actionIcon: Icons.shopping_cart,
      onAction: onTapRenew,
    );
  }
}

/// 游客态。
class _GuestNodes extends _NodePrompt {
  const _GuestNodes({required super.mobile, VoidCallback? onTapLogin})
      : super(
          title: '登录后查看专属线路',
          description: '登录账号后，自动同步套餐和可用线路。',
          art: XbNodeArt.guest,
          actionLabel: '立即登录',
          onAction: onTapLogin,
        );
}

class _NodePrompt extends StatelessWidget {
  const _NodePrompt({
    required this.mobile, required this.title, required this.description,
    required this.art, required this.actionLabel, this.actionIcon, this.onAction,
    this.secondaryLabel, this.onSecondary,
  });
  final bool mobile;
  final String title, description, actionLabel;
  final String? secondaryLabel;
  final XbNodeArt art;
  final IconData? actionIcon;
  final VoidCallback? onAction, onSecondary;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final action = _NodePromptButton(label: actionLabel, icon: actionIcon, onPressed: onAction);


    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          // 短屏与大字号允许整块滚动。
          constraints: BoxConstraints(minHeight: constraints.maxHeight * 0.9),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CustomPaint(
                    key: art == XbNodeArt.guest
                        ? ValueKey(mobile ? 'nodes-guest-badge' : 'nodes-desktop-guest-badge')
                        : ValueKey('nodes-${art.name}-art'),
                    size: const Size(150, 102),
                    painter: XbNodeArtPainter(art, switch (art) {
                      XbNodeArt.guest => Theme.of(context).colorScheme.primary,
                      XbNodeArt.empty => t.onv,
                      XbNodeArt.exhausted => XbTokens.warn,
                    }, t.card),
                  ),
                  const SizedBox(height: 17),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      color: t.on,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    description,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: AppTextStyle.footnote.size,
                      height: 1.75,
                      color: t.onv,
                    ),
                  ),
                  const SizedBox(height: 21),
                  SizedBox(width: secondaryLabel == null ? 212 : 240, child: action),
                  if (secondaryLabel != null) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: 240,
                      child: XbSecondaryAction(
                        height: 50,
                        onPressed: onSecondary,
                        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          const Icon(Icons.shopping_cart, size: 18),
                          const SizedBox(width: 5),
                          Flexible(child: Text(secondaryLabel!, textAlign: TextAlign.center)),
                        ]),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text('重置流量不会延长套餐有效期', textAlign: TextAlign.center,
                      style: TextStyle(color: t.onv, fontSize: 12)),
                  ],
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
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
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
      art: XbNodeArt.exhausted,
      title: '当前套餐流量已用尽',
      description: '本周期流量已用完，线路暂不可用。\n可以重置流量，也可以更换套餐。',
      actionLabel: '重置流量',
      actionIcon: Icons.bolt,
      onAction: onBuyResetPack,
      secondaryLabel: '购买 / 更改套餐',
      onSecondary: onBuyPlan,
    );
  }
}

/// Narrow Android prompts share the guest panel's geometry; other surfaces
/// retain their existing scrollable empty-state layout.
class _NodeAvailabilityPrompt extends StatelessWidget {
  const _NodeAvailabilityPrompt({
    required this.art, required this.title, required this.description,
    required this.actionLabel, required this.actionIcon, this.onAction,
    this.secondaryLabel, this.onSecondary,
  });
  final XbNodeArt art;
  final IconData actionIcon;
  final String title, description, actionLabel;
  final String? secondaryLabel;
  final VoidCallback? onAction, onSecondary;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      return _NodePrompt(
        mobile: Theme.of(context).platform == TargetPlatform.android &&
            !xbIsDesktopWidth(constraints.maxWidth),
        title: title, description: description, art: art,
        actionLabel: actionLabel, actionIcon: actionIcon, onAction: onAction,
        secondaryLabel: secondaryLabel, onSecondary: onSecondary,
      );
    },
  );
}
