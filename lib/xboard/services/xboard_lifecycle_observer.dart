/// Xboard 生命周期观察者（决策 #14 / ζ2 平台分级 / DD-19 dispose 顺序）。
///
/// **自挂**（决策 #14）：`implements WidgetsBindingObserver`，**不**复用 FlClash app_manager 的
/// observer（多 observer broadcast 互不覆盖，DD-19）；日志加 `[XboardLifecycle]` 前缀区分来源。
///
/// **ζ2 平台分级**（design 跨平台矩阵 § B）：
/// - `paused`：移动端（Android）暂停心跳等计时器；订单页自行管理前后台查单。
/// - `resumed`：各平台检查更新；Android/Windows 检查前台账号刷新；移动端重启 Timer；重选端点。
///
/// **dispose 顺序**（DD-19）：removeObserver → cancel 订阅 → cancel timer → race dispose
/// （避免 Timer 最后一拍撞 disposed 依赖）。
library;

import 'dart:io' show Platform;

import 'package:flutter/widgets.dart';

import 'endpoint_race_controller.dart';
import 'runtime_evidence.dart';

class XboardLifecycleObserver with WidgetsBindingObserver {
  XboardLifecycleObserver({
    required EndpointRaceController raceController,
    this.onPauseTimers,
    this.onResumeTimers,
    this.onForegroundRefresh,
    this.onForegroundUpdateCheck,
    this.onRecoverPending,
    bool? isMobileOverride,
    bool? isWindowsOverride,
  }) : _race = raceController,
       _isMobile = isMobileOverride ?? (Platform.isAndroid || Platform.isIOS),
       _isWindows = isWindowsOverride ?? Platform.isWindows;

  final EndpointRaceController _race;

  /// 移动端 paused 时暂停计时器的回调。
  final VoidCallback? onPauseTimers;

  /// 移动端 resumed 时重启 Timer 的回调。
  final VoidCallback? onResumeTimers;

  /// Android/Windows 回前台的业务刷新，24h 节流和登录门控由触发器负责。
  final VoidCallback? onForegroundRefresh;

  /// 各平台回前台检查更新，成功后的 24h 节流由更新服务负责，与账号刷新独立。
  final VoidCallback? onForegroundUpdateCheck;

  final VoidCallback? onRecoverPending;

  final bool _isMobile;
  final bool _isWindows;
  bool _attached = false;
  bool _foreground = false;

  /// 挂到 WidgetsBinding（bootstrap step 7）。
  void attach() {
    if (_attached) return;
    WidgetsBinding.instance.addObserver(this);
    _attached = true;
  }

  @override
  void didHaveMemoryPressure() => RuntimeEvidence.android?.memoryWarning();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    RuntimeEvidence.android?.lifecycle(state);
    _race.setPanelForeground(state == AppLifecycleState.resumed);
    switch (state) {
      case AppLifecycleState.paused:
        _foreground = false;
        if (_isMobile) {
          debugPrint('[XboardLifecycle] paused (mobile) → 暂停 Timer');
          onPauseTimers?.call();
        } else {
          debugPrint('[XboardLifecycle] paused (desktop) → Timer 保持运行');
        }
      case AppLifecycleState.resumed:
        if (!_foreground) _race.armExplicitRecovery();
        _foreground = true;
        onRecoverPending?.call();
        if (_isMobile || _isWindows) onForegroundRefresh?.call();
        if (_isMobile) {
          debugPrint('[XboardLifecycle] resumed (mobile) → 重启 Timer');
          onResumeTimers?.call();
        }
        onForegroundUpdateCheck?.call();
        // 4 平台都后台竞速（R15.C.20）。
        _race.refreshRaceInBackground();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        _foreground = false;
        break;
    }
  }

  /// DD-19 dispose 顺序：先摘 observer（停止接收事件），调用方随后 cancel timer / race dispose。
  void dispose() {
    if (_attached) {
      WidgetsBinding.instance.removeObserver(this);
      _attached = false;
    }
  }
}
