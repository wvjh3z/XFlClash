import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:fl_clash/common/backup.dart';
import 'package:fl_clash/common/migration.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/xboard/storage/profile_database_access.dart';
import 'package:flutter_test/flutter_test.dart';

const _profile = Profile(
  id: 123,
  label: '袋鼠加速',
  url: 'https://example.invalid/subscription',
  autoUpdateDuration: Duration(days: 1),
  selectedMap: {'节点': 'A'},
);

Future<List<Profile>> _profiles(Database db) => db.profilesDao.query().get();

void main() {
  late Directory temp;
  late File file;
  setUp(() async {
    final previous = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    addTearDown(
      () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = previous,
    );
    temp = await Directory.systemTemp.createTemp('xb-wal-中文-');
    addTearDown(() => temp.delete(recursive: true));
    file = File('${temp.path}/database.sqlite');
  });

  Database open(File path) {
    final db = Database.onFile(path);
    addTearDown(db.close);
    return db;
  }

  test(
    'a locked DELETE file survives a failed switch and reopens in WAL',
    () async {
      final legacy = Database(NativeDatabase(file));
      try {
        await legacy.profiles.put(_profile.toCompanion());
        await legacy.customStatement('PRAGMA journal_mode = DELETE');
        await legacy.customStatement('BEGIN IMMEDIATE');
        final blocked = Database.onFile(file);
        try {
          await expectLater(
            _profiles(blocked),
            throwsA(
              predicate<Object>(
                (e) => profileSqliteException(e)?.resultCode == 5,
              ),
            ),
          );
          expect(
            (await legacy.customSelect('PRAGMA journal_mode').getSingle())
                .data
                .values
                .single,
            'delete',
          );
        } finally {
          await blocked.close();
          await legacy.customStatement('ROLLBACK');
        }
      } finally {
        await legacy.close();
      }

      final reopened = open(file);
      expect(await _profiles(reopened), [_profile]);
      expect(
        (await reopened.customSelect('PRAGMA journal_mode').getSingle())
            .data
            .values
            .single,
        'wal',
      );
    },
  );

  test(
    'WAL reader keeps its snapshot across another connection’s commit',
    () async {
      final writer = open(file);
      await writer.profiles.put(_profile.toCompanion());
      final reader = open(file);
      await reader.customStatement('BEGIN');
      final updated = _profile.copyWith(label: 'OmoFly');
      try {
        expect(await _profiles(reader), [_profile]);
        await writer.profiles.put(updated.toCompanion());
        expect(await _profiles(reader), [_profile]);
        expect(await writer.readApart(_profiles), [updated]);
      } finally {
        await reader.customStatement('ROLLBACK');
      }
      expect(await _profiles(reader), [updated]);
    },
  );

  test(
    'VACUUM archive restores committed WAL rows without the source sidecars',
    () async {
      final source = open(file);
      await source.customStatement('PRAGMA wal_autocheckpoint = 0');
      await source.customStatement('PRAGMA wal_checkpoint(TRUNCATE)');
      await source.profiles.put(_profile.toCompanion());
      expect(await File('${file.path}-wal').length(), greaterThan(32));

      final other = open(file);
      final snapshot = '${temp.path}/snapshot.sqlite';
      await other.customStatement('BEGIN IMMEDIATE');
      try {
        await other.profiles.put(_profile.copyWith(id: 456).toCompanion());
        await source.customStatement('VACUUM INTO ?', [snapshot]);
      } finally {
        await other.customStatement('ROLLBACK');
      }

      final archive = '${temp.path}/backup.zip';
      await writeBackupArchive(
        archivePath: archive,
        configMap: const {'version': Migration.currentVersion},
        databaseSnapshotPath: snapshot,
        homeDirPath: temp.path,
        entries: const [],
      );
      final data = await readBackupArchive(
        archivePath: archive,
        stagingDirPath: '${temp.path}/staging',
      );
      expect(data.profiles, [_profile]);
      final target = open(File('${temp.path}/restored.sqlite'));
      await target.restore(
        data.profiles,
        data.scripts,
        data.rules,
        data.disabledRules,
        data.proxyGroups,
      );
      expect(await _profiles(target), [_profile]);
      expect(await _profiles(source), [_profile]);
    },
  );
}
