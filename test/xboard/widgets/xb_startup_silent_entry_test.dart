@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/bootstrap.dart' show Bootstrap, xbDataDirectoryLock;
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/main.dart' as app;
import 'package:fl_clash/xboard/widgets/xb_startup_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../helpers/fake_desktop_window.dart';

class _ProbingWindow extends FakeDesktopWindow {
  final visibility = Completer<bool>();
  int probes = 0;

  @override
  Future<bool> isVisible() {
    probes++;
    return visibility.future;
  }
}

class _PendingBootstrap extends Fake implements Bootstrap {
  final pending = Completer<ProviderContainer>();
  int? receivedVersion;
  ValueChanged<bool>? reportSilent;
  @override
  void requestWindowOnAttach() => Bootstrap().requestWindowOnAttach();

  @override
  Future<ProviderContainer> init(
    int version, {
    ValueChanged<bool>? onSilentLaunchKnown,
  }) {
    receivedVersion = version;
    reportSilent = onSilentLaunchKnown;
    return pending.future;
  }
}

void main() {
  const formA = bool.fromEnvironment('XB_FORM_A');
  testWidgets(
    formA
        ? 'main applies silent settings while bootstrap is still pending'
        : 'main passes no placeholder callback to bootstrap without form A',
    (t) async {
      final oldSupport = AppPath.supportDirectory;
      final oldCache = AppPath.cacheDirectory;
      final oldError = FlutterError.onError;
      final oldStore = SharedPreferencesStorePlatform.instance;
      final dir = Directory.systemTemp.createTempSync('xb-silent-entry-');
      AppPath.supportDirectory = () async => dir;
      AppPath.cacheDirectory = () async => dir;
      final desktop = _ProbingWindow()..install();
      const channel = MethodChannel('xboard/desktop');
      final messenger = t.binding.defaultBinaryMessenger;
      final nativeCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        nativeCalls.add(call);
        return true;
      });
      final bootstrap = _PendingBootstrap();
      try {
        app.startClient(
          initializeRust: () async {},
          runtime: (version: 42, bootstrap: bootstrap),
        );
        // Let the real file lock complete without advancing the slow-start timer.
        final elapsed = Stopwatch()..start();
        while (bootstrap.receivedVersion == null &&
            elapsed.elapsed < const Duration(seconds: 5)) {
          await t.pump();
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
        }
        expect(bootstrap.receivedVersion, 42);
        final screen = find.byType(XbStartupScreen);
        if (!formA) {
          expect(bootstrap.reportSilent, isNull);
          expect(screen, findsNothing);
          return;
        }

        expect(screen, findsOneWidget);
        expect(bootstrap.reportSilent, isNotNull);
        // The stored setting admits a real automatic reveal. Migration switches
        // to silent while the visibility probe is still pending.
        bootstrap.reportSilent!(false);
        t.widget<XbStartupScreen>(screen).onSlow();
        await t.pump();
        expect(desktop.probes, 1);
        bootstrap.reportSilent!(true);
        await t.pump(const Duration(seconds: 2));
        desktop.visibility.complete(false);
        await t.pump(const Duration(seconds: 7));
        expect(find.text('退出').hitTestable(), findsOneWidget);
        expect(desktop.methods, isNot(contains('show')));
        expect(desktop.methods, isNot(contains('focus')));
        expect(nativeCalls, isEmpty);
        expect(bootstrap.pending.isCompleted, isFalse);
        desktop.emit(WindowEvent.activate);
        await t.pump();
        expect(Bootstrap().takeWindowRequest(silentLaunch: true), isTrue);
        expect(Bootstrap().takeWindowRequest(silentLaunch: true), isFalse);
        expect(Bootstrap().takeWindowRequest(silentLaunch: false), isTrue);
      } finally {
        FlutterError.onError = oldError;
        await t.pumpWidget(const SizedBox());
        messenger.setMockMethodCallHandler(channel, null);
        SharedPreferencesStorePlatform.instance = oldStore;
        AppPath.supportDirectory = oldSupport;
        AppPath.cacheDirectory = oldCache;
        await t.runAsync(() async {
          await xbDataDirectoryLock.release();
          await dir.delete(recursive: true);
        });
      }
    },
    skip:
        const String.fromEnvironment('XB_NATIVE_ID') != '' ||
        const String.fromEnvironment('XB_SENTRY_DSN') != '',
  );
}
