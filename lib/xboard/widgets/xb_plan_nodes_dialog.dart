import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/plan_item.dart';
import '../models/xb_result.dart';
import '../models/xb_domain_error.dart';
import 'xb_emoji_text.dart';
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
          var topPadding = 4.0;
          var gap = 14.0;
          var textInset = 13.0;
          try {
            if (nodes.any((node) => node.officialOnly)) {
              final overhang =
                  (_OfficialBadge.measureHeight(painter, context) / 2)
                      .ceilToDouble();
              // The badge straddles the border. Keep clear of both the
              // preceding card and the centered name inside this card.
              gap = math.max(gap, overhang + 2);
              textInset = math.max(textInset, overhang + 2);
              if (nodes.first.officialOnly) {
                topPadding = math.max(topPadding, overhang - gap / 2);
              }
            }
            for (final node in nodes) {
              painter.text = XbEmojiText.span(node.name, style);
              // Account for both 10px insets and the 1px border on each side.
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
            itemExtent: rowHeight + gap,
            padding: EdgeInsets.only(top: topPadding, bottom: 4),
            itemBuilder: (_, index) =>
                _NodeRow(node: nodes[index], style: style, gap: gap),
          );
        },
      ),
    ),
  );
}

class _NodeRow extends StatelessWidget {
  const _NodeRow({required this.node, required this.style, required this.gap});
  final double gap;
  final TextStyle style;
  final PlanNodeItem node;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: gap / 2),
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
              top: 0,
              child: FractionalTranslation(
                translation: Offset(0, -.5),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: _OfficialBadge(),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _OfficialBadge extends StatelessWidget {
  const _OfficialBadge();

  static const _vip = 'VIP';
  static const _exclusive = '官方客户端专属';
  static const _verticalPadding = 1.0;
  static const _borderWidth = 1.0;
  static const _textStyle = TextStyle(
    fontSize: 11,
    height: 1.4,
    fontWeight: FontWeight.w600,
  );

  static double measureHeight(TextPainter painter, BuildContext context) {
    final style = MediaQuery.boldTextOf(context)
        ? _textStyle.copyWith(fontWeight: FontWeight.bold)
        : _textStyle;
    var height = 0.0;
    for (final label in [_vip, _exclusive]) {
      painter.text = TextSpan(text: label, style: style);
      painter.layout();
      height = math.max(height, painter.height);
    }
    return height + 2 * (_verticalPadding + _borderWidth);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final edge = dark ? const Color(0xff705838) : const Color(0xffeee0c4);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: edge,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: edge, width: _borderWidth),
      ),
      child: DefaultTextStyle(
        style: _textStyle.copyWith(
          color: dark ? const Color(0xfff6e5bf) : const Color(0xff735624),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColoredBox(
              color: dark ? const Color(0xff705838) : const Color(0xffeee0c4),
              child: const Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: _verticalPadding,
                ),
                child: Text(_vip),
              ),
            ),
            ColoredBox(
              color: dark ? const Color(0xff493b28) : const Color(0xfffaf4e9),
              child: const Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: _verticalPadding,
                ),
                child: Text(_exclusive),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
