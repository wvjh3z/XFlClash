/// 形态 A 设计语言**单一真源**（spec `xboard-form-a-ui-revamp` / 原型 full.html CSS token）。
///
/// **设计意图**：把原型的全部设计 token（颜色 / 圆角 / 阴影 / 间距）和**组件子主题**
/// （按钮 / 卡片 / 输入框 / sheet / appbar …）集中在这一个文件里。全 App 经
/// [buildXbTheme] 注入这份 ThemeData，各页面/widget **直接吃主题默认值**，不再手写
/// 圆角/颜色/阴影 —— 改设计只动这一处。
///
/// **作用域**：shell body + sheet 入口 + 页面 push 入口三处统一套 [XbBrandTheme]
/// （内部调本文件），堵住「sheet/页面挂根 Navigator 拿不到主题」的漏洞。
library;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'xb_legacy_material.dart';

/// 原型设计 token（full.html `:root` 浅色 / `.screen.dark` 深色）。
///
/// 固定表面色不随 M3 品牌种子染色；圆角/阴影/间距对齐原型。
class XbTokens {
  const XbTokens({
    required this.sf,
    required this.sf2,
    required this.card,
    required this.sfc,
    required this.on,
    required this.onv,
    required this.line,
    required this.hair,
    required this.shadow1,
    required this.shadow2,
    required this.onWarn,
    required this.onOk,
  });

  // —— 颜色（中性底色族，原型 CSS 变量）——
  final Color sf; // --sf 页面背景
  final Color sf2; // --sf2 柔白面（sheet / orb 核心）
  final Color card; // --card 卡片
  final Color sfc; // --sfc 容器 / 分段槽 / 输入框填充
  final Color on; // --on 正文
  final Color onv; // --onv 次要文字
  final Color line; // --line 边框
  final Color hair; // --hair 细分隔线
  // —— 阴影（--sd1 普通卡 / --sd2 强调卡）——
  final List<BoxShadow> shadow1;
  final List<BoxShadow> shadow2;
  // —— 琥珀/绿柔底卡上的正文色（随亮度切换，a11y 对比）——
  final Color onWarn;
  final Color onOk;

  Color get actionSurface => this == dark
      ? const Color(0xff1a1d23)
      : const Color(0xffffffff);
  Color get actionEdge => Color.alphaBlend(on.withValues(alpha: .12), line);
  Color get shareButtonFill => this == dark ? const Color(0xff392521) : const Color(0xfffff0eb);
  Color shareAccent(Color primary) => this == dark ? const Color(0xffff836d) : primary;
  Color get shareSuccess => this == dark ? const Color(0xff53ce9e) : const Color(0xff11825b);
  static const double shareButtonRadius = 9;
  Color get modeSelection => this == dark
      ? const Color(0xff472722)
      : const Color(0xffffefeb);
  Color get alertInk => this == dark
      ? const Color(0xffff897b)
      : const Color(0xffc42c1a);
  Color get ipWarningInk => this == dark
      ? const Color(0xffffcb84)
      : const Color(0xff96560b);
  Color get ipWarningSurface => this == dark
      ? const Color(0xff3a2a19)
      : const Color(0xfffff2dc);
  static const loginScrim = Color(0x6111141B);
  static Color loginBadgeFill(Color accent) => accent.withValues(alpha: .11);
  Color progressInk(Color primary) =>
      this == dark ? Color.lerp(primary, Colors.white, .45)! : primary;

  // —— 语义状态色（原型 --ok / --warn / --bad / --info / --conn）——
  // 浅深通用（原型深色未单独覆盖语义色），统一定义于此。
  static Color busyActionFill(Color brand) => brand == const Color(0xffd92e1a)
      ? const Color(0xffd7857d)
      : Color.lerp(brand, const Color(0xffddd6d5), .45)!;

  static const Color ok = Color(0xFF16A34A); // 成功 / 已完成 / 已连接同族
  static const Color warn = Color(0xFFE08A1E); // 告警 / 流量将尽 / 待支付
  static const Color bad = Color(0xFFDC3B2C); // 错误 / 已取消 / 高延迟
  static const Color info = Color(0xFF2563EB); // 信息
  static const Color conn = Color(0xFF10B981); // 已连接绿（连接球语义，备用）

  // —— 琥珀/绿「柔底卡」上的正文色（toast/syncbar/pendcard/initbar）——
  // 浅色用深棕/深绿保证对比；深色模式柔底变暗琥珀/暗绿，需亮色文字（否则对比度 <4.5）。
  // 原型 token --on-warn / --on-ok（随亮度切换）。
  static const Color onWarnLight = Color(0xFF8A6321);
  static const Color onWarnDark = Color(0xFFE6B15E);
  static const Color onOkLight = Color(0xFF157A3A);
  static const Color onOkDark = Color(0xFF5CC98A);

  // —— 间距（原型 8pt grid：--s1..--s6）——
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 20;
  static const double s6 = 24;

  // 登录进度与出口卡的原型尺寸（保留非网格值）。
  static const double progressPanelWidth = 372;
  static const double progressEmbeddedWidth = 424;
  static const double progressInset = 21;
  static const double progressSectionGap = 18;
  static const double progressTitleGap = 3;
  static const double progressStepInset = 10;
  static const double progressStepIcon = 19;
  static const double progressActionInset = 6;
  static const double progressBadgeSize = 44;
  static const double progressBadgeIcon = 26;
  static const double progressBadgeRadius = 15;
  static const double progressBadgeGap = 13;

  static const double ipBadgeSize = 34;
  static const double ipBadgeIcon = 20;
  static const double ipGap = 11;
  static const double ipLineGap = 2;
  static const double ipWarningGap = 7;
  static const double ipCompactGap = 5;
  static const double ipLabelHeight = 18;
  static const double ipValueHeight = 22;
  static const double ipActionWidth = 76;
  static const double ipActionHeight = 48;
  static const double ipActionIcon = 17;
  static const ipCardPadding = EdgeInsets.symmetric(horizontal: 13, vertical: 10);

  // —— 圆角（原型收敛 3 档：--r-sm 控件内/标签 / --r-md 卡片·按钮·输入 / --r-lg 大卡·sheet）——
  static const double rSm = 10; // --r-sm chip / tag / 小图标块
  static const double rMd = 16; // --r-md 卡片 / 按钮 / 输入框 / 列表卡
  static const double rLg = 22; // --r-lg 大卡 / 套餐卡 / sheet / 弹窗

  // 组件别名（统一指向 3 档 token，改一处全改）。
  static const double rButton = rMd; // .cta / .go（原型 --r-md:16）
  static const double rField = rMd; // .field / .go
  static const double rCard = rMd; // --rc:16 / .card
  static const double rCardSmall = rMd; // .metric（--r-md:16）
  static const double rChip = rSm; // .loginbar .lb / .modeseg .s（--r-sm:10）
  static const double rGroupMenuItem = 11;
  static const double rPolicyBadge = 5;
  static const double rSheet = 30; // .sheet 顶圆角（原型保持 30）
  static const double rPill = rMd; // .guestlogin（原型 --r-md:16）

  // —— 尺寸 ——
  static const double hButton = 52; // .go / .b（原型统一按钮高 52）
  static const double hCta = 52; // .cta（与所有主按钮统一 52）
  static const double accountCardHeight = 128;
  static const double desktopAccountCardHeight = 136;

  // 云雾白：页面、白色卡面和内嵌控件分层，不随品牌 seed 染色。
  static const light = XbTokens(
    sf: Color(0xFFF5F7FA),
    sf2: Colors.white,
    card: Colors.white,
    sfc: Color(0xFFEBEFF4),
    on: Color(0xFF161922),
    onv: Color(0xFF536072),
    line: Color(0xFFDFE4EA),
    hair: Color(0xFFE9EDF2),
    shadow1: [
      BoxShadow(
          color: Color(0x0A0F172A), blurRadius: 16, offset: Offset(0, 6), spreadRadius: -8),
    ],
    shadow2: [
      BoxShadow(
          color: Color(0x290F172A), blurRadius: 36, offset: Offset(0, 16), spreadRadius: -14),
    ],
    onWarn: onWarnLight,
    onOk: onOkLight,
  );

  static const dark = XbTokens(
    sf: Color(0xFF0A0C11),
    sf2: Color(0xFF13161D),
    card: Color(0xFF13161D),
    sfc: Color(0xFF171A22),
    on: Color(0xFFF1F3F8),
    onv: Color(0xFF9BA3B5), // 次要文字（精致化：8990A2→9BA3B5，深底对比度提升）
    line: Color(0xFF23262F),
    hair: Color(0xFF1A1D25),
    shadow1: [
      BoxShadow(
          color: Color(0x80000000), blurRadius: 20, offset: Offset(0, 8), spreadRadius: -10),
    ],
    shadow2: [
      BoxShadow(
          color: Color(0x99000000), blurRadius: 40, offset: Offset(0, 18), spreadRadius: -14),
    ],
    onWarn: onWarnDark,
    onOk: onOkDark,
  );

  /// 从当前主题取 token（[buildXbTheme] 注入到 ThemeExtension）。
  static XbTokens of(BuildContext context) =>
      Theme.of(context).extension<_XbTokensExt>()?.tokens ??
      (Theme.of(context).brightness == Brightness.dark ? dark : light);
}

/// 把 [XbTokens] 挂到 ThemeData.extensions，供定制 widget（连接球/账号卡/徽标）读取。
class _XbTokensExt extends ThemeExtension<_XbTokensExt> {
  const _XbTokensExt(this.tokens);
  final XbTokens tokens;

  @override
  ThemeExtension<_XbTokensExt> copyWith({XbTokens? tokens}) =>
      _XbTokensExt(tokens ?? this.tokens);

  @override
  ThemeExtension<_XbTokensExt> lerp(ThemeExtension<_XbTokensExt>? other, double t) =>
      this; // 离散 token，不插值
}

/// 构建形态 A 完整 ThemeData：品牌色强调 + 原型中性底 + **全组件子主题**。
///
/// 调用方（[XbBrandTheme]）只管传 brandColor + brightness。各 widget 直接用主题默认值：
/// `FilledButton`/`OutlinedButton`/`Card`/`TextField`/`bottomSheet`/`AppBar`/`Divider`/
/// `progressIndicator`/`ListTile` 全部已配齐，无需再 styleFrom。
ThemeData buildXbTheme({required Color brandColor, required Brightness brightness}) {
  final isLight = brightness == Brightness.light;
  final t = isLight ? XbTokens.light : XbTokens.dark;

  // 品牌强调色族（fidelity）：用于 secondary/tertiary/error 的协调色；primary 锁品牌本色。
  final brand = ColorScheme.fromSeed(
    seedColor: brandColor,
    brightness: brightness,
    dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
  );

  final scheme = brand.copyWith(
    primary: brandColor,
    onPrimary: Colors.white,
    // Material's text-edit toolbar reads surface (Android) or cardColor
    // (desktop). Page and canvas backgrounds are set separately below.
    surface: isLight ? t.card : t.sf,
    surfaceBright: isLight ? t.card : brand.surfaceBright,
    surfaceDim: isLight ? t.sfc : brand.surfaceDim,
    onSurface: t.on,
    onSurfaceVariant: t.onv,
    surfaceContainerLowest: t.card,
    surfaceContainerLow: t.card,
    surfaceContainer: t.sfc,
    surfaceContainerHigh: t.sfc,
    surfaceContainerHighest: t.sfc,
    outline: t.line,
    outlineVariant: t.line,
    inverseSurface: t.on,
    onInverseSurface: t.sf,
    // 🔴 全局根治「背景泛粉红」：M3 按 elevation 给所有 Material/Card/Sheet/Dialog/AppBar
    // 叠一层 surfaceTint(=primary 品牌红)。设透明 → 全 App 任何 elevation 都不再叠色染红。
    surfaceTint: Colors.transparent,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    fontFamily: defaultTargetPlatform == TargetPlatform.windows ? 'Microsoft YaHei UI' : null,
  );

  OutlinedBorder rrect(double r) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));

  InputBorder fieldBorder(Color c, [double w = 1.0]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(XbTokens.rField),
        borderSide: w == 0 ? BorderSide.none : BorderSide(color: c, width: w),
      );

  // 保留 FlClash/Material 的平台字体与排版属性，只叠加品牌字号/字重/颜色。
  // TextTheme.copyWith 会整项替换，导致新 TextStyle 丢失默认 fontFamily。
  final textTheme = base.textTheme.apply(
    bodyColor: t.on,
    displayColor: t.on,
  ).merge(TextTheme(
    // 大标题（原型 .abar .t / .backbar .t）：字号 20（24→20 更克制），字重 w700。
    headlineSmall: TextStyle(
        fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: t.on),
    titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: t.on),
    // 卡内项名 / 小标题：字重收敛 w700→w600（原型字重降一档，克制粗体）。
    titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.on),
    titleSmall: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: t.on),
    bodyMedium: TextStyle(fontSize: 14, color: t.on),
    bodySmall: TextStyle(fontSize: 12.5, color: t.onv),
    labelLarge: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: t.on),
    labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: t.onv),
  ));

  return base.copyWith(
    scaffoldBackgroundColor: t.sf,
    canvasColor: t.sf,
    popupMenuTheme: isLight
        ? PopupMenuThemeData(color: t.card, surfaceTintColor: Colors.transparent)
        : null,
    extensions: [_XbTokensExt(t)],
    textTheme: textTheme,

    // 主按钮（.cta / .go）：品牌红实心 + 圆角16 + 高52 + 粗字。
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: brandColor,
        foregroundColor: Colors.white,
        // 最小宽 0（按内容撑宽，全宽场景调用方用 Expanded/SizedBox 包；
        // 不用 Size.fromHeight 以免最小宽=∞ 在无界 Row 里崩）。
        minimumSize: const Size(0, XbTokens.hButton),
        shape: rrect(XbTokens.rButton),
        textStyle: textTheme.labelLarge?.copyWith(fontSize: 15.5),
        elevation: 0,
      ),
    ),
    // 次按钮（.b.ghost / .cta.out）：品牌描边。字重保持 w700：品牌红描边按钮在浅底上
    // 属小号红字，w700 满足 WCAG「大/粗文本」对比阈值（红 #d92e1a 14 dp 普通字重仅 4.46<4.5）。
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: brandColor,
        minimumSize: const Size(0, XbTokens.hButton),
        side: BorderSide(color: brandColor.withValues(alpha: 0.40), width: 1.6),
        shape: rrect(XbTokens.rButton),
        textStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
    ),
    // 链接/文字按钮（.alt b）：品牌色，w700 同理（小号红字需粗体满足对比）。
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: brandColor,
        textStyle: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
    ),
    // 卡片（.card）：浅色纯白，圆角使用共享 token（surfaceTint 关闭 M3 染色）。
    cardTheme: CardThemeData(
      color: t.card,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(XbTokens.rCard),
        side: BorderSide(color: t.line),
      ),
    ),
    // 输入框（.field）：填充 sfc + 圆角15 + 无边框 + 聚焦品牌边。
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: t.sfc,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      labelStyle: TextStyle(color: t.onv),
      floatingLabelStyle: TextStyle(color: brandColor),
      hintStyle: TextStyle(color: t.onv),
      prefixIconColor: t.onv,
      border: fieldBorder(t.line, 0),
      enabledBorder: fieldBorder(t.line, 0),
      focusedBorder: fieldBorder(brandColor, 1.8),
      errorBorder: fieldBorder(scheme.error, 1.4),
      focusedErrorBorder: fieldBorder(scheme.error, 1.8),
    ),
    // 底部 sheet（.sheet）：白面 + 顶圆角30。
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: t.sf2,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: t.sf2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(XbTokens.rSheet)),
      ),
      showDragHandle: true,
      dragHandleColor: t.line,
    ),
    // AppBar（.abar）：贴页面底色 + 无阴影 + 大标题左对齐。
    appBarTheme: AppBarTheme(
      backgroundColor: t.sf,
      surfaceTintColor: Colors.transparent,
      foregroundColor: t.on,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: textTheme.titleLarge,
    ),
    // 对话框（.dialog）：白面 + 圆角 + 不叠色。
    dialogTheme: DialogThemeData(
      backgroundColor: t.sf2,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: rrect(20),
      titleTextStyle: textTheme.headlineSmall?.copyWith(fontSize: 18, letterSpacing: 0),
      contentTextStyle: textTheme.bodyMedium?.copyWith(color: t.onv, height: 1.5),
    ),
    dividerTheme: DividerThemeData(color: t.hair, thickness: 1, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: brandColor,
      linearTrackColor: t.sfc,
      circularTrackColor: Colors.transparent,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: t.onv,
      textColor: t.on,
      titleTextStyle: textTheme.bodyLarge?.copyWith(color: t.on, fontSize: 15),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: t.sfc,
      side: BorderSide.none,
      shape: rrect(XbTokens.rChip),
    ),
    snackBarTheme: base.snackBarTheme.copyWith(
      behavior: SnackBarBehavior.floating,
      shape: rrect(12),
    ),
  );
}

/// 形态 A 页面 push helper —— 自动用品牌主题包裹被推入的页面。
///
/// 页面挂根 Navigator（FlClash MaterialApp 下），不在 shell 子树内 → 不包则拿不到品牌主题。
/// 用法：`xbPush(context, const PlanListPage())` 代替手写 `Navigator.push(MaterialPageRoute(...))`。
/// 同一 Navigator 的连点才共享节流；独立窗口或新建的导航栈不继承旧时间戳。
final _lastPushAt = Expando<DateTime>();

Future<T?> xbPush<T>(
  BuildContext context,
  Widget page, {
  required Color brandColor,
  bool replace = false,
}) {
  // 全局导航节流：500ms 内的连续 push 视为连点（双击/多点），只放行第一次，避免叠跳多层页面。
  // replace 不节流（程序内主动替换，非用户连点）。
  final now = DateTime.now();
  final nav = Navigator.of(context);
  if (!replace) {
    final previous = _lastPushAt[nav];
    if (previous != null &&
        now.difference(previous) < const Duration(milliseconds: 500)) {
      return Future<T?>.value(null);
    }
    _lastPushAt[nav] = now;
  }
  final route = _xbFadeThroughRoute<T>(
    _XbBrandThemeHost(brandColor: brandColor, child: page),
  );
  return replace ? nav.pushReplacement(route) : nav.push(route);
}

/// 形态 A 页面转场：fade-through（淡出旧 + 淡入新 + 新页轻微上浮/放大），比系统左滑更柔和现代。
///
/// reduce-motion（无障碍）时降级为瞬切（无淡入/位移）。golden 直接渲染页面、不经此路由，不受影响。
PageRoute<T> _xbFadeThroughRoute<T>(Widget child) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (context, animation, secondaryAnimation) => child,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
        return child; // 减弱动态效果 → 瞬切。
      }
      final fade = CurvedAnimation(
        parent: animation,
        curve: const Interval(0.30, 1.0, curve: Curves.easeOut),
        reverseCurve: Curves.easeIn,
      );
      final slide = Tween<Offset>(
        begin: const Offset(0, 0.018),
        end: Offset.zero,
      ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: fade,
        child: SlideTransition(position: slide, child: child),
      );
    },
  );
}

/// 内部：给 push 的页面套品牌主题（避免 xb_theme 依赖 xb_ui_kit，防循环 import）。
class _XbBrandThemeHost extends StatelessWidget {
  const _XbBrandThemeHost({required this.brandColor, required this.child});
  final Color brandColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: buildXbTheme(
        brandColor: brandColor,
        brightness: Theme.of(context).brightness,
      ),
      child: xbLegacyMaterial(child),
    );
  }
}

/// 形态 A 对话框 helper —— 自动用品牌主题包裹（dialog 挂根 Navigator，同样会逃逸主题）。
///
/// 用法：`xbShowDialog(context: context, brandColor: ..., builder: ...)` 代替裸 `showDialog`。
Future<T?> xbShowDialog<T>({
  required BuildContext context,
  required Color brandColor,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  // Rich content and fullscreen viewers own their constraints and route scrim.
  bool customLayout = false,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: customLayout ? null : DialogTheme.of(context).barrierColor ?? Colors.black54,
    builder: (_) => customLayout
        ? _XbBrandThemeHost(brandColor: brandColor, child: Builder(builder: builder))
        : _XbDialogContent(brandColor: brandColor, builder: builder),
  );
}

/// 需要持有并精确关闭某次弹窗时使用，保持根 Navigator 和品牌主题语义。
///
/// 在调用页面仍存活时创建并 push；完成后按路由身份移除，不能依赖旧页面的 context
/// 或直接 pop 当前栈顶，否则页面重建或其他弹窗覆盖时会漏关、误关。
DialogRoute<T> xbDialogRoute<T>({
  required BuildContext context,
  required Color brandColor,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return DialogRoute<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor:
        DialogTheme.of(context).barrierColor ??
        Theme.of(context).dialogTheme.barrierColor ??
        Colors.black54,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
    builder: (_) => _XbDialogContent(brandColor: brandColor, builder: builder),
  );
}

class _XbDialogContent extends StatelessWidget {
  const _XbDialogContent({required this.brandColor, required this.builder});

  final Color brandColor;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    return _XbBrandThemeHost(
      brandColor: brandColor,
      // 桌面宽窗下限定对话框宽度：AlertDialog 默认按最长文本行撑宽，桌面会被那句很长的
      // 「提现须符合…」排成一行 → 弹窗超宽（即「弹窗太长」）。限到手机级宽度，文本正常换行、
      // 观感与原型一致。手机本就窄于此值，无影响。
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Builder(builder: builder),
        ),
      ),
    );
  }
}
