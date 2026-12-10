/// 公告 provider（form-a 首页公告）。
///
/// **gate**：仅 bootstrapReady + 已登录才拉（公告是 Xboard 已登录接口）；游客/未就绪 → 空态。
/// 失败走 AsyncError，只有成功的空列表表示无公告。
/// **已读判定**：拉回列表 vs 本地已读表（[NoticeReadStore]）→ `hasUnread` 驱动首页徽标。
library;

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/xb_notice.dart';
import 'display_snapshot.dart';
import '../models/xb_result.dart';
import '../util/notice_read_store.dart';
import 'auth_state_provider.dart';
import 'xboard_providers.dart';

/// 公告状态：列表 + 是否有未读 + 当前 userIdHash（供"打开即已读"标记用，免二次取 hash）。
class XbNoticeState {
  const XbNoticeState({
    required this.notices,
    required this.hasUnread,
    required this.userIdHash,
  });

  final List<XbNotice> notices;
  final bool hasUnread;
  final String userIdHash;

  static const empty = XbNoticeState(
    notices: <XbNotice>[],
    hasUnread: false,
    userIdHash: 'anon',
  );
}

/// 已读状态存储（单例，注入便于测试）。
final noticeReadStoreProvider = Provider<NoticeReadStore>(
  (_) => NoticeReadStore(),
);

/// Both layouts read the same feed; an auth/service reload while the home tab
/// is hidden must wait for a visible reader before it sends a request.
class NoticeReadGate extends ChangeNotifier {
  final _readers = <Object>{};
  bool _disposed = false;
  void setVisible(Object reader, bool visible) {
    // The container may be torn down before its last reader unmounts.
    if (_disposed) return;
    if (visible ? _readers.add(reader) : _readers.remove(reader)) notifyListeners();
  }
  @override
  void dispose() {
    _disposed = true;
    _readers.clear();
    super.dispose();
  }
  bool get visible => _readers.isNotEmpty;
  Future<void> wait(Ref ref) async {
    if (visible) return;
    final ready = Completer<void>();
    void wake() { if (visible && !ready.isCompleted) ready.complete(); }
    addListener(wake);
    ref.onDispose(() { removeListener(wake); if (!ready.isCompleted) ready.complete(); });
    await ready.future;
    removeListener(wake);
  }
}
final noticeReadGateProvider = Provider<NoticeReadGate>((ref) {
  final gate = NoticeReadGate();
  ref.onDispose(gate.dispose);
  return gate;
});

/// Disk data may be displayed while the independent live request is pending.
final noticeDiskSnapshotProvider = FutureProvider.autoDispose<XbNoticeState?>((ref) async {
  if (ref.watch(authStateProvider) != AuthState.authenticated || !ref.watch(bootstrapReadyProvider)) return null;
  final key = ref.watch(displaySnapshotKeyProvider);
  if (key == null) return null;
  final store = ref.watch(noticeReadStoreProvider);
  final snapshot = await store.loadSnapshot(key);
  if (snapshot == null || !ref.mounted) return null;
  return XbNoticeState(notices: snapshot.notices, userIdHash: snapshot.owner,
      hasUnread: await store.hasUnread(snapshot.notices, userIdHash: snapshot.owner));
});

/// 首次读取以及显式刷新；首页保活时由徽标处理可见性及恢复。
final noticeStateProvider = FutureProvider.autoDispose<XbNoticeState>((
  ref,
) async {
  // gate：未就绪 / 游客 → 空态（公告是已登录接口，游客无公告）。
  final ready = ref.watch(bootstrapReadyProvider);
  final authed = ref.watch(authStateProvider) == AuthState.authenticated;
  if (!ready || !authed) return XbNoticeState.empty;

  final service = ref.watch(xboardServiceProvider);
  final store = ref.watch(noticeReadStoreProvider);
  final key = ref.watch(displaySnapshotKeyProvider);
  final gate = ref.watch(noticeReadGateProvider);
  while (!gate.visible && ref.mounted) { await gate.wait(ref); }
  if (!ref.mounted) return XbNoticeState.empty;
  final result = await service.getNotices();
  final notices = switch (result) {
    XbSuccess(:final data) => data,
    XbFailure(:final error) => throw error,
  };

  if (!ref.mounted) return XbNoticeState.empty;

  if (notices.isEmpty) {
    if (key != null) await store.saveSnapshot(key, const [], 'anon');
    return XbNoticeState.empty;
  }
  final hash = await service.currentUserIdHash();
  if (!ref.mounted) return XbNoticeState.empty;
  if (key != null) await store.saveSnapshot(key, notices, hash);
  final hasUnread = await store.hasUnread(notices, userIdHash: hash);
  return XbNoticeState(
    notices: notices,
    hasUnread: hasUnread,
    userIdHash: hash,
  );
}, retry: (retryCount, error) => null);
