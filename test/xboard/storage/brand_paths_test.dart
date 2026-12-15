import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:fl_clash/xboard/storage/brand_paths.dart';
import 'package:fl_clash/xboard/storage/legacy_brand_migration.dart';

class _UnclearedStore extends InMemorySharedPreferencesStore {
  _UnclearedStore(this.accept) : super.withData({'flutter.stale': 'fixture'});
  final bool accept;

  @override
  Future<bool> clear() async => accept;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final accept in [false, true]) {
    test(
      'native clear fails closed on refusal or stale reload: $accept',
      () async {
        final root = await Directory.systemTemp.createTemp('pref-rejected-');
        final previous = SharedPreferencesStorePlatform.instance;
        addTearDown(() async {
          SharedPreferences.resetStatic();
          SharedPreferencesStorePlatform.instance = previous;
          await root.delete(recursive: true);
        });
        SharedPreferences.resetStatic();
        SharedPreferencesStorePlatform.instance = _UnclearedStore(accept);
        await expectLater(
          blockLegacyImportForMacReset(root.path),
          throwsStateError,
        );
      },
    );
  }
  for (final flavor in ['brand_a', 'brand_b']) {
    test('$flavor native reset never imports the old account again', () async {
      final root = await Directory.systemTemp.createTemp('native-pref-reset-');
      addTearDown(() => root.delete(recursive: true));
      final current = await Directory('${root.path}/$flavor').create();
      final old = File('${root.path}/old.json');
      final key = ownedRecordKey(flavor);
      final raw = jsonEncode({
        'version': 2,
        'backend': 'fallback',
        'value': 'fixture',
      });
      await old.writeAsString(jsonEncode({'flutter.$key': raw}));
      final original = await old.readAsBytes();
      Future<String?> coldStart(Directory dataRoot) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        await migrateOwnedRecordFromFiles(
          prefs: prefs,
          files: [old],
          flavor: flavor,
          macDataRoot: dataRoot.path,
        );
        return prefs.getString(key);
      }

      expect(await coldStart(current), raw);
      await blockLegacyImportForMacReset(current.path);
      expect((await SharedPreferences.getInstance()).getString(key), isNull);
      await blockLegacyImportForMacReset(current.path);
      await (await SharedPreferences.getInstance()).clear();
      expect(await coldStart(current), isNull);
      final other = await Directory('${root.path}/other').create();
      expect(await coldStart(other), raw);
      expect(await old.readAsBytes(), original);
    });
  }
  test(
    'confirmed record migration is idempotent and a new logout wins',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final root = await Directory.systemTemp.createTemp('owned-record-');
      addTearDown(() => root.delete(recursive: true));
      final key = ownedRecordKey('brand_a');
      final raw = jsonEncode({
        'version': 2,
        'backend': 'fallback',
        'value': 'cipher',
      });
      final file = File('${root.path}/old.json');
      await file.writeAsString(jsonEncode({'flutter.$key': raw}));
      final before = await file.readAsBytes();
      await migrateOwnedRecordFromFiles(
        prefs: prefs,
        files: [file],
        flavor: 'brand_a',
      );
      expect(prefs.getString(key), raw);
      final logout = jsonEncode({'version': 2, 'backend': 'secure'});
      await prefs.setString(key, logout);
      await migrateOwnedRecordFromFiles(
        prefs: prefs,
        files: [file],
        flavor: 'brand_a',
      );
      expect(prefs.getString(key), logout);
      expect(await file.readAsBytes(), before);
      await migrateOwnedRecordFromFiles(
        prefs: prefs,
        files: [file],
        flavor: 'brand_b',
      );
      expect(prefs.getString(ownedRecordKey('brand_b')), isNull);
    },
  );

  test(
    'Linux brand roots ignore shared legacy executable directories',
    () async {
      final root = await Directory.systemTemp.createTemp('brand-roots-');
      addTearDown(() => root.delete(recursive: true));
      final old = Directory('${root.path}/.local/share/FlClash');
      await old.create(recursive: true);
      final env = {'HOME': root.path};
      final a = await linuxBrandDirectory(
        cache: false,
        environment: env,
        id: 'com.cloud.app.omofly',
      );
      final b = await linuxBrandDirectory(
        cache: false,
        environment: env,
        id: 'com.cloud.app.daishu',
      );
      expect(a.path, isNot(b.path));
      expect(a.path, isNot(old.path));
      expect(await old.exists(), isTrue);
      await expectLater(
        linuxBrandDirectory(cache: false, environment: env, id: '../FlClash'),
        throwsStateError,
      );
    },
  );
  for (final flavor in ['brand_a', 'brand_b']) {
    test('$flavor legacy collision cannot be masked by a second directory', () async {
      final root = await Directory.systemTemp.createTemp('legacy-conflict-');
      addTearDown(() => root.delete(recursive: true));
      final key = ownedRecordKey(flavor);
      String record(String value) => jsonEncode({'version': 2, 'backend': 'fallback', 'value': value});
      final first = File('${root.path}/a.json');
      final second = File('${root.path}/b.json');
      await second.writeAsString(jsonEncode({key: record('A')}));
      for (final other in [record('B'), null, 2, record('A')]) {
        await first.writeAsString(jsonEncode({key: record('A'), 'flutter.$key': other}));
        for (final files in [[first, second], [second, first]]) {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          await migrateOwnedRecordFromFiles(prefs: prefs, files: files, flavor: flavor);
          expect(prefs.getString(key), other == record('A') ? record('A') : null);
        }
      }
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await first.writeAsString('{broken');
      await migrateOwnedRecordFromFiles(prefs: prefs, files: [first, second], flavor: flavor);
      expect(prefs.getString(key), isNull);
      await first.delete();
      await migrateOwnedRecordFromFiles(prefs: prefs, files: [first, second], flavor: flavor);
      expect(prefs.getString(key), record('A'));
    });
  }
  test('legacy selection accepts only the exact brand encrypted record', () {
    final raw = jsonEncode({
      'version': 2,
      'backend': 'fallback',
      'value': 'encrypted-public-fixture',
    });
    final values = {
      'flutter.${ownedRecordKey('brand_a')}': raw,
      'flutter.${ownedRecordKey('brand_b')}': jsonEncode({
        'version': 2,
        'backend': 'secure',
        'key': 'private-key',
      }),
    };
    expect(selectOwnedLegacyRecord(values, 'brand_a'), raw);
    expect(selectOwnedLegacyRecord(values, 'brand_b'), isNull);
    expect(
      selectOwnedLegacyRecord({
        'flutter.xb_access_token_v1': 'unowned',
      }, 'brand_a'),
      isNull,
    );
    expect(
      selectOwnedLegacyRecord({
        ...values,
        ownedRecordKey('brand_a'): 'conflict',
      }, 'brand_a'),
      isNull,
    );
  });
  test('legacy reader rejects links and preserves source bytes', () async {
    final root = await Directory.systemTemp.createTemp('brand-migration-');
    addTearDown(() => root.delete(recursive: true));
    final file = File('${root.path}/prefs');
    await file.writeAsString('{"fixture":true}');
    final before = await file.readAsBytes();
    expect(await readLegacyPreferences(file), {'fixture': true});
    final link = Link('${root.path}/link');
    await link.create(file.path);
    expect(await readLegacyPreferences(File(link.path)), isNull);
    expect(await file.readAsBytes(), before);
  });
}
