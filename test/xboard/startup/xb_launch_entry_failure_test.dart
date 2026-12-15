@TestOn('linux')
library;

import 'dart:io';

import 'package:fl_clash/bootstrap.dart' show xbDataDirectoryLock;
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/l10n/l10n.dart' show AppLocalizations;
import 'package:fl_clash/main.dart' as app;
import 'package:fl_clash/pages/error.dart';
import 'package:fl_clash/xboard/storage/committed_preferences_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart' as prism;
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../../helpers/fake_desktop_window.dart';

void main() {
  // Keep the process-wide data lock and startup globals in a dedicated isolate.
  testWidgets(
    'a successful production data gate preserves the sole Rust failure',
    (t) async {
      final oldError = FlutterError.onError;
      final oldSupport = AppPath.supportDirectory;
      final oldCache = AppPath.cacheDirectory;
      final oldStore = SharedPreferencesStorePlatform.instance;
      final dir = Directory.systemTemp.createTempSync('xb-entry-');
      final error = StateError('isolated Rust failure');
      final calls = <MethodCall>[];
      const channel = MethodChannel('xboard/desktop');
      final messenger = t.binding.defaultBinaryMessenger;
      FakeDesktopWindow().install();
      AppPath.supportDirectory = () async => dir;
      AppPath.cacheDirectory = () async => dir;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      var starts = 0;
      try {
        app.startClient(
          initializeRust: () async {
            starts++;
            throw error;
          },
        );
        // Pump the widget zone between real file-open and file-lock completions.
        final elapsed = Stopwatch()..start();
        while (find.byType(InitErrorApp).evaluate().isEmpty &&
            elapsed.elapsed < const Duration(seconds: 5)) {
          await t.pump();
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)),
          );
        }
        expect(File('${dir.path}/FlClash.lock').existsSync(), isTrue);
        expect(
          SharedPreferencesStorePlatform.instance,
          isA<CommittedPreferencesStore>(),
        );
        expect(
          t.widget<InitErrorApp>(find.byType(InitErrorApp)).error,
          same(error),
        );
        expect(starts, 1);
        if (const bool.fromEnvironment('XB_FORM_A')) {
          final screen = t.element(find.byType(InitErrorScreen));
          final theme = prism.Theme.of(screen);
          expect(theme.scaffoldBackgroundColor, const Color(0xfff5f7fa));
          expect(theme.colorScheme.surfaceBright, const Color(0xffffffff));
          expect(calls.single.method, 'showStartupWindow');
          final labels = AppLocalizations.of(screen);
          await t.tap(find.text(labels.clearData));
          await t.pumpAndSettle();
          final panel = find.ancestor(
            of: find.text(labels.clearDataAndExitTip),
            matching: find.byType(prism.Surface),
          );
          expect(t.widgetList<prism.Surface>(panel).map((w) => w.color),
              contains(const Color(0xffffffff)));
          await t.tap(find.text(labels.cancel));
          await t.pumpAndSettle();
          expect(find.byType(InitErrorScreen), findsOneWidget);
        } else {
          expect(t.widget<InitErrorApp>(find.byType(InitErrorApp)).lightThemeBuilder, isNull);
        }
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
