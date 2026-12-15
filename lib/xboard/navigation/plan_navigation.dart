import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/auth_state_provider.dart';
import '../providers/user_profile_provider.dart';
import '../providers/xboard_providers.dart' show bootstrapReadyProvider;
import '../pages/reset_traffic_page.dart';
import '../widgets/xb_feedback.dart' show xbToast;
import '../shell/tabs/shop/xb_shop_navigation.dart';

/// App entry policy, not a purchase restriction imposed by the panel.
const trafficResetEntryPercent = 90;

// Round the required byte count up, without overflowing totalBytes * percent.
int trafficThresholdBytes(int totalBytes, int percent) =>
    (totalBytes ~/ 100) * percent + ((totalBytes % 100) * percent + 99) ~/ 100;

bool meetsTrafficResetThreshold(int usedBytes, int totalBytes) =>
    totalBytes > 0 &&
    usedBytes >= trafficThresholdBytes(totalBytes, trafficResetEntryPercent);

/// Browse the shop without opening a purchase confirmation or a checkout.
void openCurrentPlanRenew(BuildContext context, WidgetRef ref) {
  final navigation = XbShopNavigation.maybeOf(context);
  if (navigation == null) return;
  final authenticated = ref.read(authStateProvider) == AuthState.authenticated;
  final ready = authenticated && ref.read(bootstrapReadyProvider);
  final profile = ready ? ref.read(userProfileProvider) : null;
  navigation.onOpen(
    XbShopIntent(
      revision: ref.read(authStateProvider.notifier).sessionRevision,
      authenticated: authenticated,
      planId: profile?.asData?.value.planId,
      waitForProfile: authenticated && (profile == null || profile.isLoading),
    ),
  );
}

void openCurrentTrafficReset(BuildContext context, WidgetRef ref, {bool fromNodes = false}) {
  if (ref.read(authStateProvider) != AuthState.authenticated) return;
  if (ref.read(nodeSubscriptionProvider).blocksTrafficReset) {
    xbToast(context, '账号或套餐状态已变化，请前往节点页查看详情');
    return;
  }
  final profile = ref.read(userProfileProvider);
  if (profile.isLoading || profile.hasError) {
    xbToast(context, profile.isLoading ? '正在读取当前套餐，请稍后再试' : '当前套餐资料未更新，请刷新后再试');
    return;
  }
  final sub = profile.asData?.value;
  if (sub == null || sub.planId == null) {
    xbToast(context, '未获取到当前套餐，请到「我的」刷新账号资料');
    return;
  }
  if (sub.expiredAt?.isAfter(DateTime.now()) == false) {
    xbToast(context, '套餐已过期，请先续费或更改套餐');
    return;
  }
  if (!meetsTrafficResetThreshold(sub.usedBytes, sub.totalBytes)) {
    xbToast(context, fromNodes
        ? '线路与账号的流量信息不一致，请到「我的」刷新账号资料后重试'
        : '当前用量未达到 $trafficResetEntryPercent%，暂不能重置流量');
    return;
  }
  showTrafficResetDialog(
    context,
    ref,
    sub,
    isEligible: (profile) =>
        meetsTrafficResetThreshold(profile.usedBytes, profile.totalBytes),
  );
}
