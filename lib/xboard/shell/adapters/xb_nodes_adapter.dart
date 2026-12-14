/// 形态 A 节点适配器（spec `xboard-form-a-ui-revamp` / W2.4 / R4.1·R4.5）。
///
/// **职责（风险②b 收口）**：把 FlClash 节点分组 / 选中 / 选择写回 / 刷新竞速收口。
/// - `nodesView`：从 `proxiesTabStateProvider` 投影**轻量** `XbNodesView`（分组名 + 数量 +
///   当前选中，全 primitive，不让 FlClash `Group`/`Proxy` 类型穿透到 Tab，防风险②类型耦合）。
/// - `selectNode`：复用新版 changeProxyDebounce，由底座统一保存乐观选择、切换与回滚。
/// - 节点页面继续使用 Xboard 自有组件；旧的未使用 groupView helper 已退役。
/// - `refresh` / `testGroupDelay`：并发池竞速（`runPooledConcurrent`，始终保持并发 10、
///   慢节点不阻塞其余），调单节点 `proxyDelayTest`（不碰上游 `delayTest` 的 100 并发实现）。
library;

import 'dart:collection';

import 'package:fl_clash/common/compute.dart'
    show computeRealSelectedProxyState;
import 'package:fl_clash/models/models.dart'
    show Delay, Group, GroupExt, Proxy, TestDelayParams;
import 'package:fl_clash/core/method.dart'
    show CoreMethodException, isUnansweredCoreError;
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/enum/enum.dart' show CoreStatus, GroupType, GroupName, Mode, RuleTarget;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import '../../providers/auth_state_provider.dart';
import '../../providers/network_recovery_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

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

final _nodesOwnerAliveProvider = Provider<bool Function()>((ref) => () => ref.mounted);

/// Capture this ticket before dispatch. A fast reconnect must not revive an
/// old pool after ProxiesAction cancelled its outstanding requests.
class XbDelaySession {
  XbDelaySession._(ProviderContainer owner) : _alive = owner.read(_nodesOwnerAliveProvider) {
    _subscription = owner.listen(coreStatusProvider, (_, next) {
      if (next != CoreStatus.connected) _lost = true;
    });
  }

  static XbDelaySession? start(ProviderContainer owner) =>
      owner.read(coreStatusProvider) == CoreStatus.connected
          ? XbDelaySession._(owner)
          : null;

  final bool Function() _alive;
  late final ProviderSubscription<CoreStatus> _subscription;
  bool _lost = false;
  bool get current => !_lost && _alive();
  void close() => _subscription.close();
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

/// 节点适配器。
class XbNodesAdapter {
  const XbNodesAdapter();

  /// A selector containing only built-ins or links to other groups is not
  /// evidence that the new subscription has usable routes yet.
  bool hasLoginRoutes(WidgetRef ref) {
    final visible = ref.watch(proxiesTabStateProvider).groups;
    if (visible.isEmpty) return false;
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    if (mode == Mode.direct) return false;
    final groups = ref.watch(groupsProvider);
    final byName = {for (final group in groups) group.name: group};
    final visited = <String>{};
    bool usable(Group group) {
      if (!visited.add(group.name)) return false;
      for (final proxy in group.all) {
        if (proxy.name.isEmpty || _isBuiltin(proxy)) continue;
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
    final groups = tabState.groups.map(_toSummary).toList();
    return XbNodesView(
      groups: groups,
      isGlobal: mode == Mode.global,
      preferredGroupName: mode == Mode.global
          ? GroupName.GLOBAL.name
          : tabState.currentGroupName,
    );
  }

  /// 当前生效的「叶子节点名 + 所属分组名」（首页线路卡用）。
  ///
  /// **数据源（多重回退，保证总能给出节点）**：
  /// 1. 用 `groupsProvider`（原始，保留 core 写入的 `now`），而非 `proxiesTabState`
  ///    （后者把 `now` 清空，未连接时取不到生效节点）。
  /// 2. 入口组**与节点页默认打开的组一致**：global → `GLOBAL` 组；rule → 首个非 GLOBAL 可见组。
  ///    **不用 `currentGroupName`**：它切 global 时被 FlClash 永久写成 "GLOBAL"，切回 rule 不复位，
  ///    会导致 rule 模式误显示 GLOBAL（污染）。
  /// 3. 每层选中：`getCurrentSelectedName(selectedMap[组名])`（computed 组用 now、否则 selectedMap）；
  ///    **若为空 → 回退该组首个真实节点**（覆盖「全局首次未手选、selectedMap 无该组」场景，
  ///    避免显示不了）。
  /// 4. 沿链下钻到真实节点（非分组名）：`node`=叶子节点名，`group`=叶子的直接父分组名。
  ///
  /// 全空（无任何组/节点）→ (null, null)。
  ({String? node, String? group}) currentSelection(WidgetRef ref) {
    final mode = ref.watch(patchClashConfigProvider.select((s) => s.mode));
    final groups = ref.watch(groupsProvider);
    if (groups.isEmpty) return (node: null, group: null);
    final selectedMap = ref.watch(selectedMapProvider);

    Group? byName(String name) {
      for (final g in groups) {
        if (g.name == name) return g;
      }
      return null;
    }

    // 入口组：global → GLOBAL 组；rule → 首个非 GLOBAL 可见组（与节点页默认组一致，
    // 不依赖会被污染的 currentGroupName）。
    Group? cur = mode == Mode.global
        ? (byName(GroupName.GLOBAL.name) ?? groups.first)
        : groups.firstWhere(
            (g) => g.hidden != true && g.name != GroupName.GLOBAL.name,
            orElse: () => groups.first,
          );

    String? leaf;
    String? parentGroup;
    final seen = <String>{}; // 防环。
    while (cur != null && seen.add(cur.name)) {
      final hasExplicit =
          selectedMap.containsKey(cur.name) &&
          selectedMap[cur.name]!.isNotEmpty;
      // 每层选中优先级：
      // ① 用户显式选择（selectedMap 有值）→ 尊重（含主动选 DIRECT）；
      // ② 否则 core 运行值 now（computed 组语义）；
      // ③ 若①②落空或解析到内置项(DIRECT 等) 且非用户显式 → 回退首个真实节点
      //    （不默认直连：用户用 VPN 不会想只直连）。
      var selected = cur.getCurrentSelectedName(selectedMap[cur.name] ?? '');
      if (selected.isEmpty || (!hasExplicit && _isBuiltinName(selected, [cur]))) {
        selected = _firstRealNode(cur);
        if (selected.isEmpty) return (node: null, group: null);
      }
      leaf = selected;
      parentGroup = cur.name;
      final next = byName(selected); // 仍是分组 → 继续下钻；否则就是叶子节点。
      if (next == null) break;
      cur = next;
    }
    return (node: leaf, group: parentGroup);
  }

  /// 取分组首个「真实可用」候选：第一个非内置项
  /// （子组名也算候选，下钻会继续解析）。**不兜底 all.first** —— 避免在用户未选时
  /// 默认落到 DIRECT（直连违背用 VPN 的初衷）。无真实候选 → 返回 ''（视为未选）。
  String _firstRealNode(Group group) {
    for (final p in group.all) {
      if (p.name.isEmpty || _isBuiltin(p)) continue;
      return p.name;
    }
    return '';
  }

  XbGroupSummary _toSummary(Group group) {
    final kind = _kindOf(group.type);
    return XbGroupSummary(
      name: group.name,
      nodeCount: group.all.length,
      currentSelected: group.now ?? '',
      isUrlTest: group.type == GroupType.URLTest,
      kind: kind,
      testUrl: group.testUrl,
      nodes: [
        for (final p in group.all)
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
    final generation = home.startMeasuring();
    final network = container.read(verifiedRouteEpochProvider);
    final selection = container.listen(selectedMapProvider, (previous, next) {
      if (!mapEquals(previous, next) && home.isCurrent(generation)) {
        // The delayed commit of our explicit selection is not a new selection.
        if (explicitNode != null && explicitNode.isNotEmpty && previous != null) {
          final changed = {...previous.keys, ...next.keys}
              .where((group) => previous[group] != next[group]);
          if (changed.length == 1 && next[changed.single] == explicitNode) return;
        }
        home.reset();
      }
    });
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
        auth.sessionRevision == revision;
    final proxyName = target.proxyName;
    final testUrl = target.testUrl;
    final timeout = Duration(
      milliseconds: container.read(appSettingProvider).delayTestTimeout,
    );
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
            timeout: timeout.inMilliseconds,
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
        actions.setDelay(
          Delay(url: testUrl, name: proxyName, value: best ?? -1),
        );
        home.finish(generation, best);
      }
    } catch (_) {
      if (active == null || (context.mounted && active())) home.finish(generation, null);
    } finally {
      selection.close();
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
  /// **关键契约（修「选 B 却测 A」bug）**：[explicitNode] 非空时**优先用它**——切换节点后
  /// `changeProxyDebounce` 防抖未落、provider 同步帧未刷新，此刻读 [currentSelection] 仍是
  /// **旧选中节点**。故 `selectNode` 必须传 `explicitNode=刚选的节点`，本方法才会测对节点。
  /// [explicitNode] 为空 → 回退 [currentSelection]（连接时无切换，读当前生效即正确）。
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
        : currentSelection(ref).node;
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
  /// 时立即返回该锁定节点（乐观），不等 core；未锁定（跟随自动）才回退 `selectedProxyName`
  /// 取 core now。selector 组本就立即认 selectedMap，行为不变。
  String? selectedName(WidgetRef ref, String groupName) {
    final explicit = ref.watch(proxyNameProvider(groupName));
    if (explicit != null && explicit.isNotEmpty) return explicit;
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

  /// 分组测延迟时只依据本次结果：成功即停，负数或无结果有限重试，
  /// 累计最多 [_kDelayGroupMaxAttempts] 次（含首次），不沿用旧延迟判定成功。
  /// 仅用于**分组测速**（`_delayTestPooled`），单节点 `testNode` 不受此约束（仍测 1 次）。
  static const int _kDelayGroupMaxAttempts = 3;

  /// 并发池竞速：按 [proxies] 原始顺序取任务，**始终保持 [_kDelayConcurrency] 个在跑**，
  /// 任一节点测完立刻补下一个进来。调单节点 `proxyDelayTest`（不碰上游 `delayTest` 的 100
  /// 并发实现，守上游零侵入）。
  ///
  /// **为何用并发池而非固定批次**（用户反馈「一个卡住会阻塞后面」）：固定批次（Future.wait
  /// 每批 N 个、批间串行）下，一批里若有 1 个节点测速卡住（core 超时 ~5s），其余早测完也得
  /// 干等它，后续批全被阻塞，进度卡死。并发池下慢节点只占 1 个槽，其余槽继续推进，整体快得多。
  ///
  /// [onProgress]：每个节点测速 future 完成时回调 `(done, total)`，done 单调递增到 total。
  /// 用于「测速中 N/M」进度——**基于完成计数而非读延迟表**：重测时节点已有上次延迟值，
  /// core 把测速中节点逐个重置为 0 占位再回填，按「非0节点数」估算会在 M↔M-1 横跳（用户反馈）。
  Future<void> _delayTestPooled(
    ProviderContainer container,
    List<Proxy> proxies,
    String? testUrl, {
    void Function(int done, int total)? onProgress,
  }) async {
    // 容器由公共入口在 await 前捕获，跨组刷新和关闭页面后不再读取 WidgetRef。
    final profileId = container.read(currentProfileIdProvider);
    final auth = container.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final network = container.read(verifiedRouteEpochProvider);
    final session = XbDelaySession.start(container);
    if (session == null) return;
    bool current() => session.current &&
        container.read(verifiedRouteEpochProvider) == network &&
        container.read(currentProfileIdProvider) == profileId &&
        identical(container.read(authStateProvider.notifier), auth) &&
        auth.sessionRevision == revision;
    final measuring = container.read(xbMeasuringNodesProvider.notifier);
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
        Delay? result;
        for (var attempt = 1; attempt <= _kDelayGroupMaxAttempts; attempt++) {
          if (!current()) return;
          try {
            result = await testNodeInContainer(
              container, proxyName: target.proxyName, type: p.type, testUrl: targetUrl);
          } catch (_) {
            if (!current()) return;
            rethrow;
          }
          if (!current()) return;
          if ((result?.value ?? -1) >= 0) break;
        }
        if (result?.value == null && current() && target.proxyName.isNotEmpty) {
          // All attempts had no answer: never display an old successful sample
          // as this round's result. The transport/action still owns real replies.
          container.read(delayDataSourceProvider.notifier).setDelay(
            Delay(name: target.proxyName, url: targetUrl, value: -1));
        }
        if (current()) {
          container.read(_verifiedNodeDelays.notifier).put((target.proxyName, targetUrl), result?.value ?? -1, network);
        }
      } finally {
        measuring.finish(p.name);
      }
      done++;
      if (current()) onProgress?.call(done, total);
    }).whenComplete(session.close);
  }

  /// 测速本分组所有节点（点分组头「测延迟」触发，只测该组，不波及其它组）。
  /// **从上到下顺序 + 并发 10**；各节点延迟着色经 delayProvider 自动更新。
  /// 单节点本次成功只测1次；负数或无结果最多尝试[_kDelayGroupMaxAttempts]次。
  ///
  /// [onProgress]：进度回调 `(done, total)`，UI 据此显示「测速中 N/M」（可靠完成计数，不横跳）。
  Future<void> testGroupDelay(
    WidgetRef ref,
    String groupName, {
    void Function(int done, int total)? onProgress,
  }) async {
    final tabState = ref.read(proxiesTabStateProvider);
    final group = tabState.groups.firstWhere(
      (g) => g.name == groupName,
      orElse: () => throw ArgumentError('group not found: $groupName'),
    );
    final container = ProviderScope.containerOf(ref.context, listen: false);
    await _delayTestPooled(
      container,
      group.all,
      group.testUrl,
      onProgress: onProgress,
    );
  }

  /// 单节点测速（点击节点行延迟数字触发）。复用 `proxyDelayTest`。
  Future<Delay?> testNode(
    WidgetRef ref, {
    required String proxyName,
    required String type,
    String? testUrl,
  }) async {
    final c = ProviderScope.containerOf(ref.context, listen: false);
    final epoch = c.read(verifiedRouteEpochProvider);
    final revision = c.read(authStateProvider.notifier).sessionRevision;
    final profile = c.read(currentProfileIdProvider);
    final key = c.read(_sampleKey((proxyName, testUrl)));
    final session = XbDelaySession.start(c);
    if (session == null) return null;
    try {
      final result = await testNodeInContainer(c, proxyName: proxyName, type: type, testUrl: testUrl);
      if (session.current && c.read(verifiedRouteEpochProvider) == epoch &&
          c.read(currentProfileIdProvider) == profile && c.read(authStateProvider.notifier).sessionRevision == revision) {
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
    required String proxyName,
    required String type,
    String? testUrl,
  }) {
    return container
        .read(proxiesActionProvider.notifier)
        .proxyDelayTest(Proxy(name: proxyName, type: type), testUrl);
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
    final next = computed
        ? (ref.read(proxyNameProvider(groupName)) == proxyName ? '' : proxyName)
        : proxyName;
    // v0.9.1 changeProxyDebounce owns the optimistic selection and rollback.
    ref
        .read(proxiesActionProvider.notifier)
        .changeProxyDebounce(groupName, next);
    // 切换节点后测一次该节点延迟（3 次取最低，刷到首页速度卡）。fire-and-forget。
    // ⚠️ 必须传 explicitNode=next：此刻 changeProxyDebounce 防抖未落、provider 同步帧未刷新，
    // measureCurrentNodeBest 内若走 currentSelection 会读到**旧选中节点**（表现：选 B 却在测 A）。
    // next 为空串（computed 组解锁恢复自动）时，方法内部自动回退 currentSelection。
    // ignore: discarded_futures
    measureCurrentNodeBest(ref, explicitNode: next);
  }

  /// 刷新（批量竞速重测延迟）。**并发池上限 10**（`_delayTestPooled`，慢节点不阻塞其余）。
  ///
  /// 对指定组（默认所有可见组）内节点批量竞速；触发后节点行延迟着色自动更新（R4.5）。
  Future<void> refresh(WidgetRef ref, {String? groupName}) async {
    final tabState = ref.read(proxiesTabStateProvider);
    final container = ProviderScope.containerOf(ref.context, listen: false);
    final profileId = container.read(currentProfileIdProvider);
    final auth = container.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final groups = groupName == null
        ? tabState.groups
        : tabState.groups.where((g) => g.name == groupName);
    final session = XbDelaySession.start(container);
    if (session == null) return;
    try {
      for (final group in groups) {
        if (!session.current ||
            container.read(currentProfileIdProvider) != profileId ||
            !identical(container.read(authStateProvider.notifier), auth) ||
            auth.sessionRevision != revision) {
          break;
        }
        await _delayTestPooled(container, group.all, group.testUrl);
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
