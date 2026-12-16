/// 形态 A 当前线路卡（spec `xboard-form-a-ui-revamp` / W3.3 / R2.8）。
///
/// **显示口径（修正）**：只要用户在节点页选了节点（无论是否已连接），上行显示**生效节点名**、
/// 下行显示**「当前分组：X」**（原型 curnode）。仅当确实无任何选中（全空链）时显示占位。
/// 点击 → 切到节点 Tab（回调）。
///
/// **适配层铁律**：经 `XbConnectAdapter`（连接态，仅决定图标高亮）+ `XbNodesAdapter`
/// （当前选中节点 + 分组）读取，不直接碰 FlClash provider。
library;

import 'package:fl_clash/xboard/widgets/xb_emoji_text.dart';
import 'package:fl_clash/xboard/widgets/xb_announcement.dart' show XbNoticeVisibility;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbSecondaryAction;
import '../../adapters/xb_nodes_adapter.dart';
import '../../widgets/xb_login_progress.dart';
import '../../../widgets/xb_components.dart' show XbSpinner;
import '../../../providers/subscription_sync_status.dart';

/// 当前线路卡。
class XbLineCard extends ConsumerWidget {
  const XbLineCard({
    super.key,
    this.onTapToNodes,
    this.embedded = false,
    this.blockedWithoutNodes = false,
    this.blockedReason,
    this.expired = false,
  });

  final bool blockedWithoutNodes;
  final String? blockedReason;
  final bool expired;

  /// 点击切到节点 Tab 的回调（shell 注入）。带上当前生效节点的所属分组名 +
  /// 节点名，供节点页打开时定位到该分组并把该节点滚动到尽量居中。无选中则传 (null, null)。
  final void Function(String? group, String? node)? onTapToNodes;

  /// 嵌入模式（桌面右栏「当前线路」标题卡内）：去掉自身 Card 外壳与内边距，
  /// 只渲染「节点名 + 分组 + chevron」行（外层标题卡已提供卡片样式）。
  final bool embedded;

  // Root sheets do not cover the shell's nested Navigator from its own
  // ModalRoute's perspective. Use the shell's existing visibility signal too.
  static bool routeVisible(BuildContext context) =>
      ModalRoute.isCurrentOf(context) != false &&
      context.dependOnInheritedWidgetOfExactType<XbNoticeVisibility>()?.visible != false;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = XbLoginProgress.of(context);
    if (progress != null) {
      final t = XbTokens.of(context);
      final primary = Theme.of(context).colorScheme.primary;
      final color = Theme.of(context).brightness == Brightness.dark
          ? Color.lerp(primary, Colors.white, .45)!
          : primary;
      final retry = XbLoginProgress.foldedOf(context)?.retry;
      final row = Padding(
        padding: EdgeInsets.symmetric(
          vertical: embedded ? 2 : 12,
          horizontal: embedded ? 0 : 16,
        ),
        child: Row(
          children: [
            Container(
              alignment: Alignment.center,
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(11),
              ),
              child: progress.busy
                  ? XbSpinner(color: color, size: 19)
                  : Icon(Icons.info_outline, color: color, size: 21),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    progress.title,
                    maxLines: retry == null ? 1 : null,
                    overflow: retry == null ? TextOverflow.ellipsis : null,
                    style: TextStyle(
                      color: t.on,
                      fontSize: embedded ? 15 : 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    progress.detail,
                    maxLines: retry == null ? 1 : null,
                    overflow: retry == null ? TextOverflow.ellipsis : null,
                    style: TextStyle(color: t.onv, fontSize: 12),
                  ),
                ],
              ),
            ),
            if (retry != null) ...[
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 48),
                child: XbSecondaryAction(
                  height: 40,
                  onPressed: retry,
                  child: const Text('重试'),
                ),
              ),
            ] else if (!progress.busy)
              Icon(Icons.chevron_right, color: t.onv),
          ],
        ),
      );
      final body = InkWell(
        onTap: onTapToNodes == null ? null : () => onTapToNodes!(null, null),
        borderRadius: BorderRadius.circular(12),
        child: row,
      );
      return embedded ? body : Card(elevation: 0, color: t.card, child: body);
    }
    final nodesAdapter = ref.watch(xbNodesAdapterProvider);
    final scheme = Theme.of(context).colorScheme;

    // Cold restore has no login overlay, and Core groups survive logout.
    // Share the list's applied-profile proof even when the VPN is stopped.
    final candidate = blockedWithoutNodes
        ? (group: null, node: null)
        : nodesAdapter.currentSelection(ref);
    // Keep an already confirmed line behind transparent dialogs, but never
    // open or retain a pending ownership probe for an obscured route.
    final canObserve = routeVisible(context) ||
        (ref.exists(loginProfileKindProvider) && nodesAdapter.canUseNodes(ref));
    final unavailable = blockedWithoutNodes ||
        (candidate.node == null && nodesAdapter.emptyManagedGlobal(ref)) ||
        (candidate.node != null && (!canObserve || !nodesAdapter.canUseNodes(ref, listen: true)));
    final selection = unavailable ? (group: null, node: null) : candidate;
    void openNodes() {
      // A stale frame can still receive a tap after an account/profile change.
      if (selection.node == null || !nodesAdapter.canUseNodes(ref)) {
        onTapToNodes!(null, null);
      } else {
        onTapToNodes!(selection.group, selection.node);
      }
    }
    final onTap = onTapToNodes == null ? null : openNodes;
    // 只要有生效节点就显示它（不依赖连接态）：上行节点名，下行「当前分组：X」。
    // 无任何选中（全空链）→ 占位引导。
    final hasSelection = selection.node != null && selection.node!.isNotEmpty;
    final String title;
    final String subtitle;
    if (hasSelection) {
      title = selection.node!;
      subtitle = ref.watch(nodeReadPhaseProvider) == NodeReadPhase.loading
          ? '正在后台更新，当前线路可连接'
          : selection.group != null
          ? '当前分组：${selection.group}'
          : '当前线路';
    } else {
      title = unavailable ? '暂无可用线路' : '未选择线路';
      subtitle = expired
          ? '套餐到期，续费后可用'
          : unavailable ? blockedReason ?? '去节点页刷新，或查看套餐' : '连接后自动优选';
    }

    if (embedded) {
      return _embeddedRow(context, title, subtitle, hasSelection, unavailable, onTap);
    }

    return Card(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
          child: _row(scheme, title, subtitle, unavailable, hasSelection),
        ),
      ),
    );
  }

  /// 嵌入模式：无 Card 外壳，直接行（外层标题卡提供卡片样式）。
  /// 原型 `.lrow`：左国旗方块 + 节点名（去旗）+ 分组 + chevron，与出口信息卡同语言。
  Widget _embeddedRow(
    BuildContext context,
    String title,
    String subtitle,
    bool hasSelection,
    bool unavailable,
    VoidCallback? onTap,
  ) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final (flag, name) = _splitFlag(title);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            // 国旗（原型 .lflag）：不给背景方框上色（与出口 IP 卡一致，避免白旗在浅色填充上融合）；
            // 无可识别国旗时退回通用网络图标（图标需要可见底色，故仅图标态保留浅色块）。
            flag != null
                ? SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
                      child: XbEmojiText(
                        flag,
                        style: const TextStyle(fontSize: 24),
                      ),
                    ),
                  )
                : Container(
                    width: 40,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: t.sfc,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(
                      unavailable ? Icons.wifi_off : Icons.lan_outlined,
                      size: 19,
                      color: t.onv,
                    ),
                  ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _LineTitle(
                    hasSelection: hasSelection,
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }

  /// 拆分名称前导国旗 emoji（两个区域指示符）：返回 (国旗?, 去旗名称)。
  static (String?, String) _splitFlag(String name) {
    final runes = name.runes.toList();
    bool isRI(int r) => r >= 0x1F1E6 && r <= 0x1F1FF;
    if (runes.length >= 2 && isRI(runes[0]) && isRI(runes[1])) {
      final flag = String.fromCharCodes(runes.take(2));
      final rest = String.fromCharCodes(runes.skip(2)).trim();
      return (flag, rest.isEmpty ? name : rest);
    }
    return (null, name);
  }

  Widget _row(
    ColorScheme scheme,
    String title,
    String subtitle,
    bool unavailable,
    bool hasSelection,
  ) {
    return Row(
      children: [
        if (unavailable) ...[
          Icon(Icons.wifi_off, size: 21, color: scheme.onSurfaceVariant),
          const SizedBox(width: 11),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _LineTitle(
                hasSelection: hasSelection,
                child: XbEmojiText(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    color: scheme.onSurface,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                // 长分组名单行省略，防折行撑高线路卡。
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
      ],
    );
  }
}

/// A kept-alive home tab must not replay a completion from another page.
class _LineTitle extends StatefulWidget {
  const _LineTitle({required this.hasSelection, required this.child});
  final bool hasSelection;
  final Widget child;

  @override
  State<_LineTitle> createState() => _LineTitleState();
}

class _LineTitleState extends State<_LineTitle> {
  int? _hiddenRevision;

  @override
  Widget build(BuildContext context) {
    final revision = XbLoginProgress.readyRevisionOf(context);
    if (!TickerMode.valuesOf(context).enabled ||
        ModalRoute.isCurrentOf(context) == false ||
        !widget.hasSelection) {
      _hiddenRevision = revision;
    }
    if (revision == null || revision == _hiddenRevision) return widget.child;
    final color = XbTokens.of(context).onOk;
    return Row(
      children: [
        Flexible(child: widget.child),
        const SizedBox(width: 6),
        Icon(Icons.check_circle_rounded, size: 14, color: color),
        const SizedBox(width: 3),
        Semantics(
          liveRegion: true,
          child: Text(
            '已就绪',
            style: TextStyle(
              fontSize: 11,
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
