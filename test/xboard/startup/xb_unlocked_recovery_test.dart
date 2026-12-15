@TestOn('linux')
library;

import 'dart:io';

import 'package:fl_clash/bootstrap.dart' show xbDataDirectoryLock;
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/main.dart' as app;
import 'package:fl_clash/pages/error.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('lock open failure cannot clear the shared directory', () async {
    final root = await Directory.systemTemp.createTemp('xb-lock-failure-');
    final previous = AppPath.supportDirectory;
    final previousCache = AppPath.cacheDirectory;
    AppPath.supportDirectory = () async => root;
    AppPath.cacheDirectory = () async => root;
    SharedPreferences.setMockInitialValues({'protected': true});
    addTearDown(() async {
      AppPath.supportDirectory = previous;
      AppPath.cacheDirectory = previousCache;
      await xbDataDirectoryLock.release();
      await root.delete(recursive: true);
    });
    final lock = Directory(await appPath.lockFilePath);
    final data = File(await appPath.databasePath);
    expect(lock.path, startsWith('${root.path}/'));
    expect(data.path, startsWith('${root.path}/'));
    await lock.create(recursive: true);
    await data.writeAsString('protected');
    await expectLater(
      xbDataDirectoryLock.acquire(),
      throwsA(isA<FileSystemException>()),
    );
    final failure =
        app.initFailureApp(StateError('lock'), StackTrace.current)
            as InitErrorApp;
    await expectLater(failure.onClearData(), throwsStateError);
    expect(await data.readAsString(), 'protected');
    expect(
      (await SharedPreferences.getInstance()).getBool('protected'),
      isTrue,
    );
    await lock.delete();
    expect(await xbDataDirectoryLock.acquire(), isTrue);
    await failure.onClearData();
    expect(await data.exists(), isFalse);
    expect(await lock.parent.exists(), isTrue);
    expect(await File(lock.path).exists(), isTrue);
  }, skip: const String.fromEnvironment('XB_NATIVE_ID') != '');
}
