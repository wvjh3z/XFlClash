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
  final Future<String> _path;
  Map<String, Object>? _committed;
  Future<void> _pending = Future.value();

  Future<T> _serialized<T>(
    FutureOr<T> Function(Map<String, Object> values) operation,
  ) {
    final result = _pending.then<T>((_) async {
      // Reuse the upstream file reader once, including non-Flutter keys. Never
      // mutate its optimistic cache. A failed initial read can be retried.
      final values = _committed ??= await AtomicFilePreferencesStore(_path)
          .getAllWithParameters(
            GetAllParameters(filter: PreferencesFilter(prefix: '')),
          );
      return operation(values);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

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
