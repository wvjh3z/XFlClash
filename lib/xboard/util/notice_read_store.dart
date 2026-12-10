/// 公告已读状态本地存储（做法二「已读映射表」，用户 2026-06-28 决策）。
///
/// **背景**：Xboard 公告是全局广播，**后端无每用户已读态** → 已读必须客户端本地记。
///
/// **数据结构**：`{公告id: 该 id 已读时的 updatedAt}`（JSON 存 SharedPreferences）。
/// key 绑 userIdHash（同 subscription_cache），换账号天然隔离。
///
/// **未读判定**（[noticeUnread]）：某条公告满足下列任一即"未读/新"——
///   ① id 不在表里（全新公告，含被 backdate 的）；
///   ② updatedAt > 表里记录（老公告被编辑过，内容更新）。
/// 徽标显示 = 拉回的 ≤5 条里任意一条未读（[anyUnread]）。
///
/// **标记已读**（[markRead]）：合并实际打开的公告版本；兼容既有已读映射。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/xb_notice.dart';

/// 缓存 key 前缀（v1）。完整 key = `<前缀><userIdHash>`。
const String kNoticeReadPrefix = 'xb_notice_read_v1_';

/// 纯函数：单条公告是否未读（id 不在 seen 表 / updatedAt 比记录新）。可单测。
bool noticeUnread(XbNotice n, Map<int, int> seen) {
  final seenUpdatedAt = seen[n.id];
  return seenUpdatedAt == null || n.updatedAt > seenUpdatedAt;
}

/// 纯函数：列表里是否存在未读（徽标显示条件）。可单测。
bool anyUnread(List<XbNotice> notices, Map<int, int> seen) =>
    notices.any((n) => noticeUnread(n, seen));

/// 公告已读状态读写（注入 SharedPreferences 便于测试）。
class NoticeReadStore {
  NoticeReadStore({SharedPreferences? prefs}) : _injected = prefs;

  final SharedPreferences? _injected;

  Future<SharedPreferences> get _prefs async =>
      _injected ?? await SharedPreferences.getInstance();

  static String keyFor(String userIdHash) => '$kNoticeReadPrefix$userIdHash';

  /// 读已读映射表（损坏 JSON → 当空表，不抛）。
  Future<Map<int, int>> load(String userIdHash) async {
    final prefs = await _prefs;
    return _decode(prefs.getString(keyFor(userIdHash)));
  }

  Map<int,int> _decode(String? raw) {
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) =>
          MapEntry(int.parse(k), (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  Future<({String owner, List<XbNotice> notices})?> loadSnapshot(String key) async {
    try {
      final raw = (await _prefs).getString('xb_notice_body_v1_$key');
      if (raw == null) return null;
      final data = jsonDecode(raw) as Map;
      return (owner: data['owner'] as String, notices: [for (final n in data['rows'] as List)
        XbNotice(id: n[0], title: n[1], content: n[2],
            createdAt: DateTime.fromMillisecondsSinceEpoch(n[3]), updatedAt: n[4])]);
    } catch (_) { return null; }
  }

  Future<void> saveSnapshot(String key, List<XbNotice> notices, String owner) async {
    try {
      final prefs = await _prefs;
      final raw = jsonEncode({'owner': owner, 'rows': [for (final n in notices)
        [n.id, n.title, n.content, n.createdAt.millisecondsSinceEpoch, n.updatedAt]]});
      final path = 'xb_notice_body_v1_$key';
      if (notices.isEmpty || utf8.encode(raw).length > 512 * 1024) {
        await prefs.remove(path);
      } else {
        await prefs.setString(path, raw);
      }
    } catch (_) { /* A cache write is not required to display live data. */ }
  }

  /// 是否存在未读（拉回列表 vs 本地已读表）。永不抛。
  Future<bool> hasUnread(
    List<XbNotice> notices, {
    required String userIdHash,
  }) async {
    if (notices.isEmpty) return false;
    final seen = await load(userIdHash);
    return anyUnread(notices, seen);
  }

  Future<Set<int>> unreadIds(List<XbNotice> notices, {required String userIdHash}) async {
    final seen = await load(userIdHash);
    return {for (final notice in notices) if (noticeUnread(notice, seen)) notice.id};
  }

  /// Read and update the SharedPreferences cache without an intervening await.
  /// Keep recently read entries bounded; older callbacks never lower a version.
  Future<void> markRead(
    List<XbNotice> notices, {
    required String userIdHash,
  }) async {
    try {
      final prefs = await _prefs;
      final seen = _decode(prefs.getString(keyFor(userIdHash)));
      for (final n in notices) {
        final previous = seen.remove(n.id);
        seen[n.id] = previous != null && previous > n.updatedAt ? previous : n.updatedAt;
      }
      while (seen.length > 128) { seen.remove(seen.keys.first); }
      final map = seen.map((id, version) => MapEntry(id.toString(), version));
      await prefs.setString(keyFor(userIdHash), jsonEncode(map));
    } catch (_) {
      // 写失败不影响运行（下次仍提示，可接受）。
    }
  }
}
