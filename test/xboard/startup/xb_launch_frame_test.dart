@TestOn('vm')
library;

import 'dart:async';

import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_desktop_window.dart';

// Keep this binding in its own isolate. The placeholder can already have
// satisfied Flutter's engine-level signal before the subscription gate exists.
class _RasterBinding extends AutomatedTestWidgetsFlutterBinding {
  late Completer<void> raster;

  @override
  Future<void> get waitUntilFirstFrameRasterized => raster.future;
}

void main() {
  final binding = _RasterBinding();
  for (final outcome in [
    'already rasterized',
    'late raster',
    'exit',
    'failure',
  ]) {
    testWidgets('subscription first frame: $outcome', (tester) async {
      binding.raster = Completer<void>();
      FakeDesktopWindow().install();
      final session = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async {},
      );
      session.showPlaceholder('Fixture');
      await tester.pump();
      await tester.pump();
      await session.waitForRust();
      if (outcome != 'late raster') binding.raster.complete();
      var releases = 0;
      unawaited(
        session.prepareHandoff(isSilent: () => true).then<void>((_) {
          releases++;
        }),
      );
      await tester.pump();
      expect(releases, 0, reason: 'placeholder must not release subscriptions');

      if (outcome == 'failure' || outcome == 'exit') {
        if (outcome == 'exit') {
          await session.exit();
        } else {
          session.showFailure(const SizedBox());
        }
        await tester.pump();
        await tester.pumpWidget(const SizedBox());
        expect(releases, 0);
        return;
      }

      await tester.pumpWidget(session.handoff(const SizedBox()));
      await tester.pump();
      if (!binding.raster.isCompleted) {
        expect(releases, 0);
        binding.raster.complete();
        await tester.pump();
      }
      expect(releases, 1);
    });
  }
}
