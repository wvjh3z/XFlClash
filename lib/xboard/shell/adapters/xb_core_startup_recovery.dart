import 'dart:async';

import 'package:fl_clash/core/desktop/startup_diagnostic.dart';
import 'package:fl_clash/enum/enum.dart' show CoreStatus, TunAuthorizationState;
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/auth_state_provider.dart';
import '../../providers/xboard_providers.dart';
import '../../services/desktop_startup_observers.dart';
import 'xb_nodes_adapter.dart';

final windowsCoreFileProbeProvider = Provider<Future<CoreExecutableObservation> Function()>(
  (_) => observeCoreExecutable,
);

/// Never turn a configuration failure, a stale check or an inaccessible path
/// into a missing-file diagnosis.
Future<bool?> windowsCoreMissingAfterRestart(WidgetRef ref, int session) async {
  bool current() => ref.context.mounted &&
      ref.read(authStateProvider.notifier).isSessionCurrent(session) &&
      !ref.read(xbCoreRestartProvider);
  if (!current()) return null;
  final state = ref.read(coreStatusProvider);
  if (state == CoreStatus.connecting) return null;
  if (defaultTargetPlatform != TargetPlatform.windows || state != CoreStatus.disconnected) return false;
  final observed = await ref.read(windowsCoreFileProbeProvider)();
  if (!current() || ref.read(coreStatusProvider) != state) return null;
  return observed == CoreExecutableObservation.notFound;
}

/// Owned by the brand shell, before bootstrap.attach starts the desktop Core.
/// A diagnostic alone is never permission to start a process.
VoidCallback? listenForWindowsCoreRecovery(
  WidgetRef ref,
  VoidCallback onFailure, {
  required VoidCallback onMissing,
}) {
  if (defaultTargetPlatform != TargetPlatform.windows || ref.read(initProvider)) {
    return null;
  }
  int? revision;
  Completer<WindowsRecoveryOutcome>? pending;
  var checkExecutable = false;
  var disposed = false;
  void supersede() {
    pending?.complete(WindowsRecoveryOutcome.superseded);
    pending = null;
    checkExecutable = false;
  }
  // AppState starts in connecting. Writing connecting again in startCore()
  // does not notify listeners, so capture the initial session on registration.
  final status = ref.listenManual(coreStatusProvider, (previous, next) {
    if (next == CoreStatus.disconnected) return;
    supersede();
    revision = next == CoreStatus.connecting
        ? ref.read(authStateProvider.notifier).sessionRevision
        : null;
  }, fireImmediately: true);
  final unsubscribe = DesktopStartupObservers.listenLocally((event) {
    supersede();
    checkExecutable = event.stage == CoreStartupStage.startProcess &&
        (event.reason == CoreStartupReason.helperStartFailed ||
            (event.reason == CoreStartupReason.processCreationFailed && event.osError == 2));
    if (event.stage == CoreStartupStage.handshake &&
        event.reason == CoreStartupReason.handshakeTimeout &&
        event.leaseAcquired && event.exitCode == null && event.peerSeenMs == null) {
      final result = pending = Completer<WindowsRecoveryOutcome>();
      DesktopStartupObservers.recovery[event] = result.future;
    }
  });

  late final ProviderSubscription<bool> init;
  void detach() {
    unsubscribe();
    status.close();
    init.close();
  }

  Future<WindowsRecoveryOutcome> recover(int session) async {
    if (disposed ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.detached ||
        !ref.read(authStateProvider.notifier).isSessionCurrent(session) ||
        ref.read(xbCoreRestartProvider)) {
      return WindowsRecoveryOutcome.superseded;
    }
    if (!ref.read(subscriptionCoreDisconnectedProvider)) {
      return ref.read(coreStatusProvider) == CoreStatus.connected
          ? WindowsRecoveryOutcome.alreadyConnected
          : WindowsRecoveryOutcome.superseded;
    }
    if (ref.read(safeModeProvider)) return WindowsRecoveryOutcome.safeMode;
    // Never initiate an elevation request without an explicit user action.
    if (ref.read(patchClashConfigProvider).tun.enable &&
        ref.read(authorizedTunEnableProvider) != TunAuthorizationState.authorized) {
      onFailure();
      return WindowsRecoveryOutcome.authorizationRequired;
    }
    final applied = await ref.read(xbCoreRestartProvider.notifier).restart(session);
    if (disposed || applied == null || !ref.read(authStateProvider.notifier).isSessionCurrent(session)) {
      return WindowsRecoveryOutcome.superseded;
    }
    if (applied) return WindowsRecoveryOutcome.recovered;
    final missing = await windowsCoreMissingAfterRestart(ref, session);
    if (disposed || missing == null) return WindowsRecoveryOutcome.superseded;
    if (missing) {
      onMissing();
      return WindowsRecoveryOutcome.restartFailed;
    }
    final state = ref.read(coreStatusProvider);
    if (state == CoreStatus.connecting) return WindowsRecoveryOutcome.superseded;
    onFailure();
    return state == CoreStatus.connected
        ? WindowsRecoveryOutcome.configurationFailed
        : WindowsRecoveryOutcome.restartFailed;
  }

  Future<void> warnIfMissing() async {
    if (disposed) return;
    final observation = await ref.read(windowsCoreFileProbeProvider)();
    if (disposed || observation != CoreExecutableObservation.notFound) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.detached &&
        ref.read(coreStatusProvider) == CoreStatus.disconnected && !ref.read(xbCoreRestartProvider)) {
      onMissing();
    }
  }

  init = ref.listenManual(initProvider, (_, ready) {
    if (!ready) return;
    // Disarm before retrying. Neither a second timeout nor a manual restart
    // can start a loop. Leave the provider notification before writing state.
    detach();
    final session = revision;
    final result = pending;
    pending = null;
    if (checkExecutable) scheduleMicrotask(warnIfMissing);
    if (result != null) {
      scheduleMicrotask(() async {
        try {
          result.complete(session == null ? WindowsRecoveryOutcome.superseded : await recover(session));
        } catch (_) {
          result.complete(WindowsRecoveryOutcome.restartFailed);
        }
      });
    }
  });
  return () {
    disposed = true;
    supersede();
    detach();
  };
}
