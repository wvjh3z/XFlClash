import 'package:fl_clash/enum/enum.dart' show CoreStatus;
import 'package:fl_clash/providers/providers.dart'
    show coreStatusProvider, currentProfileIdProvider, setupActionProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/auth_state_provider.dart';
import '../providers/subscription_expiry.dart';
import '../providers/user_profile_provider.dart';
import '../providers/xboard_providers.dart';
import 'xboard_subscription_service.dart' show LoginProfileKind;

/// Shared by the home preflight and the last check before starting a listener.
/// A cold start applies its profile in parallel with the listener; a normal
/// start must also prove the selected inputs have already been applied.
Future<bool> confirmProfileStart(
  ProviderContainer container,
  int id, {
  required bool initializing,
}) async {
  try {
    final auth = container.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final owner = auth.displayCacheOwner;
    bool current() {
      if (!auth.isSessionCurrent(revision) ||
          !identical(container.read(authStateProvider.notifier), auth) ||
          container.read(currentProfileIdProvider) != id ||
          (!initializing && container.read(coreStatusProvider) != CoreStatus.connected)) {
        return false;
      }
      final known = container.read(knownNodeSubscriptionProvider);
      return known.denial == null &&
          known.deadline?.isAfter(container.read(expiryClockProvider)()) != false;
    }
    if (owner == null || !current()) return false;
    final service = container.read(subscriptionServiceProvider);
    final kind = await service.loginProfileKind(revision, id, owner);
    if (kind == LoginProfileKind.unconfirmed || !current()) return false;
    if (!initializing &&
        !await container.read(setupActionProvider.notifier).profileApplied(id)) {
      return false;
    }
    return current() && identical(container.read(subscriptionServiceProvider), service);
  } catch (_) {
    // Unknown identity, unavailable storage and disposed scopes cannot approve a start.
    return false;
  }
}
