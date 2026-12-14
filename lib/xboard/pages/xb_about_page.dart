/// 形态 A 自定义关于页（原型 #15c）。
///
/// 展示: app logo + 名称 + 版本号 + 内核版本 + 「检查更新」按钮 + 有新版本提示 + 协议链接。
/// 从「我的」Tab「关于」行 push 进入。
library;

import 'package:fl_clash/xboard/widgets/xb_emoji_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/xb_update_service.dart';
import 'package:fl_clash/xboard/util/app_version.dart';
import 'package:fl_clash/xboard/widgets/xb_base_version_label.dart';
import 'package:fl_clash/xboard/widgets/xb_center_toast.dart';
import 'package:fl_clash/xboard/widgets/xb_components.dart'
    show XbListCard, XbListRow;
import 'package:fl_clash/xboard/widgets/xb_feedback.dart' show xbBrandColor;
import 'package:fl_clash/xboard/widgets/xb_theme.dart' show xbPush;
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbBrandScaffold, XbGradientAction;
import 'package:fl_clash/xboard/widgets/xb_update_dialog.dart';
import 'legal_pages.dart';
import '../providers/auth_state_provider.dart';
import '../widgets/xb_async_view.dart';
import '../widgets/xb_copy_action.dart';
import '../widgets/xb_network_read_recovery.dart';

/// 自定义关于页。
class XbAboutPage extends ConsumerWidget {
  const XbAboutPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return XbBrandScaffold(title: '关于', body: _AboutBody());
  }
}

final aboutBaseVersionProvider = FutureProvider.autoDispose<String>((ref) async {
  final version = (await PackageInfo.fromPlatform()).version.trim();
  if (version.isEmpty) throw const FormatException('Missing package version');
  return version;
}, retry: (_, _) => null);

class _DesktopVersions extends ConsumerWidget {
  const _DesktopVersions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(authStateProvider);
    final baseVersion = ref.watch(aboutBaseVersionProvider);
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    Widget version(IconData icon, String label, String value) => XbCopyAction(
      key: ValueKey((revision, label)),
      label: label,
      text: value,
      builder: (button) => Row(
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 8),
          Text(label),
          const SizedBox(width: 8),
          Expanded(
            child: Text(value.isEmpty ? '—' : value, textAlign: TextAlign.end),
          ),
          const SizedBox(width: 8),
          button,
        ],
      ),
    );
    return Column(
      children: [
        version(Icons.desktop_windows, '客户端版本', xbDisplayVersionLabel()),
        const SizedBox(height: 4),
        XbAsyncView(
          loading: baseVersion.isLoading,
          loadingWidget: const Text('正在读取内核版本…'),
          error: baseVersion.error,
          errorFallback: '无法读取内核版本',
          onRetry: () => ref.invalidate(aboutBaseVersionProvider),
          builder: (_) =>
              version(Icons.memory, '内核版本', baseVersion.requireValue),
        ),
      ],
    );
  }
}

class _AboutBody extends ConsumerStatefulWidget {
  @override
  ConsumerState<_AboutBody> createState() => _AboutBodyState();
}

class _AboutBodyState extends ConsumerState<_AboutBody> {
  bool _checking = false;
  bool _pendingNetworkCheck = false;

  Future<void> _checkForUpdate() async {
    if (_checking) return;
    _pendingNetworkCheck = false;
    setState(() => _checking = true);
    try {
      final sdk = ref.read(xboardSdkProvider);
      if (sdk == null) {
        _pendingNetworkCheck = true;
        if (mounted) {
          XbCenterToast.show(context, '服务未就绪，请稍后再试');
        }
        return;
      }
      final race = ref.read(injectedRaceControllerProvider);
      final result = await XbUpdateService.check(sdk, endpoints: race);
      if (!mounted) return;
      switch (result) {
        case UpdateAvailable(:final info):
          ref.read(availableUpdateProvider.notifier).set(info, prompt: false);
          if (ModalRoute.of(context)?.isCurrent != false) {
            await showXbUpdateDialog(context, info);
          }
        case UpdateNotAvailable():
          ref.read(availableUpdateProvider.notifier).clear();
          XbCenterToast.show(
            context,
            '已是最新版本 ✓',
            icon: Icons.check_circle_outline,
          );
        case UpdateCheckFailed(:final mayRecover):
          _pendingNetworkCheck = mayRecover;
          XbCenterToast.show(context, mayRecover ? '网络暂不可用，恢复后将重试检查' : '检查失败，请稍后重试', icon: Icons.error_outline);
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    xbListenForReadRecovery(context, ref, () {
      if (_pendingNetworkCheck && !_checking) _checkForUpdate();
    });
    final scheme = Theme.of(context).colorScheme;
    final hasUpdate = ref.watch(availableUpdateProvider) != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 24),
      child: Center(
        child: ConstrainedBox(
          // 原型 .aboutwrap：限宽 480 居中块。
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            children: [
              // App Logo
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(
                        XboardConfig.current.brandColor,
                      ).withValues(alpha: 0.85),
                      Color(XboardConfig.current.brandColor),
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Color(
                        XboardConfig.current.brandColor,
                      ).withValues(alpha: 0.25),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: const Center(
                  child: Text(
                    'M',
                    style: TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              // App Name
              Text(
                XboardConfig.current.appName,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              if (MediaQuery.sizeOf(context).width >= 600)
                const _DesktopVersions()
              else ...[
                Text(
                  xbDisplayVersionLabel(),
                  style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 2),
                XbBaseVersionLabel(
                  style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 24),
              // Check Update Button（原型 .achk：限宽 300 居中）。
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width < 600 ? double.infinity : 300),
                child: SizedBox(
                  width: double.infinity,
                  child: XbGradientAction(
                    onPressed: _checking ? null : _checkForUpdate,
                    busyLabel: _checking ? '正在检查更新…' : null,
                    child: const Text('检查更新',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
              // Update available pill
              if (hasUpdate)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0x1E2E8B57),
                      border: Border.all(color: const Color(0x4D2E8B57)),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const XbEmojiText(
                      '🎉 有新版本啦',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF2E8B57),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 32),
              // Links section（原型 .alinks：minelist 卡，限宽 340 居中）。
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: XbListCard(
                  rows: [
                    XbListRow(
                      icon: Icons.gavel,
                      label: '免责声明',
                      onTap: () => xbPush(
                        context,
                        const DisclaimerPage(),
                        brandColor: xbBrandColor(),
                      ),
                    ),
                    XbListRow(
                      icon: Icons.description_outlined,
                      label: '用户协议',
                      onTap: () => xbPush(
                        context,
                        const TermsPage(),
                        brandColor: xbBrandColor(),
                      ),
                    ),
                    XbListRow(
                      icon: Icons.shield_outlined,
                      label: '隐私政策',
                      onTap: () => xbPush(
                        context,
                        const PrivacyPage(),
                        brandColor: xbBrandColor(),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Text(
                '© 2025 ${XboardConfig.current.appName} · All rights reserved',
                style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
