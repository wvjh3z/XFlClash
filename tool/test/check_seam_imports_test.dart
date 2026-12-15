import 'dart:io';

import 'package:test/test.dart';

void main() {
  final script = File('tool/check_seam_imports.dart').absolute.path;
  final packages = File('.dart_tool/package_config.json').absolute.path;
  late Directory repo;

  setUp(() {
    final temp = Directory.systemTemp.createTempSync('seam imports-');
    repo = Directory(temp.resolveSymbolicLinksSync());
    addTearDown(() => repo.deleteSync(recursive: true));
  });

  void write(String path, String source) {
    final file = File('${repo.path}/lib/xboard/shell/$path');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(source);
  }

  Future<ProcessResult> check() => Process.run('dart', [
    '--packages=$packages',
    script,
  ], workingDirectory: repo.path);

  test(
    'reports each forbidden import/export URI, including conditional branches',
    () async {
      write('tabs/tab.dart', '''
import /* comment */
  "package:fl_clash/views/home.dart" as home;
export// comment
  'package:fl_clash/providers/state.dart' show State;
import 'stub.dart'
  if (dart.library.io) 'package:fl_clash/providers/io.dart'
  if (dart.library.html) 'package:fl_clash/views/web.dart';
export 'stub.dart' if (dart.library.io) /* comment */ 'package:fl_clash/views/io.dart';
''');
      final result = await check();
      expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
      for (final line in [2, 4, 6, 7, 8]) {
        expect(result.stderr, contains('tab.dart:$line:'));
      }
      expect(result.stderr, contains('5 处'));
    },
  );

  test(
    'ignores comments, string contents, unrelated paths and real adapters',
    () async {
      write('tabs/tab.dart', r'''
// import 'package:fl_clash/providers/comment.dart';
/* nested /* import 'package:fl_clash/views/comment.dart'; */ comment */
import 'package:other/views/home.dart';
import 'package:fl_clash/xboard/providers/local.dart';
export 'package:fl_clash/views_extra/home.dart';
import '../adapters/nested/bridge.dart';
import '../../providers/local.dart';
export '../../../views/../xboard/providers/local.dart';
import r'..\..\providers\local.dart';
const example = """
import 'package:fl_clash/views/string.dart';
export 'package:fl_clash/providers/string.dart';
""";
''');
      write('adapters/nested/bridge.dart', '''
import 'package:fl_clash/views/home.dart';
export '../../../../providers/state.dart';
''');
      final result = await check();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('合规'));
    },
  );

  test(
    'resolves URI paths from the declaring file with either separator',
    () async {
      write('tabs/home/tab.dart', r'''
import '../../../../views/home.dart';
export './sub/../../../../../providers/state.dart';
import 'stub.dart' if (dart.library.io) r'..\..\..\..\providers\io.dart';
export 'stub.dart' if (dart.library.html) '../../../../views/web.dart';
import r'package:fl_clash\views\windows.dart';
export 'package:fl_clash/xboard/../providers/state.dart';
import '../../../../%76iews/escaped.dart';
''');
      write('adapters_extra/extra.dart', "import '../../../views/home.dart';");
      write(
        'tabs/lib/xboard/shell/adapters/nested.dart',
        "import 'package:fl_clash/providers/state.dart';",
      );
      final result = await check();
      expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
      for (var line = 1; line <= 7; line++) {
        expect(result.stderr, contains('tab.dart:$line:'));
      }
      expect(result.stderr, contains('extra.dart:1:'));
      expect(result.stderr, contains('nested.dart:1:'));
      expect(result.stderr, contains('9 处'));
    },
  );

  test('checks absolute paths and local file URIs inside this repo', () async {
    final root = repo.path;
    final uri = repo.uri;
    write('tabs/absolute.dart', '''
import r'$root/lib/views/home.dart';
export r'$root/lib/xboard/../providers/state.dart';
import '${uri}lib/providers/io.dart';
export 'stub.dart' if (dart.library.io) '${uri}lib/views/web.dart';
''');
    final result = await check();
    expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
    for (var line = 1; line <= 4; line++) {
      expect(result.stderr, contains('absolute.dart:$line:'));
    }
    expect(result.stderr, contains('4 处'));
  });

  test(
    'allows external lookalikes and local files outside guarded directories',
    () async {
      final sibling = Directory('${repo.path}-other');
      write('tabs/external.dart', '''
import r'${sibling.path}/lib/views/home.dart';
export '${sibling.uri}lib/providers/state.dart';
import r'${repo.path}/lib/views_extra/home.dart';
export '${repo.uri}lib/xboard/providers/local.dart';
import '${repo.uri.replace(host: 'remote.example')}lib/views/remote.dart';
''');
      write('adapters/bridge.dart', "export '${repo.uri}lib/views/home.dart';");
      final result = await check();
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stdout, contains('合规'));
    },
  );
}
