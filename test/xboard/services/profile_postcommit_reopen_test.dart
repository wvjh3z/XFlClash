/// G13: post-commit cleanup failure must be distinguished from rolled-back save.
library;

import 'dart:io';
import 'dart:typed_data';
import 'package:drift/native.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/xboard/services/riverpod_profile_sync_port.dart';
import 'package:fl_clash/xboard/services/profile_sync_port.dart';
import 'package:fl_clash/xboard/services/xb_profile_file_write.dart';
import 'package:fl_clash/xboard/storage/profile_database_access.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Core extends Mock implements CoreHandlerInterface {}
class _Selected extends CurrentProfileId {
  @override
  int? build() => 42;
}
class _NotReady extends Init {
  @override
  bool build() => false;
}

void main() {
  for (final brand in ['brand_a', 'brand_b']) {
    test('$brand SQLITE_FULL restores the previous YAML and row before retry', () async {
      final directory = await Directory.systemTemp.createTemp('profile-full-');
      final file = File('${directory.path}/db.sqlite');
      final target = File('${directory.path}/42.yaml');
      final core = _Core();
      when(() => core.validateConfig(any())).thenAnswer((_) async => null);
      when(() => core.convertProxies(any())).thenAnswer((_) async => []);
      var db = Database(openProfileDatabase(file));
      ProviderContainer? container;
      try {
        await target.writeAsString('previous');
        await db.profiles.put(Profile.normal(label: 'old').copyWith(id: 42).toCompanion());
        // Limit this disposable SQLite database, not the host filesystem.
        await db.customStatement('CREATE TABLE space_probe (payload BLOB)');
        await db.customStatement('CREATE TRIGGER fill_on_write BEFORE INSERT ON '
            '${db.profiles.actualTableName} BEGIN INSERT INTO space_probe VALUES (zeroblob(1048576)); END');
        final pages = (await db.customSelect('PRAGMA page_count').getSingle()).read<int>('page_count');
        await db.customSelect('PRAGMA max_page_count=$pages').getSingle();
        for (final blocked in [true, false]) {
          final current = db;
          final port = Provider((ref) => RiverpodProfileSyncPort(ref,
              profileDatabase: current, profilePath: (_) async => target.path));
          container = ProviderContainer(overrides: [
            profilesStreamProvider.overrideWith((ref) => current.profilesDao.query().watch()),
            currentProfileIdProvider.overrideWith(_Selected.new),
            initProvider.overrideWith(_NotReady.new),
            coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          ]);
          container.listen(profilesProvider, (_, _) {});
          await container.read(profilesStreamProvider.future);
          final operation = container.read(port).putFileProfile(
            profileId: 42, yamlBytes: Uint8List.fromList('proxies: []'.codeUnits),
            label: 'new', recoveryOwner: ProfileRecoveryOwner(brand, 'test-owner'),
          );
          if (blocked) {
            await expectLater(operation, throwsA(predicate<Object>(profileStorageFull)));
          } else {
            expect(await operation, 42);
          }
          container.dispose();
          container = null;
          await db.close();
          db = Database(openProfileDatabase(file));
          final row = (await db.profilesDao.query().get()).single;
          expect(row.id, 42);
          expect(row.label, blocked ? 'old' : 'new');
          expect(await target.readAsString(), blocked ? 'previous' : 'proxies: []');
          if (blocked) await db.customStatement('DROP TRIGGER fill_on_write');
        }
      } finally {
        container?.dispose();
        await db.close();
        await directory.delete(recursive: true);
      }
    });

    test('G13 $brand cleanup error preserves committed row/file across reopen', () async {
      final directory = await Directory.systemTemp.createTemp('postcommit-reopen-');
      final dbFile = File('${directory.path}/database.sqlite');
      final target = File('${directory.path}/42.yaml');
      await target.writeAsString('old-config');
      final owner = ProfileRecoveryOwner(brand, 'synthetic-owner');
      final recovery = await XbProfileFileWrite.create(targetPath: target.path,
        bytes: Uint8List.fromList('older-backup'.codeUnits), ensureCurrent: () {}, recoveryOwner: owner);
      final obstruction = File('${recovery.directory.path}/unexpected');
      await obstruction.writeAsString('owned test obstruction');
      final core = _Core();
      when(() => core.validateConfig(any())).thenAnswer((_) async => null);
      when(() => core.convertProxies(any())).thenAnswer((_) async => []);
      var database = Database(NativeDatabase(dbFile));
      ProviderContainer? container;
      try {
        await database.profiles.put(Profile.normal(label: 'before').copyWith(id: 42).toCompanion());
        for (final obstructed in [true, false]) {
          final currentDb = database;
          final port = Provider((ref) => RiverpodProfileSyncPort(ref,
            profileDatabase: currentDb, profilePath: (id) async => '${directory.path}/$id.yaml'));
          container = ProviderContainer(overrides: [
            profilesStreamProvider.overrideWith((ref) => currentDb.profilesDao.query().watch()),
            currentProfileIdProvider.overrideWith(_Selected.new),
            initProvider.overrideWith(_NotReady.new),
            coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          ]);
          container.listen(profilesProvider, (_, _) {});
          await container.read(profilesStreamProvider.future);
          final operation = container.read(port).putFileProfile(profileId: 42,
            yamlBytes: Uint8List.fromList('proxies: []'.codeUnits), label: 'after', recoveryOwner: owner);
          if (obstructed) {
            await expectLater(operation, throwsA(isA<FileSystemException>()));
            expect(await recovery.directory.exists(), isTrue);
          } else {
            expect(await operation, 42);
            expect(await recovery.directory.exists(), isFalse);
          }
          container.dispose();
          container = null;
          await database.close();
          database = Database(NativeDatabase(dbFile));
          final rows = await database.profilesDao.query().get();
          expect(rows, hasLength(1));
          expect(rows.single.id, 42);
          expect(rows.single.label, 'after');
          expect(await target.readAsString(), 'proxies: []');
          if (obstructed) await obstruction.delete();
        }
      } finally {
        container?.dispose();
        await database.close();
        await directory.delete(recursive: true);
      }
    });
  }
}
