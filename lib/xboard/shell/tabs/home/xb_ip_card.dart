/// 形态 A 出口 IP 卡（spec `xboard-form-a-ui-revamp` / W3 · 原型 `.ipcard`）。
///
/// 使用 Xboard 首页九源探测器，经 [XbNetworkAdapter] 收口。
/// 与登录无关：游客 / 未连接也显示本地直连出口 IP；已连接显示 VPN 出口 IP。
/// 标签格式「出口 IP (国家)」。点右侧刷新重新检测。
library;

import 'package:fl_clash/xboard/widgets/xb_emoji_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:fl_clash/xboard/widgets/xb_theme.dart' show XbTokens;
import 'package:fl_clash/xboard/widgets/xb_ui_kit.dart' show XbIconBadge;

import '../../adapters/xb_network_adapter.dart';

/// 出口 IP 卡。
class XbIpCard extends ConsumerWidget {
  const XbIpCard({super.key, this.embedded = false});

  /// 嵌入模式（桌面右栏「出口信息」标题卡内）：去掉自身卡片外壳，只渲染内部行。
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = XbTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    final adapter = ref.watch(xbNetworkAdapterProvider);
    final status = adapter.ipStatus(ref);

    final flag = status.hasIp
        ? _countryCodeToEmoji(status.countryCode)
        : null;
    final country = _countryName(status.countryCode);
    final baseLabel = '出口 IP${country != null ? ' ($country)' : ''}';
    final label = status.hasIp && status.loading
        ? '$baseLabel · 上次结果，复核中'
        : status.hasIp && status.failed
            ? '$baseLabel · 上次结果，复核失败'
            : baseLabel;
    final String value;
    if (status.loading && !status.hasIp) {
      value = '检测中…';
    } else if (status.hasIp) {
      value = status.ip!;
    } else {
      value = '检测失败';
    }

    final row = Row(
        children: [
          // 国旗块（有 IP 显示国旗 emoji，否则通用网络图标）。
          flag != null
              ? Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  // 不给背景方框上色（用户决策）：白色国旗在浅色填充上会糊；去掉填充与边框后
                  // 国旗 emoji 直接落在卡片上，更清晰。
                  child: XbEmojiText(flag, style: const TextStyle(fontSize: 22)),
                )
              : XbIconBadge(
                  icon: Icons.public,
                  size: 34,
                  radius: XbTokens.rSm,
                  background: t.sfc,
                  iconColor: t.onv,
                  iconSize: 19,
                ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    strutStyle: const StrutStyle(fontSize: 11.5, height: 1.5, forceStrutHeight: true),
                    style: TextStyle(fontSize: 11.5, color: t.onv)),
                const SizedBox(height: 2),
                Text(
                  value,
                  strutStyle: const StrutStyle(fontSize: 14.5, height: 1.5, forceStrutHeight: true),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    // 占位态（检测中…/检测失败）字号调小，不与真实 IP 同样醒目。
                    fontSize: status.hasIp ? 14.5 : 12.5,
                    fontWeight: FontWeight.w500,
                    color: status.hasIp ? t.on : t.onv,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          // 两种状态共用同一占位，避免换成文字按钮时撑高卡片、挤动中间的 IP。
          IndexedStack(
            alignment: Alignment.centerRight,
            index: status.loading ? 1 : 0,
            children: [
              IconButton(
                tooltip: '刷新出口 IP',
                onPressed: status.loading ? null : () => adapter.forceCheck(ref),
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.refresh, size: 20, color: scheme.primary),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: null,
                child: const Text('刷新中…'),
              ),
            ],
          ),
        ],
      );

    if (embedded) return row;

    return Container(
      margin: const EdgeInsets.only(top: 11),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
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
