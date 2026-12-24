/// 分享地址卡（form-a · 邀请返佣页 + 分享好友页共用组件）。
///
/// **设计意图**：「主要地址 / 备用地址 + 复制」这套行在邀请返佣页与分享好友页重复出现，抽成单一
/// 组件（框架思维，改一处全改）。**故意不展示具体 URL**（用户决策：只给标签 + 复制，避免长串
/// 网址干扰 / 误读）。仅在写入失败时展示可选取的完整文案。
///
/// model-agnostic：只吃 URL 字符串，不依赖域模型（保持 `widgets/` 层与 `models/` 解耦）。
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/typography.dart' show AppTextStyle;

import '../../ui/icons/icons.dart' show AppGlyphs, GlyphIcon;
import 'xb_components.dart' show XbCard;
import 'xb_copy_action.dart';
import 'xb_theme.dart' show XbTokens;

/// 分享地址卡：主要地址 + 可选备用地址（行间细分隔线）。[backupUrl] 为空则只显示主要地址。
///
/// 两页都只复制下载地址与浏览器打开提示。
class XbShareLinksCard extends StatelessWidget {
  const XbShareLinksCard({
    super.key,
    required this.primaryUrl,
    this.backupUrl = '',
  });

  final String primaryUrl;
  final String backupUrl;

  @override
  Widget build(BuildContext context) {
    final hasBackup = backupUrl.isNotEmpty;
    // 分享好友页自行限宽，邀请页与同栏的官网卡对齐。
    return XbCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Column(
        children: [
          XbShareLinkRow(label: '主要地址', text: _downloadText(primaryUrl)),
          if (hasBackup) ...[
            Divider(height: 1, thickness: 1, color: XbTokens.of(context).hair),
            XbShareLinkRow(label: '备用地址', text: _downloadText(backupUrl)),
          ],
        ],
      ),
    );
  }
}

String _downloadText(String url) {
  if (url.isEmpty) return '';
  return '下载地址：$url\n'
      '温馨提示：请勿在微信 / QQ 等 App 内直接打开，请复制链接到浏览器中打开下载。';
}

/// 单条分享地址行（不展示具体 URL，只「图标 + 标签 + 复制按钮」）。
class XbShareLinkRow extends StatelessWidget {
  const XbShareLinkRow({
    super.key,
    required this.label,
    required this.text,
    this.invitationGroup,
  });
  final String label;
  final String text;
  final ({XbCopyGroup controller, int row})? invitationGroup;

  @override
  Widget build(BuildContext context) {
    final official = invitationGroup != null;
    final desktop = MediaQuery.sizeOf(context).width >= 760;
    final tokens = XbTokens.of(context);
    final linkStyle = AppTextStyle.caption1.of(context).copyWith(color: tokens.onv, height: 1.25);
    final titleStyle = official && desktop
        ? AppTextStyle.custom(context, size: 14, leading: 20, weight: FontWeight.w600)
        : AppTextStyle.footnote.of(context, emphasized: true);
    final name = Text(
      label,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: titleStyle.copyWith(color: tokens.on, height: official && desktop ? 20 / 14 : 19 / 13),
    );
    Widget title(bool failed) => Row(
      children: [
        SizedBox(
          width: 22,
          child: Center(
            child: Transform.rotate(
              angle: math.pi / 4,
              child: GlyphIcon(AppGlyphs.link, size: 18, color: tokens.onv),
            ),
          ),
        ),
        SizedBox(width: official ? 6 : 11),
        Expanded(
          child: failed
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    name,
                    const SizedBox(height: 5),
                    Text(
                      '复制未成功，请${desktop ? '选中' : '长按'}下方邀请链接手动复制。',
                      style: linkStyle.copyWith(color: tokens.shareAccent(Theme.of(context).colorScheme.primary)),
                    ),
                    const SizedBox(height: 5),
                    SelectableText(
                      text,
                      style: linkStyle,
                      // Bound the viewport, never the selectable payload.
                      minLines: 1,
                      maxLines: math.max(2, (MediaQuery.sizeOf(context).height /
                          (3 * MediaQuery.textScalerOf(context).scale(15))).floor()),
                    ),
                  ]),
                )
              : name,
        ),
      ],
    );
    return Padding(
      // The 48 dp tap target already adds 5 dp above and below the 38 dp fill.
      padding: EdgeInsets.symmetric(vertical: official ? 4 : 6),
      child: XbCopyAction(
        label: official ? '$label邀请链接' : label,
        group: invitationGroup,
        text: text,
        showCaption: true,
        builder: (button) => LayoutBuilder(builder: (context, constraints) {
          final group = invitationGroup;
          final failed = group != null && group.controller.failedRow == group.row;
          final details = title(failed);
          final layout = constraints.maxWidth < MediaQuery.textScalerOf(context).scale(175) + 28
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  details, const SizedBox(height: 6), button,
                ])
              : Row(children: [Expanded(child: details), const SizedBox(width: 6), button]);
          return failed ? _RevealFailedRow(child: layout) : layout;
        }),
      ),
    );
  }
}

/// Reveal the expanded row once, without pulling the user back on rebuilds.
class _RevealFailedRow extends StatefulWidget {
  const _RevealFailedRow({required this.child});
  final Widget child;

  @override
  State<_RevealFailedRow> createState() => _RevealFailedRowState();
}

class _RevealFailedRowState extends State<_RevealFailedRow> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || ModalRoute.isCurrentOf(context) == false) return;
      Scrollable.ensureVisible(context, alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
