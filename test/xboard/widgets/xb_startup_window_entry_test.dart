import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/main.dart' as app;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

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
    const channel = MethodChannel('window');
    var initialized = 0, shows = 0;
    final lostReply = Completer<void>();
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'ensureInitialized':
          if (++initialized == 1) throw PlatformException(code: 'not_initialized');
          if (initialized == 2) await lostReply.future;
        case 'isVisible':
          return shows >= 2;
        case 'show':
          shows++;
      }
      return null;
    });
    try {
      app.main([]);
      await t.pump();
      await t.pump();
      expect(find.text('正在启动…'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      expect(initialized, 1);
      expect(shows, 0);
      await t.pump(const Duration(seconds: 1));
      expect(shows, 0);
      await t.pump(const Duration(seconds: 2));
      expect(shows, 1);
      await t.pump(const Duration(seconds: 2));
      expect(shows, 2);
      await t.pump(const Duration(seconds: 30));
      expect(initialized, 3);
      expect(shows, 2);
      lostReply.complete();
      await t.pump();
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'window',
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('onEvent', {'name': 'activate'}),
        ),
        (_) {},
      );
      await t.pump();
      expect(shows, 3);
      expect(find.text('退出').hitTestable(), findsOneWidget);
    } finally {
      FlutterError.onError = oldError;
      await t.pumpWidget(const SizedBox());
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      AppPath.supportDirectory = oldSupport;
      AppPath.cacheDirectory = oldCache;
    }
  }, skip: !Platform.isLinux || !const bool.fromEnvironment('XB_FORM_A') ||
      const String.fromEnvironment('XB_NATIVE_ID') != '');
}
