/// 首页延迟独立状态（spec `xboard-form-a-ui-revamp` / W3.2）。
///
/// **为什么独立**：首页速度卡的延迟**不读节点列表的全局延迟表**（`delayProvider`，那是节点页
/// 各节点各 testUrl 的历史值，口径/时机不一致）。首页延迟只反映「连接时 / 已连接切换节点时」
/// 由 `measureCurrentNodeBest`（3 次取最低）现测的结果，独立持有，互不干扰。
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_clash/providers/providers.dart';
import 'auth_state_provider.dart';
import 'network_recovery_provider.dart';
import 'subscription_sync_status.dart';
import 'package:fl_clash/enum/enum.dart' show CoreStatus;

/// A pending refresh may replace the selected route. Let the visible home
/// fill a missing sample once, after the last queued read finishes.
final homeSampleReadyProvider = Provider<bool>((ref) {
  final phase = ref.watch(nodeReadPhaseProvider);
  return phase != NodeReadPhase.loading &&
      phase != NodeReadPhase.refreshQueued &&
      ref.watch(coreStatusProvider) == CoreStatus.connected;
});

/// 首页延迟状态。
class HomeLatencyState {
  const HomeLatencyState({this.ms, this.measuring = false, this.attempted = false});
  final bool attempted;

  /// 最近一次测得的延迟（ms，>0 有效）；null = 尚未测 / 测速失败。
  final int? ms;

  /// 是否正在测速（连接/切换后触发，UI 可显示「测速中」）。
  final bool measuring;

  HomeLatencyState copyWith({int? ms, bool? measuring, bool clearMs = false}) =>
      HomeLatencyState(
        ms: clearMs ? null : (ms ?? this.ms),
        measuring: measuring ?? this.measuring,
        attempted: attempted,
      );
}

/// 首页延迟 Notifier：测速开始/结束驱动速度卡显示。
class HomeLatencyNotifier extends Notifier<HomeLatencyState> {
  int _generation = 0;
  ProviderSubscription<String?>? _selection;

  @override
  HomeLatencyState build() {
    ref.onDispose(() {
      _generation++;
      _selection = null;
    });
    ref.listen(isStartProvider, (_, _) => reset());
    ref.listen(verifiedRouteEpochProvider, (_, _) => reset());
    ref.listen(coreStatusProvider, (_, next) {
      if (next != CoreStatus.connected) reset();
    });
    ref.listen(homeSampleReadyProvider, (_, ready) {
      if (!ready && state.measuring) reset();
    });
    ref.listen(suspendProvider, (_, _) => reset());
    ref.listen(authStateProvider, (_, _) => reset());
    ref.listen(currentProfileIdProvider, (_, _) => reset());
    ref.listen(
      patchClashConfigProvider.select((s) => s.mode),
      (_, _) => reset(),
    );
    return const HomeLatencyState();
  }

  bool isCurrent(int generation) {
    if (!ref.mounted || generation != _generation) return false;
    // Flush a pending route invalidation before accepting a fast Core reply.
    _selection?.read();
    return generation == _generation;
  }

  void finish(int generation, int? ms) {
    if (isCurrent(generation)) setResult(ms);
  }

  /// 开始测速：置 measuring=true（保留上次 ms，避免闪烁；UI 可据 measuring 显示转圈）。
  int startMeasuring({Provider<String?>? route, String? explicitNode}) {
    // The optimistic selection can roll back after all three rounds finish.
    // A failed attempt also belongs to this selection: don't retry it on
    // rebuild, but let the restored node get a fresh sample after rollback.
    final current = route == null ? null : ref.read(route);
    // Reading the route may have invalidated the previous sample. Flush that
    // rebuild before installing the next listener.
    final previousMs = state.ms;
    if (route != null) {
      _releaseSelection();
      var pending = explicitNode != null && explicitNode.isNotEmpty && explicitNode != current;
      _selection = ref.listen(route, (previous, next) {
        if (previous == next) return;
        if (pending && next == explicitNode) {
          pending = false; // Our own delayed optimistic write, not a rollback.
          return;
        }
        // A paused route can flush as Home first watches us during build.
        // Invalidation retires the ticket synchronously via onDispose and
        // lets Riverpod rebuild the empty state without a widget-time write.
        ref.invalidateSelf();
      });
    }
    state = HomeLatencyState(ms: previousMs, measuring: true, attempted: true);
    return ++_generation;
  }

  /// 测速结束：写入结果（[ms] 为 null/<=0 表示失败 → 清空显示）。
  void setResult(int? ms) {
    _generation++;
    state = (ms != null && ms > 0)
        ? HomeLatencyState(ms: ms, attempted: true)
        : const HomeLatencyState(attempted: true);
  }

  /// 重置（如断开连接 / 退登）。
  void reset() {
    _generation++;
    _releaseSelection();
    state = const HomeLatencyState();
  }

  void _releaseSelection() {
    _selection?.close();
    _selection = null;
  }
}

/// 首页延迟 provider。
final homeLatencyProvider =
    NotifierProvider<HomeLatencyNotifier, HomeLatencyState>(
      HomeLatencyNotifier.new,
    );
