/// 分享好友页（form-a · 原型「分享好友」屏）。
///
/// 从「我的」Tab → 应用组「分享好友」push 进入 —— **免登录**（ShareLink 是 guest 接口，游客态
/// 也可访问）。区别于「邀请返佣」：此页无邀请码、无佣金，纯粹分享下载落地页地址。
///
/// **三态**（原型 ok / loading / empty）：
/// - 加载中 → [XbAsyncView] 骨架（list）；
/// - 正常（enabled）→ 分享链接卡（主/备地址复制，复用 [XbShareLinksCard]）+ 多平台下载说明；
/// - 未配置（enabled=false）→「暂无分享地址」；拉取失败单独提供重试。
///
/// **数据**：`shareLinkProvider`（autoDispose）。永不抛（XbResult → AsyncError 由 XbAsyncView 分流）。
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/xb_invite.dart';
import '../providers/invite_provider.dart' show commissionReadOwnerProvider;
import '../providers/share_link_provider.dart';
import 'commission_read_view.dart';
import '../widgets/xb_components.dart';
import '../widgets/xb_share_links.dart';
import '../widgets/xb_theme.dart' show XbTokens;
import '../widgets/xb_ui_kit.dart' show XbBrandScaffold, XbIconBadge, XbSecondaryAction;

class ShareFriendPage extends ConsumerWidget {
  const ShareFriendPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return const XbBrandScaffold(
      title: '分享好友',
      body: _ShareBody(),
    );
  }
}

class _ShareBody extends ConsumerWidget {
  const _ShareBody();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(shareLinkProvider);
    if (async.error is ShareServicePreparing) {
      return const Center(child: Text('分享服务准备中…'));
    }
    return CommissionReadView<XbShareLink>(
      key: ValueKey(ref.watch(commissionReadOwnerProvider)),
      data: async, errorText: '加载分享地址失败', skeleton: XbSkeletonKind.list,
      loadingWidget: ListView(
        padding: const EdgeInsets.all(XbTokens.s4),
        children: [
          Text('分享客户端下载链接', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          const XbLoadingLabel('正在获取分享地址'),
          for (final label in ['主要地址', '备用地址'])
            ListTile(
              leading: const Icon(Icons.link),
              title: Text(label),
              trailing: const SizedBox(width: 56, child: XbSkeletonBar()),
            ),
        ],
      ),
      content: _content,
      reload: () async {
        ref.invalidate(shareLinkProvider);
        await ref.read(shareLinkProvider.future);
      },
    );
  }

  Widget _content(BuildContext context, XbShareLink link) {
    // 未配置 / 后台关闭 → 空态（非错误，原型 empty 态）。
    if (!link.enabled) {
      final t = XbTokens.of(context);
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(24, 44, 24, 16),
        children: [
          Center(
            child: XbIconBadge(
              icon: Icons.link_off,
              size: 64,
              radius: 18,
              iconSize: 24,
              background: t.sfc,
              iconColor: t.on,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            '暂时没有分享地址',
            textAlign: TextAlign.center,
            style: TextStyle(color: t.on, fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Text(
            '下载链接还未开放，请稍后再来查看。',
            textAlign: TextAlign.center,
            style: TextStyle(color: t.onv, fontSize: 12.5, height: 1.65),
          ),
          const SizedBox(height: XbTokens.s5),
          Center(child: XbSecondaryAction(
            onPressed: () => Navigator.maybePop(context),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text('返回我的'),
            ),
          )),
        ],
      );
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
      children: [
        // 桌面宽窗下内容居中并收到手机级宽度：否则分享卡 / 说明文案会被拉到整屏宽，
        // 说明排成一长行（即「没居中 + 没正确换行很长」）。手机本就窄于此值，无影响。
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const XbGroupLabel('分享链接 · 复制下载各种平台的客户端'),
                XbShareLinksCard(
                  primaryUrl: link.primaryUrl,
                  backupUrl: link.backupUrl,
                ),
                const SizedBox(height: 8),
                const _ShareHint(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 多平台下载说明（原型 info 行）。
class _ShareHint extends StatelessWidget {
  const _ShareHint();

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final brand = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 14, color: brand),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '复制链接发给好友，好友通过链接下载安装客户端，包括 Windows、iOS、Android、Mac、Linux 平台的各种客户端。',
              style: TextStyle(fontSize: 12, height: 1.7, color: t.onv),
            ),
          ),
        ],
      ),
    );
  }
}
