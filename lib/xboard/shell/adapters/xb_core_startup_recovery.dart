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

/// Owned by the brand shell, before bootstrap.attach starts the desktop Core.
/// A diagnostic alone is never permission to start a process.
VoidCallback? listenForWindowsCoreRecovery(WidgetRef ref, VoidCallback onFailure) {
  if (defaultTargetPlatform != TargetPlatform.windows || ref.read(initProvider)) {
    return null;
  }
  int? revision;
  var timedOut = false;
  var disposed = false;
  // AppState starts in connecting. Writing connecting again in startCore()
  // does not notify listeners, so capture the initial session on registration.
  final status = ref.listenManual(coreStatusProvider, (previous, next) {
    if (next == CoreStatus.disconnected) return;
    timedOut = false;
    revision = next == CoreStatus.connecting
        ? ref.read(authStateProvider.notifier).sessionRevision
        : null;
  }, fireImmediately: true);
  final unsubscribe = DesktopStartupObservers.listenLocally((event) {
    timedOut = event.stage == CoreStartupStage.handshake &&
        event.reason == CoreStartupReason.handshakeTimeout &&
        event.leaseAcquired && event.exitCode == null && event.peerSeenMs == null;
  });

  late final ProviderSubscription<bool> init;
  void detach() {
    unsubscribe();
    status.close();
    init.close();
  }

  Future<void> recover(int session) async {
    if (disposed ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.detached ||
        !ref.read(subscriptionCoreDisconnectedProvider) ||
        !ref.read(authStateProvider.notifier).isSessionCurrent(session) ||
        ref.read(xbCoreRestartProvider) ||
        ref.read(safeModeProvider)) {
      return;
    }
    // Never initiate an elevation request without an explicit user action.
    if (ref.read(patchClashConfigProvider).tun.enable &&
        ref.read(authorizedTunEnableProvider) != TunAuthorizationState.authorized) {
      onFailure();
      return;
    }
    final applied = await ref.read(xbCoreRestartProvider.notifier).restart(session);
    if (!disposed && applied == false &&
        ref.read(authStateProvider.notifier).isSessionCurrent(session) &&
        ref.read(coreStatusProvider) != CoreStatus.connecting) {
      onFailure();
    }
  }

  init = ref.listenManual(initProvider, (_, ready) {
    if (!ready) return;
    // Disarm before retrying. Neither a second timeout nor a manual restart
    // can start a loop. Leave the provider notification before writing state.
    detach();
    final session = revision;
    if (timedOut && session != null) {
      scheduleMicrotask(() => unawaited(recover(session)));
    }
  });
  return () {
    disposed = true;
    detach();
  };
}
