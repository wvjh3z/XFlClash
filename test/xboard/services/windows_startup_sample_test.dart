import 'dart:developer';
import 'dart:ui';

import 'package:fl_clash/core/desktop/startup_diagnostic.dart';
import 'package:fl_clash/xboard/services/windows_startup_sample.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('one sample combines startup phases and visible frame timings', (tester) async {
    final reports = <Map<String, int>>[];
    final sample = WindowsStartupSample(reports.add)..start();
    final attempt = CoreStartupAttempt()..ipcReady();
    sample.shown();
    final t = Timeline.now + 1000;
    tester.binding.platformDispatcher.onReportTimings!([
      FrameTiming(vsyncStart: t, buildStart: t, buildFinish: t + 35000,
          rasterStart: t + 35000, rasterFinish: t + 40000, rasterFinishWallTime: 0),
    ]);
    attempt.peerSeen();
    await tester.pump(const Duration(seconds: 11));
    expect(reports.single, containsPair('worst_frame_us', 40000));
    expect(reports.single, containsPair('frames_over_32ms', 1));
    expect(reports.single, contains('peerSeen_ms'));
    sample.shown();
    await tester.pump(const Duration(seconds: 45));
    expect(reports, hasLength(1));
  });

  testWidgets('no report when hidden or reporting cancelled', (tester) async {
    for (final shown in [false, true]) {
      final sample = WindowsStartupSample((_) => fail('unexpected report'))..start();
      if (shown) {
        sample.shown();
        sample.cancel();
      }
      await tester.pump(const Duration(seconds: 46));
      expect(desktopColdStartPoint, isNull);
    }
  });
}
