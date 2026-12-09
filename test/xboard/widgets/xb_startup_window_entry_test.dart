import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/main.dart' as app;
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
  Future<void> show() async { shows++; }
}

void main() {
  // Dedicated test process. Without a native brand ID the injected directory
  // blocks the real main at its single-instance gate without touching user data.
  testWidgets('main retries transient native readiness and verifies visibility', (t) async {
    final oldSupport = AppPath.supportDirectory;
    final oldCache = AppPath.cacheDirectory;
    final oldError = FlutterError.onError;
    final pending = Completer<Directory>();
    AppPath.supportDirectory = () => pending.future;
    AppPath.cacheDirectory = () async => Directory.systemTemp;
    final window = _StartupWindow()..install();
    var rustStarts = 0;
    try {
      app.startClient(initializeRust: () async { rustStarts++; });
      await t.pump();
      await t.pump();
      expect(find.text('正在启动…'), findsOneWidget);
      expect(window.initialized, 1);
      await t.pump(const Duration(seconds: 5));
      expect(window.initialized, 2);
      expect(window.shows, 0);
      await t.pump(const Duration(seconds: 2));
      expect(window.shows, 1);
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 2));
      expect(window.shows, 2);
      await t.pump(const Duration(seconds: 30));
      expect(rustStarts, 1);
      expect(window.initialized, 2);
      expect(window.shows, 2);
      window.lostReply.complete();
      await t.pump();
      window.emit(WindowEvent.activate);
      await t.pump();
      expect(window.shows, 3);
      expect(find.text('退出').hitTestable(), findsOneWidget);
    } finally {
      FlutterError.onError = oldError;
      await t.pumpWidget(const SizedBox());
      AppPath.supportDirectory = oldSupport;
      AppPath.cacheDirectory = oldCache;
    }
  }, skip: !Platform.isLinux || !const bool.fromEnvironment('XB_FORM_A') ||
      const String.fromEnvironment('XB_NATIVE_ID') != '');
}
