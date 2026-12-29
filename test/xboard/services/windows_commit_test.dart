import 'dart:io';
import 'dart:ui' as ui;

import 'package:fl_clash/xboard/providers/windows_pressure_provider.dart';
import 'package:fl_clash/xboard/services/windows_commit.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';

CommitSample sample(int free, {int limit = 16384, int private = 232}) =>
    CommitSample(
      limit: limit << 20,
      used: (limit - free) << 20,
      physical: 8192 << 20,
      available: 3000 << 20,
      systemThreads: 1200,
      privateBytes: private << 20,
      handles: 1063,
    );

void main() {
  late CommitPressure pressure;
  late int trims;
  late List<(CommitSample, CommitSample?, int, int)> reports;
  setUp(() {
    trims = 0;
    reports = [];
    pressure = CommitPressure(
      trim: () {
        trims++;
        return 4 << 20;
      },
      report: (a, b, age, cache) => reports.add((a, b, age, cache)),
    );
  });
  void tick(int second, int? free, {bool enabled = true, int private = 232}) =>
      pressure.observe(
        Duration(seconds: second),
        free == null ? null : sample(free, private: private),
        diagnostics: enabled,
      );

  test(
    'low commit despite ample RAM, bounded trend, cooldown and hysteresis',
    () {
      for (var t = 0; t < 95; t += 5) {
        tick(t, 2048, private: t + 200);
      }
      tick(95, 819);
      expect(pressure.active, isTrue);
      expect(reports.single.$2!.privateBytes, 235 << 20);
      expect(reports.single.$3, 60);
      expect(reports.single.$4, 4 << 20);
      tick(100, 900);
      tick(105, 1500);
      tick(110, 1500);
      tick(115, 1000);
      tick(120, 1500);
      tick(125, 1500);
      expect(pressure.active, isTrue);
      tick(130, 1500);
      expect(pressure.active, isFalse);
      tick(135, 500);
      expect(trims, 1);
      expect(reports, hasLength(1));
      for (final t in [140, 145, 150]) {
        tick(t, 2000);
      }
      tick(1900, 500);
      expect(trims, 2);
      expect(reports, hasLength(2));
      expect(reports.last.$2, isNull);
    },
  );

  test(
    'very low headroom defers delivery and preserves the original sample',
    () {
      tick(0, 10);
      expect(trims, 1);
      expect(reports, isEmpty);
      tick(5, 127);
      expect(reports, isEmpty);
      tick(10, 128);
      expect(reports.single.$1.remaining, 10 << 20);
    },
  );

  test('opt-out drops pending metrics and retains local protection', () {
    tick(0, 100);
    tick(5, 50, enabled: false);
    tick(10, 300);
    expect(reports, isEmpty);
    expect(pressure.active, isTrue);
    expect(trims, 1);
  });

  test(
    'counter failures release gate; failed cache trim does not disable it',
    () {
      pressure = CommitPressure(
        trim: () => throw StateError('unavailable'),
        report: (a, b, age, cache) => fail('disabled'),
      );
      tick(0, 500, enabled: false);
      tick(5, null);
      tick(10, null);
      expect(pressure.active, isTrue);
      tick(15, null);
      expect(pressure.active, isFalse);
    },
  );

  test(
    'repeated pressure transitions consume at most two reports per rolling day',
    () {
      for (final second in [0, 1800, 3600, 86380, 86400, 88200]) {
        tick(second, 500);
        tick(second + 5, 2000);
        tick(second + 10, 2000);
        tick(second + 15, 2000);
        if (second == 86380) expect(reports, hasLength(2));
      }
      expect(reports, hasLength(4));
    },
  );

  test('native counters are plausible only on Windows', () {
    final current = WindowsCommitReader.read();
    if (!Platform.isWindows) {
      expect(current, isNull);
      return;
    }
    expect(current!.limit, greaterThan(0));
    expect(current.used, greaterThan(0));
    expect(current.privateBytes, greaterThan(0));
    expect(current.handles, greaterThan(0));
    expect(current.physical, greaterThanOrEqualTo(current.available));
    expect(current.systemThreads, greaterThan(0));
  });

  testWidgets('eviction retains live image listeners', (tester) async {
    final cache = ImageCache();
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(32, 32);
    picture.dispose();
    final stream = cache.putIfAbsent(
      'image',
      () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: image))),
    )!;
    final listener = ImageStreamListener((info, _) => info.dispose());
    stream.addListener(listener);
    await tester.pump();
    expect(trimWindowsImageCache(cache), 4096);
    expect(cache.currentSizeBytes, 0);
    expect(cache.liveImageCount, 1);
    stream.removeListener(listener);
    await tester.pump();
  });
}
