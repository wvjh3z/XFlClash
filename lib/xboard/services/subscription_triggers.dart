/// R4.6 step2b 订阅刷新触发统一入口（T1-T4 + onResume + 账号信息刷新）。
///
/// **为什么收口在一处**：订阅 YAML 刷新（`subscriptionServiceProvider.sync`）与账号信息刷新
/// （invalidate `userProfileProvider`）是两条独立链路，但触发时机几乎重合（登录/购买/手动/onResume）。
/// 各调用点（login/order/account card/lifecycle）只调本类语义方法，不各自拼装两条链路 + gate。
///
/// **gate（永不在未就绪时调反腐层）**：所有方法先查 `bootstrapReadyProvider`（SDK 已 init）+
/// `authStateProvider == authenticated`（F14：游客不触发，避免 R10 误弹）。不满足 → no-op。
///
/// **fire-and-forget**（Property 1）：订阅 sync 是后台静默（§A），调用点不 await、不阻塞 UI；
/// sync 自身 single-flight + force 队列 + 永不抛。账号刷新走 `ref.invalidate`（同步触发重拉）。
///
/// **24h 节流**（onResume 专用，θ-7 单调时钟 `Stopwatch` 防改钟）：onResume 高频（每次切前台），
/// 节流避免频繁拉订阅打爆后端；登录/购买/手动是「数据已变」语义，不节流。
library;

import 'package:fl_clash/common/boot_guard.dart' show bootGuard;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../providers/auth_state_provider.dart';
import '../providers/account_refresh.dart';
import '../providers/network_recovery_provider.dart';
import '../providers/xboard_connectivity_provider.dart';
import 'dart:async';
import '../providers/user_profile_provider.dart';
import '../sdk/xboard_service.dart';
import '../providers/xboard_providers.dart';

/// onResume 订阅刷新节流窗口（24h，用户 2026-06-02 决策）。
const Duration kSubscriptionResumeThrottle = Duration(hours: 24);

// BootGuard evaluates once before the root container is created.
final subscriptionBootDegradedProvider = Provider<bool>(
  (_) => bootGuard.decision.isDegraded,
);

class SubscriptionTriggers {
  SubscriptionTriggers._();

  static void onVerifiedNetwork(ProviderContainer container) {
    if (!_readyContainer(container)) return;
    final rev = container.read(authStateProvider.notifier).sessionRevision;
    if (_deferred == (container, rev)) {
      _deferred = null;
      onAuthenticated(container);
      return;
    }
    unawaited(container.read(subscriptionServiceProvider)
        .recoverNetwork(container.read(networkRecoveryProvider)));
  }
  static (ProviderContainer, int)? _deferred;
  static Object? _resumeOwner;

  /// onResume 节流单调时钟（θ-7：距上次 resume 触发 ≥24h 才真拉；防改系统时间绕过）。
  /// null = 从未刷新过（首次 onResume 直接放行）。
  static Stopwatch? _resumeThrottle;
  static Stopwatch Function() _createResumeStopwatch = Stopwatch.new;

  /// 注入单调计时器以覆盖 24h 临界点；生产仍使用真实 Stopwatch。
  @visibleForTesting
  static void debugSetResumeStopwatchFactory(Stopwatch Function()? factory) {
    resetResumeThrottle();
    _createResumeStopwatch = factory ?? Stopwatch.new;
  }

  // ───────── 核心实现（参数化 gate 输入 + 两个动作闭包，兼容 WidgetRef 与 ProviderContainer）─────────
  //
  // WidgetRef（UI：账号卡刷新/下拉/订单页）与 ProviderContainer（xboard_module：T1/T2/onResume
  // 始终存活接线）无共同父类型 → 不传 ref，只传它读出来的 gate 状态 + 两个动作闭包，彻底解耦。

  static void _coreOnAuthenticated({
    required bool ready,
    required void Function() fireSync,
    required void Function() refreshAccount,
  }) {
    if (!ready) return;
    fireSync();
    refreshAccount();
  }

  // ───────── UI 入口（WidgetRef）：T3 订单完成 / T4 手动刷新 ─────────

  static bool _readyRef(WidgetRef ref) =>
      ref.read(bootstrapReadyProvider) &&
      ref.read(authStateProvider) == AuthState.authenticated;

  static void _fireSyncRef(WidgetRef ref, {required bool afterPayment}) {
    try {
      final service = ref.read(subscriptionServiceProvider);
      unawaited(afterPayment ? service.syncAfterPayment() : service.sync(force: true));
    } catch (_) {
      // provider 未就绪（tokenStorage 未注入等）→ 静默（Property 1）。
    }
  }

  /// T3 订单完成（终态 completed/discounted）：到账后重新拉取订阅 + 刷新账号信息。
  static void onOrderCompleted(WidgetRef ref) => _coreOnAuthenticated(
    ready: _readyRef(ref),
    fireSync: () => _fireSyncRef(ref, afterPayment: true),
    refreshAccount: () => ref.invalidate(userProfileProvider),
  );

  /// T4 用户主动刷新（账号卡刷新按钮 / 下拉）：force 同步订阅 + 刷新账号信息。
  static void onManualRefresh(WidgetRef ref) => _coreOnAuthenticated(
    ready: _readyRef(ref),
    fireSync: () => _fireSyncRef(ref, afterPayment: false),
    refreshAccount: () => ref.invalidate(userProfileProvider),
  );

  // ───────── 始终存活入口（ProviderContainer）：T1 登录 / T2 冷启动 / onResume ─────────
  // 由 xboard_module 接线（listen authState + lifecycle observer），不依赖任何 UI 页面构建。

  static bool _readyContainer(ProviderContainer c) =>
      c.read(bootstrapReadyProvider) &&
      c.read(authStateProvider) == AuthState.authenticated;

  static void _fireSyncContainer(ProviderContainer c, {required bool force}) {
    // Cold restore must not reselect a cleared profile or apply one after
    // BootGuard deliberately skipped automatic setup.
    final auth = c.read(authStateProvider.notifier);
    if (c.read(subscriptionBootDegradedProvider) &&
        auth.interactiveSessionRevision != auth.sessionRevision) {
      return;
    }
    try {
      final sync = c.read(subscriptionServiceProvider).sync(force: force);
      // Only T1/T2 force this container entry. Sync first checks ownership
      // asynchronously; close the window even if startup never needs a URL.
      if (force) {
        final service = c.read(xboardServiceProvider);
        if (service is XboardDisplayReads) {
          final close = (service as XboardDisplayReads).beginLoginRead();
          unawaited(sync.whenComplete(close));
        }
      }
    } catch (_) {
      // provider 未就绪（tokenStorage 未注入等）→ 静默（Property 1）。
    }
  }

  /// T1 登录成功 / T2 已登录冷启动：force 同步订阅 + 刷新账号信息。
  static void onAuthenticated(ProviderContainer container) {
    if (_readyContainer(container) && container.read(interfaceUnavailableProvider)) {
      _deferred = (container, container.read(authStateProvider.notifier).sessionRevision);
      return;
    }
    _coreOnAuthenticated(
        ready: _readyContainer(container),
        fireSync: () => _fireSyncContainer(container, force: true),
        refreshAccount: () => container.invalidate(userProfileProvider),
      );
  }

  /// 前台订阅同步仍按 24 小时节流；资料复用在途请求和半小时内的成功结果。
  static void onResume(ProviderContainer container) {
    if (!_readyContainer(container) || container.read(interfaceUnavailableProvider) || _resumeOwner != null ||
        (_resumeThrottle?.elapsed ?? kSubscriptionResumeThrottle) < kSubscriptionResumeThrottle) {
      return;
    }
    final owner = _resumeOwner = Object();
    final revision = container.read(authStateProvider.notifier).sessionRevision;
    _fireSyncContainer(container, force: false);
    final profile = container.read(userProfileProvider);
    final stamp = container.read(accountReceivedAtProvider);
    if (!profile.isLoading && (profile.hasError || stamp == null ||
        container.read(accountClockProvider)() - stamp >= accountRefreshInterval)) {
      container.invalidate(userProfileProvider);
    }
    unawaited(container.read(userProfileProvider.future).then<void>((_) {
      if (identical(owner, _resumeOwner) && _readyContainer(container) &&
          container.read(authStateProvider.notifier).sessionRevision == revision) {
        _resumeThrottle = _createResumeStopwatch()..start();
      }
    }, onError: (Object _, StackTrace _) {}).whenComplete(() {
      if (identical(owner, _resumeOwner)) _resumeOwner = null;
    }));
  }

  /// 重置 onResume 节流时钟（退出登录调，避免下个账号被上个账号的节流窗口挡住；测试 teardown 同用）。
  static void resetResumeThrottle() {
    _resumeOwner = null;
    _deferred = null;
    _resumeThrottle = null;
  }
}
