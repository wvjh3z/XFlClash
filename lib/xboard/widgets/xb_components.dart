/// 形态 A 组合组件库（spec `xboard-form-a-ui-revamp` / 原型 full.html 复用模式）。
///
/// **设计意图**：原型风格高度统一 —— 卡片 / 分组标签 / 返回栏 / 列表行 / 键值行 / 状态卡 /
/// 空态块 / 底部操作栏 / 套餐选项 等组合模式在多屏反复出现。本库把它们抽成**可复用 widget**
/// （全部从 [XbTokens] 读 token，零硬编码魔法数字），各页面直接调用 → 统一风格、改一处全改。
///
/// 配合 [buildXbTheme]（原子级：按钮/输入框/卡片主题）形成完整设计框架：
///   - 原子（按钮/输入框/卡片底）→ ThemeData 子主题（吃默认值）
///   - 组合（区块卡/列表行/键值行/空态…）→ 本库 widget
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/icons/icons.dart' show Glyph, GlyphIcon;

import '../shell/widgets/xb_responsive.dart' show xbIsDesktopWidth;
import 'xb_theme.dart';
import 'xb_emoji_text.dart';
import 'xb_ui_kit.dart' show XbIconBadge, XbGradientAction, xbActionInProgress;

/// 细环转圈（原型 `.spin`）：淡色整环 + 一段实色弧，匀速旋转。比 Material
/// 默认的粗弧扫尾更接近原型的精致小圈。[color] 实色弧色，
/// [size] 直径，[stroke] 环宽。
class XbSpinner extends StatefulWidget {
  const XbSpinner({super.key, required this.color, this.size = 16, this.stroke = 2.2});

  final Color color;
  final double size;
  final double stroke;

  @override
  State<XbSpinner> createState() => _XbSpinnerState();
}

/// Inline progress paired with the skeleton it describes.
class XbLoadingLabel extends StatelessWidget {
  const XbLoadingLabel(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Padding(
      padding: const EdgeInsets.all(XbTokens.s4),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        XbSpinner(color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: XbTokens.s2),
        Flexible(child: Text(label, style: TextStyle(color: t.onv, fontSize: 13))),
      ]),
    );
  }
}

class _XbSpinnerState extends State<XbSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Transform.rotate(
          angle: _c.value * 2 * math.pi,
          child: CustomPaint(
            painter: _RingPainter(color: widget.color, stroke: widget.stroke),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.color, required this.stroke});

  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = (size.shortestSide - stroke) / 2;
    final center = rect.center;
    // 淡色整环（原型 border 40% 透明）。
    final faint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = color.withValues(alpha: 0.28);
    canvas.drawCircle(center, r, faint);
    // 实色顶部弧（约 100°，原型 border-top-color）。
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: r),
      -math.pi / 2, // 顶部起
      math.pi * 0.55, // 约 100°
      false,
      arc,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.color != color || old.stroke != stroke;
}

/// 顶部同步横幅（原型 `.syncbar`）：琥珀柔底 + 旋转 spinner + 文案。
/// 用于"已登录但订阅/账号数据竞速未完成"的过渡态。
///
/// **自适应宽度**（与首页到期卡同款策略）：据自身可用宽度判定——
/// 桌面宽布局（≥ [XbBreakpoints.desktop]）→ 按内容收窄并居中（原型桌面 `.syncbar`
/// `width:fit-content;margin:0 auto`，避免横幅拉满整屏过长）；窄/移动布局 → 全宽
/// （原型移动 `.syncbar` 全宽）。横幅自身自适应 → 所有调用点（我的/节点刷新、XbAsyncView
/// 重试）统一受益，无需各处传参。
class XbSyncBanner extends StatelessWidget {
  const XbSyncBanner({super.key, this.text = '正在同步账号与套餐信息…'});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    const warn = XbTokens.warn;
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.hasBoundedWidth && xbIsDesktopWidth(c.maxWidth);
        final label = Text(
          text,
          style: TextStyle(fontSize: 12.5, color: t.onWarn),
        );
        final banner = Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: Color.alphaBlend(warn.withValues(alpha: 0.11), t.card),
            borderRadius: BorderRadius.circular(XbTokens.rMd),
            border: Border.all(color: warn.withValues(alpha: 0.30)),
          ),
          child: Row(
            // 桌面 fit-content → min（按内容收窄）；移动全宽 → max。
            mainAxisSize: wide ? MainAxisSize.min : MainAxisSize.max,
            children: [
              const XbSpinner(color: warn, size: 14),
              const SizedBox(width: 9),
              wide ? Flexible(child: label) : Expanded(child: label),
            ],
          ),
        );
        return wide
            ? Align(alignment: Alignment.center, child: banner)
            : banner;
      },
    );
  }
}

/// Shimmer 占位条（原型 `.sk`）：左→右流光动画，用于骨架屏。
class XbSkeletonBar extends StatefulWidget {
  const XbSkeletonBar({
    super.key,
    this.widthFactor = 1,
    this.height = 13,
    this.radius = 8,
  });

  final double widthFactor;
  final double height;
  final double radius;

  @override
  State<XbSkeletonBar> createState() => _XbSkeletonBarState();
}

class _XbSkeletonBarState extends State<XbSkeletonBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widget.widthFactor.clamp(0.0, 1.0),
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final dx = (_c.value * 2 - 1); // -1 → 1
          return Container(
            height: widget.height,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              gradient: LinearGradient(
                begin: Alignment(dx - 1, 0),
                end: Alignment(dx + 1, 0),
                colors: [t.sfc, t.hair, t.sfc],
                stops: const [0.25, 0.5, 0.75],
              ),
            ),
          );
        },
      ),
    );
  }

  double get widthFactor => widget.widthFactor;
}

// ═══════════════════════════════ 容器 ═══════════════════════════════

/// 通用卡片（原型 .card / .dcard）：白底 + 圆角 + 细边 + sd1 阴影。
class XbCard extends StatelessWidget {
  const XbCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.radius = XbTokens.rCard,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final shape = BoxDecoration(
      color: t.card,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: t.line),
      boxShadow: t.shadow1,
    );
    if (onTap == null) {
      return Container(decoration: shape, padding: padding, child: child);
    }
    return Material(
      color: t.card,
      borderRadius: BorderRadius.circular(radius),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(radius),
        child: Ink(
          decoration: shape,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

/// 带标题的区块卡（原型 .dcard + .dt）：标题 + 内容。
class XbSectionCard extends StatelessWidget {
  const XbSectionCard({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return XbCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w600, color: t.on)),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

// ═══════════════════════════════ 标题 / 标签 ═══════════════════════════════

/// 分组小标题（对应原型 .grp）：普通灰、13 dp、w600（去大写/字距，组间距加大）。
class XbGroupLabel extends StatelessWidget {
  const XbGroupLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 14, 6, 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: t.onv,
        ),
      ),
    );
  }
}

/// 大标题 AppBar 文案（原型 .abar .t）—— 用于 Tab 顶部（非二级页，二级页用 AppBar）。
class XbScreenTitle extends StatelessWidget {
  const XbScreenTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
      child: Row(
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                  color: t.on)),
          if (trailing != null) ...[const Spacer(), trailing!],
        ],
      ),
    );
  }
}

/// 标签徽章（原型 .tag / .gbtag / .ty）：小圆角彩底标签。
class XbTag extends StatelessWidget {
  const XbTag(this.text,
      {super.key, this.color, this.filled = false, this.elevated = false});

  final String text;

  /// 标签色（默认品牌色）。
  final Color? color;

  /// true = 实心彩底白字；false = 淡彩底彩字。
  final bool filled;

  /// true = 浮起态（实心 + 投影 + 字号微增）：用于浮在卡片角的「省 N%」折扣标签，
  /// 让小号白字从底色上清晰浮起、不被裁切（原型 `.pcell .tag.save` 精致化）。
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    final solid = filled || elevated;
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: elevated ? 9 : 9, vertical: elevated ? 4 : 3),
      decoration: BoxDecoration(
        color: solid ? c : c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(elevated ? 9 : 8),
        boxShadow: elevated
            ? [
                BoxShadow(
                  color: c.withValues(alpha: 0.45),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                  spreadRadius: -3,
                ),
              ]
            : null,
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: elevated ? 11.5 : 11,
          height: 1,
          fontWeight: FontWeight.w600,
          color: solid ? Colors.white : c,
        ),
      ),
    );
  }
}

// ═══════════════════════════════ 行 ═══════════════════════════════

/// 列表行（原型 .li）：图标方块 + 标签 + 可选副标题 + 尾部（角标/箭头）。
class XbListRow extends StatelessWidget {
  const XbListRow({
    super.key,
    required this.icon,
    required this.label,
    this.subtitle,
    this.trailing,
    this.badge,
    this.onTap,
    this.danger = false,
    this.showChevron = true,
    this.large = false,
    this.plainIcon = false,
  });

  final IconData icon;
  final String label;
  final String? subtitle;

  /// 尾部自定义 widget（优先于 badge/chevron）。
  final Widget? trailing;

  /// 尾部小字角标（如版本号 / "登录后可见"）。
  final String? badge;
  final VoidCallback? onTap;
  final bool danger;
  final bool showChevron;
  final bool plainIcon;

  /// 桌面放大态（原型 `.minelist .li` 桌面精修）：行内距 9→14、图标 32→38、字号 14.5→15。
  final bool large;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final fg = danger ? scheme.error : t.on;

    Widget? tail = trailing;
    tail ??= badge != null
        ? Text(badge!,
            style: TextStyle(
                fontSize: 12.5, fontWeight: FontWeight.w600, color: t.onv))
        : (showChevron
            ? Icon(Icons.chevron_right, color: t.onv, size: 20)
            : null);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: large ? 14 : 9, horizontal: 4),
        child: Row(
          children: [
            if (plainIcon)
              SizedBox(
                width: 21, height: large ? 30 : 28,
                child: Icon(icon, size: 19, color: danger ? scheme.error : t.onv),
              )
            else XbIconBadge(
              icon: icon,
              size: large ? 38 : 32,
              radius: large ? 11 : 8,
              background: t.sfc,
              iconColor: danger ? scheme.error : t.on,
              iconSize: large ? 19 : 17,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(label,
                      style: TextStyle(fontSize: large ? 15 : 14.5, color: fg)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(subtitle!,
                        style: TextStyle(fontSize: 11.5, color: t.onv)),
                  ],
                ],
              ),
            ),
            if (tail != null) ...[const SizedBox(width: 8), tail],
          ],
        ),
      ),
    );
  }
}

/// 把多个 [XbListRow] 用细分隔线串成一张卡（原型 .card 内多 .li）。
class XbListCard extends StatelessWidget {
  const XbListCard({super.key, required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final children = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      children.add(rows[i]);
      if (i != rows.length - 1) {
        children.add(Divider(height: 1, thickness: 1, color: t.hair));
      }
    }
    return XbCard(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

/// 键值行（原型 .srow / .irow）：左标签 + 右值；total 变体加粗 + 品牌色大字。
class XbKeyValueRow extends StatelessWidget {
  const XbKeyValueRow({
    super.key,
    required this.label,
    required this.value,
    this.total = false,
    this.valueColor,
  });

  final String label;
  final String value;
  final bool total;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(label,
                style: TextStyle(
                    fontSize: total ? 15 : 14,
                    fontWeight: total ? FontWeight.w700 : FontWeight.w400,
                    color: total ? t.on : t.onv)),
          ),
          const SizedBox(width: 8),
          // 右值包 Flexible + 单行省略：长值（金额/抵扣/动态文案）不撑破行（框架层健壮性）。
          Flexible(
            child: Text(value,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: total ? 21 : 14,
                    fontWeight: total ? FontWeight.w700 : FontWeight.w600,
                    color: valueColor ?? (total ? scheme.primary : t.on),
                    // 键值右值多为金额/数字 → 等宽（tabular）：竖排对齐、跳变不抖动（商用支付场景规范）。
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ),
        ],
      ),
    );
  }
}

/// 细分隔线（原型 .sdiv）。
class XbHairline extends StatelessWidget {
  const XbHairline({super.key, this.margin = 8});
  final double margin;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Container(
        height: 1, margin: EdgeInsets.symmetric(vertical: margin), color: t.hair);
  }
}

// ═══════════════════════════════ 块 ═══════════════════════════════

/// 状态卡（原型 .statcard）：大图标 + 标题 + 副标题，按状态色调和柔底。
class XbStatusCard extends StatelessWidget {
  const XbStatusCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.color,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.10), t.card),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.26)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 34, color: color),
          const SizedBox(width: 15),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w700, color: color)),
                const SizedBox(height: 3),
                Text(subtitle,
                    style: TextStyle(fontSize: 12.5, color: t.onv)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 待支付订单横幅（原型 `.pendcard`）：黄色框 + 订单概要 + 「取消订单 / 立即支付」两按钮。
///
/// 用于"我的 / 续费 / 购买 / 流量重置"四处顶部（有 pending 订单时显示），风格参考流量重置卡
/// （warn 琥珀），但带两个操作。文案：「有待支付订单」+「套餐名 · 周期」+ 金额。
class XbPendingOrderBanner extends StatelessWidget {
  const XbPendingOrderBanner({
    super.key,
    required this.subtitle,
    required this.amountText,
    required this.onCancel,
    required this.onPay,
    this.cancelling = false,
  });

  /// 副标题（原型「标准套餐 · 季付」，不含订单号）。
  final String subtitle;

  /// 金额文案（如 `¥40.00`）。
  final String amountText;
  final VoidCallback? onCancel;
  final VoidCallback? onPay;

  /// 取消进行中（按钮 loading）。
  final bool cancelling;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    const warn = XbTokens.warn;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Color.alphaBlend(warn.withValues(alpha: 0.11), t.card),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: warn.withValues(alpha: 0.32)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              // 琥珀圆角徽标包时钟图标（全 app 徽标语言统一）。
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: warn.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(XbTokens.rSm),
                ),
                child: const Icon(Icons.schedule, color: warn, size: 20),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('有待支付订单',
                        style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: t.on)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: TextStyle(
                            fontSize: 11, height: 1.45, color: t.onv)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(amountText,
                  style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: warn,
                      fontFeatures: [FontFeature.tabularFigures()])),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              // 取消订单（描边）。
              Expanded(
                child: OutlinedButton(
                  onPressed: cancelling ? null : onCancel,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: t.onv,
                    side: BorderSide(color: warn.withValues(alpha: 0.30), width: 1.5),
                    minimumSize: const Size.fromHeight(42),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: cancelling
                      ? const Text('正在取消订单…', textAlign: TextAlign.center)
                      : const Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.close, size: 18), SizedBox(width: 8),
                          Flexible(child: Text('取消订单')),
                        ]),
                ),
              ),
              const SizedBox(width: 10),
              // 立即支付（实心 warn 黄）。
              Expanded(
                child: FilledButton.icon(
                  onPressed: onPay,
                  icon: const Icon(Icons.payment, size: 18),
                  label: const Text('立即支付'),
                  style: FilledButton.styleFrom(
                    backgroundColor: warn,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(42),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 信息提示卡（原型 .infocard）：图标 + 多行说明，淡品牌底。
class XbInfoCard extends StatelessWidget {
  const XbInfoCard({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.08), t.card),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.20)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 品牌圆角徽标包说明图标（全 app 徽标语言统一，不裸放）。
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.13),
              borderRadius: BorderRadius.circular(XbTokens.rSm),
            ),
            child: Icon(icon, size: 21, color: scheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 1),
              child: XbEmojiText(text,
                  style: TextStyle(fontSize: 13, height: 1.55, color: t.on)),
            ),
          ),
        ],
      ),
    );
  }
}

/// 居中空态/引导块（原型 .guestcta）：图标方块 + 标题 + 说明 + 主按钮。
class XbEmptyState extends StatelessWidget {
  const XbEmptyState({
    super.key,
    this.icon,
    this.glyph,
    required this.title,
    this.description,
    this.action,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.secondaryLabel,
    this.onSecondary,
    this.secondaryIcon,
  }) : assert((icon == null) != (glyph == null)),
       assert(action == null || (actionLabel == null && secondaryLabel == null));

  /// For actions with their own progress and interaction state.
  final Widget? action;

  final IconData? icon;
  final Glyph? glyph;
  final String title;
  final String? description;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  /// 次要操作（原型空态的次按钮）：显示在主按钮下方的描边按钮。
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// 次按钮图标（默认刷新；流量用尽空态传 shopping_cart 等）。
  final IconData? secondaryIcon;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    // 高度够时居中、不够时可滚（横屏/分屏/多窗口/折叠屏/超大字体下不再底部溢出）。
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: t.sfc,
                borderRadius: BorderRadius.circular(26),
              ),
              child: glyph == null
                  ? Icon(icon, size: 36, color: scheme.primary)
                  : GlyphIcon(glyph!, size: 36, color: scheme.primary),
            ),
            const SizedBox(height: 16),
            Text(title,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w700, color: t.on)),
            if (description != null) ...[
              const SizedBox(height: 8),
              Text(description!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.onv, height: 1.6)),
            ],
            if (action != null) ...[
              const SizedBox(height: 18),
              action!,
            ] else if (actionLabel != null) ...[
              const SizedBox(height: 18),
              // 主/次按钮等宽等高：IntrinsicWidth + 横向拉伸 → 两者都取「较宽者」的内在宽度
              // （等价原型 .gbwrap/.nebwrap 的 inline-flex column + align-items:stretch）。
              // 单按钮空态：IntrinsicWidth 包一个按钮 = 其自身宽度，不受影响。
              IntrinsicWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    XbGradientAction(
                      onPressed: onAction,
                      height: XbTokens.hButton,
                      keepMaterialDisabled: true,
                      padding: EdgeInsets.symmetric(
                          horizontal: actionIcon != null ? 30 : 38, vertical: 14),
                      child: actionIcon == null ? Text(actionLabel!) : Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(actionIcon, size: 18),
                          const SizedBox(width: 8),
                          Flexible(child: Text(actionLabel!)),
                        ],
                      ),
                    ),
                    if (secondaryLabel != null) ...[
                      const SizedBox(height: 11),
                      OutlinedButton.icon(
                        onPressed: onSecondary,
                        icon: Icon(secondaryIcon ?? Icons.refresh, size: 18),
                        label: Text(secondaryLabel!),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: scheme.primary,
                          side: BorderSide(
                              color: scheme.primary.withValues(alpha: 0.4),
                              width: 1.5),
                          // 与主按钮同内距 → 等高（宽由 IntrinsicWidth 拉伸统一）。
                          padding: const EdgeInsets.symmetric(
                              horizontal: 24, vertical: 14),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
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

/// 套餐/周期选项卡（原型 .planopt / .pcell）：选中态品牌边 + 淡品牌底 + 可选角标。
class XbSelectableOption extends StatelessWidget {
  const XbSelectableOption({
    super.key,
    required this.selected,
    required this.onTap,
    required this.child,
    this.tag,
    this.tagColor,
    this.compact = false,
    this.insetTag = false,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final String? tag;
  final Color? tagColor;
  final bool compact;
  final bool insetTag;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final option = AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: double.infinity, // 撑满 Expanded 宽（否则 Stack 给 loose 约束 → 卡缩成内容宽、行间宽高不一）。
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 9),
      constraints: const BoxConstraints(minHeight: 64),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: selected
            ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.07), t.card)
            : t.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: selected ? scheme.primary : t.line,
          width: 1.5,
        ),
      ),
      child: insetTag ? Column(mainAxisSize: MainAxisSize.min, children: [
        Align(alignment: Alignment.centerRight, child: Padding(
          padding: const EdgeInsets.only(right: 5, bottom: 4),
          child: Visibility(visible: tag != null, maintainSize: true,
            maintainAnimation: true, maintainState: true,
            child: DecoratedBox(decoration: BoxDecoration(
              color: selected ? tagColor ?? scheme.primary : t.sf2,
              borderRadius: BorderRadius.circular(9)),
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                child: Text(tag ?? ' ', style: TextStyle(fontSize: 13,
                  fontWeight: FontWeight.w600, color: selected ? Colors.white : t.on))))),
        )),
        child,
      ]) : child,
    );
    if (insetTag) return GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: option);
    // **始终预留顶部 11 dp 浮标空间**（不管有无 tag）：浮标浮进这块预留区，且有/无 tag 的卡
    // 外形尺寸完全一致 —— 杜绝「无折扣卡(如月付)比有折扣卡矮一截、整行变形」（已被
    // plan_period_grid_test 尺寸断言锁定）。
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: EdgeInsets.only(top: MediaQuery.textScalerOf(context).scale(10) * .55 + 2),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            option,
            if (tag != null)
              Positioned(
                top: -(MediaQuery.textScalerOf(context).scale(10) * .55 + 1),
                right: 4,
                child: DecoratedBox(decoration: BoxDecoration(
                  color: selected ? tagColor ?? scheme.primary : Color.alphaBlend(scheme.primary.withValues(alpha: .08), t.card),
                  border: Border.all(color: selected ? tagColor ?? scheme.primary : Color.lerp(scheme.primary,t.card,.73)!),
                  borderRadius: BorderRadius.circular(9),
                ), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 5), child: Text(tag!,
                  style: TextStyle(fontSize: 10, height: 1.1, fontWeight: FontWeight.w600,
                      color: selected ? Colors.white : Color.lerp(scheme.primary,t.on,.48))))),
              ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════ 导航 / 操作 ═══════════════════════════════

/// 二级页底部操作栏（原型 .dbar）：左次按钮（返回）+ 右主按钮（提交）。
class XbBottomActionBar extends StatelessWidget {
  const XbBottomActionBar({
    super.key,
    required this.primaryLabel,
    required this.onPrimary,
    this.primaryIcon,
    this.primaryLoading = false,
    this.busyLabel,
    this.secondaryLabel,
    this.onSecondary,
  });

  final String primaryLabel;
  final VoidCallback? onPrimary;
  final IconData? primaryIcon;
  final bool primaryLoading;
  final String? busyLabel;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(
          children: [
            if (secondaryLabel != null) ...[
              OutlinedButton(
                onPressed: onSecondary ?? () => Navigator.of(context).pop(),
                child: Text(secondaryLabel!),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              child: XbGradientAction(
                onPressed: primaryLoading ? null : onPrimary,
                busyLabel: primaryLoading ? busyLabel ?? xbActionInProgress(primaryLabel) : null,
                height: XbTokens.hButton,
                keepMaterialDisabled: true,
                child: Row(mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (primaryIcon != null) ...[
                    Icon(primaryIcon, size: 20),
                    const SizedBox(width: 8),
                  ],
                  Flexible(child: Text(primaryLabel)),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 加载失败重试块（多页通用）：图标 + 文案 + 重试按钮。
class XbErrorRetry extends StatelessWidget {
  const XbErrorRetry({super.key, required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cloud_off_rounded, size: 40, color: t.onv),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(message, textAlign: TextAlign.center),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════ 骨架屏（加载态，框架化） ═══════════════════════════════

/// 骨架形态枚举：各页加载态声明用哪种，由 [XbSkeletonView] 统一渲染（不用各页手写）。
enum XbSkeletonKind {
  /// 列表卡（订单列表 / 套餐列表）：左图标块 + 两行文字 + 右金额块，重复 N 行。
  list,

  /// 详情页（套餐详情 / 支付详情）：标题块 + 几张信息卡（标题行 + 若干键值行）。
  detail,

  /// 邀请返佣页：余额 hero 卡（双列 + 双按钮）+ 2×2 统计格 + 两行列表入口占位。
  invite,
}

/// 固定尺寸骨架块（圆角灰块 + shimmer，复用 [XbSkeletonBar] 的扫光）。
class XbSkeletonBox extends StatelessWidget {
  const XbSkeletonBox(
      {super.key, required this.width, required this.height, this.radius = 8});
  final double width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) => SizedBox(
      width: width, child: XbSkeletonBar(height: height, radius: radius));
}

/// 框架化骨架屏：按 [kind] 渲染对应加载占位，全 app 复用（接到 [XbAsyncView] 的 loading 分支）。
class XbSkeletonView extends StatelessWidget {
  const XbSkeletonView(
      {super.key, this.kind = XbSkeletonKind.list, this.count = 5});

  final XbSkeletonKind kind;

  /// list 形态的占位卡数量。
  final int count;

  @override
  Widget build(BuildContext context) {
    return switch (kind) {
      XbSkeletonKind.list => ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: count,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, _) => const _SkeletonCard(),
        ),
      XbSkeletonKind.detail => ListView(
          padding: const EdgeInsets.all(16),
          children: const [
            _SkeletonInfoCard(lines: 2),
            SizedBox(height: 14),
            _SkeletonInfoCard(lines: 4),
            SizedBox(height: 14),
            _SkeletonInfoCard(lines: 3),
          ],
        ),
      XbSkeletonKind.invite => ListView(
          padding: const EdgeInsets.all(16),
          children: const [
            _SkeletonHeroCard(),
            SizedBox(height: 13),
            Row(children: [
              Expanded(child: _SkeletonStatCell()),
              SizedBox(width: 10),
              Expanded(child: _SkeletonStatCell()),
            ]),
            SizedBox(height: 10),
            Row(children: [
              Expanded(child: _SkeletonStatCell()),
              SizedBox(width: 10),
              Expanded(child: _SkeletonStatCell()),
            ]),
            SizedBox(height: 16),
            _SkeletonCard(),
            SizedBox(height: 10),
            _SkeletonCard(),
          ],
        ),
    };
  }
}

/// 列表卡骨架（原型 .skcard）：左圆角图标块 + 中两行文字 + 右金额块。
class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(XbTokens.rMd),
        border: Border.all(color: t.line),
        boxShadow: t.shadow1,
      ),
      child: const Row(
        children: [
          XbSkeletonBox(width: 38, height: 38, radius: 8),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                XbSkeletonBar(widthFactor: 0.55, height: 13),
                SizedBox(height: 8),
                XbSkeletonBar(widthFactor: 0.78, height: 11),
              ],
            ),
          ),
          SizedBox(width: 12),
          XbSkeletonBox(width: 54, height: 15),
        ],
      ),
    );
  }
}

/// 信息卡骨架（详情页 .dcard）：标题块 + N 行键值占位。
class _SkeletonInfoCard extends StatelessWidget {
  const _SkeletonInfoCard({required this.lines});
  final int lines;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(XbTokens.rCard),
        border: Border.all(color: t.line),
        boxShadow: t.shadow1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const XbSkeletonBox(width: 96, height: 15),
          const SizedBox(height: 14),
          for (var i = 0; i < lines; i++) ...[
            if (i > 0) const SizedBox(height: 11),
            const Row(
              children: [
                XbSkeletonBox(width: 64, height: 12),
                Spacer(),
                XbSkeletonBox(width: 80, height: 12),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 邀请页余额 hero 卡骨架：双列（标签条 + 大数字块，57/43）+ 竖分隔 + 双按钮条。
class _SkeletonHeroCard extends StatelessWidget {
  const _SkeletonHeroCard();

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(XbTokens.rLg),
        border: Border.all(color: t.line),
        boxShadow: t.shadow1,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(
                flex: 57,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    XbSkeletonBar(widthFactor: 0.5, height: 12),
                    SizedBox(height: 10),
                    XbSkeletonBox(width: 130, height: 28),
                  ],
                ),
              ),
              Container(
                width: 1,
                height: 44,
                margin: const EdgeInsets.symmetric(horizontal: 16),
                color: t.line,
              ),
              const Expanded(
                flex: 43,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    XbSkeletonBar(widthFactor: 0.6, height: 12),
                    SizedBox(height: 10),
                    XbSkeletonBox(width: 90, height: 24),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const Row(
            children: [
              Expanded(child: XbSkeletonBar(height: 44, radius: XbTokens.rMd)),
              SizedBox(width: 9),
              Expanded(child: XbSkeletonBar(height: 44, radius: XbTokens.rMd)),
            ],
          ),
        ],
      ),
    );
  }
}

/// 邀请页 2×2 统计格单元骨架：左小图标块 + 标签条，下方一行大数字块。
class _SkeletonStatCell extends StatelessWidget {
  const _SkeletonStatCell();

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(XbTokens.rMd),
        border: Border.all(color: t.line),
        boxShadow: t.shadow1,
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              XbSkeletonBox(width: 26, height: 26),
              SizedBox(width: 7),
              Expanded(child: XbSkeletonBar(widthFactor: 0.7, height: 12)),
            ],
          ),
          SizedBox(height: 12),
          XbSkeletonBox(width: 60, height: 20),
        ],
      ),
    );
  }
}

// ═══════════════════════════════ 说明弹窗（共用） ═══════════════════════════════

/// 说明弹窗的单条解释项数据（原型 `.modeexp`：图标 + 标题 + 说明）。
class XbInfoItem {
  const XbInfoItem({this.icon, required this.title, required this.desc});

  /// 解释卡左侧图标块；null = 不显示图标（说明卡只显示标题/正文，用于「顶部已有徽标、避免重复」）。
  final IconData? icon;
  final String title;
  final String desc;
}

/// 通用说明底部 sheet（代理模式、网络接管方式等说明共用）。
///
/// **统一**：标题**居中**（原型 `.sheet h3{text-align:center}`）+ 居中副标题 + 一组 `.modeexp`
/// 解释卡（浅灰底 + 42 品牌淡底图标块）+ 品牌实心「知道了」。代理模式、网络接管方式说明
/// 都用它，改一处全改、风格一致（不再各写一份导致标题对齐/按钮样式飘）。
///
/// 用法：`showXbInfoSheet(context, title: '代理模式说明', subtitle: '两种模式按需切换', items: [...])`
class XbInfoSheet extends StatelessWidget {
  const XbInfoSheet({
    super.key,
    required this.title,
    required this.items,
    this.subtitle,
    this.headerIcon,
    this.confirmLabel = '知道了',
  });

  final String title;
  final String? subtitle;

  /// 顶部圆形品牌徽标图标（原型 .shicon）；null = 不显示（保持旧版纯标题）。
  final IconData? headerIcon;
  final List<XbInfoItem> items;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部圆形品牌徽标（与认证 sheet / 全 app 圆徽统一）。
              if (headerIcon != null) ...[
                const SizedBox(height: 2),
                Center(
                  child: Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: scheme.primary.withValues(alpha: 0.13),
                    ),
                    child: Icon(headerIcon, size: 26, color: scheme.primary),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              // 标题居中（对齐原型 .sheet h3）。
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w700, color: t.on),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13.5, color: t.onv),
                ),
              ],
              const SizedBox(height: 16),
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: 11),
                _XbInfoItemCard(item: items[i]),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: XbGradientAction(
                  height: 50,
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(confirmLabel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 说明项卡（原型 `.modeexp`）：浅灰底 + 42×42 品牌淡底图标块 + 标题(w500) + 说明。
class _XbInfoItemCard extends StatelessWidget {
  const _XbInfoItemCard({required this.item});

  final XbInfoItem item;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final hasIcon = item.icon != null;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: t.sfc,
        borderRadius: BorderRadius.circular(XbTokens.rMd),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasIcon) ...[
            XbIconBadge(
              icon: item.icon!,
              size: 42,
              radius: XbTokens.rMd,
              background: scheme.primary.withValues(alpha: 0.12),
              iconColor: scheme.primary,
              iconSize: 22,
            ),
            const SizedBox(width: 13),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 无图标（顶部已有徽标）时省略重复标题，只显示说明正文。
                if (hasIcon) ...[
                  Text(item.title,
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: t.on)),
                  const SizedBox(height: 4),
                ],
                Text(item.desc,
                    style: TextStyle(fontSize: 12.5, height: 1.6, color: t.onv)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════ 单行自适应文本（框架，UI_FRAMEWORK §6.6） ═══════════════════════════════

/// 单行「完整展示」文本框架：一行内**永不省略号**——够位时原字号，超宽时整体等比缩小
/// （`FittedBox(scaleDown)`）。
///
/// **为什么要框架**（conventions §11）：app 多处把**长度有界的短内容**（金额 / 套餐摘要行 /
/// 按钮文案 / 价格）用 `maxLines:1 + overflow:ellipsis` 渲染 —— 半宽卡 / 窄屏 / 大字体 / 长价格
/// 时被省略号截掉尾巴（如「每月 100GB 流量 · 峰值网速 300Mb…」「¥142.5…」），本可一行放下或
/// 稍缩即可完整显示。此前多处各自手写 `FittedBox(fit:scaleDown)+Text` 修（invite 余额 / plan_detail
/// 价格 / update 按钮…），散写易漏、易飘。本组件**单一来源**收口该模式。
///
/// **适用边界（重要）**：仅用于**长度有界、应当始终完整可见**的内容（金额 / 摘要 / 短标签 /
/// 按钮）。**不要**用于**长度无界的用户/数据字符串**（节点名 / 套餐名 / 订单号 / 邮箱）——
/// 那些过长时应保留 `ellipsis`（scaleDown 会把它们缩成蚂蚁字）。判断法：内容会不会长到「缩到
/// 看不清也放不下」？会 → 用 ellipsis；不会（最多稍超一点）→ 用本组件。
///
/// emoji 走 [XbEmojiText] 同源渲染（Twemoji 仅套 emoji，不吃数字，见 `html_text.dart`）。
class XbFitText extends StatelessWidget {
  /// 纯文本（emoji-aware）。
  const XbFitText(
    String this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.alignment = Alignment.centerLeft,
  }) : span = null;

  /// 富文本（多段不同样式，如「货币符号小字 + 金额大字」）。
  const XbFitText.rich(
    InlineSpan this.span, {
    super.key,
    this.textAlign,
    this.alignment = Alignment.centerLeft,
  })  : text = null,
        style = null;

  final String? text;
  final InlineSpan? span;
  final TextStyle? style;
  final TextAlign? textAlign;

  /// FittedBox 对齐：左对齐内容（默认）/ 居中 / 右对齐（价格列常用 centerRight）。
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    // FittedBox 给 child 无界宽约束 → 文本按自然宽度单行排布（不折行、无可省略的溢出），
    // 再由 scaleDown 在父宽放不下时整体等比缩。故 child 用 maxLines:1，overflow 不触发。
    final Widget child = span != null
        ? Text.rich(span!,
            maxLines: 1, softWrap: false, textAlign: textAlign)
        : XbEmojiText(text!,
            maxLines: 1, style: style, textAlign: textAlign);
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: child,
    );
  }
}
