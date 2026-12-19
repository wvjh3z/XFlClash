import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'auth_state_provider.dart';
import 'user_profile_provider.dart';
import 'xboard_connectivity_provider.dart';
import 'xboard_providers.dart';

const accountRefreshInterval = Duration(minutes: 30);

/// Only a successful online read in this session starts the freshness window.
final accountReceivedAtProvider = Provider<Duration?>((ref) {
  final last = ref.watch(lastAccountDisplayProvider);
  if (last == null ||
      last.revision != ref.read(authStateProvider.notifier).sessionRevision ||
      !identical(last.service, ref.watch(xboardServiceProvider))) {
    return null;
  }
  return last.receivedAt;
});

/// Watched only by a visible Home or Mine route. No background polling.
final accountAutoRefreshProvider = Provider.autoDispose<void>((ref) {
  if (!ref.watch(bootstrapReadyProvider) ||
      ref.watch(authStateProvider) != AuthState.authenticated ||
      ref.watch(interfaceUnavailableProvider)) {
    return;
  }
  final lifecycle = AppLifecycleListener(
    onStateChange: (_) => ref.invalidateSelf(),
  );
  ref.onDispose(lifecycle.dispose);
  final state = WidgetsBinding.instance.lifecycleState;
  if (state != null && state != AppLifecycleState.resumed) return;
  final stamp = ref.watch(accountReceivedAtProvider);
  if (stamp == null) return;
  final profile = ref.watch(userProfileProvider);
  if (profile.isLoading) return;
  final clock = ref.watch(accountClockProvider);
  // An error must not cause an immediate retry loop on an overdue snapshot.
  final delay = profile.hasError
      ? accountRefreshInterval
      : accountRefreshInterval - (clock() - stamp);
  final timer = Timer(delay, () {
    if (!ref.mounted ||
        ref.isPaused ||
        ref.read(accountReceivedAtProvider) != stamp ||
        ref.read(userProfileProvider).isLoading ||
        ref.read(interfaceUnavailableProvider) ||
        !ref.read(bootstrapReadyProvider) ||
        ref.read(authStateProvider) != AuthState.authenticated) {
      return;
    }
    ref.invalidate(userProfileProvider);
  });
  ref.onDispose(timer.cancel);
});

/// A manual refresh can outlive its profile read (Mine also checks updates).
/// Only its owner may release the gate, including across account changes.
final accountRefreshBusyProvider =
    NotifierProvider<AccountRefreshBusy, bool>(AccountRefreshBusy.new);

class AccountRefreshBusy extends Notifier<bool> {
  @override
  bool build() {
    ref.watch(authStateProvider);
    return false;
  }

  VoidCallback? acquire() {
    if (state) return null;
    final owner = ref;
    state = true;
    return () {
      if (owner.mounted) state = false;
    };
  }
}

/// Both account buttons share the same cooldown. Automatic reads never start it.
final accountCooldownProvider = NotifierProvider<AccountCooldown, int>(
  AccountCooldown.new,
);

class AccountCooldown extends Notifier<int> {
  Timer? _timer;

  @override
  int build() {
    ref.watch(authStateProvider);
    ref.onDispose(() => _timer?.cancel());
    return 0;
  }

  void start() {
    _timer?.cancel();
    final clock = ref.read(accountClockProvider);
    final start = clock();
    state = 60;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      state = (60 - (clock() - start).inSeconds).clamp(0, 60);
      if (state == 0) timer.cancel();
    });
  }
}
