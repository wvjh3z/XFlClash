import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/typography.dart' show AppTextStyle;

import '../../../../ui/icons/icons.dart' show AppGlyphs, GlyphIcon;
import '../../../providers/account_refresh.dart';
import '../../../providers/auth_state_provider.dart';
import '../../../providers/user_profile_provider.dart';
import '../../../providers/xboard_connectivity_provider.dart';
import '../../../providers/xboard_providers.dart';
import '../../../widgets/xb_feedback.dart' show xbRefreshFailure;
import '../../../widgets/xb_components.dart' show XbSpinner;
import '../../../widgets/xb_theme.dart';
import 'xb_home_quota.dart' show homeQuotaMaxWidth;

/// Keep the orb's center and the quota row fixed, including during cooldown.
class XbAccountOrb extends StatelessWidget {
  const XbAccountOrb({
    super.key,
    required this.enabled,
    required this.quotaGap,
    required this.child,
  });

  final bool enabled;
  final double quotaGap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final orb = Padding(
      padding: EdgeInsets.only(bottom: quotaGap),
      child: Center(child: child),
    );
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        orb,
        if (enabled)
          const SizedBox(width: homeQuotaMaxWidth, child: _AccountControls()),
      ],
    );
  }
}

final _ageLabel = Provider.autoDispose<String>((ref) {
  final stamp = ref.watch(accountReceivedAtProvider);
  if (stamp == null) return '已更新';
  final elapsed = ref.watch(accountClockProvider)() - stamp;
  final minutes = elapsed.inMinutes;
  final lifecycle = AppLifecycleListener(
    onStateChange: (_) => ref.invalidateSelf(),
  );
  ref.onDispose(lifecycle.dispose);
  final state = WidgetsBinding.instance.lifecycleState;
  if (state == null || state == AppLifecycleState.resumed) {
    final timer = Timer(
      Duration(minutes: minutes + 1) - elapsed,
      ref.invalidateSelf,
    );
    ref.onDispose(timer.cancel);
  }
  if (minutes < 1) return '刚刚更新';
  if (minutes < 60) return '$minutes 分钟前';
  if (elapsed.inHours < 24) return '${elapsed.inHours} 小时前';
  return '${elapsed.inDays} 天前';
});

class _AccountControls extends ConsumerStatefulWidget {
  const _AccountControls();

  @override
  ConsumerState<_AccountControls> createState() => _AccountControlsState();
}

class _AccountControlsState extends ConsumerState<_AccountControls> {
  Future<void> _refresh() async {
    final auth = ref.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    if (!auth.isSessionCurrent(revision) ||
        !ref.read(bootstrapReadyProvider) ||
        ref.read(interfaceUnavailableProvider) ||
        ref.read(accountCooldownProvider) > 0 ||
        ref.read(userProfileProvider).isLoading) {
      return;
    }
    final release = ref.read(accountRefreshBusyProvider.notifier).acquire();
    if (release == null) return;
    try {
      ref.invalidate(userProfileProvider);
      await ref.read(userProfileProvider.future);
      if (mounted && auth.isSessionCurrent(revision)) {
        ref.read(accountCooldownProvider.notifier).start();
      }
    } catch (_) {
      if (mounted &&
          auth.isSessionCurrent(revision) &&
          ref.read(userProfileProvider).hasError) {
        xbRefreshFailure(context, '套餐资料刷新失败，请稍后重试');
      }
    } finally {
      release();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final profile = ref.watch(userProfileProvider);
    final offline = ref.watch(interfaceUnavailableProvider);
    final seconds = ref.watch(accountCooldownProvider);
    final manual = ref.watch(accountRefreshBusyProvider);
    final busy = manual || profile.isLoading;
    final disabled = busy || offline || seconds > 0;
    final age = offline
        ? '已离线'
        : profile.hasError && ref.watch(accountReceivedAtProvider) == null
        ? '暂无记录'
        : profile.isLoading && !profile.hasValue
        ? '获取中'
        : ref.watch(_ageLabel);
    final label = manual
        ? '刷新中'
        : seconds > 0
        ? '${seconds}s'
        : profile.hasError
        ? '重试'
        : '刷新';
    const style = AppTextStyle.caption1;
    final ink = disabled
        ? t.onv
        : t.progressInk(Theme.of(context).colorScheme.primary);
    final horizontal = MediaQuery.textScalerOf(context).scale(12) <= 15;
    // Keep a 48 dp hit target above the chips, with the label close to their top edge.
    final inset = EdgeInsets.only(top: horizontal ? XbTokens.s5 : XbTokens.s1);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Padding(
            padding: inset,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                age,
                style: style.of(context).copyWith(color: t.onv),
                semanticsLabel: '套餐资料：$age',
              ),
            ),
          ),
        ),
        const Spacer(flex: 2),
        Expanded(
          child: SizedBox(
            height: 48,
            child: TextButton(
              key: const ValueKey('home-account-refresh'),
              style: TextButton.styleFrom(
                padding: inset,
                foregroundColor: ink,
                overlayColor: Colors.transparent,
                splashFactory: NoSplash.splashFactory,
              ).copyWith(
                side: WidgetStateProperty.resolveWith((states) =>
                    states.contains(WidgetState.focused) &&
                        !states.contains(WidgetState.disabled)
                    ? BorderSide(color: ink)
                    : BorderSide.none),
              ),
              onPressed: disabled ? null : _refresh,
              child: Semantics(
                label: seconds > 0
                    ? '$seconds 秒后可刷新套餐资料'
                    : manual
                    ? '正在刷新套餐资料'
                    : '$label套餐资料',
                excludeSemantics: true,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Flex(
                    direction: horizontal ? Axis.horizontal : Axis.vertical,
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: XbTokens.s1,
                    children: [
                      if (manual)
                        XbSpinner(color: ink, stroke: 2)
                      else
                        GlyphIcon(AppGlyphs.refresh, size: 17, color: ink),
                      Text(
                        label,
                        style: style
                            .of(context, emphasized: true)
                            .copyWith(color: ink),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
