import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../navigation/plan_navigation.dart';
import '../../../providers/auth_state_provider.dart';
import '../../../providers/user_profile_provider.dart';
import '../../../util/format.dart';
import '../../../widgets/xb_theme.dart';
import '../../../widgets/xb_ui_kit.dart';
import '../../../providers/subscription_expiry.dart';
import 'xb_traffic_notice.dart';

/// One slot between the connection status and speed strip in both layouts.
class XbHomeQuota extends ConsumerWidget {
  const XbHomeQuota({
    super.key,
    this.onTapRenew,
    this.onTapAccount,
    this.onTapLogin,
    this.guest = false,
    this.preparing = false,
  });

  final VoidCallback? onTapRenew;
  final VoidCallback? onTapAccount;
  final VoidCallback? onTapLogin;
  final bool guest;
  final bool preparing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visitor =
        guest || ref.watch(authStateProvider) != AuthState.authenticated;
    final profile = visitor || preparing
        ? null
        : ref.watch(userProfileProvider);
    final stale = profile != null && (profile.isLoading || profile.hasError);
    final sub = stale
        ? ref.watch(staleAccountDisplayProvider)
        : profile?.asData?.value;
    final hasPlan = sub != null && !sub.hasNoPlan;
    final valid = hasPlan && sub.totalBytes > 0 && sub.usedBytes >= 0;
    final expiry = ref.watch(
      subscriptionExpiryProvider(hasPlan ? sub.expiredAt : null),
    );
    final level =
        valid &&
            !expiry.expired &&
            !ref.watch(nodeSubscriptionProvider).blocksTrafficReset
        ? trafficNoticeLevel(sub.usedBytes, sub.totalBytes)
        : null;
    final account = stale || sub == null ? null : onTapAccount;
    final t = XbTokens.of(context);
    final alert = t.alertInk;
    final volume = _QuotaChip(
      id: 'home-volume',
      icon: Icons.data_usage,
      label: valid ? _remainingLabel(sub.remainingBytes) : '剩余 —',
      action: level == null ? null : '重置',
      tone: level == 100 ? alert : t.onWarn,
      stale: stale && sub != null,
      onTap: level == null
          ? account
          : stale
          ? null
          : () => openCurrentTrafficReset(context, ref),
    );
    final renew = hasPlan && expiry.renew;
    final duration = _QuotaChip(
      id: 'home-expiry',
      icon: expiry.expired ? Icons.event_busy : Icons.schedule,
      label: hasPlan
          ? expiry.label
          : sub == null
          ? '到期 —'
          : '暂无套餐',
      action: renew ? '续费' : null,
      tone: alert,
      onTap: !renew
          ? account
          : stale
          ? null
          : onTapRenew ?? () => openCurrentPlanRenew(context, ref),
    );
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 392),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final scaled = MediaQuery.textScalerOf(context).scale(13);
            final stacked = constraints.maxWidth < 270 || scaled > 15;
            if (preparing || visitor) {
              return SizedBox(
                height: stacked ? 104 : 48,
                child: Center(
                  child: preparing
                      ? const Text('正在准备服务，请稍候…')
                      : XbGradientAction(
                          onPressed: onTapLogin,
                          height: 40,
                          radius: XbTokens.rLg,
                          child: const Text('登录账号'),
                        ),
                ),
              );
            }
            if (stacked) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  volume,
                  const SizedBox(height: XbTokens.s2),
                  duration,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: volume),
                const SizedBox(width: XbTokens.s2),
                Expanded(child: duration),
              ],
            );
          },
        ),
      ),
    );
  }
}

String _remainingLabel(int bytes) {
  final value = xbGb(bytes);
  return bytes > 0 && value == '0.0' ? '剩余 <0.1 GB' : '剩余 $value GB';
}

class _QuotaChip extends StatelessWidget {
  const _QuotaChip({
    required this.id,
    required this.icon,
    required this.label,
    required this.action,
    required this.tone,
    required this.onTap,
    this.stale = false,
  });

  final String id;
  final IconData icon;
  final String label;
  final String? action;
  final Color tone;
  final VoidCallback? onTap;
  final bool stale;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final ink = onTap == null
        ? t.onv
        : action == null
        ? t.on
        : tone;
    return Semantics(
      button: onTap != null || action != null,
      enabled: onTap != null,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey(id),
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Ink(
              decoration: ShapeDecoration(
                color: t.card,
                shape: StadiumBorder(
                  side: BorderSide(
                    color: action == null
                        ? t.line
                        : Color.lerp(t.line, ink, .28)!,
                  ),
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final roomy = constraints.maxWidth >= 136;
                  final showIcon = !stale && (roomy || action == null);
                  final gap = roomy ? XbTokens.s1 : XbTokens.s1 / 2;
                  return Row(
                    children: [
                      if (showIcon) ...[
                        Icon(
                          icon,
                          size: 16,
                          color: action == null ? t.onv : ink,
                        ),
                        SizedBox(width: gap),
                      ],
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (stale)
                              Text(
                                '上次资料',
                                style: TextStyle(fontSize: 11, color: t.onv),
                              ),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                label,
                                maxLines: 1,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: ink,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (action != null) ...[
                        Container(
                          width: 1,
                          height: 14,
                          margin: const EdgeInsets.symmetric(horizontal: 5),
                          color: t.line,
                        ),
                        Text(
                          action!,
                          style: TextStyle(
                            fontSize: 12,
                            color: ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ] else if (onTap != null) ...[
                        SizedBox(width: gap),
                        Icon(Icons.chevron_right, size: 16, color: t.onv),
                      ] else if (showIcon)
                        SizedBox(width: 16 + gap),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
