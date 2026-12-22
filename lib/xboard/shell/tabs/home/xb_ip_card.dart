/// 形态 A 出口 IP 卡（spec `xboard-form-a-ui-revamp` / W3 · 原型 `.ipcard`）。
///
/// 使用 Xboard 首页八源探测器，经 [XbNetworkAdapter] 收口。
/// 与登录无关：游客 / 未连接也显示本地直连出口 IP；已连接显示 VPN 出口 IP。
/// 仅展示适配器保留的同网络旧值，卡片不缓存 IP。
library;

import 'package:fl_clash/xboard/widgets/xb_emoji_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import 'package:fl_clash/xboard/widgets/xb_components.dart' show XbSpinner;
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbIconBadge;

import '../../adapters/xb_network_adapter.dart';

/// 出口 IP 卡。
class XbIpCard extends ConsumerWidget {
  const XbIpCard({super.key, this.embedded = false});

  /// 嵌入模式（桌面右栏「出口信息」标题卡内）：去掉自身卡片外壳，只渲染内部行。
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adapter = ref.watch(xbNetworkAdapterProvider);
    return _IpContent(
      status: adapter.ipStatus(ref),
      embedded: embedded,
      onRefresh: () => adapter.forceCheck(ref),
    );
  }
}

class _IpContent extends StatelessWidget {
  const _IpContent({required this.status, required this.embedded, required this.onRefresh});
  final XbIpStatus status;
  final bool embedded;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final changed = status.loading && status.networkChanged;
    final hasIp = !changed && status.hasIp;
    final failed = !status.loading && (status.failed || !hasIp);
    final previous = hasIp && (failed || status.loading);
    final flag = hasIp ? _countryCodeToEmoji(status.countryCode) : null;
    final country = hasIp ? _countryName(status.countryCode) : null;
    final title = changed ? '网络已变化' : previous ? '上次出口' : '出口 IP';
    final label = country == null ? title : '$title · $country';
    final value = hasIp ? status.ip! : changed ? '正在检测新出口' : failed ? '暂未获取出口地址' : '正在检测出口';
    final action = status.loading ? (previous ? '复核中' : '') : failed ? '重试' : '刷新';
    final tooltip = status.loading ? '正在检测出口 IP' : failed ? '重试出口 IP 检测' : '刷新出口 IP';
    final row = Row(
      children: [
        ExcludeSemantics(child: SizedBox.square(
          dimension: XbTokens.ipBadgeSize,
          child: flag != null
              ? Center(child: FittedBox(child: XbEmojiText(flag, style: const TextStyle(fontSize: 23))))
              : XbIconBadge(
                  icon: failed ? Icons.cloud_off : changed ? Icons.sync_alt : Icons.public,
                  size: XbTokens.ipBadgeSize,
                  radius: XbTokens.ipBadgeSize / 2,
                  background: failed ? t.ipWarningSurface : t.sfc,
                  iconColor: failed ? t.ipWarningInk : t.onv,
                  iconSize: XbTokens.ipBadgeIcon,
                ),
        )),
        const SizedBox(width: XbTokens.ipGap),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(XbTokens.ipLabelHeight),
                  child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(label, style: TextStyle(fontSize: embedded ? 12.5 : 11.5, color: t.onv)),
                      if (previous && failed) ...[
                        const SizedBox(width: XbTokens.ipWarningGap),
                        Container(
                          decoration: BoxDecoration(color: t.ipWarningSurface, borderRadius: BorderRadius.circular(XbTokens.rPolicyBadge)),
                          padding: const EdgeInsets.symmetric(horizontal: XbTokens.ipCompactGap),
                          child: Text('复核失败', style: TextStyle(fontSize: 10, height: 1.7, color: t.ipWarningInk)),
                        ),
                      ],
                    ]),
                  ),
                ),
                const SizedBox(height: XbTokens.ipLineGap),
                SizedBox(
                  height: MediaQuery.textScalerOf(context).scale(XbTokens.ipValueHeight),
                  child: Tooltip(message: value, child: FittedBox(fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(value, maxLines: 1, style: TextStyle(
                      fontSize: embedded ? 16 : 15,
                      fontWeight: FontWeight.w600,
                      color: t.on,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    )),
                  )),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: XbTokens.ipGap),
        Tooltip(
          message: tooltip,
          child: SizedBox(
            width: XbTokens.ipActionWidth,
            height: XbTokens.ipActionHeight,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                side: failed ? BorderSide(color: t.line) : BorderSide.none,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(XbTokens.rSm)),
              ),
              onPressed: status.loading ? null : onRefresh,
              child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (status.loading) XbSpinner(color: scheme.primary, stroke: 2)
                else const Icon(Icons.refresh, size: XbTokens.ipActionIcon),
                if (action.isNotEmpty) ...[
                  const SizedBox(width: XbTokens.ipCompactGap),
                  Text(action, style: TextStyle(fontSize: embedded ? 13 : 12)),
                ],
              ])),
            ),
          ),
        ),
      ],
    );

    if (embedded) return row;

    return Container(
      margin: const EdgeInsets.only(top: XbTokens.ipGap),
      padding: XbTokens.ipCardPadding,
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(XbTokens.rMd),
        border: Border.all(color: t.line),
        boxShadow: t.shadow1,
      ),
      child: row,
    );
  }

  /// 国家码 → 国旗 emoji（同 FlClash network_detection 实现）。
  String? _countryCodeToEmoji(String? code) {
    if (code == null || code.length != 2) return null;
    final c = code.toUpperCase();
    final first = c.codeUnitAt(0) - 0x41 + 0x1F1E6;
    final second = c.codeUnitAt(1) - 0x41 + 0x1F1E6;
    return String.fromCharCode(first) + String.fromCharCode(second);
  }

  /// 国家码 → 中文名（常见地区，其余回退国家码本身）。
  String? _countryName(String? code) {
    if (code == null || code.isEmpty) return null;
    const names = {
      'HK': '香港', 'TW': '台湾', 'MO': '澳门', 'CN': '中国',
      'JP': '日本', 'SG': '新加坡', 'KR': '韩国', 'US': '美国',
      'GB': '英国', 'DE': '德国', 'FR': '法国', 'NL': '荷兰',
      'CH': '瑞士', 'ES': '西班牙', 'CA': '加拿大', 'AU': '澳大利亚',
      'IN': '印度', 'VN': '越南', 'TH': '泰国', 'MY': '马来西亚',
      'RU': '俄罗斯', 'TR': '土耳其', 'AE': '阿联酋', 'PH': '菲律宾',
    };
    return names[code.toUpperCase()] ?? code.toUpperCase();
  }
}
