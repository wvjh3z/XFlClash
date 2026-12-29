import 'dart:async';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/sentry_bootstrap.dart';
import '../services/windows_commit.dart';

final windowsPressureProvider =
    NotifierProvider.autoDispose<WindowsPressureMonitor, bool>(
      WindowsPressureMonitor.new,
    );
final windowsCommitReaderProvider = Provider<CommitSample? Function()?>(
  (ref) => Platform.isWindows ? WindowsCommitReader.read : null,
);

int trimWindowsImageCache(ImageCache cache) {
  final bytes = cache.currentSizeBytes;
  cache.clear();
  return bytes;
}

class WindowsPressureMonitor extends Notifier<bool> {
  @override
  bool build() {
    final read = ref.watch(windowsCommitReaderProvider);
    if (read == null) return false;
    final clock = Stopwatch()..start();
    final pressure = CommitPressure(
      trim: () => trimWindowsImageCache(PaintingBinding.instance.imageCache),
      report: SentryBootstrap.recordCommitPressure,
    );
    void sample() {
      CommitSample? value;
      try {
        value = read();
      } catch (_) {
        // Unsupported counters must never stop automatic work indefinitely.
      }
      pressure.observe(
        clock.elapsed,
        value,
        diagnostics: SentryBootstrap.isEnabled,
      );
      if (state != pressure.active) state = pressure.active;
    }

    Timer? timer;
    void start() {
      timer?.cancel();
      timer = Timer(Duration.zero, () {
        timer = Timer.periodic(const Duration(seconds: 5), (_) => sample());
        sample();
      });
    }

    ref.onCancel(() => timer?.cancel());
    ref.onResume(start);
    ref.onDispose(() => timer?.cancel());
    start();
    return false;
  }
}
