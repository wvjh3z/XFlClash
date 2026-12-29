/// 形态 A 节点适配器（spec `xboard-form-a-ui-revamp` / W2.4 / R4.1·R4.5）。
///
/// **职责（风险②b 收口）**：把 FlClash 节点分组 / 选中 / 选择写回 / 刷新竞速收口。
/// - `nodesView`：从 `proxiesTabStateProvider` 投影**轻量** `XbNodesView`（分组名 + 数量 +
///   当前选中，全 primitive，不让 FlClash `Group`/`Proxy` 类型穿透到 Tab，防风险②类型耦合）。
/// - `selectNode`：复用新版 changeProxyDebounce，由底座统一保存乐观选择、切换与回滚。
/// - 节点页面继续使用 Xboard 自有组件；旧的未使用 groupView helper 已退役。
/// - `refresh` / `testGroupDelay`：并发池竞速（`runPooledConcurrent`，始终保持并发 10、
///   慢节点不阻塞其余），经 `fixedProxyDelayTest` 复用底座任务队列。
library;

import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;

import 'package:fl_clash/common/compute.dart'
    show computeRealSelectedProxyState;
import 'package:fl_clash/common/constant.dart'
    show fixedDelayTestTimeout, delayTimedOutValue;
import 'package:fl_clash/models/models.dart'
    show Delay, Group, GroupExt, GroupsExt, Proxy, TestDelayParams;
import 'package:fl_clash/core/method.dart'
    show CoreMethodException, isUnansweredCoreError;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/enum/enum.dart' show CoreStatus, GroupType, GroupName, Mode, RuleTarget;
import 'package:material_ui/material_ui.dart';
import '../../config/xb_global_policy.dart' show xbGlobalIcon;
import '../../services/runtime_evidence.dart';
import '../../providers/auth_state_provider.dart';
import '../../providers/network_recovery_provider.dart';
import '../../providers/subscription_sync_status.dart';
import '../../providers/xboard_providers.dart';
import '../../services/xboard_subscription_service.dart' show LoginProfileKind;
import '../../services/profile_start_guard.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'xb_confirmed_route.dart';
import '../tabs/home/home_latency_provider.dart';
import '../../util/pooled_concurrent.dart';

/// Mihomo reports RejectDrop / PassRule as adapter types. A provider can
/// supply a real transport with the same display name as a rule target.
bool _isBuiltin(Proxy proxy) {
  if (proxy.name == GroupName.GLOBAL.name) return true;
  return switch (proxy.type.toLowerCase()) {
    'direct' || 'reject' || 'rejectdrop' || 'reject-drop' ||
    'pass' || 'passrule' || 'pass-rule' || 'compatible' => true,
    '' => RuleTarget.baseTargetNames.contains(proxy.name),
    _ => false,
  };
}

/// Name-only selections may outlive their group. Look up reserved names
/// before falling back to the rule target when metadata is missing.
bool _isBuiltinName(String name, Iterable<Group> groups) {
  if (name == GroupName.GLOBAL.name) return true;
  if (!RuleTarget.baseTargetNames.contains(name)) return false;
  for (final group in groups) {
    for (final proxy in group.all) {
      if (proxy.name == name) return _isBuiltin(proxy);
    }
  }
  return true;
}

// Preserve the upstream sort and never rewrite the Core's candidate order.
List<Proxy> _orderedMembers(Group group, Mode mode) {
  if (mode != Mode.global || group.name != GroupName.GLOBAL.name) return group.all;
  if (_emptyGlobal(group)) return const [];
  final routes = <Proxy>[];
  final actions = <Proxy>[];
  final seen = <String>{};
  for (final proxy in group.all) {
    // Mihomo selects by name, resolving the first match across providers.
    if (proxy.name.trim().isEmpty || !seen.add(proxy.name)) continue;
    if ((proxy.name == 'DIRECT' || proxy.name == 'REJECT') && _isBuiltin(proxy)) {
      actions.add(proxy);
    } else {
      routes.add(proxy);
    }
  }
  return routes..addAll(actions);
}

// Mihomo reports the empty fallback as the only member of an empty selector.
bool _emptyGlobal(Group group) =>
    group.name == GroupName.GLOBAL.name && group.hidden == true &&
    group.icon == xbGlobalIcon &&
    group.type == GroupType.Selector && group.all.length == 1 &&
    group.all.single.name == 'REJECT' && group.all.single.type.toLowerCase() == 'reject';

final _nodesOwnerAliveProvider = Provider<bool Function()>((ref) => () => ref.mounted);

/// A fast reconnect or A → B → A must never revive an old pool. Listen only
/// for the lifetime of the operation, including the gaps between groups.
class XbDelaySession {
  XbDelaySession._(ProviderContainer owner) : _alive = owner.read(_nodesOwnerAliveProvider) {
    _subscription = owner.listen(coreStatusProvider, (_, next) {
      if (next != CoreStatus.connected) _lost = true;
    });
    _profile = owner.listen(currentProfileIdProvider, (previous, next) {
      if (previous != next) _lost = true;
    });
  }

  static XbDelaySession? start(ProviderContainer owner) =>
      owner.read(coreStatusProvider) == CoreStatus.connected
          ? XbDelaySession._(owner)
          : null;

  final bool Function() _alive;
  late final ProviderSubscription<CoreStatus> _subscription;
  late final ProviderSubscription<int?> _profile;
  bool _lost = false;
  bool get current => !_lost && _alive();

  // Unlike the cooldown, a probe is also bound to the network and live SDK
  // session. The returned guard can run after waiting for a shared Core slot.
  bool Function() probeGuard(ProviderContainer owner, int epoch) {
    final auth = owner.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    return () => current &&
        owner.read(verifiedRouteEpochProvider) == epoch &&
        identical(owner.read(authStateProvider.notifier), auth) &&
        auth.isSessionCurrent(revision);
  }

  void close() {
    _profile.close();
    _subscription.close();
  }
}

// Presentation history only. Core selection, sorting and the home card never read it.
typedef _SampleKey = (String, String);
typedef _RouteSample = ({int value, int epoch});
final _sampleKey = Provider.autoDispose.family<_SampleKey, (String, String?)>((ref, row) {
  final target = ref.watch(realSelectedProxyStateProvider(row.$1));
  final override = target.testUrl?.trim();
  return (target.proxyName, override != null && override.isNotEmpty
      ? override : ref.watch(realTestUrlProvider(row.$2)));
});
final _verifiedNodeDelays = NotifierProvider<_VerifiedDelays, Map<_SampleKey, _RouteSample>>(_VerifiedDelays.new);
class _VerifiedDelays extends Notifier<Map<_SampleKey, _RouteSample>> {
  final _values = <_SampleKey, _RouteSample>{};
  @override
  Map<_SampleKey, _RouteSample> build() {
    ref.watch(authStateProvider);
    ref.watch(currentProfileIdProvider);
    _values.clear();
    return const {};
  }
  void put(_SampleKey key, int value, int epoch) {
    final sample = (value: value, epoch: epoch);
    if (_values[key] == sample) return;
    _values[key] = sample;
    state = UnmodifiableMapView(_values);
  }
}

/// 形态 A 节点分组类型（primitive，对应 FlClash GroupType；用于选择行为）。
enum XbGroupKind {
  /// url-test：自动测速选延迟最低；可手动锁定（isComputedSelected）。
  urlTest,

  /// selector：纯手选。
  selector,

  /// fallback：故障转移；可手动锁定（isComputedSelected）。
  fallback,

  /// load-balance：负载均衡，系统自动分流，不可手选单节点。
  loadBalance,

  /// relay：链式中转，链路固定，不可手选单节点。
  relay,
}

/// 分组内单节点（primitive only，防类型穿透）。delay/选中态由 UI 经 adapter 方法实时读。
class XbNodeItem {
  const XbNodeItem({required this.name, required this.type, this.testUrl});

  /// 节点名（可能含国旗 emoji 前缀）。
  final String name;

  /// 节点协议类型（ss/vmess/… 或嵌套组名）。
  final String type;

  /// 该组测速 URL（透传给 delay 查询）。
  final String? testUrl;
}

/// 单个分组的轻量摘要（primitive only，防类型穿透）。
class XbGroupSummary {
  const XbGroupSummary({
    required this.name,
    required this.nodeCount,
    required this.currentSelected,
    required this.isUrlTest,
    required this.kind,
    required this.nodes,
    this.testUrl,
  });

  /// 分组名。
  final String name;

  /// 分组内节点数。
  final int nodeCount;

  /// 当前选中节点名（空 = 未选 / 自动）。
  final String currentSelected;

  /// 是否 url-test 自动选优组（首项标「自动」用，R4.3）。
  final bool isUrlTest;

  /// 分组类型（决定是否可手选，不展示类型说明或帮助弹框）。
  final XbGroupKind kind;

  /// 分组内节点（自绘节点行用）。
  final List<XbNodeItem> nodes;

  /// 分组测速 URL。
  final String? testUrl;

  /// 是否可手选单节点（url-test/selector/fallback 可；load-balance/relay 只读）。
  bool get isSelectable =>
      kind == XbGroupKind.urlTest ||
      kind == XbGroupKind.selector ||
      kind == XbGroupKind.fallback;

  /// 是否「计算选择」组（url-test/fallback：首项标「自动」，可锁定/跟自动）。
  bool get isComputed =>
      kind == XbGroupKind.urlTest || kind == XbGroupKind.fallback;
}

/// 形态 A 节点视图（轻量投影）。
class XbNodesView {
  const XbNodesView({
    required this.groups,
    this.isGlobal = false,
    this.preferredGroupName,
  });

  final bool isGlobal;
  final String? preferredGroupName;

  /// 按当前模式投影的可见分组；全局模式保留隐藏组。
  final List<XbGroupSummary> groups;

  /// 全局模式仍展示其他分组，但只能从 GLOBAL 进入；规则模式恰好相反。
  static bool _isEntry(String name, {required bool isGlobal}) =>
      isGlobal == (name == GroupName.GLOBAL.name);

  List<XbGroupSummary> get entryGroups =>
      groups.where((g) => _isEntry(g.name, isGlobal: isGlobal)).toList();

  /// 是否无可用分组（空态引导续费，R4.6）。
  bool get isEmpty => groups.isEmpty;
}

/// The short-lived ready badge follows selection without retaining the probe.
final loginSelectionProvider = Provider.autoDispose((ref) => ref.watch(currentProfileIdProvider));

// The login overlay and nodes header can coexist. Only one explicit action
// may reach CoreAction; the normal ready listener resumes subscription work.
final xbCoreRestartProvider = NotifierProvider<XbCoreRestart, bool>(XbCoreRestart.new);

// Hotkeys and TUN authorization can restart Core outside XbCoreRestart.
// The initial connecting state is a cold start, not a restart. For brand
// actions, keep waiting through profile application even after connected.
final xbCoreResumingProvider = Provider.autoDispose<bool>((ref) =>
    ref.watch(xbCoreRestartProvider) ||
    (defaultTargetPlatform == TargetPlatform.windows &&
        ref.watch(initProvider) &&
        ref.watch(coreStatusProvider) == CoreStatus.connecting));

// Only gate user requests; the subscription service owns pending work.
final xbCoreRefreshBlockedProvider = Provider.autoDispose<bool>((ref) =>
    ref.watch(xbCoreResumingProvider) || ref.watch(subscriptionCoreDisconnectedProvider));

enum XbLoginCorePhase { starting, ready, restarting, disconnected }

// Core can already be ready while the subscription is still downloading.
final xbLoginCorePhaseProvider = Provider.autoDispose<XbLoginCorePhase>((ref) {
  if (ref.watch(xbCoreResumingProvider)) return XbLoginCorePhase.restarting;
  if (ref.watch(subscriptionCoreDisconnectedProvider)) return XbLoginCorePhase.disconnected;
  return ref.watch(coreStatusProvider) == CoreStatus.connected
      ? XbLoginCorePhase.ready
      : XbLoginCorePhase.starting;
});

class XbCoreRestart extends Notifier<bool> {
  @override
  bool build() => false;

  bool _current(int revision) =>
      ref.mounted && ref.read(authStateProvider.notifier).isSessionCurrent(revision);

  Future<bool?> restart(int revision) async {
    if (defaultTargetPlatform != TargetPlatform.windows ||
        !_current(revision) || state || !ref.read(subscriptionCoreDisconnectedProvider)) {
      return null;
    }
    state = true;
    try {
      final applied = await ref.read(coreActionProvider.notifier).restartCore();
      return _current(revision) ? applied : null;
    } catch (_) {
      return _current(revision) ? false : null;
    } finally {
      if (ref.mounted) state = false;
    }
  }
}

/// Groups survive logout. Login progress, home and the node list (including cold
/// restore) share one check of ownership and the Core's applied inputs.
final loginProfileKindProvider =
    NotifierProvider.autoDispose<_LoginProfileKind, LoginProfileKind>(_LoginProfileKind.new);

class _LoginProfileKind extends Notifier<LoginProfileKind> {
  @override
  LoginProfileKind build() {
    const unknown = LoginProfileKind.unconfirmed;
    final scope = ref;
    final auth = scope.watch(authStateProvider);
    final session = scope.read(authStateProvider.notifier);
    final revision = session.sessionRevision;
    final owner = session.displayCacheOwner;
    if (auth != AuthState.authenticated || owner == null ||
        !session.isSessionCurrent(revision)) {
      return unknown;
    }

    var generation = 0;
    var waitingForGroups = false;
    var ownershipChecked = false;
    final setup = scope.watch(setupActionProvider.notifier);
    StreamSubscription<int>? reused;
    ProviderSubscription<List<Group>>? groups;
    ProviderSubscription<SubscriptionSyncStatus?>? sync;
    void stopWaiting() {
      unawaited(reused?.cancel());
      reused = null;
    }

    void stopProbes() {
      stopWaiting();
      groups?.close();
      groups = null;
      sync?.close();
      sync = null;
    }

    Future<void> check() async {
      // Repeated Core publications for the same unowned profile must not
      // cause another token/file/index read, even while the first is pending.
      if (!scope.mounted || scope.isPaused || ownershipChecked) return;
      final ticket = ++generation;
      final id = scope.read(currentProfileIdProvider);
      if (id == null || scope.read(coreStatusProvider) != CoreStatus.connected) {
        stopProbes();
        return;
      }
      groups ??= scope.listen(groupsProvider, (_, _) {
        waitingForGroups = false;
        unawaited(check());
      });
      sync ??= scope.listen(subscriptionSyncStatusProvider, (_, status) {
        if (status?.revision == revision) {
          ownershipChecked = false;
          unawaited(check());
        }
      });
      // Reuse is an alternative to the next Core group publication. It is
      // relevant only until the selected profile has actually been applied.
      reused ??= setup.reusedProfiles.listen((applied) {
        if (!scope.mounted || scope.isPaused ||
            scope.read(currentProfileIdProvider) != applied) {
          return;
        }
        waitingForGroups = false;
        unawaited(check());
      });
      if (waitingForGroups || scope.read(groupsProvider).isEmpty) return;
      bool current() => scope.mounted && ticket == generation &&
          session.isSessionCurrent(revision) &&
          scope.read(currentProfileIdProvider) == id;
      try {
        if (!await setup.profileApplied(id) || !scope.mounted || ticket != generation) {
          return;
        }
        stopWaiting();
        if (!current() || scope.isPaused) return;
        final service = scope.read(subscriptionServiceProvider);
        ownershipChecked = true;
        final kind = await service.loginProfileKind(revision, id, owner);
        if (current() && identical(scope.read(subscriptionServiceProvider), service)) {
          // A ready view only needs identity/Core invalidation; neither group
          // publications nor later sync completions need an ownership probe.
          if (kind != unknown) stopProbes();
          state = kind;
        }
      } catch (_) {
        // A later apply/sync can retry; never dispatch a sync from here.
      }
    }

    // Kept-alive tabs pause their Riverpod subscriptions via TickerMode.
    // A raw StreamSubscription does not pause with them.
    scope.onCancel(stopWaiting);
    scope.onDispose(stopWaiting);
    scope.onResume(() {
      // Riverpod lifecycle callbacks cannot read providers. Recheck after
      // subscriptions have resumed, and only for this same selection.
      final ticket = generation;
      scheduleMicrotask(() {
        if (!scope.mounted || scope.isPaused || ticket != generation || ownershipChecked) return;
        // A reuse notification may have been missed while the tab was hidden.
        waitingForGroups = false;
        unawaited(check());
      });
    });
    scope.listen(currentProfileIdProvider, (_, _) {
      // Selection precedes the debounced apply. Never relabel the old groups.
      generation++;
      waitingForGroups = true;
      ownershipChecked = false;
      state = unknown;
      unawaited(check());
    });
    scope.listen(coreStatusProvider, (_, status) {
      if (status != CoreStatus.connected) {
        generation++;
        stopProbes();
        ownershipChecked = false;
        state = unknown;
      } else {
        unawaited(check());
      }
    });
    // WidgetRef applies the tab's initial TickerMode after subscribing.
    // Defer until then, so a hidden first build never starts an input read.
    unawaited(Future.microtask(check));
    return unknown;
  }
}

// The line card, its navigation destination and automatic measurements must
// agree even before VPN start. A saved pick is only a fallback without `now`.
final _homeRouteProvider = Provider.autoDispose<({String? group, String? node})>((ref) {
  final groups = ref.watch(groupsProvider);
  if (groups.isEmpty) return (group: null, node: null);
  final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
  final actual = xbConfirmedRouteHop(groups, mode);
  if (mode == Mode.global) {
    final global = groups.getGroup(GroupName.GLOBAL.name);
    if (global == null || _emptyGlobal(global)) return (group: null, node: null);
    if (actual != null) return actual;
    if (ref.watch(isStartProvider)) return (group: null, node: null);
  }
  if (actual != null && (actual.node == 'DIRECT' || !_isBuiltinName(actual.node, groups))) return actual;
  return XbNodesAdapter._resolveSelection(mode, groups, ref.watch(selectedMapProvider));
});

final _homeNodeProvider = Provider.autoDispose<String?>((ref) => ref.watch(_homeRouteProvider).node);

// An explicit probe also needs to notice a rollback of the pending write,
// which need not produce a new Core readback.
final _requestedNodeProvider = Provider.autoDispose<String?>((ref) {
  final groups = ref.watch(groupsProvider);
  if (groups.isEmpty) return null;
  return XbNodesAdapter._resolveSelection(
    ref.watch(patchClashConfigProvider.select((s) => s.mode)), groups, ref.watch(selectedMapProvider),
  ).node;
});

/// 节点适配器。
class XbNodesAdapter {
  const XbNodesAdapter();

  bool emptyManagedGlobal(WidgetRef ref) {
    if (ref.watch(patchClashConfigProvider.select((s) => s.mode)) != Mode.global) return false;
    final global = ref.watch(groupsProvider).getGroup(GroupName.GLOBAL.name);
    return global != null && _emptyGlobal(global);
  }

  /// Re-read the same short-lived proof on taps: a profile change can precede
  /// the next frame, and the SDK can supersede an otherwise unchanged session.
  bool canUseNodes(WidgetRef ref, {bool listen = false}) {
    final auth = ref.read(authStateProvider.notifier);
    final kind = listen ? ref.watch(loginProfileKindProvider) : ref.read(loginProfileKindProvider);
    return kind != LoginProfileKind.unconfirmed && auth.isSessionCurrent(auth.sessionRevision);
  }

  /// A selector containing only built-ins or links to other groups is not
  /// evidence that the new subscription has usable routes yet.
  bool hasLoginRoutes(WidgetRef ref) {
    return ref.watch(loginProfileKindProvider) == LoginProfileKind.subscription &&
        _hasCurrentLoginRoutes(ref);
  }

  /// A usable manual selection stays accessible without completing login sync.
  bool hasManualRoutes(WidgetRef ref) =>
      ref.watch(loginProfileKindProvider) == LoginProfileKind.manual &&
      _hasCurrentLoginRoutes(ref);

  bool _hasCurrentLoginRoutes(WidgetRef ref) {
    final auth = ref.read(authStateProvider.notifier);
    final revision = auth.interactiveSessionRevision;
    return revision != null && auth.isSessionCurrent(revision) && hasConnectRoutes(ref);
  }

  /// Cold restoration has no interactive revision,
  /// and the progress probe is disposed once the subscription is ready.
  Future<bool> confirmConnectProfile(WidgetRef ref) async {
    final context = ref.context;
    final id = ref.read(currentProfileIdProvider);
    if (id == null) return false;
    final scope = ProviderScope.containerOf(context, listen: false);
    return await confirmProfileStart(scope, id, initializing: false) && context.mounted;
  }

  bool hasConnectRoutes(WidgetRef ref, {bool listen = true}) {
    final resolve = listen ? ref.watch : ref.read;
    final visible = resolve(proxiesTabStateProvider).groups;
    if (visible.isEmpty) return false;
    final mode = resolve(patchClashConfigProvider.select((s) => s.mode));
    if (mode == Mode.direct) return false;
    final groups = resolve(groupsProvider);
    final byName = {for (final group in groups) group.name: group};
    final visited = <String>{};
    bool usable(Group group) {
      if (!visited.add(group.name)) return false;
      for (final proxy in group.all) {
        if (proxy.name.trim().isEmpty || _isBuiltin(proxy)) continue;
        final child = byName[proxy.name];
        if (child == null || usable(child)) return true;
      }
      return false;
    }
    // Restrict only the roots: a selectable group can route through hidden children.
    return visible.any((group) =>
        XbNodesView._isEntry(group.name, isGlobal: mode == Mode.global) &&
        usable(group));
  }

  /// Follow upstream visibility: global keeps hidden groups too, rule filters
  /// them, and direct has no groups. GLOBAL is the initial global-mode page.
  XbNodesView nodesView(WidgetRef ref) {
    final tabState = ref.watch(proxiesTabStateProvider);
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    // Upstream currentGroupsState/filterGroupsState already applies mode,
    // hidden flags and user filters. Do not filter hidden GLOBAL a second time.
    final groups = [for (final group in tabState.groups) _toSummary(group, mode)];
    // The generated selector is appended by Core. Pin it only in the UI.
    if (mode == Mode.global) {
      final index = groups.indexWhere((group) => group.name == GroupName.GLOBAL.name);
      if (index > 0) groups.insert(0, groups.removeAt(index));
    }
    return XbNodesView(
      groups: groups,
      isGlobal: mode == Mode.global,
      preferredGroupName: mode == Mode.global
          ? GroupName.GLOBAL.name
          : tabState.currentGroupName,
    );
  }

  /// The tab projection clears `now`. Only the raw Core snapshot can confirm
  /// a pick; the profile already contains the next request during debounce.
  String? confirmedMember(WidgetRef ref, String group) => ref.watch(
    groupsProvider.select((groups) => groups.getGroup(group)?.now),
  );

  /// Match the home route's entry, but never substitute a saved pick or the
  /// first usable candidate for a missing readback. Only return a visible row.
  ({String group, String node})? confirmedRoute(
    WidgetRef ref, {
    required bool isGlobal,
    required List<XbGroupSummary> entries,
  }) {
    final visible = {for (final entry in entries) entry.name: entry};
    return xbConfirmedRouteHop(
      ref.watch(groupsProvider),
      isGlobal ? Mode.global : Mode.rule,
      firstHopOnly: isGlobal,
      visible: (group, member) {
        final entry = visible[group.name];
        return (isGlobal || group.hidden != true) &&
            entry != null && entry.isSelectable &&
            entry.nodes.any((node) => node.name == member);
      },
    );
  }

  /// 当前生效的「叶子节点名 + 所属分组名」（首页线路卡用）。
  ///
  /// **数据源（先读实际选路，未回读才使用候选）**：
  /// 1. 用 `groupsProvider`（原始，保留 core 写入的 `now`），而非 `proxiesTabState`
  ///    （后者把 `now` 清空，未连接时取不到生效节点）。
  /// 2. 入口组**与节点页默认打开的组一致**：global → `GLOBAL` 组；rule → 首个非 GLOBAL 可见组。
  ///    **不用 `currentGroupName`**：它切 global 时被 FlClash 永久写成 "GLOBAL"，切回 rule 不复位，
  ///    会导致 rule 模式误显示 GLOBAL（污染）。
  /// 3. 完整有效的回读优先于正在提交的选点，包括 DIRECT。没有回读时，首页
  ///    可以使用已保存的选择或首个真实候选，节点列表不把候选标成当前线路。
  /// 4. 沿链下钻到真实节点（非分组名）：`node`=叶子节点名，`group`=叶子的直接父分组名。
  ///    [firstHopOnly] 在入口组完成同一次选择解析后即返回，供全局节点列表定位。
  ///
  /// 全空（无任何组/节点）→ (null, null)。
  ({String? node, String? group}) currentSelection(
    WidgetRef ref, {
    bool firstHopOnly = false,
  }) {
    if (!firstHopOnly) return ref.watch(_homeRouteProvider);
    final groups = ref.watch(groupsProvider);
    if (groups.isEmpty) return (node: null, group: null);
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final actual = xbConfirmedRouteHop(groups, mode, firstHopOnly: true);
    if (mode == Mode.global) {
      final global = groups.getGroup(GroupName.GLOBAL.name);
      if (global == null || _emptyGlobal(global)) return (group: null, node: null);
      if (actual == null && ref.watch(isStartProvider)) return (group: null, node: null);
    }
    return actual ?? _resolveSelection(
      mode,
      groups,
      ref.watch(selectedMapProvider),
      firstHopOnly: firstHopOnly,
    );
  }

  static ({String? node, String? group}) _resolveSelection(
    Mode mode,
    List<Group> groups,
    Map<String, String> selectedMap, {
    bool firstHopOnly = false,
    Map<String, String>? hops,
  }) {
    if (groups.isEmpty) return (node: null, group: null);

    Group? byName(String name) {
      for (final g in groups) {
        if (g.name == name) return g;
      }
      return null;
    }

    // 入口组：global → GLOBAL 组；rule → 首个非 GLOBAL 可见组（与节点页默认组一致，
    // 不依赖会被污染的 currentGroupName）。
    Group? cur = mode == Mode.global
        ? byName(GroupName.GLOBAL.name)
        : groups.firstWhere(
            (g) => g.hidden != true && g.name != GroupName.GLOBAL.name,
            orElse: () => groups.first,
          );

    String? leaf;
    String? parentGroup;
    final seen = <String>{}; // 防环。
    while (cur != null && seen.add(cur.name)) {
      final selected = _currentMember(cur, selectedMap[cur.name] ?? '');
      if (selected.isEmpty) return (node: null, group: null);
      hops?[cur.name] = selected;
      if (firstHopOnly) return (node: selected, group: cur.name);
      leaf = selected;
      parentGroup = cur.name;
      final next = byName(selected); // 仍是分组 → 继续下钻；否则就是叶子节点。
      if (next == null) break;
      cur = next;
    }
    return (node: leaf, group: parentGroup);
  }

  static String _currentMember(Group group, String saved) {
    // Computed groups prefer Core `now`, but can return the removed lock
    // verbatim before the first readback. Never resurrect it as a leaf.
    final selected = group.getCurrentSelectedName(saved);
    if (selected.trim().isEmpty ||
        (saved.isEmpty && _isBuiltinName(selected, [group])) ||
        ((group.realNow.isEmpty || group.name == GroupName.GLOBAL.name) &&
            !group.all.any((p) => p.name == selected))) {
      return _firstRealNode(group);
    }
    return selected;
  }

  /// 取分组首个「真实可用」候选：第一个非内置项
  /// （子组名也算候选，下钻会继续解析）。**不兜底 all.first** —— 避免在用户未选时
  /// 默认落到 DIRECT（直连违背用 VPN 的初衷）。无真实候选 → 返回 ''（视为未选）。
  static String _firstRealNode(Group group) {
    for (final p in group.all) {
      if (p.name.trim().isEmpty || _isBuiltin(p)) continue;
      return p.name;
    }
    return '';
  }

  XbGroupSummary _toSummary(Group group, Mode mode) {
    final kind = _kindOf(group.type);
    final members = _orderedMembers(group, mode);
    return XbGroupSummary(
      name: group.name,
      nodeCount: members.length,
      currentSelected: group.now ?? '',
      isUrlTest: group.type == GroupType.URLTest,
      kind: kind,
      testUrl: group.testUrl,
      nodes: [
        for (final p in members)
          XbNodeItem(name: p.name, type: p.type, testUrl: group.testUrl),
      ],
    );
  }

  XbGroupKind _kindOf(GroupType type) => switch (type) {
    GroupType.URLTest => XbGroupKind.urlTest,
    GroupType.Selector => XbGroupKind.selector,
    GroupType.Fallback => XbGroupKind.fallback,
    GroupType.LoadBalance => XbGroupKind.loadBalance,
    GroupType.Relay => XbGroupKind.relay,
  };

  /// 某节点当前延迟（ms）；null = 未测 / 0 = 测速中 / >0 ms / <0 超时（语义同 FlClash）。
  /// 经本 adapter 收口 `delayProvider`（适配层铁律，Tab 不直接 import FlClash provider）。
  int? nodeDelay(WidgetRef ref, {required String proxyName, String? testUrl}) {
    return nodeSample(ref, proxyName: proxyName, testUrl: testUrl).value;
  }

  ({int? value, bool previous}) nodeSample(WidgetRef ref, {required String proxyName, String? testUrl}) {
    final epoch = ref.watch(verifiedRouteEpochProvider);
    if (ref.watch(_verifiedNodeDelays.select((map) => map.isNotEmpty))) {
      final key = ref.watch(_sampleKey((proxyName, testUrl)));
      final sample = ref.watch(_verifiedNodeDelays.select((map) => map[key]));
      if (sample != null) return (value: sample.value, previous: sample.epoch != epoch);
    }
    final fallback = epoch == 0 ? ref.watch(delayProvider(proxyName: proxyName, testUrl: testUrl)) : null;
    return (value: fallback, previous: false);
  }

  bool nodeTesting(WidgetRef ref, {required String proxyName, String? testUrl}) {
    if (ref.watch(pendingDelayTestsProvider).isEmpty) return false;
    return ref.watch(delayTestPhaseProvider(proxyName: proxyName, testUrl: testUrl)) != null;
  }

  /// 测当前生效节点延迟 **3 次取最低**（连接 / 切换节点后触发），结果写入 [homeLatencyProvider]
  /// 供首页速度卡显示，并将最低原始值写回全局延迟表。
  ///
  /// [explicitNode] 指定则测它（切换节点后传刚选的节点名，避开 provider 同步帧未刷新读到旧值）；
  /// 否则取 [currentSelection] 当前生效节点。经 `computeRealSelectedProxyState` 解析真实节点 +
  /// 其 testUrl → 连续 `getDelay` [rounds] 次取**最低有效值**(>0)。无生效节点 / 内置项(DIRECT)
  /// → 清空首页延迟。永不抛。
  Future<void> measureCurrentNodeBest(
    WidgetRef ref, {
    String? explicitNode,
    int rounds = 3,
  }) => _measureHome(ref, explicitNode: explicitNode, rounds: rounds);

  /// The visible home fills a missing sample once per connection. A user
  /// selecting a node already owns a sample and supersedes an older one.
  Future<void> measureVisibleHome(WidgetRef ref, bool Function() active) =>
      _measureHome(ref, rounds: 3, active: active);

  Future<void> _measureHome(WidgetRef ref, {
    String? explicitNode, required int rounds, bool Function()? active,
  }) async {
    // Capture resources before awaiting; WidgetRef is not usable after disposal.
    final context = ref.context;
    final container = ProviderScope.containerOf(context, listen: false);
    final home = container.read(homeLatencyProvider.notifier);
    if (active != null && (!active() || container.read(homeLatencyProvider).attempted)) return;
    if (!container.read(homeSampleReadyProvider)) {
      if (active == null) home.reset();
      return;
    }
    if (!container.read(isStartProvider) ||
        container.read(suspendProvider) ||
        container.read(authStateProvider) != AuthState.authenticated) {
      home.reset();
      return;
    }
    // A profile switch can land between scheduling and the post-frame call.
    // Reuse the proof before dispatch; never start a second ownership lookup
    // between rounds when the home stops watching it.
    if (!canUseNodes(ref)) return;
    final target = resolveMeasureTarget(ref, explicitNode: explicitNode);
    if (target == null) {
      if (active == null) home.reset();
      return;
    }
    final auth = container.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final core = container.read(coreHandlerProvider);
    final actions = container.read(proxiesActionProvider.notifier);
    final measuring = container.read(xbMeasuringNodesProvider.notifier);
    final generation = home.startMeasuring(
      route: explicitNode == null ? _homeNodeProvider : _requestedNodeProvider,
      explicitNode: explicitNode,
    );
    final network = container.read(verifiedRouteEpochProvider);
    bool current() =>
        home.isCurrent(generation) &&
        container.read(homeSampleReadyProvider) &&
        container.read(verifiedRouteEpochProvider) == network &&
        context.mounted &&
        (active == null || active()) &&
        container.read(isStartProvider) &&
        !container.read(suspendProvider) &&
        container.read(authStateProvider) == AuthState.authenticated &&
        identical(container.read(authStateProvider.notifier), auth) &&
        auth.isSessionCurrent(revision);
    final proxyName = target.proxyName;
    final testUrl = target.testUrl;
    int? best;
    // Home owns its own progress indicator. Do not hide a manual list result
    // while refreshing the independent home latency.
    final showRowProgress = !container.read(_verifiedNodeDelays).containsKey((proxyName, testUrl));
    if (showRowProgress) measuring.start(proxyName);
    try {
      for (var i = 0; i < rounds && current(); i++) {
        Delay? delay;
        try {
          // Core enforces both its transport deadline and the sample timeout
          // below. A second Future.timeout does not cancel the native call
          // and can start another round while that call is still in flight.
          delay = await core.testDelay(TestDelayParams(
            proxyName: proxyName,
            testUrl: testUrl,
            timeout: fixedDelayTestTimeout,
            fixed: true,
          ));
        } catch (error) {
          // v0.9.2 returned null for unanswered calls; keep the bounded rounds.
          if (!isUnansweredCoreError(error) &&
              !(error is CoreMethodException && error.code == 'empty_result')) {
            rethrow;
          }
        }
        if (!current()) return;
        final value = delay?.value;
        if (value != null && value > 0 && (best == null || value < best)) {
          best = value;
        }
      }
      if (current()) {
        actions.publishFixedDelay(
          Delay(url: testUrl, name: proxyName, value: best ?? -1),
        );
        home.finish(generation, best);
      }
    } catch (_) {
      if (active == null || (context.mounted && active())) home.finish(generation, null);
    } finally {
      // A failed write or a disposed page must never skip reference-count release.
      if (showRowProgress) measuring.finish(proxyName);
      // Disposed owner / changed session may still own the latest ticket.
      if (home.isCurrent(generation) && active != null &&
          (!context.mounted || !active())) {
        home.reset();
      } else {
        home.finish(generation, null);
      }
    }
  }

  /// 决定 [measureCurrentNodeBest] 要测的**真实节点名 + testUrl**（纯决策，无副作用、可单测）。
  ///
  /// [explicitNode] 非空时优先用它。节点页先核实该组在首页路径上，再传入解析后的叶子，
  /// 不把独立组中同名的候选当成首页线路。未指定时按线路卡的口径读取。
  ///
  /// 解析链：候选节点经 `computeRealSelectedProxyState` 下钻到真实叶子节点；落到内置项
  /// （DIRECT 等）或为空 → 返回 null（调用方清空首页延迟）。testUrl：叶子所属组 url 优先，
  /// 空则回退设置/默认测速链接。
  ({String proxyName, String testUrl})? resolveMeasureTarget(
    WidgetRef ref, {
    String? explicitNode,
  }) {
    final selNode = (explicitNode != null && explicitNode.isNotEmpty)
        ? explicitNode
        : ref.read(_homeNodeProvider);
    if (selNode == null || selNode.isEmpty) return null;
    final groups = ref.read(groupsProvider);
    if (_isBuiltinName(selNode, groups)) return null;
    final selectedMap = ref.read(selectedMapProvider);
    final state = computeRealSelectedProxyState(
      selNode,
      groups: groups,
      selectedMap: selectedMap,
    );
    if (state.proxyName.isEmpty || _isBuiltinName(state.proxyName, groups)) {
      return null;
    }
    final groupUrl = state.testUrl;
    final testUrl = (groupUrl != null && groupUrl.trim().isNotEmpty)
        ? groupUrl.trim()
        : ref.read(realTestUrlProvider(null));
    return (proxyName: state.proxyName, testUrl: testUrl);
  }

  /// 某组当前生效选中节点名（计算选择组返回自动命中的节点，selector 返回手选）。
  ///
  /// **乐观选中（修 computed 组「选中态不立即更新」）**：url-test/fallback 组的
  /// `selectedProxyName` 优先看 core 运行值 `now`，而 `now` 要等 core 切换+测速回来才更新，
  /// 导致用户刚点的节点 UI 不立即高亮。这里改为：用户**显式锁定**（`selectedMap[组]` 非空）
  /// 且仍为成员时立即高亮，不等 core；失效键按线路卡回退，未锁定时跟随 core now。
  String? selectedName(WidgetRef ref, String groupName) {
    final explicit = ref.watch(proxyNameProvider(groupName));
    if (explicit != null && explicit.isNotEmpty) {
      final group = ref.watch(groupsProvider.select((groups) => groups.getGroup(groupName)));
      // A saved lock can outlive a member. Only highlight a valid optimistic
      // choice; falling back to Core `now` does not unlock a computed group.
      if (group != null) {
        if (group.all.any((p) => p.name == explicit)) return explicit;
        return _currentMember(group, explicit);
      }
    }
    return ref.watch(selectedProxyNameProvider(groupName));
  }

  /// computed 组（url-test/fallback）是否处于「自动」模式（未手动锁定单节点）。
  ///
  /// 自动模式下当前生效节点 = core 实测命中（最低延迟 / 首个可用），「自动」标签应标在它身上；
  /// 手动锁定后返回 false（不显示自动标签，只显示选中勾）。`selectedMap[组]` 空 = 自动。
  bool isAutoMode(WidgetRef ref, String groupName) {
    final explicit = ref.watch(proxyNameProvider(groupName));
    return explicit == null || explicit.isEmpty;
  }

  /// 保留品牌既有的原始延迟阈值与颜色，不对显示值换算后再判断。
  Color? delayColor(int? delay) {
    if (delay == null) return null;
    if (delay < 0) return Colors.red;
    if (delay < 600) return Colors.green;
    return const Color(0xFFC57F0A);
  }

  /// 并发上限（测延迟/刷新）：并发池始终保持最多 [_kDelayConcurrency] 个在跑，任一完成补下一个。
  /// 比上游 `delayTest` 的 100 并发更克制（避免瞬时打满连接）；慢节点只占 1 个槽不阻塞其余。
  static const int _kDelayConcurrency = 10;

  /// 临界复测与失败重试共用预算，避免在慢节点上嵌套重试。
  static const int _kDelayGroupMaxAttempts = 3;

  // A positive result in the last 5% is tentative, not a timeout. If the
  // final probe is also slow, keep its actual value. Older replies omit timeout.
  static bool _nearDeadline(Delay? result) {
    final value = result?.value;
    if (value == null || value <= 0) return false;
    final timeout = result?.timeout;
    final limit = timeout != null && timeout > 0 ? timeout : fixedDelayTestTimeout;
    return value * 100 >= limit * 95;
  }

  /// 并发池竞速：按 [proxies] 原始顺序取任务，**始终保持 [_kDelayConcurrency] 个在跑**，
  /// 单节点在重试期间只占一个槽；其他节点完成即补位，不等待整批慢节点。
  ///
  /// [onProgress]：每个节点测速 future 完成时回调 `(done, total)`，done 单调递增到 total。
  /// 用于「测速中 N/M」进度——**基于完成计数而非读延迟表**：重测时节点已有上次延迟值，
  /// core 把测速中节点逐个重置为 0 占位再回填，按「非0节点数」估算会在 M↔M-1 横跳（用户反馈）。
  Future<void> _delayTestPooled(
    ProviderContainer container,
    List<Proxy> proxies,
    String? testUrl, {
    void Function(int done, int total)? onProgress,
    Map<_SampleKey, Future<void>>? sharedProbes,
  }) async {
    // 容器由公共入口在 await 前捕获，跨组刷新和关闭页面后不再读取 WidgetRef。
    final network = container.read(verifiedRouteEpochProvider);
    final session = XbDelaySession.start(container);
    if (session == null) return;
    final current = session.probeGuard(container, network);
    final measuring = container.read(xbMeasuringNodesProvider.notifier);
    // A group member may be an alias of another row. Share the entire retry
    // budget (including completed work), never the row's progress or spinner.
    final probes = sharedProbes ?? <_SampleKey, Future<void>>{};
    Future<void> measure(_SampleKey key, String type) async {
      final (name, url) = key;
      Delay? result;
      for (var attempt = 0; attempt < _kDelayGroupMaxAttempts; attempt++) {
        if (!current()) return;
        try {
          result = await testNodeInContainer(
            container, proxyName: name, type: type, testUrl: url, isCurrent: current,
          );
        } catch (_) {
          if (!current()) return;
          rethrow;
        }
        if (!current()) return;
        if ((result?.value ?? -1) >= 0 && !_nearDeadline(result)) break;
      }
      if (result?.value == null && name.isNotEmpty) {
        container.read(delayDataSourceProvider.notifier).setDelay(
          Delay(name: name, url: url, value: -1),
        );
      }
      if (current()) {
        container.read(_verifiedNodeDelays.notifier).put(key, result?.value ?? -1, network);
      }
    }

    final total = proxies.length;
    var done = 0;
    await runPooledConcurrent<Proxy>(proxies, _kDelayConcurrency, (p) async {
      if (!current()) return;
      final target = computeRealSelectedProxyState(p.name,
        groups: container.read(groupsProvider), selectedMap: container.read(selectedMapProvider));
      final targetUrl = target.testUrl?.trim().isNotEmpty == true
          ? target.testUrl!.trim() : container.read(realTestUrlProvider(testUrl));
      // 整轮（含失败重试）保持测速态，避免 -1 → 转圈 → 延迟的中间跳变。
      measuring.start(p.name);
      try {
        final key = (target.proxyName, targetUrl);
        await probes.putIfAbsent(key, () => measure(key, p.type));
      } finally {
        measuring.finish(p.name);
      }
      done++;
      if (current()) onProgress?.call(done, total);
    }).whenComplete(session.close);
  }

  /// 测速本分组所有节点（点分组头「测延迟」触发，只测该组，不波及其它组）。
  /// **从上到下顺序 + 并发 10**；各节点延迟着色经 delayProvider 自动更新。
  /// 正常成功即停；失败、无结果或临界延迟最多共尝试 [_kDelayGroupMaxAttempts] 次。
  ///
  /// [onProgress]：进度回调 `(done, total)`，UI 据此显示「测速中 N/M」（可靠完成计数，不横跳）。
  Future<void> testGroupDelay(
    WidgetRef ref,
    String groupName, {
    void Function(int done, int total)? onProgress,
  }) async {
    if (!canUseNodes(ref)) return;
    final tabState = ref.read(proxiesTabStateProvider);
    final group = tabState.groups.firstWhere(
      (g) => g.name == groupName,
      orElse: () => throw ArgumentError('group not found: $groupName'),
    );
    final container = ProviderScope.containerOf(ref.context, listen: false);
    await _delayTestPooled(
      container,
      _orderedMembers(group, ref.read(patchClashConfigProvider).mode),
      group.testUrl,
      onProgress: onProgress,
    );
  }

  /// 单点只在超时或临界时复测一次。两次请求必须指向同一叶子及 URL。
  Future<Delay?> testNode(
    WidgetRef ref, {
    required String proxyName,
    required String type,
    String? testUrl,
  }) async {
    if (!canUseNodes(ref)) return null;
    final c = ProviderScope.containerOf(ref.context, listen: false);
    final epoch = c.read(verifiedRouteEpochProvider);
    final key = c.read(_sampleKey((proxyName, testUrl)));
    final session = XbDelaySession.start(c);
    if (session == null) return null;
    final current = session.probeGuard(c, epoch);
    Future<Delay?> probe() => testNodeInContainer(
      c, proxyName: key.$1, type: type, testUrl: key.$2, isCurrent: current,
    );
    try {
      var result = await probe();
      if (current() && (result?.value == delayTimedOutValue || _nearDeadline(result))) {
        result = await probe();
      }
      if (current()) {
        c.read(_verifiedNodeDelays.notifier).put(key, result?.value ?? -1, epoch);
      }
      return result;
    } finally {
      session.close();
    }
  }

  /// A group retains the owner container, never a WidgetRef across awaits.
  Future<Delay?> testNodeInContainer(
    ProviderContainer container, {
    required bool Function() isCurrent,
    required String proxyName,
    required String type,
    String? testUrl,
  }) {
    return container
        .read(proxiesActionProvider.notifier)
        .fixedProxyDelayTest(Proxy(name: proxyName, type: type), testUrl, isCurrent: isCurrent);
  }

  /// 选择节点：复用 v0.9.1 changeProxyDebounce。底座统一管理乐观选择、
  /// 持久化、core 切换、失败回滚和 reset/close 连接，不再提前重复写 selectedMap。
  ///
  /// [computed] = url-test/fallback 计算选择组：点当前已选项 → 传空串「解锁」恢复自动；
  /// 点其它 → 锁定该节点。selector 组 [computed]=false：直接选中。
  void selectNode(
    WidgetRef ref,
    String groupName,
    String proxyName, {
    bool computed = false,
  }) {
    if (!canUseNodes(ref)) return;
    final next = computed
        ? (ref.read(proxyNameProvider(groupName)) == proxyName ? '' : proxyName)
        : proxyName;
    // v0.9.1 changeProxyDebounce owns the optimistic selection and rollback.
    RuntimeEvidence.android?.action(RuntimeAction.nodeSelection);
    ref
        .read(proxiesActionProvider.notifier)
        .changeProxyDebounce(groupName, next, fastReadback: true);
    // The optimistic write precedes debounce. Only sample a pick already
    // reflected in the home path (including nested groups). If the write or
    // computed `now` arrives later, the route listener invalidates the old
    // sample and visible Home fills it once.
    final selected = ref.read(selectedMapProvider);
    if (selected[groupName] != next) return;
    final hops = <String, String>{};
    final route = _resolveSelection(
      ref.read(patchClashConfigProvider).mode,
      ref.read(groupsProvider),
      selected,
      hops: hops,
    );
    if (!hops.containsKey(groupName) || (next.isNotEmpty && hops[groupName] != next)) return;
    // A pending selection can still roll back. The route listener and
    // visible home will sample the new leaf once the readback confirms it.
    if (route.node != ref.read(_homeNodeProvider)) return;
    unawaited(measureCurrentNodeBest(ref, explicitNode: route.node));
  }

  /// 刷新（批量竞速重测延迟）。**并发池上限 10**（`_delayTestPooled`，慢节点不阻塞其余）。
  ///
  /// 对指定组（默认所有可见组）内节点批量竞速；触发后节点行延迟着色自动更新（R4.5）。
  Future<void> refresh(WidgetRef ref, {String? groupName}) async {
    if (!canUseNodes(ref)) return;
    final tabState = ref.read(proxiesTabStateProvider);
    final container = ProviderScope.containerOf(ref.context, listen: false);
    final groups = groupName == null
        ? tabState.groups
        : tabState.groups.where((g) => g.name == groupName);
    final session = XbDelaySession.start(container);
    if (session == null) return;
    final current = session.probeGuard(container, container.read(verifiedRouteEpochProvider));
    final sharedProbes = <_SampleKey, Future<void>>{};
    try {
      for (final group in groups) {
        if (!current()) break;
        final members = _orderedMembers(group, container.read(patchClashConfigProvider).mode);
        await _delayTestPooled(container, members, group.testUrl, sharedProbes: sharedProbes);
      }
    } finally {
      session.close();
    }
  }
}

/// 节点适配器单例 provider（Tab 经此取，测试可 override）。
final xbNodesAdapterProvider = Provider<XbNodesAdapter>(
  (ref) => const XbNodesAdapter(),
);

/// 首页多次取最低和分组失败重试共用的测速中节点名集合。
///
/// 节点页据此转圈并屏蔽中间结果；同名节点全部在途测试结束后才显示原始结果的换算值。
final xbMeasuringNodesProvider =
    NotifierProvider<XbMeasuringNodesNotifier, Set<String>>(
      XbMeasuringNodesNotifier.new,
    );

/// 测速中节点集合 Notifier。
class XbMeasuringNodesNotifier extends Notifier<Set<String>> {
  final _activeTests = <String, int>{};

  @override
  Set<String> build() {
    _activeTests.clear();
    return const {};
  }

  void start(String name) {
    final count = (_activeTests[name] ?? 0) + 1;
    _activeTests[name] = count;
    if (count == 1) state = {...state, name};
  }

  void finish(String name) {
    if (!ref.mounted) return;
    final count = _activeTests[name];
    if (count == null) return;
    if (count > 1) {
      _activeTests[name] = count - 1;
      return;
    }
    _activeTests.remove(name);
    state = {...state}..remove(name);
  }
}
