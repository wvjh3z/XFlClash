import 'dart:io';

import 'package:test/test.dart';

import 'brand_compatibility.dart';
import 'sources.dart';

final _pxLength = RegExp(r'\b\d+(?:\.\d+)?\s?px\b', caseSensitive: false);

void main() {
  test('lib and test give Flutter lengths in dp, not px', () {
    final offenders = <String>[];
    final brand = BrandCompatibility('length_unit');

    for (final root in [...sourceRoots, 'test']) {
      for (final entity in Directory(root).listSync(recursive: true)) {
        if (entity is! File ||
            !entity.path.endsWith('.dart') ||
            entity.path.endsWith('.g.dart') ||
            entity.path.contains('/generated/')) {
          continue;
        }
        final lines = entity.readAsLinesSync();
        for (var index = 0; index < lines.length; index++) {
          final match = _pxLength.firstMatch(lines[index]);
          if (match != null && !brand.accepts(entity.path, lines[index])) {
            offenders.add(
              '${entity.path}:${index + 1} — "${match[0]}"; write Flutter '
              'lengths in dp and spell out a physical pixel.',
            );
          }
        }
      }
    }

    offenders.addAll(brand.stale);
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
