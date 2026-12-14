import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'brand_compatibility.dart';

void main() {
  const path = 'lib/xboard/widgets/example.dart';
  const line = 'fontSize: 15,';
  test('reviewed lines tolerate indentation, not edits, copies or moves', () {
    final budget = BrandCompatibility.fromEntries('typography', {
      path: [line, line],
    });
    expect(budget.accepts('lib/xboard/widgets/other.dart', line), isFalse);
    expect(budget.accepts(path, 'fontSize: 16,'), isFalse);
    expect(budget.accepts(path, '  $line'), isTrue);
    expect(budget.stale.single, contains('1 stale typography'));
    expect(budget.accepts(r'lib\xboard\widgets\example.dart', line), isTrue);
    expect(budget.stale, isEmpty);
    expect(budget.accepts(path, line), isFalse);
  });

  test('the ledger cannot opt the base, lookalikes or tests into UI rules', () {
    for (final invalid in [
      'lib/ui/example.dart',
      'lib/xboard_extra/example.dart',
      'lib/xboard/../ui/example.dart',
      'test/xboard/example.dart',
      'lib/common/proxy.dart',
    ]) {
      expect(
        () => BrandCompatibility.fromEntries('typography', {
          invalid: [line],
        }),
        throwsFormatException,
      );
    }
    expect(
      () => BrandCompatibility.fromEntries('disposable_field', {
        path: [line],
      }),
      throwsFormatException,
    );
  });

  test('all ledger sections have a corresponding scanner', () {
    final ledger =
        jsonDecode(File('test/lint/brand_compatibility.json').readAsStringSync())
            as Map<String, dynamic>;
    expect(
      ledger.keys,
      unorderedEquals([
        'typography',
        'material_icons',
        'superellipse_corners',
        'prism_list',
        'circular_progress',
        'sheet_scroll_controller',
        'length_unit',
        'disposable_field',
      ]),
    );
    for (final rule in ledger.keys) {
      expect(BrandCompatibility(rule).stale, isNotEmpty);
      expect(
        File('test/lint/${rule}_test.dart').readAsStringSync(),
        contains("BrandCompatibility('$rule')"),
      );
    }
  });
}
