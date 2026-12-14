/// 形态 A 代理模式切换段（spec `xboard-form-a-ui-revamp` / W3.4 / R3.1·R3.2·R3.6）。
///
/// 二选一控件「智能 / 全局」（仅 smart/global，隐藏 direct，R3.1）；标题右 ⓘ → 居中模式说明弹窗。
/// 切换 → `XbModeAdapter.setMode`（R3.2）。游客态 dim（R3.6）。
///
/// **适配层铁律**：经 `XbModeAdapter`（W2.3）读写，不直接碰 FlClash provider。
/// 游客态读形态 B `authStateProvider`（◇ 复用形态 B，自有 provider 非 FlClash 内部，无风险②）。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/providers/auth_state_provider.dart';

import '../../adapters/xb_mode_adapter.dart';
import 'mode_info_dialog.dart';

/// 代理模式切换段。
class XbModeSegment extends ConsumerWidget {
  const XbModeSegment({super.key, this.showTitle = true});

  /// 是否显示自带「代理模式」标题行（含 ⓘ）。桌面右栏标题卡已提供标题 → 传 false 只渲染胶囊段。
  final bool showTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adapter = ref.watch(xbModeAdapterProvider);
    final mode = adapter.currentMode(ref);
    final scheme = Theme.of(context).colorScheme;

    // 游客态 dim（R3.6）：未登录时控件半透明（仍可点，仅视觉弱化，与原型一致）。
    final isGuest = ref.watch(authStateProvider) != AuthState.authenticated;

    return Opacity(
      opacity: isGuest ? 0.5 : 1.0,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (mode == null) const Text('模式状态异常，请选择智能或全局'),
          if (showTitle) ...[
            Row(
              children: [
                Text('代理模式', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(width: 4),
                // ⓘ 模式说明（R3.3）。
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: Icon(
                    Icons.help_outline,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () => showModeInfoDialog(context),
                  tooltip: '代理模式说明',
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          // 自定义胶囊段（原型 .modeseg）：圆角槽 + 选中态主题色高亮卡，替代原生 SegmentedButton。
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: scheme.outlineVariant),
            ),
            child: LayoutBuilder(builder: (context, constraints) {
              final pillWidth = (constraints.maxWidth - 5) / 2;
              return Stack(
                children: [
                  if (mode != null)
                    AnimatedPositionedDirectional(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero : const Duration(milliseconds: 240),
                      curve: Curves.easeInOutCubic,
                      start: mode == XbMode.smart ? 0 : pillWidth + 5,
                      top: 0,
                      bottom: 0,
                      width: pillWidth,
                      child: DecoratedBox(
                        key: const ValueKey('xb-mode-indicator'),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(10),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.06),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Row(children: [
                    _ModePill(
                      icon: Icons.bolt,
                      label: '智能',
                      selected: mode == XbMode.smart,
                      onTap: () => adapter.setMode(ref, XbMode.smart),
                    ),
                    const SizedBox(width: 5),
                    _ModePill(
                      icon: Icons.public,
                      label: '全局',
                      selected: mode == XbMode.global,
                      onTap: () => adapter.setMode(ref, XbMode.global),
                    ),
                  ]),
                ],
              );
            }),
          ),
        ],
      ),
    );
  }
}

/// 代理模式胶囊单项（原型 .modeseg .s / .s.on）。
class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: TweenAnimationBuilder<Color?>(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero : const Duration(milliseconds: 240),
          tween: ColorTween(end: selected ? scheme.primary : scheme.onSurfaceVariant),
          builder: (context, color, _) => Semantics(
            selected: selected,
            button: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 16, color: color),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
