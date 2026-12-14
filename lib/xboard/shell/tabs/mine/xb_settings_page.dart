/// 形态 A 设置页（spec `xboard-form-a-ui-revamp` / R6.8）。
///
/// **复用 FlClash ToolsView 全部选项 + 原型风格**：列表本身用组件库（XbListCard/XbGroupLabel）
/// 移动布局先展示设置、再展示数据与诊断；各条目 push 进 FlClash 原生子页（深层编辑屏
/// 保留原貌，加而不改）。原生子页一律经 `XbNativePageAdapter` 收口（适配层铁律）。
///
/// 分组（对齐原型 settings()）：
///   设置：主题 / 备份与恢复 / 访问控制(仅 Android) / 通用设置 / 进阶配置
///   数据与诊断：请求 / 连接 / 资源（复用 FlClash 工具页 RequestsView/ConnectionsView/ResourcesView）
///   隐私：崩溃信息上报（设备级持久化选择，移动与桌面共用）
///   其他：免责声明 / 关于
library;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/widgets/xb_components.dart';
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbBrandScaffold;

import '../../../providers/sentry_reporting_preference_provider.dart';
import '../../../services/sentry_bootstrap.dart';
import '../../adapters/xb_native_page_adapter.dart';
import '../../adapters/xb_support_diagnostic.dart';
import '../../../widgets/xb_feedback.dart' show xbBrandColor, xbToast;
import '../../../widgets/xb_theme.dart' show XbTokens, xbShowDialog;
import '../../widgets/xb_content_header.dart';

/// 语言设置入口可见性开关（用户 2026-06-20：默认强制简体中文，隐藏语言切换入口）。
/// **隐藏而非删除**——代码保留，将来若要恢复多语言，置 true 即可（并取消 bootstrap 的强制 locale）。
const bool _kShowLanguageSetting = false;

/// 「其他」组（免责声明 / 关于）入口可见性开关（用户 2026-06-29：全平台隐藏）。
/// **隐藏而非删除**——代码与 adapter 方法（showDisclaimer / openAbout）保留，置 true 即恢复。
const bool _kShowOtherGroup = false;

/// 形态 A 设置页。
class XbSettingsPage extends ConsumerStatefulWidget {
  const XbSettingsPage({super.key, this.embedded = false});

  /// 桌面「内容区 Tab」嵌入态（C-分支）：去掉 Scaffold/AppBar，改用固定标题栏
  /// [XbContentHeader]（与首页/节点/我的 Tab 一致），由 NavRail 宿主提供窗口 chrome。
  /// 默认 false = 移动端经 Navigator push 的整屏页（XbBrandScaffold + AppBar，不变）。
  final bool embedded;

  @override
  ConsumerState<XbSettingsPage> createState() => _XbSettingsPageState();
}

class _XbSettingsPageState extends ConsumerState<XbSettingsPage> {
  final _search = TextEditingController();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _updateSearch() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      final t = XbTokens.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XbContentHeader(
            title: '设置',
            trailing: Expanded(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: 268,
                    maxHeight: 40,
                  ),
                  child: TextField(
                    controller: _search,
                    onChanged: (_) => _updateSearch(),
                    style: TextStyle(fontSize: 13, color: t.on),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: t.card,
                      hintText: '搜索设置名称或说明',
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                      prefixIcon: const Icon(Icons.search, size: 19),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: '清空搜索',
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _search.clear();
                                _updateSearch();
                              },
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(child: _buildBody(context, ref)),
        ],
      );
    }
    // 设置页经 Navigator push（挂根 Navigator），XbBrandScaffold 自套品牌主题避免逃逸。
    return XbBrandScaffold(title: '设置', body: _buildBody(context, ref));
  }

  Future<void> _previewDiagnostic(BuildContext context, WidgetRef ref) async {
    final snapshot = xbSupportDiagnostic(ref);
    final copy = await xbShowDialog<bool>(
      context: context,
      brandColor: xbBrandColor(),
      builder: (dialog) => AlertDialog(
        title: const Text('客服诊断信息'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(snapshot),
            const SizedBox(height: 12),
            const Text('仅复制以上信息，不含账号、IP、节点名称或原始日志，不会自动发送。'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('复制'),
          ),
        ],
      ),
    );
    if (copy != true || !context.mounted) return;
    try {
      await Clipboard.setData(ClipboardData(text: snapshot));
    } catch (_) {
      if (context.mounted) xbToast(context, '无法写入剪贴板，请重试');
      return;
    }
    if (context.mounted) xbToast(context, '已复制诊断信息');
  }

  Widget _buildBody(BuildContext context, WidgetRef ref) {
    final adapter = ref.read(xbNativePageAdapterProvider);
    // 桌面（宽≥600，含内容区嵌入态）行放大，与「我的」菜单一致；移动端紧凑。
    final large = MediaQuery.sizeOf(context).width >= 600;
    final mobile = !widget.embedded && !large;
    final query = widget.embedded ? _search.text.trim().toLowerCase() : '';
    final groups = <Widget>[];
    void addGroup(String title, List<XbListRow> rows) {
      final matches = query.isEmpty
          ? rows
          : rows
                .where(
                  (row) =>
                      row.label.toLowerCase().contains(query) ||
                      (row.subtitle?.toLowerCase().contains(query) ?? false),
                )
                .toList();
      if (matches.isEmpty) return;
      groups.add(XbGroupLabel(title));
      groups.add(XbListCard(rows: matches));
    }

    final diagnostics = <XbListRow>[
      XbListRow(
        icon: Icons.content_copy_rounded,
        label: '客服诊断信息',
        subtitle: '预览并复制当前运行状态',
        large: large,
        onTap: () => _previewDiagnostic(context, ref),
      ),
      XbListRow(
        icon: Icons.view_timeline_outlined,
        label: '请求',
        subtitle: mobile ? '实时流量请求记录' : '查看最近请求记录',
        large: large,
        onTap: () => adapter.openRequests(context),
      ),
      XbListRow(
        icon: Icons.ballot_outlined,
        label: '连接',
        subtitle: mobile ? '当前活动连接' : '查看当前连接数据',
        large: large,
        onTap: () => adapter.openConnections(context),
      ),
      XbListRow(
        icon: Icons.storage_outlined,
        label: '资源',
        subtitle: mobile ? 'GEOIP / GEOSITE / MMDB / ASN 数据' : '外部资源相关信息',
        large: large,
        onTap: () => adapter.openResources(context),
      ),
    ];
    if (!mobile) addGroup('更多', diagnostics);
    addGroup('设置', [
      // 语言入口：默认隐藏（强制简体中文）。隐藏而非删除，置 _kShowLanguageSetting=true 可恢复。
      if (_kShowLanguageSetting)
        XbListRow(
          icon: Icons.language,
          label: '语言',
          subtitle: '界面显示语言',
          large: large,
          badge: adapter.localeLabel(ref),
          showChevron: false,
          onTap: () => adapter.pickLocale(context, ref),
        ),
      XbListRow(
        icon: Icons.palette_outlined,
        label: '主题',
        subtitle: mobile ? '深浅色 / 主题色 / 字号' : '设置深色模式，调整色彩',
        trailing: mobile
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    adapter.themeModeLabel(ref),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const Icon(Icons.chevron_right, size: 20),
                ],
              )
            : null,
        large: large,
        onTap: () => adapter.openTheme(context),
      ),
      XbListRow(
        icon: Icons.cloud_sync_outlined,
        label: '备份与恢复',
        subtitle: mobile ? '导出 / 导入应用数据' : '通过 WebDAV 或文件同步数据',
        large: large,
        onTap: () => adapter.openBackup(context),
      ),
      if (adapter.isAndroid)
        XbListRow(
          icon: Icons.apps,
          label: '访问控制',
          subtitle: '按应用分流（仅 Android）',
          large: large,
          onTap: () => adapter.openAccessControl(context),
        ),
      XbListRow(
        icon: Icons.edit_outlined,
        label: '通用设置',
        subtitle: '启动、连接及应用设置',
        large: large,
        onTap: () => adapter.openGeneralSettings(context),
      ),
      XbListRow(
        icon: Icons.build_outlined,
        label: '进阶配置',
        subtitle: '提供多样化配置',
        large: large,
        onTap: () => adapter.openAdvancedConfig(context),
      ),
    ]);
    if (mobile) addGroup('数据与诊断', diagnostics);
    addGroup('隐私', [_buildCrashReportingRow(context, ref, large)]);
    if (_kShowOtherGroup) {
      addGroup('其他', [
        XbListRow(
          icon: Icons.gavel,
          label: '免责声明',
          large: large,
          onTap: () => adapter.showDisclaimer(),
        ),
        XbListRow(
          icon: Icons.info_outline,
          label: '关于',
          large: large,
          onTap: () => adapter.openAbout(context),
        ),
      ]);
    }
    if (kDebugMode) {
      addGroup('诊断（仅调试）', [
        XbListRow(
          icon: Icons.bug_report_outlined,
          label: '触发测试异常',
          subtitle: SentryBootstrap.isEnabled
              ? '抛出未捕获异常，验证 Sentry 上报（DSN 已启用）'
              : 'Sentry 上报已关闭，本次不会上报',
          large: large,
          showChevron: false,
          onTap: () {
            // 抛未捕获异常：经 FlutterError.onError → rechain → Sentry，
            // 验证完整崩溃上报链路（含 attach 后的重链补回）。
            throw StateError(
              'Sentry verify: 测试异常 @ ${DateTime.now().toIso8601String()}',
            );
          },
        ),
      ]);
    }
    if (groups.isEmpty) {
      groups.add(
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Text('没有匹配的设置，请换个关键词。', textAlign: TextAlign.center),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          controller: widget.embedded ? _scroll : null,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: groups,
        ),
      ),
    );
  }

  XbListRow _buildCrashReportingRow(
    BuildContext context,
    WidgetRef ref,
    bool large,
  ) {
    final preference = ref.watch(sentryReportingPreferenceProvider);
    final setting = preference.asData?.value;
    final enabled = setting?.configured == true && setting!.enabled;
    final canChange =
        setting?.configured == true &&
        !setting!.isSaving &&
        !setting.restartRequired;
    final String subtitle;
    if (preference.hasError) {
      subtitle = '读取设置失败，点击重试';
    } else if (setting == null) {
      subtitle = '正在读取设置…';
    } else if (!setting.configured) {
      subtitle = '当前版本未配置崩溃信息上报';
    } else if (setting.restartRequired) {
      subtitle = '偏好已保存，重启应用后生效；请完全退出后重新打开应用';
    } else if (setting.runtimeFailed) {
      subtitle = '偏好已保存，当前状态同步失败；点击重试或重启应用';
    } else if (setting.isSaving) {
      subtitle = '正在保存设置…';
    } else {
      subtitle = '发送原始错误与设备诊断信息，帮助排查故障；选择将在重启后保留';
    }
    return XbListRow(
      icon: Icons.privacy_tip_outlined,
      label: '崩溃信息上报',
      subtitle: subtitle,
      large: large,
      showChevron: false,
      trailing: Switch(
        key: const ValueKey('sentry-reporting-switch'),
        value: enabled,
        onChanged: canChange
            ? (value) => _changeCrashReporting(context, ref, value)
            : null,
      ),
      onTap: preference.hasError
          ? () => _retryCrashReporting(context, ref)
          : canChange
          ? () => _changeCrashReporting(
              context,
              ref,
              setting.runtimeFailed ? setting.enabled : !enabled,
            )
          : null,
    );
  }

  Future<void> _changeCrashReporting(
    BuildContext context,
    WidgetRef ref,
    bool enabled, {
    bool force = false,
  }) async {
    final result = await ref
        .read(sentryReportingPreferenceProvider.notifier)
        .setEnabled(enabled, force: force);
    if (!context.mounted) return;
    final message = switch (result) {
      SentryReportingChangeResult.success =>
        enabled ? '已开启崩溃信息上报' : '已关闭崩溃信息上报',
      SentryReportingChangeResult.persistenceFailed => '设置保存失败，请重试',
      SentryReportingChangeResult.runtimeFailed => '偏好已保存，当前状态同步失败，请重试或重启应用',
      SentryReportingChangeResult.restartRequired => '偏好已保存，重启应用后生效',
      SentryReportingChangeResult.busy ||
      SentryReportingChangeResult.unavailable => null,
    };
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _retryCrashReporting(BuildContext context, WidgetRef ref) async {
    ref.invalidate(sentryReportingPreferenceProvider);
    try {
      final setting = await ref.read(sentryReportingPreferenceProvider.future);
      if (!context.mounted || !setting.configured) return;
      // Startup skips Sentry when the saved preference cannot be read. Retrying
      // must apply it even when the newly read saved choice is already `true`.
      await _changeCrashReporting(context, ref, setting.enabled, force: true);
    } catch (_) {
      // The visible read-error state remains retryable without a raw error toast.
    }
  }
}
