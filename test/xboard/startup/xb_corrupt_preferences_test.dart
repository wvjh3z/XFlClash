@TestOn('linux || windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/bootstrap.dart' show xbDataDirectoryLock;
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/main.dart' as app;
import 'package:fl_clash/pages/error.dart';
import 'package:fl_clash/xboard/storage/committed_preferences_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'confirmed recovery repairs preferences before deleting other data',
    () async {
      final root = await Directory.systemTemp.createTemp('xb-recovery-');
      final support = AppPath.supportDirectory;
      final cache = AppPath.cacheDirectory;
      final platform = SharedPreferencesStorePlatform.instance;
      AppPath.supportDirectory = AppPath.cacheDirectory = () async => root;
      addTearDown(() async {
        await xbDataDirectoryLock.release();
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = platform;
        AppPath.supportDirectory = support;
        AppPath.cacheDirectory = cache;
        await root.delete(recursive: true);
      });
      final prefs = File(await appPath.sharedPreferencesPath);
      final db = File(await appPath.databasePath);
      final profile = File('${await appPath.profilesPath}/fixture.yaml');
      for (final path in [
        prefs.path,
        db.path,
        profile.path,
        await appPath.lockFilePath,
      ]) {
        expect(path, startsWith('${root.path}${Platform.pathSeparator}'));
      }
      expect(await xbDataDirectoryLock.acquire(), isTrue);
      await profile.parent.create(recursive: true);
      await profile.writeAsString('profile');
      await db.writeAsString('db');
      await prefs.writeAsString('{broken');
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = CommittedPreferencesStore(
        appPath.sharedPreferencesPath,
      );
      await expectLater(SharedPreferences.getInstance(), throwsFormatException);
      final page =
          app.initFailureApp(const FormatException(), StackTrace.current)
              as InitErrorApp;
      final blocker = await Directory('${prefs.path}.$pid.tmp').create();
      await File('${blocker.path}/fixture').writeAsString('keep');
      await expectLater(page.onClearData(), throwsA(anything));
      expect(await db.readAsString(), 'db');
      expect(await profile.readAsString(), 'profile');
      expect(await prefs.readAsString(), '{broken');
      await blocker.delete(recursive: true);
      await page.onClearData();
      expect(await db.exists(), isFalse);
      expect(await profile.exists(), isFalse);
      expect(jsonDecode(await prefs.readAsString()), {
        'xboard.skip_legacy_import_v1': true,
      });
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = CommittedPreferencesStore(
        appPath.sharedPreferencesPath,
      );
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    },
    skip: const String.fromEnvironment('XB_NATIVE_ID') != '',
  );
}
