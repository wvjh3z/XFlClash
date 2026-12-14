import 'dart:async';
import 'dart:io';

import 'package:fl_clash/xboard/storage/brand_paths.dart';
import 'package:fl_clash/xboard/storage/committed_preferences_store.dart';
import 'package:fl_clash/xboard/storage/legacy_brand_migration.dart';
import 'package:fl_clash/xboard/widgets/xb_startup_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:rust_api/window.dart';
import '../../helpers/fake_desktop_window.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  testWidgets(
    'system quit reaches the placeholder once before slow-start timeout',
    (t) async {
      var exits = 0;
      final window = FakeDesktopWindow().install();
      final launch = XbLaunchSession(
        initializeRust: () async {},
        onExit: () async {
          exits++;
        },
      );
      launch.showPlaceholder('测试');
      await t.pump();
      await t.pump();
      for (var i = 0; i < 2; i++) {
        window.emit(WindowEvent.shouldTerminate);
      }
      expect(exits, 1);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'pending desktop preference migration leaves a usable read-only first screen',
    (t) async {
      final previous = SharedPreferencesStorePlatform.instance;
      late Completer<String> path;
      addTearDown(() {
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = previous;
      });
      var revealed = false;
      await t.pumpWidget(
        XbStartupScreen(
          name: '测试品牌',
          onSlow: () => revealed = true,
          onExit: () {},
        ),
      );
      var finished = false;
      late Future<void> reading;
      await t.runAsync(() async {
        path = Completer<String>();
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = CommittedPreferencesStore(
          path.future,
        );
        reading = migrateOwnedDesktopPreference(flavor: 'brand_b').then<void>((
          _,
        ) {
          finished = true;
        });
      });
      await t.pump(const Duration(seconds: 6));
      expect(finished, isFalse);
      expect(revealed, isTrue);
      expect(find.text('退出').hitTestable(), findsOneWidget);
      await t.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp(
          'xb-startup-preference',
        );
        try {
          final file = File('${dir.path}/prefs.json');
          const content =
              '{"flutter.xb_access_token_v1_brand_b_record_v2":"fixture"}';
          await file.writeAsString(content);
          path.complete(file.path);
          await reading.timeout(const Duration(seconds: 2));
          expect(await file.readAsString(), content);
        } finally {
          await dir.delete(recursive: true);
        }
      });
      expect(finished, isTrue);
    },
    skip: !isolatedDesktopBrand,
  );

  testWidgets(
    'slow startup is visible without preferences and offers exit without restarting',
    (t) async {
      var reveals = 0, exits = 0;
      final frame = Completer<void>();
      await t.pumpWidget(
        XbStartupScreen(
          name: '测试品牌',
          onSlow: () => reveals++,
          onExit: () => exits++,
        ),
      );
      expect(find.text('正在启动…'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      expect(reveals, 1);
      expect(frame.isCompleted, isFalse);
      await t.tap(find.text('退出'));
      expect(exits, 1);
      await t.pumpWidget(
        XbApplicationFrame(ready: frame, child: const SizedBox()),
      );
      expect(frame.isCompleted, isTrue);
      await t.pump(const Duration(seconds: 10));
      expect(reveals, 1);
    },
  );

  testWidgets('fast startup cancels the delayed desktop reveal', (t) async {
    var reveals = 0;
    await t.pumpWidget(
      XbStartupScreen(name: '测试品牌', onSlow: () => reveals++, onExit: () {}),
    );
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 6));
    expect(reveals, 0);
  });

  for (final exit in [false, true]) {
    testWidgets(
      'pending binding stays single-flight and stops after ${exit ? 'exit' : 'handoff'}',
      (t) async {
        final desktop = FakeDesktopWindow().install();
        final pending = Completer<void>();
        var attempts = 0;
        final launch = XbLaunchSession(
          initializeRust: () {
            attempts++;
            return pending.future;
          },
          onExit: () async {},
        );
        launch.showPlaceholder('测试品牌');
        await t.pump();
        await t.pump();
        await t.pump(const Duration(seconds: 5));
        await t.pump(const Duration(seconds: 2));
        await t.pump(const Duration(seconds: 30));
        expect(attempts, 1);
        if (exit) {
          await t.tap(find.text('退出'));
        } else {
          await t.pumpWidget(launch.handoff(const SizedBox()));
        }
        pending.complete();
        await t.pump();
        await t.pump(const Duration(seconds: 30));
        expect(attempts, 1);
        expect(desktop.methods, isEmpty);
        expect(desktop.hasListeners, isFalse);
      },
    );
  }
}
