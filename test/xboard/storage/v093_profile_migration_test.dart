import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/xboard/storage/profile_database_access.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

void main() {
  for (final brand in ['brand_a', 'brand_b']) {
    for (final mode in ['delete', 'wal']) {
      test(
        '$brand schema21 $mode file retains profiles with MITM disabled',
        () async {
          final directory = await Directory.systemTemp.createTemp(
            'v093-$brand-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final file = File('${directory.path}/database.sqlite');
          final original = Database(NativeDatabase(file));
          try {
            await original.profiles.put(
              Profile(
                id: 321,
                label: '$brand preserved',
                url: 'https://example.invalid/subscription',
                autoUpdateDuration: const Duration(days: 1),
              ).toCompanion(),
            );
          } finally {
            await original.close();
          }
          final raw = sqlite.sqlite3.open(file.path);
          try {
            // Build both legacy journal modes independently of the brand opener.
            expect(
              raw.select('PRAGMA journal_mode = $mode').single.values.single,
              mode,
            );
            raw.execute('DROP TABLE mitm_modules');
            raw.execute('ALTER TABLE rules DROP COLUMN custom_exit');
            raw.execute('ALTER TABLE profiles DROP COLUMN exit_targets');
            raw.execute(
              "UPDATE profiles SET match_target = 'Proxy' WHERE id = 321",
            );
            raw.execute('PRAGMA user_version = 21');
          } finally {
            raw.close();
          }
          final migrated = Database(openProfileDatabase(file));
          try {
            if (rsFeature) {
              fail(
                'This migration fixture requires the brand build with MITM disabled.',
              );
            }
            final profiles = await migrated.profilesDao.query().get();
            expect(profiles.single.id, 321);
            expect(profiles.single.label, '$brand preserved');
            expect(profiles.single.url, 'https://example.invalid/subscription');
            expect(profiles.single.exitTargets, {'MATCH': 'Proxy'});
            expect(
              (await migrated.customSelect('PRAGMA journal_mode').getSingle())
                  .data
                  .values
                  .single,
              'wal',
            );
            expect(
              (await migrated.customSelect('PRAGMA user_version').getSingle())
                  .data
                  .values
                  .single,
              26,
            );
            expect(await migrated.mitmModulesDao.query().get(), isEmpty);
            expect(
              (await migrated.customSelect('PRAGMA foreign_keys').getSingle())
                  .data
                  .values
                  .single,
              1,
            );
          } finally {
            await migrated.close();
          }
          // Check persistence without running the setup callback a second time.
          final check = sqlite.sqlite3.open(file.path);
          try {
            expect(
              check.select('PRAGMA journal_mode').single.values.single,
              'wal',
            );
            expect(
              check.select('PRAGMA integrity_check').single.values.single,
              'ok',
            );
            expect(check.select('PRAGMA foreign_key_check'), isEmpty);
          } finally {
            check.close();
          }
          final reopened = Database(openProfileDatabase(file));
          try {
            expect((await reopened.profilesDao.query().get()).single.id, 321);
          } finally {
            await reopened.close();
          }
        },
      );
    }
  }
}
