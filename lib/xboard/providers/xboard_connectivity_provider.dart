/// Xboard 网络连接状态（DD-5 单一数据源 / F23 / design 状态管理表）。
///
/// **为什么自起**（F23）：FlClash 无 Riverpod connectivity provider（其网络检测在别处），
/// Xboard 模块需独立的 connectivity 流驱动「首次离线提示页（§F）」+「离线 banner（R11.4）」。
///
/// **类型**：`StreamProvider<List<ConnectivityResult>>`，仅 `[ConnectivityResult.none]` 表示明确无网络。
///
/// **W4 范围**：建立 provider + `isOfflineProvider` 派生 + 首帧当前值。W5.4 扩展
/// lifecycle 联动（移动端后台暂停订阅）+ 与 bootstrap 异步阶段 endpoint 竞速协同。
///
/// **测试**：override 为固定值或 `fake_connectivity.dart` 的可控流，**不**裸 listen 真实硬件。
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:flutter/services.dart' show MissingPluginException;

import '../services/sentry_bootstrap.dart';

export 'package:connectivity_plus/connectivity_plus.dart'
    show ConnectivityResult;

part '../generated/providers/xboard_connectivity_provider.g.dart';

/// The shared platform boundary; tests replace it without touching host networking.
final xboardConnectivityClientProvider = Provider<Connectivity>(
  (ref) => Connectivity(),
);

/// Passive UI signal. The application observer alone owns the platform
/// subscription. Embedded pages/tests do not independently open EventChannels.
final interfaceUnavailableProvider =
    NotifierProvider<InterfaceUnavailable, bool>(InterfaceUnavailable.new);
class InterfaceUnavailable extends Notifier<bool> {
  @override
  bool build() => false;
  void set(bool absent) => state = absent;
}

/// 网络连接状态流（首帧 `checkConnectivity()` 当前值 + 后续 `onConnectivityChanged`）。
///
/// keepAlive：与 App 同寿（连接状态全局共享，避免每个 widget 各自订阅）。
@Riverpod(keepAlive: true)
Stream<List<ConnectivityResult>> xboardConnectivity(Ref ref) {
  final connectivity = ref.watch(xboardConnectivityClientProvider);
  final output = StreamController<List<ConnectivityResult>>();
  StreamSubscription<List<ConnectivityResult>>? subscription;
  Timer? retry;
  Timer? firstEvent;
  AppLifecycleListener? fallback;
  var activationRetries = 0;
  var retrySeconds = 1;

  void stopActivationWatch() {
    firstEvent?.cancel();
    fallback?.dispose();
    fallback = null;
  }

  void publish(List<ConnectivityResult> results) {
    if (!ref.mounted) return;
    _tagInterface(results);
    output.add(results);
  }

  // Keep the final subscription for late events. Recheck on resume only
  // while degraded; a late event supersedes an in-flight snapshot.
  void watchResume() {
    var checking = false;
    final owner = subscription;
    Future<void> check() async {
      if (checking) return;
      checking = true;
      try {
        final results = await connectivity.checkConnectivity();
        if (fallback != null && identical(subscription, owner)) publish(results);
      } catch (_) {
        // A failed snapshot cannot disprove the last interface.
      } finally {
        checking = false;
      }
    }

    fallback = AppLifecycleListener(onResume: check);
    unawaited(check());
  }

  Future<void> connect() async {
    // Re-read the current state after a closed stream: broadcast channels
    // don't replay events missed during the reconnect delay.
    try {
      publish(await connectivity.checkConnectivity());
    } catch (error) {
      if (!ref.mounted) return;
      SentryBootstrap.setTag('connectivity.interface', 'unknown');
      SentryBootstrap.setTag(SentryTagKeys.connectivityOnline, 'unknown');
      output.add(const []);
      if (error is MissingPluginException) return;
    }

    if (!ref.mounted) return;
    void reconnect() {
      stopActivationWatch();
      if (!ref.mounted) return;
      subscription = null;
      retry = Timer(Duration(seconds: retrySeconds), connect);
      retrySeconds = (retrySeconds * 2).clamp(1, 30);
    }

    try {
      // The Windows plugin sends a snapshot on every successful OnListen.
      // Flutter reports activation failures outside the stream (no onDone).
      if (defaultTargetPlatform == TargetPlatform.windows) {
        firstEvent = Timer(const Duration(seconds: 3), () {
          if (!ref.mounted) return;
          if (activationRetries >= 3) {
            watchResume();
            return;
          }
          activationRetries++;
          // cancel detaches the listener immediately. EventChannel sends
          // cancel before the next listen; its cleanup is not an activation ack.
          unawaited(subscription?.cancel());
          reconnect();
        });
      }
      // Keep the platform subscription independent of paused UI consumers.
      // A transient error must not discard the last confirmed interface.
      subscription = connectivity.onConnectivityChanged.listen(
        (results) {
          stopActivationWatch();
          activationRetries = 0;
          retrySeconds = 1;
          publish(results);
        },
        onError: (Object _) {},
        onDone: reconnect,
      );
    } on MissingPluginException {
      stopActivationWatch();
      return;
    } catch (_) {
      reconnect();
    }
  }

  ref.onDispose(() {
    stopActivationWatch();
    retry?.cancel();
    unawaited(subscription?.cancel());
    unawaited(output.close());
  });
  unawaited(connect());
  return output.stream;
}

void _tagInterface(List<ConnectivityResult> results) {
  final absent = results.length == 1 && results.single == ConnectivityResult.none;
  SentryBootstrap.setTag('connectivity.interface', absent ? 'none' : 'present');
  SentryBootstrap.setTag(SentryTagKeys.connectivityOnline, absent ? 'false' : 'unknown');
}

/// 仅明确的单项 `none` 视为离线。
///
/// 未就绪 / 错误时**不**判离线（保守：避免误弹离线页），返 false。
@Riverpod(keepAlive: true)
bool isOffline(Ref ref) {
  final conn = ref.watch(xboardConnectivityProvider);
  return conn.maybeWhen(
    data: (results) => results.length == 1 && results.single == ConnectivityResult.none,
    orElse: () => false,
  );
}
