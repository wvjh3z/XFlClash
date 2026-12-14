/// 形态 A 原生页适配器（spec `xboard-form-a-ui-revamp` / W2.5 / R6.8）。
///
/// **职责（风险②b 收口）**：把「从自定义壳 push FlClash 原生页」收口。形态 A「我的 → 设置」
/// 用形态 A 风格的设置列表页（`XbSettingsPage`，组件库样式），其各条目 push 进 FlClash
/// 原生子页（主题 / 备份 / 访问控制 / 配置 / 应用设置 / 关于 等）—— 深层编辑页保留 FlClash
/// 原貌（复杂原生屏，加而不改），只有设置「列表」本身按原型重做。
///
/// Tab / 设置页不直接 import `lib/views/**`，全部经本适配器收口（适配层铁律）。本文件是
/// 唯一允许 import `package:fl_clash/views/**` 的收口点。
library;

import 'package:fl_clash/common/common.dart' show system;
import 'package:fl_clash/l10n/l10n.dart' show AppLocalizations;
import 'package:fl_clash/providers/config.dart' show appSettingProvider, themeSettingProvider;
import 'package:prism_ui/prism_ui.dart' as prism show ThemeMode;
import 'package:fl_clash/views/disclaimer.dart' show requestDisclaimerConsent;
import 'package:fl_clash/views/about.dart' show AboutView;
import 'package:fl_clash/views/access.dart' show AccessView;
import 'package:fl_clash/views/config/general.dart' show GeneralView;
import 'package:fl_clash/views/backup_and_restore.dart' show BackupAndRestore;
import 'package:fl_clash/views/config/advanced.dart' show AdvancedConfigView;
import 'package:fl_clash/features/connection/connection_filters.dart' show ConnectionStatus;
import 'package:fl_clash/views/connection/requests.dart' show RequestsView;
import 'package:fl_clash/views/resources.dart' show ResourcesView;
import 'package:fl_clash/views/theme.dart' show ThemeView;
import 'package:fl_clash/views/tools.dart' show ToolsView;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 原生页适配器。
class XbNativePageAdapter {
  const XbNativePageAdapter();

  /// 兜底：直接 push 整张 FlClash 原生 ToolsView（保留入口，防 formA 设置页异常时可用）。
  Future<void> openNativeTools(BuildContext context) =>
      _push(context, const ToolsView());

  /// 桌面「设置」Tab 内嵌用：返回 FlClash 原生 `ToolsView` 供 IndexedStack 直接挂载
  /// （整体复用工具页，加而不改）。与 [openNativeTools]（push 整页）区别仅在于此处**返回
  /// widget** 内嵌，菜单项、原生子页 push 行为完全沿用 FlClash 自身（含 isMobileView 路由）。
  Widget toolsView() => const ToolsView();

  // —— 各 FlClash 原生子页 push（唯一允许 import lib/views/** 的收口点）——

  Future<void> openTheme(BuildContext context) =>
      _push(context, const ThemeView());

  String themeModeLabel(WidgetRef ref) => switch (
    ref.watch(themeSettingProvider.select((setting) => setting.themeMode))
  ) {
    prism.ThemeMode.system => '跟随系统',
    prism.ThemeMode.light => '浅色',
    prism.ThemeMode.dark => '深色',
  };

  Future<void> openBackup(BuildContext context) =>
      _push(context, const BackupAndRestore());

  Future<void> openAccessControl(BuildContext context) =>
      _push(context, const AccessView());

  Future<void> openGeneralSettings(BuildContext context) =>
      _push(context, const GeneralView());

  Future<void> openAdvancedConfig(BuildContext context) =>
      _push(context, const AdvancedConfigView());

  /// FlClash 原生「请求」页（流量请求列表）。
  Future<void> openRequests(BuildContext context) =>
      _push(context, const RequestsView());

  /// FlClash 原生「连接」页（活动连接列表）。
  Future<void> openConnections(BuildContext context) =>
      _push(context, const RequestsView(status: ConnectionStatus.active));

  /// FlClash 原生「资源」页（GEOIP / GEOSITE / MMDB / ASN 等数据文件）。
  Future<void> openResources(BuildContext context) =>
      _push(context, const ResourcesView());

  Future<void> openAbout(BuildContext context) =>
      _push(context, const AboutView());

  /// 语言选择（FlClash appSettingProvider.locale）。formA 风格底部选择器。
  /// 仅本适配器触碰 FlClash 设置 provider（适配层铁律）。
  Future<void> pickLocale(BuildContext context, WidgetRef ref) async {
    const supported = AppLocalizations.supportedLocales;
    final options = <Locale?>[null, ...supported];
    final current = ref.read(appSettingProvider).locale;
    String labelOf(Locale? l) => l == null
        ? '跟随系统'
        : switch (l.toString()) {
            'zh' => '简体中文',
            'en' => 'English',
            'ja' => '日本語',
            'ru' => 'Русский',
            _ => l.toString(),
          };
    final picked = await showModalBottomSheet<Object?>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final l in options)
              ListTile(
                title: Text(labelOf(l)),
                trailing: l?.languageCode == current?.split('_').first
                    ? Icon(
                        Icons.check,
                        color: Theme.of(ctx).colorScheme.primary,
                      )
                    : null,
                onTap: () => Navigator.of(ctx).pop(l ?? 'null'),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return; // 关闭未选
    final locale = picked == 'null' ? null : picked as Locale;
    ref
        .read(appSettingProvider.notifier)
        .update((s) => s.copyWith(locale: locale?.toString()));
  }

  /// 当前界面语言展示文案。
  String localeLabel(WidgetRef ref) {
    final l = ref.read(appSettingProvider).locale;
    return switch (l) {
      null => '跟随系统',
      'zh' || 'zh_CN' => '简体中文',
      'en' => 'English',
      'ja' => '日本語',
      'ru' => 'Русский',
      _ => l,
    };
  }

  /// 免责声明（FlClash globalState 流程：拒绝则退出 App，由调用方处理）。
  Future<bool> showDisclaimer() => requestDisclaimerConsent();

  /// 当前平台是否 Android（访问控制仅 Android）。
  bool get isAndroid => system.isAndroid;

  Future<void> _push(BuildContext context, Widget page) {
    return Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => page));
  }
}

/// 原生页适配器单例 provider（Tab / 设置页经此取，测试可 override）。
final xbNativePageAdapterProvider = Provider<XbNativePageAdapter>(
  (ref) => const XbNativePageAdapter(),
);
