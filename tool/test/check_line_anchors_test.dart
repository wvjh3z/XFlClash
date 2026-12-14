// W9.2.6 — check-line-anchors.dart 校验逻辑单测（提前随 DD-21 早实现一起落地）。
//
// 校验脚本是 CLI（main + exit），核心逻辑（锚点块解析 + 窗口命中 / 漂移 / 丢失三分类）
// 通过子进程跑真脚本 + 临时 fixture 文件覆盖，断言 exit code + 输出分类。
//
// 跑：flutter test tool/test/check_line_anchors_test.dart
// （纯 dart:io，无需 Flutter，但放 tool/test/ 下统一用 flutter test 跑）

import 'dart:io';

import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late String scriptPath;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('anchors_');
    // 脚本在 XFlClash/tool/ 下；测试 cwd = XFlClash repo root（flutter test 默认）。
    scriptPath = File('tool/check-line-anchors.dart').absolute.path;
    File('${tmp.path}/entry.dart').writeAsStringSync('void main() {\n  runApp();\n}\n');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  /// 写锚点 md（含 ```anchors 块）。
  String writeAnchors(List<String> anchorLines) {
    final md = StringBuffer()
      ..writeln('# test anchors')
      ..writeln('```anchors')
      ..writeln('# comment line ignored')
      ..writeAll(anchorLines.map((l) => '$l\n'))
      ..writeln('```');
    final f = File('${tmp.path}/anchors.md')..writeAsStringSync(md.toString());
    return f.path;
  }

  Future<(int, String)> run(String anchorsPath) async {
    final r = await Process.run(
      'dart',
      [scriptPath, '--anchors', anchorsPath],
      workingDirectory: tmp.path,
    );
    return (r.exitCode, '${r.stdout}\n${r.stderr}');
  }

  test('命中：关键子串在期望行的容差内 → exit 0', () async {
    final anchors = writeAnchors([
      'T-runapp | entry.dart | 3 | runApp(',
    ]);
    final (code, out) = await run(anchors);
    expect(code, 0, reason: out);
    expect(out, contains('全部锚点命中'));
  });

  test('漂移：故意写错行号 :99 → exit 1 + 报漂移', () async {
    final anchors = writeAnchors([
      'T-runapp | entry.dart | 99 | runApp(',
    ]);
    final (code, out) = await run(anchors);
    expect(code, 1, reason: out);
    expect(out, contains('行号漂移'));
    expect(out, contains('实际在'));
  });

  test('丢失：关键子串全文件找不到 → exit 1 + 报丢失', () async {
    final anchors = writeAnchors([
      'T-ghost | entry.dart | 2 | THIS_STRING_DOES_NOT_EXIST_ANYWHERE',
    ]);
    final (code, out) = await run(anchors);
    expect(code, 1, reason: out);
    expect(out, contains('丢失'));
  });

  test('文件不存在 → 报 missing', () async {
    final anchors = writeAnchors([
      'T-nofile | lib/does_not_exist.dart | 1 | anything',
    ]);
    final (code, out) = await run(anchors);
    expect(code, 1, reason: out);
    expect(out, contains('文件不存在'));
  });

  test('锚点块列数错（3 列）→ exit 2 解析错', () async {
    final anchors = writeAnchors([
      'T-bad | lib/main.dart | 22',
    ]);
    final (code, out) = await run(anchors);
    expect(code, 2, reason: out);
    expect(out, contains('4 列'));
  });

  test('空锚点块 → exit 2', () async {
    // 只有注释，无有效锚点行
    final f = File('${tmp.path}/empty.md')
      ..writeAsStringSync('```anchors\n# only comment\n```\n');
    final (code, out) = await run(f.path);
    expect(code, 2, reason: out);
    expect(out, contains('锚点块为空'));
  });

  test('重复 ID、无效行号及空定位不能通过', () async {
    for (final rows in [
      ['T|entry.dart|2|runApp(', 'T|entry.dart|1|main()'],
      ['T|entry.dart|0|runApp('],
      ['T|entry.dart|2|'],
    ]) {
      expect((await run(writeAnchors(rows))).$1, 2);
    }
  });

  test('真实品牌入口退回上游表达式时，即使外层符号仍在也必须报错', () async {
    final actual = File('../Docs/FLCLASH_ANCHORS.md').readAsLinesSync();
    for (final (id, path, branch, original) in [
      (
        'SEAM9-home',
        'lib/application.dart',
        'XboardConfig.current.formA ? const XboardAppShell() : child!',
        'child!',
      ),
      (
        'SEAM-brand-default-port',
        'lib/models/clash_config.dart',
        "int.fromEnvironment('XB_DEFAULT_MIXED_PORT', defaultValue: 7890)",
        '7890',
      ),
    ]) {
      final anchor = actual.singleWhere((line) => line.startsWith('$id |'));
      final doc = writeAnchors([anchor]);
      final body = File(path).readAsStringSync();
      expect(body, contains(branch));
      final source = File('${tmp.path}/$path');
      source.parent.createSync(recursive: true);
      source.writeAsStringSync(body);
      expect((await run(doc)).$1, 0);
      source.writeAsStringSync(body.replaceFirst(branch, original));
      expect((await run(doc)).$1, 1);
    }
  });

  test('同一文件重复定位不再因窗口内仍有一处而通过', () async {
    File('${tmp.path}/entry.dart').writeAsStringSync('runApp();\nrunApp();\n');
    expect((await run(writeAnchors(['T|entry.dart|1|runApp(']))).$1, 1);
  });

  test('提交校验读取索引，不让工作区掩盖暂存的品牌分支丢失', () async {
    final file = File('${tmp.path}/entry.dart');
    final anchors = writeAnchors(['SEAM9-home|entry.dart|1|const XboardAppShell()']);
    Future<void> git(List<String> args) async {
      final result = await Process.run('git', args, workingDirectory: tmp.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }
    await git(['init', '-q']);
    file.writeAsStringSync('child: child!');
    await git(['add', 'entry.dart']);
    file.writeAsStringSync('child: formA ? const XboardAppShell() : child!');
    expect((await run(anchors)).$1, 0);
    Future<int> staged() async => (await Process.run(
      'dart', [scriptPath, '--cached', '--anchors', anchors],
      workingDirectory: tmp.path,
    )).exitCode;
    expect(await staged(), 1);
    await git(['add', 'entry.dart']);
    expect(await staged(), 0);
  });
}
