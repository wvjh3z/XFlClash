/// Copy only positively attributed encrypted records. Never move/delete shared data.
library;

import 'dart:convert';
import 'dart:io';
import 'package:fl_clash/common/path.dart' show appPath;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'brand_paths.dart';
import 'committed_preferences_store.dart';
import 'file_lookup.dart';

String ownedRecordKey(String flavor) =>
    'xb_access_token_v1_${Uri.encodeComponent(flavor)}_record_v2';

// Unlike the file-backed store, clearing macOS preferences removes every
// Flutter key. Keep the opt-out inside the locked brand data root instead.
String _resetMarker(String root) => p.join(root, '.xb-no-legacy-import-v1');

Future<void> blockLegacyImportForMacReset(String root) async {
  final path = _resetMarker(root);
  final type = await FileSystemEntity.type(path, followLinks: false);
  if (type == FileSystemEntityType.notFound) {
    await File(path).create(exclusive: true);
  } else if (type != FileSystemEntityType.file) {
    throw const FileSystemException('Invalid legacy import marker');
  }
  // The upstream facade ignores false from clear(). Confirm native storage
  // before allowing it to delete profiles and the database.
  final prefs = await SharedPreferences.getInstance();
  if (!await prefs.clear()) throw StateError('Preference reset rejected');
  await prefs.reload();
  if (prefs.getKeys().isNotEmpty) {
    throw StateError('Preference reset not confirmed');
  }
}

String? selectOwnedLegacyRecord(Map<String, dynamic> values, String flavor) {
  if (!{'brand_a', 'brand_b'}.contains(flavor)) return null;
  final key = ownedRecordKey(flavor);
  final candidates = {
    if (values.containsKey(key)) values[key],
    if (values.containsKey('flutter.$key')) values['flutter.$key'],
  };
  if (candidates.length != 1) return null;
  final Object? raw = candidates.single;
  if (raw is! String) return null;
  try {
    final record = jsonDecode(raw);
    if (record is! Map ||
        record['version'] != 2 ||
        record['backend'] != 'fallback' ||
        record.containsKey('key') ||
        (record['value'] != null && record['value'] is! String)) {
      return null;
    }
    return raw;
  } catch (_) {
    return null;
  }
}

Future<Map<String, dynamic>?> readLegacyPreferences(
  File file, {
  bool plist = false,
}) async {
  try {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await file.length() > 2 * 1024 * 1024) {
      return null;
    }
    final String raw;
    if (plist) {
      final process = await Process.run('/usr/bin/plutil', [
        '-convert',
        'json',
        '-o',
        '-',
        file.path,
      ]).timeout(const Duration(seconds: 3));
      if (process.exitCode != 0) return null;
      raw = process.stdout as String;
    } else {
      raw = await file.readAsString();
    }
    final value = jsonDecode(raw);
    return value is Map ? Map<String, dynamic>.from(value) : null;
  } catch (_) {
    return null;
  }
}

Future<void> migrateOwnedDesktopPreference({
  String flavor = const String.fromEnvironment('XB_FLAVOR_ID'),
}) async {
  if (!isolatedDesktopBrand) return;
  final prefs = await SharedPreferences.getInstance();
  final key = ownedRecordKey(flavor);
  if (prefs.containsKey(key)) {
    return;
  } // New data (including logout) always wins.
  final env = Platform.environment;
  final files = <File>[];
  if (Platform.isWindows && env['APPDATA'] != null) {
    files.add(
      File(
        p.join(
          env['APPDATA']!,
          'com.follow',
          'clash',
          'shared_preferences.json',
        ),
      ),
    );
  } else if (Platform.isLinux && env['HOME'] != null) {
    final custom = env['XDG_DATA_HOME'];
    final root = custom != null && p.isAbsolute(custom)
        ? custom
        : p.join(env['HOME']!, '.local/share');
    for (final name in ['com.follow.clash', 'FlClash']) {
      files.add(File(p.join(root, name, 'shared_preferences.json')));
    }
  } else if (Platform.isMacOS && env['HOME'] != null) {
    files.add(
      File(p.join(env['HOME']!, 'Library/Preferences/com.follow.clash.plist')),
    );
  }
  await migrateOwnedRecordFromFiles(
    prefs: prefs,
    files: files,
    flavor: flavor,
    plist: Platform.isMacOS,
    macDataRoot: Platform.isMacOS ? await appPath.homeDirPath : null,
  );
}

Future<void> migrateOwnedRecordFromFiles({
  required SharedPreferences prefs,
  required List<File> files,
  required String flavor,
  bool plist = false,
  String? macDataRoot,
}) async {
  final key = ownedRecordKey(flavor);
  if (prefs.containsKey(key)) return;
  if (macDataRoot != null &&
      await FileSystemEntity.type(
            _resetMarker(macDataRoot),
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
    return;
  }
  final store = SharedPreferencesStorePlatform.instance;
  if (store is CommittedPreferencesStore && !await store.allowsLegacyImport) {
    return;
  }
  final matches = <String>{};
  for (final file in files) {
    final values = await readLegacyPreferences(file, plist: plist);
    if (values == null) {
      try {
        if (await fileTypeWithErrors(file.path) == FileSystemEntityType.notFound) {
          continue;
        }
      } on FileSystemException {
        // An inaccessible location may contain a newer login or logout.
        return;
      }
      return;
    }
    if (!values.containsKey(key) && !values.containsKey('flutter.$key')) continue;
    // An ambiguous or invalid record for this brand vetoes the entire
    // migration. A second directory cannot turn that conflict into absence.
    final record = selectOwnedLegacyRecord(values, flavor);
    if (record == null) return;
    matches.add(record);
  }
  // Conflicting old locations are not resolved by timestamp or guessing.
  if (matches.length != 1) return;
  if (!await prefs.setString(key, matches.single)) {
    throw StateError('Brand preference migration could not be saved');
  }
  await prefs.reload();
  if (prefs.getString(key) != matches.single) {
    throw StateError('Brand preference migration could not be verified');
  }
}
