import 'dart:io';

import 'package:test/test.dart';

void main() {
  final script = File('tool/check-seam-whitelist.dart').absolute.path;
  late Directory repo;
  late String baseline;
  late File patches;

  Future<String> git(List<String> args) async {
    final result = await Process.run('git', args, workingDirectory: repo.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return result.stdout.toString().trim();
  }

  setUp(() async {
    repo = Directory.systemTemp.createTempSync('seam-test-');
    addTearDown(() => repo.deleteSync(recursive: true));
    await git(['init', '--quiet']);
    for (final name in [
      'registered.dart', 'other.dart', 'test/base.dart', 'tool/base.dart',
      'lib/enum/enum.dart', 'lib/file with spaces.dart', 'retired.yml',
    ]) {
      final file = File('${repo.path}/$name');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('// upstream\n');
    }
    await git(['add', '.']);
    await git(['-c', 'user.name=Fixture', '-c', 'user.email=test@example.invalid',
      '-c', 'commit.gpgSign=false', 'commit', '--quiet', '-m', 'fixture baseline']);
    baseline = await git(['rev-parse', 'HEAD']);
    patches = File('${repo.path}/.git/PATCHES.md')
      ..writeAsStringSync('**文件**：`XFlClash/registered.dart`\n');
    File('${repo.path}/registered.dart').writeAsStringSync('// brand change\n');
  });

  Future<ProcessResult> check(String ref) => Process.run(
    'dart', [script, '--baseline', ref, '--patches', patches.path],
    workingDirectory: repo.path,
  );

  test('登记文件可修改', () async {
    final result = await check(baseline);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, contains('接缝点登记 1'));
  });

  test('另一处未登记的上游改动会报出具体文件', () async {
    File('${repo.path}/other.dart').writeAsStringSync('// unexpected change\n');
    final result = await check(baseline);
    expect(result.exitCode, 1, reason: '${result.stdout}');
    expect(result.stderr, contains('other.dart'));
  });

  test('不存在的比较基线与未登记改动有不同退出码', () async {
    final result = await check('no-such-ref');
    expect(result.exitCode, 2);
    expect(result.stderr, contains('git diff 失败'));
  });

  test('新增物按目录或精确文件名判断，不能放行上游原文件及同前缀路径', () async {
    File('${repo.path}/test/new.dart').writeAsStringSync('new');
    File('${repo.path}/tool/new.dart').writeAsStringSync('new');
    File('${repo.path}/CHANGELOG_XBOARD.md').writeAsStringSync('new');
    final clean = await check(baseline);
    expect(clean.exitCode, 0, reason: '${clean.stderr}');
    expect(clean.stdout, contains('新增物 3'));
    final invalid = [
      'test/base.dart', 'tool/base.dart', 'CHANGELOG_XBOARD.md.bak',
      'lib/file with spaces.dart', 'lib/未登记.dart',
    ];
    for (final path in invalid) {
      File('${repo.path}/$path').writeAsStringSync('changed');
    }
    final result = await check(baseline);
    expect(result.exitCode, 1);
    for (final path in invalid) {
      expect(result.stderr, contains(path));
    }
  });

  test('只允许明确登记的变更类型；目录中的改名不能掩盖上游删除', () async {
    await git(['mv', 'test/base.dart', 'test/renamed.dart']);
    File('${repo.path}/retired.yml').deleteSync();
    File('${repo.path}/brand.dart').writeAsStringSync('added');
    patches.writeAsStringSync(
      '**文件**：`XFlClash/retired.yml` [D]\n'
      '**文件**：`XFlClash/brand.dart` [A]\n'
      '**文件**：`XFlClash/test/base.dart` [M]\n',
      mode: FileMode.append,
    );
    final result = await check(baseline);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('test/base.dart (D)'));
    expect(result.stderr, isNot(contains('brand.dart')));
    expect(result.stderr, isNot(contains('retired.yml')));
    patches.writeAsStringSync(patches.readAsStringSync().replaceFirst('[M]', '[D]'));
    expect((await check(baseline)).exitCode, 0);
  });

  test('历史、构建注入模板和重复冲突的登记不能授权新修改', () async {
    patches.writeAsStringSync(
      '**历史文件**：`XFlClash/lib/enum/enum.dart`\n'
      '**注入模板**：`XFlClash/other.dart`\n',
      mode: FileMode.append,
    );
    for (final path in ['lib/enum/enum.dart', 'other.dart']) {
      File('${repo.path}/$path').writeAsStringSync('changed');
    }
    final result = await check(baseline);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('lib/enum/enum.dart'));
    expect(result.stderr, contains('other.dart'));
    patches.writeAsStringSync('**文件**：`XFlClash/other.dart`\n', mode: FileMode.append);
    expect((await check(baseline)).exitCode, 2);
  });

  test('工作树恢复原内容不掩盖暂存区未登记修改', () async {
    final file = File('${repo.path}/tool/base.dart');
    final original = file.readAsStringSync();
    file.writeAsStringSync('unregistered');
    await git(['add', 'tool/base.dart']);
    file.writeAsStringSync(original);
    final result = await check(baseline);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('tool/base.dart'));
  });

  test('上游开始提供同名文件后，原新增登记不再授权修改', () async {
    patches.writeAsStringSync('**文件**：`XFlClash/test/base.dart` [A]\n',
        mode: FileMode.append);
    File('${repo.path}/test/base.dart').writeAsStringSync('collision');
    final result = await check(baseline);
    expect(result.exitCode, 1);
    expect(result.stderr, contains('test/base.dart (M)'));
  });
}
