import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/plan_item.dart';
import '../models/xb_result.dart';
import '../models/xb_domain_error.dart';
import 'xb_emoji_text.dart';
import 'xb_official_badge.dart';
import 'xb_plan_device_help.dart';
import 'xb_theme.dart';

class XbPlanNodesDialog extends StatefulWidget {
  const XbPlanNodesDialog({super.key, required this.plan, required this.load});
  final PlanItem plan;
  final Future<XbResult<List<PlanNodeItem>>> Function(int) load;

  @override
  State<XbPlanNodesDialog> createState() => _XbPlanNodesDialogState();
}

class _XbPlanNodesDialogState extends State<XbPlanNodesDialog> {
  bool loading = false;
  Future<XbResult<List<PlanNodeItem>>> _read() async {
    loading = true;
    try {
      return await widget.load(widget.plan.id);
    } finally {
      loading = false;
    }
  }

  late Future<XbResult<List<PlanNodeItem>>> request = _read();

  void _retry() {
    if (loading) return;
    setState(() {
      request = _read();
    });
  }

  Widget _failure(XbDomainError? error) {
    final (message, retry) = switch (error) {
      XbBusiness(kind: XbBusinessKind.planNotFound, :final message) => (
        message,
        false,
      ),
      XbUnauthorized() => ('此套餐暂未提供公开节点列表', false),
      XbRateLimit() => ('查看过于频繁，请稍后再打开', false),
      XbNetwork(kind: XbNetworkKind.cancelled) => ('页面状态已变化，请重新打开', false),
      XbNetwork() => ('网络连接失败，请检查网络后重试', true),
      XbServer() => ('节点服务暂时不可用，请稍后重试', true),
      _ => ('暂时无法读取此套餐的节点列表', true),
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(message, textAlign: TextAlign.center),
        if (retry) TextButton(onPressed: _retry, child: const Text('重试')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<XbResult<List<PlanNodeItem>>>(
        future: request,
        builder: (context, snapshot) {
          final pending = snapshot.connectionState != ConnectionState.done;
          final nodes = pending ? null : snapshot.data?.dataOrNull;
          final count = nodes == null ? '' : '（包含 ${nodes.length} 个节点）';
          return XbPlanInfoDialog(
            scrollable: nodes == null || nodes.isEmpty,
            title: '${widget.plan.name} · 节点列表$count',
            content: pending
                ? const _LoadingRow()
                : nodes == null
                ? _failure(snapshot.data?.errorOrNull)
                : nodes.isEmpty
                ? const Text('暂无节点', textAlign: TextAlign.center)
                : _NodeList(nodes: nodes),
          );
        },
      );
}

class _LoadingRow extends StatelessWidget {
  const _LoadingRow();

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minHeight: 46),
    child: const Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox.square(
          dimension: 14,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        SizedBox(width: 8),
        Flexible(child: Text('正在实时获取节点')),
      ],
    ),
  );
}

const _rowGap = 8.0;
const _badgeOverhang = _rowGap - 1;

class _NodeList extends StatelessWidget {
  const _NodeList({required this.nodes});
  final List<PlanNodeItem> nodes;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 360,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 400),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final style = DefaultTextStyle.of(context).style.copyWith(
            fontSize: 14,
            height: 1.5,
            color: XbTokens.of(context).on,
          );
          final painter = TextPainter(
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            locale: Localizations.maybeLocaleOf(context),
          );
          var rowHeight = 47.0;
          var textInset = 13.0;
          try {
            if (nodes.any((node) => node.officialOnly)) {
              // Keep the gap fixed; at large font sizes the extra badge
              // height belongs inside the card, above the centered name.
              final badgeHeight = XbOfficialBadge.measureHeight(painter, context);
              textInset = math.max(textInset, (badgeHeight - _badgeOverhang).ceilToDouble());
            }
            for (final node in nodes) {
              painter.text = XbEmojiText.span(node.name, style);
              // Account for both 10 dp insets and the 1 dp border on each side.
              painter.layout(maxWidth: math.max(1.0, bounds.maxWidth - 22));
              rowHeight = math.max(
                rowHeight,
                painter.height.ceilToDouble() + 2 * textInset,
              );
            }
          } finally {
            painter.dispose();
          }
          return ListView.builder(
            primary: false,
            shrinkWrap: true,
            itemCount: nodes.length,
            itemExtent: rowHeight + _rowGap,
            padding: const EdgeInsets.symmetric(vertical: _rowGap / 2),
            itemBuilder: (_, index) =>
                _NodeRow(node: nodes[index], style: style),
          );
        },
      ),
    ),
  );
}

class _NodeRow extends StatelessWidget {
  const _NodeRow({required this.node, required this.style});
  final TextStyle style;
  final PlanNodeItem node;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: _rowGap / 2),
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          Container(
            width: double.infinity,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              border: Border.all(color: t.line),
              borderRadius: BorderRadius.circular(8),
            ),
            child: XbEmojiText(node.name, style: style),
          ),
          if (node.officialOnly)
            const Positioned(
              left: 0,
              right: 9,
              top: -_badgeOverhang,
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: XbOfficialBadge(),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
