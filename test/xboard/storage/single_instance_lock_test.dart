import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/storage/data_directory_lock.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/dart_executable.dart';

void main() {
  late Directory temp;
  setUp(
    () async => temp = await Directory.systemTemp.createTemp('xb-lock-中文-'),
  );
  tearDown(() async => temp.delete(recursive: true));

  Future<({Process process, StreamIterator<String> lines})> start(
    String brand,
  ) async {
    final process = await Process.start(dartExecutable(), [
      '--packages=${File('.dart_tool/package_config.json').absolute.path}',
      'test/xboard/storage/fixtures/instance_lock_process.dart',
      '${temp.path}/FlClash.lock',
      '${temp.path}/initialization',
      brand,
    ]);
    final errors = process.stderr.transform(utf8.decoder).join();
    final lines = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    addTearDown(() async {
      process.kill();
      await process.exitCode.timeout(const Duration(seconds: 15));
      await lines.cancel();
      expect(await errors, isEmpty);
    });
    return (process: process, lines: lines);
  }

  Future<String> next(StreamIterator<String> lines) async {
    expect(await lines.moveNext().timeout(const Duration(seconds: 15)), isTrue);
    return lines.current;
  }

  for (final brands in [
    ['brand_a', 'brand_a'],
    ['brand_b', 'brand_b'],
    ['brand_a', 'brand_b'],
  ]) {
    test(
      '${brands.join('/')} only owner initializes; repeated acquire retains lock; release permits restart',
      () async {
        final first = await start(brands[0]);
        expect(await next(first.lines), 'ready');
        Future<void> expectDuplicate(StreamIterator<String> lines) async {
          if (Platform.isLinux && brands[0] == brands[1]) {
            expect(await next(lines), 'notified');
            expect(await next(first.lines), 'activated');
          }
          expect(await next(lines), 'occupied');
        }
        final second = await start(brands[1]);
        await expectDuplicate(second.lines);
        expect(await second.process.exitCode, 0);
        expect(
          await File('${temp.path}/initialization').readAsString(),
          brands[0],
        );
        // A failed contender must not delete/recreate the lock inode.
        final third = await start(brands[1]);
        await expectDuplicate(third.lines);
        first.process.stdin.writeln('release');
        expect(await next(first.lines), 'released');
        expect(await first.process.exitCode, 0);
        final restarted = await start(brands[1]);
        expect(await next(restarted.lines), 'ready');
        restarted.process.stdin.writeln('release');
        expect(await next(restarted.lines), 'released');
        expect(
          await File('${temp.path}/initialization').readAsString(),
          brands.join(),
        );
      },
    );
  }

  test(
    'missing directory propagates I/O error and permits a later attempt',
    () async {
      final file = File('${temp.path}/missing/lock');
      final lock = DataDirectoryLock(lockFilePath: () async => file.path);
      await expectLater(lock.acquire(), throwsA(isA<FileSystemException>()));
      await file.parent.create();
      expect(await lock.acquire(), isTrue);
      await lock.release();
      await lock.release();
    },
  );

  test('repeated acquisition and release preserve the lock file', () async {
    final file = File('${temp.path}/FlClash.lock');
    var resolutions = 0;
    final lock = DataDirectoryLock(
      lockFilePath: () async {
        resolutions++;
        return file.path;
      },
    );
    addTearDown(lock.release);
    expect(await file.exists(), isFalse);
    expect(await lock.acquire(), isTrue);
    expect(await lock.acquire(), isTrue);
    expect(resolutions, 1);
    expect(await file.exists(), isTrue);
    await lock.release();
    expect(await file.exists(), isTrue);
  });

  test('a directory at the lock path reports an I/O error', () async {
    final lock = DataDirectoryLock(lockFilePath: () async => temp.path);
    await expectLater(lock.acquire(), throwsA(isA<FileSystemException>()));
  });

  test('path provider failures are not treated as another instance', () async {
    for (final error in [
      StateError('path'),
      const FileSystemException('no data directory'),
    ]) {
      final lock = DataDirectoryLock(
        lockFilePath: () => Future<String>.error(error),
      );
      await expectLater(lock.acquire(), throwsA(same(error)));
    }
  });

  test(
    'bootstrap publishes both silent settings before recovery and database I/O',
    () {
      final main = File('lib/main.dart').readAsStringSync();
      final bootstrap = File('lib/bootstrap.dart').readAsStringSync();
      void inOrder(String source, List<String> stages) {
        String compact(String text) => text
            .replaceAll(RegExp(r'//[^\n]*|\s+'), '')
            .replaceAll(',)', ')');
        final code = compact(source);
        var previous = -1;
        for (final stage in stages) {
          final position = code.indexOf(compact(stage));
          expect(
            position,
            greaterThan(previous),
            reason: 'Missing or out of order: $stage',
          );
          previous = position;
        }
      }

      inOrder(bootstrap, [
        '_initData(version, dynamicColor, onSilentLaunchKnown)',
        'await preferences.getConfigMap()',
        'onSilentLaunchKnown?.call(silent)',
        'await xbMigrateBrandDefaults(',
        'onSilentLaunchKnown?.call(config.appSettingProps.silentLaunch)',
        'await bootGuard.evaluate(',
        'await database.profilesDao.query()',
        'await window?.init(version, config.windowProps, sizes: XboardConfig.current.desktopWindowSizes);',
      ]);
      // xb_startup_silent_entry_test exercises the callback routing itself.
      inOrder(main, [
        'await bootstrap.init(',
        'launch.prepareHandoff(',
        'await FlClashHttpOverrides.trustCoreRoots()',
        'request.attach(container.read)',
        'launch.handoff(const Application())',
      ]);
    },
  );

  test(
    'production startup gate precedes all data initialization without a WebView child engine',
    () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, isNot(contains('runWebViewTitleBarWidget')));
      final gate = main.indexOf('if (!acquired) exit(0);');
      expect(gate, greaterThan(0));
      final registration = main.indexOf('await claimWindowsDataDirectory(xbDataDirectoryLock, launch)');
      expect(main, contains('launch.showPlaceholder('));
      expect(registration, greaterThan(main.indexOf('launch.showPlaceholder(')));
      expect(registration, lessThan(gate));
      for (final initialization in [
        'await XboardModule.initializeMonitoringEarly',
        'CommittedPreferencesStore(',
        'await migrateOwnedDesktopPreference()',
        'await launch.waitForRust();',
        'await bootstrap.init(',
      ]) {
        expect(main.indexOf(initialization), greaterThan(gate));
      }
      final linux = main.indexOf('await claimLinuxDataDirectory(xbDataDirectoryLock, launch)');
      expect(linux, greaterThan(registration));
      expect(linux, lessThan(gate));
      expect(main.substring(registration, gate), contains('await xbDataDirectoryLock.acquire()'));
      final bootstrap = File('lib/bootstrap.dart').readAsStringSync();
      expect(
        bootstrap,
        contains('final xbDataDirectoryLock = DataDirectoryLock('),
      );
      expect(bootstrap, contains('await xbDataDirectoryLock.acquire()'));
      expect(
        File('lib/common/window.dart').readAsStringSync(),
        isNot(
          contains(
            RegExp(r'(singleInstanceLock|xbDataDirectoryLock)\.acquire'),
          ),
        ),
      );
      expect(
        File('lib/database/database.dart').readAsStringSync(),
        contains('return openProfileDatabase(databaseFile);'),
      );
    },
  );
}
