import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/file.dart';
import 'package:fl_clash/common/preferences_store.dart';
import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

/// Windows/Linux preferences. Publish a new snapshot only after the atomic
/// replacement succeeds, so a failed write cannot leak into a later save.
class CommittedPreferencesStore extends SharedPreferencesStorePlatform {
  CommittedPreferencesStore(this._path);

  static const _defaultPrefix = 'flutter.';
  // Outside the Flutter prefix: clearAppData also clears that prefix. This
  // brand-local marker prevents reimport from the shared legacy directory.
  static const _skipLegacy = 'xboard.skip_legacy_import_v1';
  final Future<String> _path;
  Map<String, Object>? _committed;
  Future<void> _pending = Future.value();

  Future<T> _enqueue<T>(FutureOr<T> Function() operation) {
    final result = _pending.then<T>((_) => operation());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<T> _serialized<T>(
    FutureOr<T> Function(Map<String, Object> values) operation,
  ) {
    return _enqueue(() async {
      // Reuse the upstream file reader once, including non-Flutter keys. Never
      // mutate its optimistic cache. A failed initial read can be retried.
      final values = _committed ??= await AtomicFilePreferencesStore(_path)
          .getAllWithParameters(
            GetAllParameters(filter: PreferencesFilter(prefix: '')),
          );
      return operation(values);
    });
  }

  /// Only after explicit clear confirmation under the desktop directory lock.
  /// The normal preference facade can cache a failed open as null, so it
  /// cannot establish that the on-disk reset succeeded before deleting data.
  Future<void> resetForStartupRecovery() => _enqueue(() async {
    final file = File(await _path);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.notFound) {
      throw const FileSystemException('Invalid preferences file');
    }
    final remaining = <String, Object>{};
    if (type == FileSystemEntityType.file) {
      final bytes = await file.readAsBytes();
      try {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map<String, dynamic>) {
          for (final entry in decoded.entries) {
            if (!entry.key.startsWith(_defaultPrefix) && entry.value != null) {
              remaining[entry.key] = entry.value;
            }
          }
        }
      } on FormatException {
        // Malformed JSON/UTF-8 has no trustworthy keys. I/O errors propagate.
      }
    }
    remaining[_skipLegacy] = true;
    await file.writeAsStringAtomically(jsonEncode(remaining));
    _committed = remaining;
  });

  Future<bool> get allowsLegacyImport =>
      _serialized((values) => values[_skipLegacy] != true);

  Object _snapshotValue(Object value) => value is List ? List.of(value) : value;

  Future<bool> _update(void Function(Map<String, Object> values) change) {
    return _serialized((values) async {
      final candidate = values.map((k, v) => MapEntry(k, _snapshotValue(v)));
      change(candidate);
      final content = json.encode(candidate);
      final file = File(await _path);
      try {
        await file.writeAsStringAtomically(content);
      } catch (error) {
        commonPrint.log(
          'Save preferences failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
        return false;
      }
      _committed = candidate;
      return true;
    });
  }

  @override
  Future<Map<String, Object>> getAll() {
    return getAllWithParameters(
      GetAllParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
    );
  }

  @override
  Future<Map<String, Object>> getAllWithParameters(
    GetAllParameters parameters,
  ) {
    final matches = _matcher(parameters.filter);
    return _serialized(
      (values) => {
        for (final entry in values.entries)
          if (matches(entry.key)) entry.key: _snapshotValue(entry.value),
      },
    );
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    final snapshot = _snapshotValue(value);
    return _update((values) => values[key] = snapshot);
  }

  @override
  Future<bool> remove(String key) {
    return _update((values) => values.remove(key));
  }

  @override
  Future<bool> clear() {
    return clearWithParameters(
      ClearParameters(filter: PreferencesFilter(prefix: _defaultPrefix)),
    );
  }

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) {
    final matches = _matcher(parameters.filter);
    return _update((values) => values.removeWhere((key, _) => matches(key)));
  }

  bool Function(String) _matcher(PreferencesFilter filter) {
    final prefix = filter.prefix;
    final allowed = filter.allowList?.toSet();
    return (key) => key.startsWith(prefix) && (allowed?.contains(key) ?? true);
  }
}
