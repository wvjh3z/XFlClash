@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/main.dart' as app;
import 'package:fl_clash/pages/error.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('slow and failed startup can reveal the runner without rust_api', (tester) async {
    final originalSupport = AppPath.supportDirectory;
    final originalCache = AppPath.cacheDirectory;
    final originalError = FlutterError.onError;
    late Completer<Directory> directory;
    late Completer<void> rust;
    final calls = <MethodCall>[];
    AppPath.supportDirectory = () => (directory = Completer<Directory>()).future;
    AppPath.cacheDirectory = () async => Directory.systemTemp;
    const channel = MethodChannel('xboard/desktop');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    try {
      app.startClient(initializeRust: () => (rust = Completer<void>()).future);
      await tester.pump();
      await tester.pump();
      expect(calls, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 2));
      expect(calls.single.method, 'showStartupWindow');
      expect(calls.single.arguments, false);
      expect(find.text('退出').hitTestable(), findsOneWidget);

      // The bridge rejects after the placeholder is visible; the error page cannot
      // call the Rust window API either.
      rust.completeError(StateError('bridge rejected'));
      await tester.pump();
      directory.completeError(StateError('controlled data failure'));
      await tester.pump();
      await tester.pump();
      expect(find.byType(InitErrorApp), findsOneWidget);
      expect(calls.map((call) => call.method), ['showStartupWindow', 'showStartupWindow']);
    } finally {
      FlutterError.onError = originalError;
      await tester.pumpWidget(const SizedBox());
      messenger.setMockMethodCallHandler(channel, null);
      AppPath.supportDirectory = originalSupport;
      AppPath.cacheDirectory = originalCache;
    }
  }, skip: !const bool.fromEnvironment('XB_FORM_A') ||
      const String.fromEnvironment('XB_NATIVE_ID') != '');
}
