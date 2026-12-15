/// 形态 A 自绘节点分组 + 节点行（spec `xboard-form-a-ui-revamp` / R4.1-R4.4 原型 `.node`）。
///
/// **「加而不改」**：不再复用 FlClash `ProxyGroupView`/`ProxyCard`（网格卡，与原型列表行不符），
/// 改为自绘列表行（国旗+名 · 延迟着色 · 选中勾）。一切内核数据（延迟/选中/选择/测速）经
/// [XbNodesAdapter] 收口读写——本文件**不直接 import** `lib/views/**` 或 FlClash provider，
/// 守适配层铁律。
///
/// 分组类型（[XbGroupKind]）决定交互：
/// - url-test / fallback（计算选择）：首项标「自动」，点节点锁定 / 再点解锁跟自动；
/// - selector：手选；
/// - load-balance / relay：只读（不可手选单节点），节点行 dim 不可点。
library;

import 'dart:math' as math;

import 'package:fl_clash/xboard/widgets/xb_emoji_text.dart';
import 'package:fl_clash/xboard/widgets/xb_official_badge.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/widgets/xb_components.dart'
    show XbTag, XbSpinner;
import 'package:fl_clash/xboard/util/format.dart' show xbLatencyDisplay;
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;

import '../../adapters/xb_nodes_adapter.dart';
import 'xb_group_delay_action.dart';

bool _hasExclusiveBadge(XbNodeItem node) =>
    node.name.contains('专线') || node.name.contains('客户端') || node.name.contains('专享');

const _nodeGap = 8.0;
const _badgeOverhang = _nodeGap - 1;

/// 自绘分组区块：测延迟按钮 + 节点行列表；分组名称由外层标签/侧栏展示。
class XbNodeGroup extends ConsumerStatefulWidget {
  const XbNodeGroup({
    super.key,
    required this.group,
    this.currentNode,
    this.scrollToNode,
    this.scrollNonce = 0,
    this.columns = 1,
    this.showDelayAction = true,
  });

  final XbGroupSummary group;

  /// Effective member of this group only. A navigation target may be stale.
  final String? currentNode;

  /// 节点行列数：移动端 1（单列，默认，行为不变）；桌面 master-detail 右栏传 2（双列网格）。
  final int columns;
  final bool showDelayAction;

  /// 进入时滚动到该节点并尽量上下居中（不强制：靠顶/底则就近）。null = 不定位。
  final String? scrollToNode;

  /// 定位请求序号（首页每次点线路卡自增）：即便目标节点 / 分组都没变（同组重复点击），
  /// 序号变化也会经 [didUpdateWidget] 再次触发居中。避免「同组时 State 复用、initState
  /// 不重跑导致定位失效」（用户报告「修复没生效」的根因）。
  final int scrollNonce;

  @override
  ConsumerState<XbNodeGroup> createState() => _XbNodeGroupState();
}

class _XbNodeGroupState extends ConsumerState<XbNodeGroup> {
  /// 列表滚动控制器（用于进入时定位到选中节点）。
  final ScrollController _scrollCtrl = ScrollController();

  /// 目标节点行的 key（用于精确计算居中偏移）。
  final GlobalKey _targetKey = GlobalKey();

  XbGroupSummary get group => widget.group;

  @override
  void initState() {
    super.initState();
    _scheduleTarget();
  }

  @override
  void didUpdateWidget(covariant XbNodeGroup oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 同组重复定位（State 复用、不重跑 initState）：scrollToNode 变化或 scrollNonce 自增
    // 都重新居中。首页点线路卡时即便目标节点/分组都没变也能再次触发（修「定位失效」）。
    if (widget.scrollToNode != oldWidget.scrollToNode ||
        widget.scrollNonce != oldWidget.scrollNonce) {
      _scheduleTarget();
    }
  }

  void _scheduleTarget() {
    final name = widget.scrollToNode;
    if (name == null) return;
    final nonce = widget.scrollNonce;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.scrollNonce != nonce || widget.scrollToNode != name) return;
      // Reordering groups recreates the pager. Restore the user's position
      // instead of centering the same home request again in the new State.
      final bucket = PageStorage.maybeOf(context);
      final key = (XbNodeGroup, group.name);
      final request = (nonce, name);
      if (bucket?.readState(context, identifier: key) == request) return;
      bucket?.writeState(context, request, identifier: key);
      _centerTarget();
    });
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  /// 把目标行滚到视口尽量居中（alignment=0.5）；clamp 到 [0,max] → 靠顶/底则就近。
  void _centerTarget({int estimatesLeft = 2}) {
    if (!mounted || !_scrollCtrl.hasClients) return;
    final ctx = _targetKey.currentContext;
    if (ctx == null) {
      // 单列是惰性列表。先按当前布局的平均行高跳到目标附近，再用实际行高居中。
      // 首屏含测速按钮时估计可能偏差较大，允许用第二次布局修正一次。
      final name = widget.scrollToNode;
      if (name == null || widget.columns > 1 || estimatesLeft == 0) return;
      final index = group.nodes.indexWhere((node) => node.name == name);
      if (index < 0) return;
      final position = _scrollCtrl.position;
      final extent = position.maxScrollExtent;
      if (!extent.isFinite || extent <= 0) return;
      final header = widget.showDelayAction ? 1 : 0;
      final fraction = (index + header + 0.5) / (group.nodes.length + header);
      final offset = (extent + position.viewportDimension) * fraction -
          position.viewportDimension / 2;
      final nonce = widget.scrollNonce;
      _scrollCtrl.jumpTo(offset.clamp(0.0, extent));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.scrollNonce == nonce && widget.scrollToNode == name) {
          _centerTarget(estimatesLeft: estimatesLeft - 1);
        }
      });
      return;
    }
    final box = ctx.findRenderObject();
    if (box is! RenderBox) return;
    final viewport = RenderAbstractViewport.of(box);
    // alignment 0.5 = 目标行在视口垂直居中。
    final target = viewport.getOffsetToReveal(box, 0.5).offset;
    final max = _scrollCtrl.position.maxScrollExtent;
    final clamped = target.clamp(0.0, max);
    _scrollCtrl.animateTo(
      clamped,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final adapter = ref.watch(xbNodesAdapterProvider);
    final unlocked = adapter.isAutoMode(ref, group.name);
    final autoMode = group.isComputed && unlocked;
    // Without an explicit pick selectedName follows Core. A pending pick can
    // highlight immediately, but never moves the check before the readback.
    final selected = adapter.selectedName(ref, group.name);
    final marked = widget.currentNode ??
        (unlocked ? selected : adapter.confirmedMember(ref, group.name));
    final highlighted = unlocked ? marked : selected ?? marked;

    // 节点行（单列直排 / 多列网格）。
    final firstRowHasBadge = group.nodes.take(math.max(1, widget.columns)).any(_hasExclusiveBadge);
    final rows = group.nodes
        .map(
          (n) => _NodeRow(
            key: widget.scrollToNode == n.name ? _targetKey : null,
            node: n,
            large: widget.columns > 1,
            isCurrent: widget.currentNode == n.name,
            highlighted: group.isSelectable && highlighted == n.name,
            // 选中勾只跟随已确认的组内成员。
            isSelected: group.isSelectable && marked == n.name,
            // 「自动」跟随内核命中，不固定在首项。
            isAutoHit: autoMode && marked == n.name,
            onTap: group.isSelectable
                ? () => adapter.selectNode(
                      ref,
                      group.name,
                      n.name,
                      computed: group.isComputed,
                    )
                : null,
          ),
        )
        .toList();

    final desktop = widget.columns > 1;
    return ListView(
      controller: _scrollCtrl,
      padding: EdgeInsets.fromLTRB(desktop ? 20 : 16,
          firstRowHasBadge && !widget.showDelayAction ? _badgeOverhang : 2, desktop ? 20 : 16, 24),
      children: [
        // Standalone callers can still supply an in-list test action.
        if (widget.showDelayAction) Padding(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 8),
          child: Row(
            children: [
              const Spacer(),
              XbGroupDelayAction(group: group),
            ],
          ),
        ),
        // 节点行：单列直接铺；多列用 Wrap + 等宽 SizedBox（桌面双列网格，复用同一 _NodeRow）。
        if (widget.columns <= 1)
          ...rows
        else
          LayoutBuilder(
            builder: (context, c) {
              const gap = 9.0; // 原型 .ngrid gap:9
              final w =
                  (c.maxWidth - gap * (widget.columns - 1)) / widget.columns;
              return Wrap(
                spacing: gap,
                children: [
                  for (final r in rows) SizedBox(width: w, child: r),
                ],
              );
            },
          ),
      ],
    );
  }
}

/// 自绘节点行（原型 `.node`）：国旗+名 · 延迟ms(着色) · 选中勾。
class _NodeRow extends ConsumerWidget {
  const _NodeRow({
    super.key,
    required this.node,
    required this.isSelected,
    this.isAutoHit = false,
    this.onTap,
    this.large = false,
    required this.isCurrent,
    required this.highlighted,
  });

  final XbNodeItem node;
  final bool isSelected;

  /// Desktop grid spacing and latency presentation.
  final bool large;
  final bool isCurrent;
  final bool highlighted;

  /// computed 组自动模式下，本节点是否 core 当前命中节点（标「自动」标签）。
  final bool isAutoHit;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final adapter = ref.watch(xbNodesAdapterProvider);

    final mobile = Theme.of(context).platform == TargetPlatform.android;
    final topInset = math.max(11.0, MediaQuery.textScalerOf(context).scale(11));
    final name = XbEmojiText(
      node.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
        color: t.on,
      ),
    );
    final nameAndSelection = !isSelected ? name : LayoutBuilder(
      builder: (context, bounds) {
        final labels = [
          if (isCurrent)
            Text('当前线路', style: TextStyle(
              fontSize: mobile ? 11 : 12, fontWeight: FontWeight.w600,
              color: scheme.primary,
            )),
          if (isAutoHit)
            if (mobile) const _AutoBadge() else const XbTag('自动'),
          DecoratedBox(
            decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
            child: const SizedBox.square(dimension: 16,
              child: Icon(Icons.check, size: 13, color: Colors.white)),
          ),
        ];
        final scale = MediaQuery.textScalerOf(context);
        final labelWidth = (isCurrent ? scale.scale(mobile ? 44 : 48) : 0) +
            (isAutoHit ? scale.scale(24) + 18 : 0) + 30;
        // 窄屏或大字号把标记移到名称下方，测速保持单独的点击区域。
        if (bounds.maxWidth < labelWidth + scale.scale(56)) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            name,
            Wrap(spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: labels),
          ]);
        }
        return Row(children: [
          Expanded(child: name),
          for (final label in labels) ...[const SizedBox(width: 4), label],
        ]);
      },
    );
    final card = Container(
      constraints: large ? const BoxConstraints(minHeight: 48) : null,
      // 原型 .node 有 sd1 轻微阴影（白卡在浅灰底上微微浮起）。
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(XbTokens.rMd),
        boxShadow: t.shadow1,
      ),
      child: Material(
        color: highlighted
            ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.07), t.card)
            : t.card,
        borderRadius: BorderRadius.circular(XbTokens.rMd),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(XbTokens.rMd),
          child: Ink(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(XbTokens.rMd),
              border: Border.all(
                color: highlighted ? scheme.primary : t.line,
                width: highlighted ? 1.4 : 1,
              ),
            ),
            padding: EdgeInsets.fromLTRB(14, topInset - 8, 6, 3),
            child: Row(
              children: [
                Expanded(child: nameAndSelection),
                _DelayText(
                  key: ValueKey((node.name, node.type, node.testUrl)),
                  compactUnit: mobile,
                  proxyName: node.name,
                  type: node.type,
                  testUrl: node.testUrl,
                  adapter: adapter,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final exclusive = _hasExclusiveBadge(node);
    return Padding(
      padding: const EdgeInsets.only(bottom: _nodeGap),
      child: exclusive
          ? Stack(
              clipBehavior: Clip.none,
              children: [
                card,
                Positioned(
                  top: -_badgeOverhang,
                  left: 12,
                  right: 9,
                  child: IgnorePointer(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: _badgeOverhang + topInset),
                        child: const FittedBox(fit: BoxFit.scaleDown, child: XbOfficialBadge()),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : card,
    );
  }
}

class _AutoBadge extends StatelessWidget {
  const _AutoBadge();

  @override
  Widget build(BuildContext context) {
    final brand = Theme.of(context).colorScheme.primary;
    final light = brand == const Color(0xffd92e1a)
        ? const Color(0xffff5a44)
        : Color.lerp(brand, Colors.white, 0.16)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(XbTokens.rSm),
        gradient: LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [light, brand],
        ),
      ),
      child: const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text('自动', style: TextStyle(
          color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600, height: 15 / 10.5,
        )),
      ),
    );
  }
}

/// 节点行的手动与被动测速使用同一黄色细环，完成后显示延迟。
class _DelayText extends ConsumerStatefulWidget {
  const _DelayText({
    super.key,
    required this.compactUnit,
    required this.proxyName,
    required this.type,
    required this.testUrl,
    required this.adapter,
  });

  final String proxyName;
  final bool compactUnit;
  final String type;
  final String? testUrl;
  final XbNodesAdapter adapter;

  @override
  ConsumerState<_DelayText> createState() => _DelayTextState();
}

class _DelayTextState extends ConsumerState<_DelayText> {
  bool _testing = false;

  Future<void> _test() async {
    if (_testing) return;
    setState(() => _testing = true);
    try {
      await widget.adapter.testNode(ref, proxyName: widget.proxyName, type: widget.type, testUrl: widget.testUrl);
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final adapter = widget.adapter;
    final proxyName = widget.proxyName;
    final testUrl = widget.testUrl;
    final sample = adapter.nodeSample(ref, proxyName: proxyName, testUrl: testUrl);
    final delay = sample.value;
    // 首页多次取最低 / 分组失败重试期间隐藏中间结果，整轮结束后才解除转圈。
    final measuring = ref.watch(xbMeasuringNodesProvider).contains(proxyName) ||
        adapter.nodeTesting(ref, proxyName: proxyName, testUrl: testUrl);

    final busy = _testing || measuring || delay == 0;
    final value = delay == null ? null : delay > 0
        ? '${xbLatencyDisplay(delay)}${widget.compactUnit ? 'ms' : ' ms'}'
        : '超时';
    final face = busy
        ? const XbSpinner(color: XbTokens.warn, size: 16, stroke: 2)
        : value == null
        ? Icon(Icons.bolt, size: 18, color: scheme.onSurfaceVariant)
        : Text(value, style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: adapter.delayColor(delay) ?? scheme.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ));
    final hint = busy ? '测速中' : value == null ? '测延迟' : '$value，点击重测';
    final button = Semantics(
      button: true, enabled: !busy, label: '$proxyName · $hint',
      excludeSemantics: true, onTap: busy ? null : _test,
      child: InkWell(
        // 组测及首页复测时也消费点击，避免落到外层选线。
        onTap: busy ? () {} : _test,
        canRequestFocus: !busy,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          child: face,
        ),
      ),
    );
    return !busy && sample.previous
        ? Tooltip(message: '上次测速，仅供参考', child: button)
        : button;
  }
}
