import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

final expiryClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// One clock and one boundary timer for every view of the same deadline.
final subscriptionExpiryProvider = Provider.autoDispose
    .family<HomeExpiry, DateTime?>((ref, deadline) {
      final clock = ref.watch(expiryClockProvider);
      final now = clock();
      final expiry = homeExpiry(deadline, now);
      if (expiry.next case final Duration delay) {
        void refresh() {
          if (ref.mounted && clock() != now) ref.invalidateSelf();
        }

        final timer = Timer(delay, refresh);
        final lifecycle = AppLifecycleListener(onResume: refresh);
        ref.onDispose(timer.cancel);
        ref.onDispose(lifecycle.dispose);
      }
      return expiry;
    });

/// Repaint only when the label or the seven-day renewal policy changes.
typedef HomeExpiry = ({
  String label,
  String remaining,
  bool renew,
  bool expired,
  Duration? next,
});

HomeExpiry homeExpiry(DateTime? deadline, DateTime now) {
  if (deadline == null) {
    return (
      label: '长期有效',
      remaining: '长期有效',
      renew: false,
      expired: false,
      next: null,
    );
  }
  final left = deadline.difference(now);
  if (left <= Duration.zero) {
    return (
      label: '已过期',
      remaining: '已过期',
      renew: true,
      expired: true,
      next: null,
    );
  }
  const week = Duration(days: 7);
  final days = left.inDays;
  final hours = (left.inMicroseconds - 1) ~/ Duration.microsecondsPerHour + 1;
  // Days round down, hours round up. At exactly seven days the action
  // changes before the label rolls over to six.
  final next = days == 0
      ? left - Duration(hours: hours - 1)
      : days == 7 && left > week
      ? left - week
      : left - Duration(days: days) + const Duration(milliseconds: 1);
  return (
    label: days == 0 ? '$hours 小时到期' : '$days 天到期',
    remaining: days == 0 ? '剩余$hours小时' : '剩余$days天',
    renew: left <= week,
    expired: false,
    next: next,
  );
}
