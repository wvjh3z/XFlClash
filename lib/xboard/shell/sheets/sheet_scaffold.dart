/// 形态 A 登录/注册/忘记密码 sheet 公共外壳（spec `xboard-form-a-ui-revamp` / W5）。
///
/// 统一：可滚动（避免键盘弹出 / 长表单 overflow）、随键盘抬升、标题 + 可选 banner + 子内容。
/// 纯 UI，无 provider 依赖。
library;

import 'package:material_ui/material_ui.dart';
import 'package:fl_clash/xboard/widgets/xb_text_input.dart';

import 'package:fl_clash/xboard/config/xboard_config.dart';

import '../../util/email_address.dart';
import '../../widgets/xb_theme.dart' show XbTokens;
import '../../widgets/xb_ui_kit.dart' show XbBrandTheme;

/// 弹出形态 A 风格弹窗（**响应式**：宽窗口居中模态对话框 / 窄窗口底部 sheet）。
///
/// **桌面惯例**：宽窗口（≥600，桌面）用**居中模态对话框**（与 PC 原型 `.dlg` 一致）；
/// 底部 sheet 是移动端手势交互，不合桌面。窄窗口（移动 / 桌面小窗）仍用底部 sheet。
/// 登录 / 注册 / 忘记密码 / 模式说明等品牌弹窗共用此入口，自动适配。
///
/// **关键**：builder 自动包 [XbBrandTheme] —— 弹窗挂根 Navigator（FlClash MaterialApp 下），
/// 不在 shell 子树内，不包则拿不到品牌主题 → 徽标/按钮退回 FlClash 灰褐色。
///
/// **背景显式钉死**：M3 默认按 surfaceTint(品牌红) 做高度叠色 → 白底被染粉红。
/// 这里直接传纯白(sf2) + surfaceTintColor=transparent + elevation=0。
Future<T?> showXbBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? barrierColor,
}) {
  final t = Theme.of(context).brightness == Brightness.dark
      ? XbTokens.dark
      : XbTokens.light;
  final wide = MediaQuery.sizeOf(context).width >= 600;
  Widget themed(BuildContext c) => XbBrandTheme(
        brandColor: Color(XboardConfig.current.brandColor),
        child: Builder(builder: builder),
      );

  // 桌面：居中模态对话框（固定窄宽 380，内容可滚动；原型 .dlg）。
  if (wide) {
    return showDialog<T>(
      context: context,
      barrierColor:
          barrierColor ?? DialogTheme.of(context).barrierColor ?? Colors.black54,
      builder: (ctx) => Dialog(
        backgroundColor: t.sf2,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(XbTokens.rLg),
        ),
        child: ConstrainedBox(
          // 高度上限留余量，超出则内部 SingleChildScrollView 滚动。
          constraints: BoxConstraints(
            maxWidth: 380,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.86,
          ),
          child: themed(ctx),
        ),
      ),
    );
  }

  // 移动 / 窄窗：底部 sheet（随键盘抬升 + 可滚动）。
  return showModalBottomSheet<T>(
    context: context,
    barrierColor: barrierColor ??
        Theme.of(context).bottomSheetTheme.modalBarrierColor ??
        Colors.black54,
    isScrollControlled: true,
    backgroundColor: t.sf2,
    elevation: 0,
    showDragHandle: true,
    builder: themed,
  );
}

/// 三个认证入口共用遮罩；说明弹窗继续使用原有主题。
Future<void> showXbAuthSheet(BuildContext context, WidgetBuilder builder) =>
    showXbBottomSheet<void>(
      context: context,
      barrierColor: XbTokens.loginScrim,
      builder: builder,
    );

/// 形态 A 说明弹窗入口（语义别名）：等价 [showXbBottomSheet]，已响应式（桌面居中 / 移动 sheet）。
/// 保留独立名仅为「纯信息说明弹窗」语义可读性，行为与 showXbBottomSheet 完全一致。
Future<T?> showXbInfoPopup<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) =>
    showXbBottomSheet<T>(context: context, builder: builder);

/// sheet 内容外壳：标题 + 可选错误 banner + 子内容；随键盘 padding + 可滚动。
class XbSheetScaffold extends StatelessWidget {
  const XbSheetScaffold({
    super.key,
    required this.title,
    required this.children,
    this.subtitle,
    this.badge,
    this.banner,
    this.footer,
  });

  final String title;
  final List<Widget> children;

  /// 可选副标题（标题下方居中小字，原型 .s2）。
  final String? subtitle;

  /// 可选品牌徽标（标题上方居中，原型 .lg）。
  final Widget? badge;

  /// 可选错误/提示 banner（非空显示）。
  final String? banner;

  /// 可选底部附加（如「没有账号？注册」）。
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final tokens = XbTokens.of(context);
    final fieldBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(XbTokens.rMd),
      borderSide: BorderSide(
        color: tokens.actionEdge,
        width: 1.5,
      ),
    );
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(inputDecorationTheme: theme.inputDecorationTheme.copyWith(
        filled: true, fillColor: tokens.actionSurface,
        border: fieldBorder, enabledBorder: fieldBorder,
      )),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (badge != null) ...[
                  Center(child: badge!),
                  const SizedBox(height: 11),
                ],
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 5),
                  Text(
                    subtitle!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (banner != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: scheme.errorContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.error_outline,
                            size: 18, color: scheme.onErrorContainer),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            banner!,
                            style: TextStyle(
                                fontSize: 13, color: scheme.onErrorContainer),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                ...children,
                if (footer != null) ...[
                  const SizedBox(height: 12),
                  footer!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 品牌徽标（原型 .lg：渐变圆角方块 + 居中字母/图标）。登录/注册用「M」，找回密码用图标。
class XbSheetBadge extends StatelessWidget {
  const XbSheetBadge({super.key, this.letter, this.icon})
      : assert(letter != null || icon != null);

  final String? letter;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 52,
      height: 52,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(XbTokens.rMd),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(Colors.white.withValues(alpha: 0.2), scheme.primary),
            scheme.primary,
            Color.alphaBlend(Colors.black.withValues(alpha: 0.2), scheme.primary),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withValues(alpha: 0.5),
            blurRadius: 26,
            offset: const Offset(0, 12),
            spreadRadius: -10,
          ),
        ],
      ),
      child: letter != null
          ? Text(
              letter!,
              style: const TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            )
          : Icon(icon, size: 27, color: Colors.white),
    );
  }
}

/// Navigate between auth forms without leaving a stale form under the new one.
void switchXbAuthSheet(BuildContext context, Future<void> Function(BuildContext) open) {
  if (ModalRoute.of(context)?.isCurrent != true) return;
  final navigator = Navigator.of(context);
  navigator.pop();
  open(navigator.context);
}

class XbAuthLinks extends StatelessWidget {
  const XbAuthLinks({super.key, required this.prompt, required this.links});
  final String prompt;
  final List<(String, VoidCallback?)> links;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      Text(prompt),
      for (final (index, link) in links.indexed)
        if (index == 0) TextButton(onPressed: link.$2, child: Text(link.$1))
        else Row(mainAxisSize: MainAxisSize.min, children: [
          const Text('·'),
          Flexible(child: TextButton(onPressed: link.$2, child: Text(link.$1))),
        ]),
    ],
  );
}

/// 邮箱账号输入（前缀输入 2/3 + 后缀下拉 1/3，spec 原型布局，R5.5/R5.7）。
///
/// 后缀来自 Xboard 白名单（W0.2 emailSuffixesProvider）；空列表 = 白名单禁用 → 允许任意后缀
/// （退化为单输入框，F208）。
class XbEmailAccountField extends StatelessWidget {
  const XbEmailAccountField({
    super.key,
    required this.prefixController,
    required this.suffixes,
    required this.selectedSuffix,
    required this.onSuffixChanged,
    this.onSuffixMenuOpened,
    this.enabled = true,
  });

  final TextEditingController prefixController;

  /// 白名单后缀（不含 @；如 ['gmail.com','qq.com']）。空 = 白名单禁用。
  final List<String> suffixes;

  /// 当前选中后缀（含或不含 @ 由调用方约定；此处不含 @）。
  final String? selectedSuffix;

  final ValueChanged<String?> onSuffixChanged;
  final VoidCallback? onSuffixMenuOpened;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(
    valueListenable: prefixController,
    builder: (context, value, _) => _buildInput(context, value.text),
  );

  Widget _buildInput(BuildContext context, String text) {
    final choices = xbEmailSuffixes(suffixes);
    final selected = xbSelectedEmailSuffix(choices, selectedSuffix);
    // Keep the editable subtree stable when config arrives or a full address is typed.
    final showSuffix = choices.isNotEmpty && !text.contains('@');
    return LayoutBuilder(builder: (context, constraints) {
      final style = Theme.of(context).textTheme.titleMedium!;
      final scaler = MediaQuery.textScalerOf(context);
      final measure = TextPainter(
        text: TextSpan(text: '@${selected ?? ''}', style: style),
        textScaler: scaler, textDirection: Directionality.of(context),
      )..layout();
      final suffixWidth = measure.width.ceilToDouble() + 64;
      measure.dispose();
      final stacked = suffixWidth + 8 + scaler.scale(112) > constraints.maxWidth;
      Widget suffix() => DropdownButtonFormField<String>(
        key: ValueKey('${choices.join(',')}|$selected'),
        initialValue: selected, isExpanded: true, itemHeight: null,
        dropdownColor: XbTokens.of(context).actionSurface,
        decoration: const InputDecoration(contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 16)),
        items: [for (final s in choices) DropdownMenuItem(value: s, child: Text('@$s'))],
        enabled: enabled,
        onTap: enabled ? onSuffixMenuOpened : null,
        onChanged: enabled ? onSuffixChanged : null,
      );
      // Keep the prefix in the same subtree even when typing @ hides the picker.
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: xbTextInput(controller: prefixController,
            enabled: enabled,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: '邮箱账号'))),
          if (showSuffix && !stacked) ...[const SizedBox(width: 8), SizedBox(width: suffixWidth, child: suffix())],
        ]),
        if (showSuffix && stacked) ...[const SizedBox(height: 8), suffix()],
      ]);
    });
  }
}

class XbEmailSuffixHint extends StatelessWidget {
  const XbEmailSuffixHint(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) {
    final color = XbTokens.of(context).onv;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 7, 2, 0),
      child: Row(children: [
        Icon(Icons.info_outline, size: 14, color: color),
        const SizedBox(width: 5),
        Expanded(child: Text(message, style: TextStyle(color: color, fontSize: 11.5))),
      ]),
    );
  }
}

/// 验证码输入（短输入框 + 获取按钮并排，R5.8）。
class XbVerifyCodeField extends StatelessWidget {
  const XbVerifyCodeField({
    super.key,
    required this.controller,
    required this.cooldownSeconds,
    required this.onSend,
  });

  final TextEditingController controller;

  /// 冷却剩余秒（>0 时按钮禁用 + 显示倒计时）。
  final int cooldownSeconds;

  final VoidCallback? onSend;

  @override
  Widget build(BuildContext context) {
    final input = xbTextInput(
      controller: controller, keyboardType: TextInputType.number, maxLength: 6,
      decoration: const InputDecoration(labelText: '邮箱验证码', counterText: ''),
    );
    final t = XbTokens.of(context);
    final brand = Theme.of(context).colorScheme.primary;
    final send = OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 50), padding: const EdgeInsets.symmetric(horizontal: 16),
        foregroundColor: brand, backgroundColor: Color.lerp(t.actionSurface, brand, .09),
        disabledForegroundColor: t.onv, disabledBackgroundColor: t.actionSurface,
        side: BorderSide(color: Color.lerp(t.line, brand, .28)!, width: 1.5),
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
      onPressed: cooldownSeconds > 0 ? null : onSend,
      child: Text(cooldownSeconds > 0 ? '${cooldownSeconds}s' : '获取验证码'),
    );
    return LayoutBuilder(builder: (context, c) {
      final scale = MediaQuery.textScalerOf(context);
      if (c.maxWidth < scale.scale(180) + 56) {
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          input, const SizedBox(height: 4), Align(alignment: Alignment.centerRight, child: send),
        ]);
      }
      return Row(children: [Expanded(child: input), const SizedBox(width: 8), send]);
    });
  }
}
