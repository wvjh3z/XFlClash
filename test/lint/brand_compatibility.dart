import 'dart:convert';
import 'dart:io';

/// Reviewed Material surfaces and HTML fixtures only. The upstream scanners
/// still decide what to report. Each report consumes one exact entry; line
/// numbers and indentation may move, but copied or changed lines must fail.
class BrandCompatibility {
  BrandCompatibility.fromEntries(this.rule, Map<String, dynamic> entries) {
    for (final entry in entries.entries) {
      final path = entry.key;
      final lines = (entry.value as List).cast<String>();
      if (!_inScope(path) || lines.isEmpty) {
        throw FormatException('Invalid $rule exception path: $path');
      }
      for (final line in lines) {
        if (line.isEmpty || line != line.trim() || line.contains('\n')) {
          throw FormatException('Invalid $rule source line in $path');
        }
        final key = (path, line);
        _remaining[key] = (_remaining[key] ?? 0) + 1;
      }
    }
  }

  factory BrandCompatibility(String rule) =>
      BrandCompatibility.fromEntries(rule, _ledger[rule] as Map<String, dynamic>);

  static final _ledger =
      jsonDecode(File('test/lint/brand_compatibility.json').readAsStringSync())
          as Map<String, dynamic>;

  final String rule;
  final _remaining = <(String, String), int>{};

  bool _inScope(String path) {
    if (path.contains(r'\') ||
        path.split('/').any((part) => part.isEmpty || part == '.' || part == '..') ||
        !path.endsWith('.dart')) {
      return false;
    }
    if (rule == 'disposable_field') {
      return path == 'lib/common/proxy.dart' ||
          path == 'lib/xboard/services/crisp_chat_driver.dart';
    }
    return path.startsWith('lib/xboard/') ||
        (rule == 'length_unit' && path.startsWith('test/xboard/'));
  }

  bool accepts(String path, String line) {
    final key = (path.replaceAll(r'\', '/'), line.trim());
    final count = _remaining[key];
    if (count == null) return false;
    if (count == 1) {
      _remaining.remove(key);
    } else {
      _remaining[key] = count - 1;
    }
    return true;
  }

  Iterable<String> get stale => _remaining.entries.map(
    (e) => '${e.key.$1}: remove ${e.value} stale $rule entry: ${e.key.$2}',
  );
}
