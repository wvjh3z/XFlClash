import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/xboard_providers.dart' show xboardDatabaseProvider;
import 'xboard_config.dart';

// Mihomo filters the subscription's static nodes without reordering them.
const xbGlobalExclude =
    r'(?i)^(?:\s*|DIRECT|REJECT|REJECT-DROP|PASS|PASS-RULE|COMPATIBLE|GLOBAL)$'
    r'|https?://|基本信息|基本資訊|订阅|訂閱|官网|官網|公告|套餐|网址|網址|域名|客服|频道|頻道|群组|群組'
    r'|到期|过期|過期|有效期|有效至|续费|續費|重置|重設|剩余|剩餘|剩下|已用|已使用|余额|餘額|可用额度|可用額度'
    r'|总流量|總流量|流量包|流量用量|流量\s*[:：\d]|流量\s*(已)?(耗尽|耗盡|用尽|用盡|用完|不足|超限)'
    r'|本月可用\s*[:：\d]|下次更新|(距离|距離|还有|還有|还剩|還剩).{0,16}(更新|刷新|天|日|小时|小時)'
    r'|\d+(\.\d+)?\s*[KMGT]i?B?\s*([/|｜／]|of)\s*\d'
    r'|(telegram|\btg\b)\s*[:：@]|t\.me/|notice|subscription|quota|remaining|my\s+plan\b'
    r'|expir|reset|(traffic|data)\s+(left|available|exhausted|used)\b|(traffic|balance|used)\s*[:：\d]'
    r'|\d+\s*(days?|hours?)\s+left';

// The selector round-trips its icon to Group. Identify our own empty
// fallback without guessing from a user's hidden, REJECT-only selector.
final xbGlobalIcon =
    'data:image/svg+xml;name=xb-global-v1;base64,${base64Encode(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="#64748b" stroke-width="1.6">'
    '<circle cx="12" cy="12" r="10"/><ellipse cx="12" cy="12" rx="4" ry="10"/><path d="M2 12h20"/></svg>'))}';

final _global = {
  'name': 'GLOBAL',
  'type': 'select',
  'hidden': true,
  'icon': xbGlobalIcon,
  'exclude-type':
      'Direct|Reject|RejectDrop|Pass|PassRule|Compatible|Dns|Rematch',
  'exclude-filter': xbGlobalExclude,
  'empty-fallback': 'REJECT',
};

Future<Map<String, dynamic>?> xbGlobalProfile(
  ProviderContainer container,
  int id,
) async {
  final brand = XboardConfig.current;
  final index = await container.read(xboardDatabaseProvider).allRows();
  final managed = index.any(
    (row) => row.profileId == id && row.flavorId == brand.flavorId,
  );
  return managed ? _global : null;
}
