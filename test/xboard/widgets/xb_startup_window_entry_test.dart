@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/main.dart' as app;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';
import '../../helpers/fake_desktop_window.dart';

class _StartupWindow extends FakeDesktopWindow {
  int initialized = 0;
  int shows = 0;
  final lostReply = Completer<void>();

  @override
  Future<void> ensureInitialized() async {
    if (++initialized == 1) throw StateError('Window not ready');
    await lostReply.future;
  }

  @override
  Future<bool> isVisible() async => shows >= 2;

  @override
  Future<void> show() async {
    shows++;
  }
}

void main() {
  const formA = bool.fromEnvironment('XB_FORM_A');
  const nativeId = String.fromEnvironment('XB_NATIVE_ID');
  // Dedicated test process. Without a native brand ID the injected directory
  // blocks the real main at its single-instance gate without touching user data.
  testWidgets(
    formA
        ? 'main retries transient native readiness and verifies visibility'
        : 'without a placeholder main waits for the data lock before starting Rust',
    (t) async {
      final oldSupport = AppPath.supportDirectory;
      final oldCache = AppPath.cacheDirectory;
      final oldError = FlutterError.onError;
      final pending = Completer<Directory>();
      var directoryRequested = false;
      AppPath.supportDirectory = () {
        directoryRequested = true;
        return pending.future;
      };
      AppPath.cacheDirectory = () async => Directory.systemTemp;
      final window = _StartupWindow()..install();
      const channel = MethodChannel('xboard/desktop');
      final messenger = t.binding.defaultBinaryMessenger;
      final requests = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        requests.add(call);
        // The channel succeeds during binding, then refuses the first
        // post-bind recovery. Only a genuinely visible window ends retries.
        return requests.length == 1;
      });
      var rustStarts = 0;
      try {
        app.startClient(
          initializeRust: () async {
            rustStarts++;
          },
        );
        await t.pump();
        await t.pump();
        expect(directoryRequested, isTrue);
        if (!formA) {
          await t.pump(const Duration(seconds: 8));
          expect(find.text('正在启动…'), findsNothing);
          expect(rustStarts, 0);
          expect(window.initialized, 0);
          expect(window.shows, 0);
          expect(requests, isEmpty);
          return;
        }
        expect(find.text('正在启动…'), findsOneWidget);
        expect(window.initialized, 1);
        await t.pump(const Duration(seconds: 5));
        expect(window.initialized, 2);
        expect(window.shows, 0);
        await t.pump(const Duration(seconds: 2));
        expect(requests.single.arguments, false);
        expect(window.shows, 0);
        window.lostReply.complete();
        await t.pump();
        expect(window.shows, 1);
        expect(requests, hasLength(2));
        await t.pump(const Duration(seconds: 1));
        await t.pump(const Duration(seconds: 2));
        expect(window.shows, 2);
        await t.pump(const Duration(seconds: 30));
        expect(rustStarts, 1);
        expect(window.initialized, 2);
        expect(window.shows, 2);
        window.emit(WindowEvent.activate);
        await t.pump();
        expect(window.shows, 3);
        expect(find.text('退出').hitTestable(), findsOneWidget);
      } finally {
        messenger.setMockMethodCallHandler(channel, null);
        FlutterError.onError = oldError;
        await t.pumpWidget(const SizedBox());
        AppPath.supportDirectory = oldSupport;
        AppPath.cacheDirectory = oldCache;
      }
    },
    skip: !Platform.isLinux || nativeId.isNotEmpty,
  );
}
