import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'brand_compatibility.dart';
import 'sources.dart';

final _flutterList = RegExp(
  r'\b(?:ListView\.(?:builder|separated)|SliverList\.(?:builder|separated)|'
  r'ReorderableListView(?:\.\w+)?|ReorderableList|SliverReorderableList|'
  r'SuperListView(?:\.\w+)?|SuperSliverList(?:\.\w+)?)\(',
);

const _allowed = {
  'lib/ui/scaffold/scaffold_actions.dart': 'the keyword strip runs sideways',
  'lib/features/editor/completion_popup.dart': 'a few suggestions at most',
  'lib/views/dashboard/edit.dart': 'a few cards, each lifting its own way',
};

void main() {
  test('lazily built lists in lib use PrismListView or SliverPrismList', () {
    final offenders = <String>[];
    final brand = BrandCompatibility('prism_list');
    for (final entity in sourceEntities()) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final path = p.relative(entity.path);
      if (_allowed.containsKey(path)) {
        continue;
      }
      final source = entity.readAsStringSync();
      final lines = source.split('\n');
      for (final match in _flutterList.allMatches(source)) {
        final line = '\n'.allMatches(source.substring(0, match.start)).length;
        if (brand.accepts(path, lines[line])) continue;
        offenders.add(
          '$path:${line + 1} — ${match[0]} lays out every row a scrollbar '
          'drag passes; use the prism_list equivalent.',
        );
      }
    }
    offenders.addAll(brand.stale);
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
