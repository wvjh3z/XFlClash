import 'dart:io';

import 'package:test/test.dart';

void main() {
  final script = File('tool/check_xb_theme_entrypoints.dart').absolute.path;
  final packages = File('.dart_tool/package_config.json').absolute.path;
  late Directory repo;

  setUp(() {
    repo = Directory.systemTemp.createTempSync('theme entrypoints-');
    addTearDown(() => repo.deleteSync(recursive: true));
  });

  void write(String path, String source) {
    final file = File('${repo.path}/lib/xboard/$path');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(source);
  }

  Future<ProcessResult> check() => Process.run(Platform.resolvedExecutable, [
    '--packages=$packages',
    script,
  ], workingDirectory: repo.path);

  test(
    'reports bare calls at the identifier despite comments and newlines',
    () async {
      write('shell/tabs/tab.dart', r'''
void open(context) {
  showDialog<void>(context: context, builder: build);
  showDialog /* confirm */ <void>(context: context, builder: build);
  ui.showModalBottomSheet // sheet
      (context: context, builder: build);
  Navigator.push(context, ui.MaterialPageRoute
      /* nested /* comment */ here */ <void>(builder: build));
  print('actual interpolation: ${showDialog /* dialog */ (context: context, builder: build)}');
}
''');
      final result = await check();
      expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
      for (final (line, helper) in [
        (2, 'xbShowDialog'),
        (3, 'xbShowDialog'),
        (4, 'showXbBottomSheet'),
        (6, 'xbPush'),
        (8, 'xbShowDialog'),
      ]) {
        expect(result.stderr, contains('tab.dart:$line: 裸调 → 改用 $helper'));
      }
      expect(result.stderr, contains('5 处'));
    },
  );

  test('ignores comments, literal text and branded helpers', () async {
    write('shell/tabs/tab.dart', r'''
/// showDialog<void>()
void open(context) {
  /* nested /* MaterialPageRoute() */ example:
     showModalBottomSheet(context: context); */
  const raw = r'${showDialog()}';
  const text = """
    MaterialPageRoute<void>(builder: build)
    showModalBottomSheet()
  """;
  xbShowDialog<void>(context: context, builder: build); // showDialog()
  showXbBottomSheet(context: context, builder: build);
  xbPush(context, build);
}
''');
    final result = await check();
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, contains('合规'));
  });

  test('only exempts the designated files and generated directories', () async {
    for (final path in [
      'shell/sheets/sheet_scaffold.dart',
      'widgets/xb_theme.dart',
      'shell/adapters/xb_native_page_adapter.dart',
      'models/generated/view.dart',
      'shell/adapters/other.dart',
      'other/lib/xboard/widgets/xb_theme.dart',
    ]) {
      write(path, 'void open() => showDialog();');
    }
    final result = await check();
    expect(result.exitCode, 1, reason: '${result.stdout}\n${result.stderr}');
    expect(result.stderr, contains('shell/adapters/other.dart:1:'));
    expect(
      result.stderr,
      contains('other/lib/xboard/widgets/xb_theme.dart:1:'),
    );
    expect(result.stderr, contains('2 处'));
  });
}
