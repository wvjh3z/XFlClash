import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:material_ui/material_ui.dart';

import 'xb_theme.dart';
import 'xb_ui_kit.dart' show XbGradientAction;

const deviceHelpTag = 'xb-device-help';
const planNodesTag = 'xb-plan-nodes';

/// Decorate the rendered copy, not the panel's stored HTML. Recognize a field
/// label, not a mention of devices in the notes. Preserve nested inline styles.
String withPlanDeviceHelp(String source) {
  if (!source.contains('设备') && !source.contains('节点')) return source;
  final doc = html.parseFragment(source);
  final chunks = <List<dom.Text>>[];
  var line = <dom.Text>[];
  void endLine() {
    if (line.any((t) => t.data.trim().isNotEmpty)) chunks.add(line);
    line = [];
  }

  const blocks = {
    'p',
    'div',
    'li',
    'tr',
    'dl',
    'dt',
    'dd',
    'section',
    'h1',
    'h2',
    'h3',
    'h4',
  };
  void visit(dom.Node node) {
    if (node is dom.Text) {
      line.add(node);
      return;
    }
    if (node is dom.Element) {
      if (node.localName == 'br') {
        endLine();
        return;
      }
      if (node.localName == 'style' || node.localName == 'script') return;
    }
    final block = node is dom.Element && blocks.contains(node.localName);
    if (block) endLine();
    for (final child in node.nodes) {
      visit(child);
    }
    if (block) endLine();
  }

  visit(doc);
  endLine();
  String text(int i) => chunks[i].map((n) => n.data).join().trim();
  final label = RegExp(r'^[\s💻📱🖥️]*设备(?:数量|限制)?[\s：:]*', unicode: true);
  final nodesLabel = RegExp(r'^[^\w\u3400-\u9fff]*(?:可用|线路|网络|代理)?节点(?:列表|数量)?[\s：:]*', unicode: true);
  final added = <String>{};
  for (var i = 0; i < chunks.length; i++) {
    final value = text(i);
    final device = label.firstMatch(value);
    final match = device ?? nodesLabel.firstMatch(value);
    if (match == null) continue;
    final tag = device == null ? planNodesTag : deviceHelpTag;
    if (!added.add(tag)) continue;
    if (match.end == value.length && i + 1 < chunks.length) {
      final next = text(i + 1);
      if (device == null ? !label.hasMatch(next) && RegExp(r'节点|线路').hasMatch(next)
          : RegExp(r'台|设备|同时使用').hasMatch(next)) i++;
    }
    dom.Node last = chunks[i].lastWhere((n) => n.data.trim().isNotEmpty);
    while (last.parentNode is dom.Element &&
        !blocks.contains((last.parentNode as dom.Element).localName) &&
        identical(last.parentNode!.nodes.last, last)) {
      last = last.parentNode!;
    }
    final siblings = last.parentNode!.nodes;
    siblings.insert(siblings.indexOf(last) + 1, dom.Element.tag(tag));
  }
  return added.isEmpty ? source : doc.outerHtml;
}

class XbPlanDeviceHelp extends StatelessWidget {
  const XbPlanDeviceHelp({super.key});

  @override
  Widget build(BuildContext context) => XbPlanDetailAction(
    label: '查看说明', tooltip: '查看设备使用与共享说明',
    onPressed: () => xbShowDialog<void>(
      context: context,
      brandColor: Theme.of(context).colorScheme.primary,
      builder: (_) => const _DeviceHelpDialog(),
    ),
  );
}

class XbPlanDetailAction extends StatelessWidget {
  const XbPlanDetailAction({super.key, required this.label, this.tooltip, required this.onPressed});
  final String label;
  final String? tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xfff3b5a8) : const Color(0xffa0382b);
    return Tooltip(
      message: tooltip ?? label,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          // Inside a WidgetSpan the button's height becomes the text line's height.
          minimumSize: Size.zero, padding: const EdgeInsetsDirectional.only(start: 4),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
        ),
        child: Container(
          height: MediaQuery.textScalerOf(context).scale(11) + 4,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: ShapeDecoration(
            color: dark ? XbTokens.of(context).card : Colors.white,
            shape: StadiumBorder(side: BorderSide(color: dark ? const Color(0xffa4776b) : const Color(0xffdfa392))),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.menu_rounded, size: 9, color: ink), const SizedBox(width: 4),
            Text(label, style: TextStyle(color: ink, fontSize: 11, height: 1, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

class _DeviceHelpDialog extends StatelessWidget {
  const _DeviceHelpDialog();
  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final rules = [
      (Icons.devices, '个人多设备连接', '支持个人名下手机、电脑、平板等终端合理使用。', false),
      (Icons.wifi, '家庭及局域网共享', '支持同住家庭成员或小范围同一 Wi-Fi 环境下日常使用。', false),
      (Icons.block, '公开传播与倒卖', '严禁在社交网络、论坛公开订阅链接或节点，严禁分享给他人使用或转租给他人。', true),
    ];
    return XbPlanInfoDialog(
      title: '设备使用与共享说明',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: t.sfc,
              borderRadius: BorderRadius.circular(XbTokens.rMd),
            ),
            child: Column(
              children: [
                for (final rule in rules) ...[
                  if (rule != rules.first) Divider(height: 1, color: t.line),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          rule.$1,
                          size: 20,
                          color: rule.$4 ? XbTokens.bad : t.onOk,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      rule.$2,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Color.alphaBlend(
                                        (rule.$4 ? XbTokens.bad : XbTokens.ok)
                                            .withValues(alpha: rule.$4 ? .09 : .11), t.sf2),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      rule.$4 ? '严禁' : '支持',
                                      softWrap: false,
                                      style: TextStyle(
                                        color: rule.$4 ? XbTokens.bad : t.onOk,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                rule.$3,
                                style: TextStyle(
                                  color: t.onv,
                                  fontSize: 13,
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '请保护好订阅链接，个人及家庭日常共享请勿公开传播。',
            style: TextStyle(color: t.onv, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class XbPlanInfoDialog extends StatelessWidget {
  const XbPlanInfoDialog({super.key, required this.title, required this.content, this.scrollable = true});
  final String title;
  final Widget content;
  final bool scrollable;

  @override
  Widget build(BuildContext context) => AlertDialog(
      scrollable: scrollable,
      backgroundColor: XbTokens.of(context).card,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Text(title, textAlign: TextAlign.center),
      content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 360), child: content),
      actions: [
        SizedBox(
          width: double.infinity,
          child: XbGradientAction(
            onPressed: () => Navigator.pop(context),
            child: const Text('我知道了'),
          ),
        ),
      ],
    );
}
