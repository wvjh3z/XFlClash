import 'dart:async';

import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/xboard/providers/auth_state_provider.dart';
import 'package:fl_clash/xboard/providers/subscription_sync_status.dart';
import 'package:fl_clash/xboard/providers/user_profile_provider.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart';
import 'package:fl_clash/xboard/services/profile_start_guard.dart';
import 'package:fl_clash/xboard/services/xboard_subscription_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Sync extends Mock implements XboardSubscriptionService {}

void main() {
  for (final denial in [
    null,
    XbSyncOutcome.subscriptionExpired,
    XbSyncOutcome.trafficExhausted,
    XbSyncOutcome.noSubscription,
    XbSyncOutcome.authExpired,
  ]) {
    test('cold start observes existing subscription evidence only: $denial', () async {
      final sync = _Sync();
      var fetches = 0;
      final c = ProviderContainer(overrides: [
        subscriptionServiceProvider.overrideWithValue(sync),
        currentProfileIdProvider.overrideWithBuild((_, _) => 7),
        userProfileProvider.overrideWith((_) {
          fetches++;
          fail('unexpected network read');
        }),
      ]);
      addTearDown(c.dispose);
      c.listen(currentProfileIdProvider, (_, _) {});
      final auth = c.read(authStateProvider.notifier);
      expect(await auth.completeAuthentication(token: 'fixture'), isTrue);
      final pending = Completer<LoginProfileKind>();
      when(() => sync.loginProfileKind(any(), 7, any()))
          .thenAnswer((_) => pending.future);
      final check = confirmProfileStart(c, 7, initializing: true);
      if (denial != null) {
        c.read(subscriptionSyncStatusProvider.notifier).publish(denial, auth.sessionRevision);
      }
      pending.complete(LoginProfileKind.subscription);
      expect(await check, denial == null);
      // Riverpod may install a weak listener without running the reader.
      expect(fetches, 0);
    });
  }
}
