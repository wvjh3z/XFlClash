@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/main.dart' as app;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_desktop_window.dart';

class _LateWindowsBinding extends FakeDesktopWindow {
  bool visible = false;
  int bindings = 0;
  int shows = 0;

  @override
  Future<void> ensureInitialized() async {
    if (++bindings == 1) visible = false; // Win32's first bind calls SW_HIDE.
  }

  @override
  Future<bool> isVisible() async => visible;

  @override
  Future<void> show() async {
    shows++;
    visible = true;
  }
}

void main() {
  testWidgets('late Windows binding restores the visible startup placeholder once', (tester) async {
    final oldSupport = AppPath.supportDirectory;
    final oldCache = AppPath.cacheDirectory;
    final oldError = FlutterError.onError;
    AppPath.supportDirectory = () => Completer<Directory>().future;
    AppPath.cacheDirectory = () async => Directory.systemTemp;
    final window = _LateWindowsBinding()..install();
    final rust = Completer<void>();
    const runner = MethodChannel('xboard/desktop');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(runner, (call) async {
      calls.add(call);
      return window.visible = true;
    });
    try {
      app.startClient(initializeRust: () => rust.future);
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 2));
      expect(calls.single.method, 'showStartupWindow');
      expect(calls.single.arguments, isFalse);
      expect(window.visible, isTrue);
      rust.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 40));
      expect(window.bindings, 1);
      expect(calls, hasLength(1));
      expect(window.shows, 1);
      expect(window.visible, isTrue);
    } finally {
      FlutterError.onError = oldError;
      await tester.pumpWidget(const SizedBox());
      messenger.setMockMethodCallHandler(runner, null);
      AppPath.supportDirectory = oldSupport;
      AppPath.cacheDirectory = oldCache;
    }
  }, skip: !const bool.fromEnvironment('XB_FORM_A') ||
      const String.fromEnvironment('XB_NATIVE_ID') != '');
}
