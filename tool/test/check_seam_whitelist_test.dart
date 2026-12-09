import 'dart:io';

import 'package:test/test.dart';

void main() {
  final script = File('tool/check-seam-whitelist.dart').absolute.path;
  late Directory repo;
  late String baseline;

  Future<String> git(List<String> args) async {
    final result = await Process.run('git', args, workingDirectory: repo.path);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return result.stdout.toString().trim();
  }

  setUp(() async {
    repo = Directory.systemTemp.createTempSync('seam-test-');
    addTearDown(() => repo.deleteSync(recursive: true));
    await git(['init', '--quiet']);
    for (final name in ['registered.dart', 'other.dart']) {
      File('${repo.path}/$name').writeAsStringSync('// upstream\n');
    }
    await git(['add', 'registered.dart', 'other.dart']);
    await git(['-c', 'user.name=Fixture', '-c', 'user.email=test@example.invalid',
      '-c', 'commit.gpgSign=false', 'commit', '--quiet', '-m', 'fixture baseline']);
    baseline = await git(['rev-parse', 'HEAD']);
    File('${repo.path}/PATCHES.md').writeAsStringSync('**文件**：`XFlClash/registered.dart`\n');
    File('${repo.path}/registered.dart').writeAsStringSync('// brand change\n');
  });

  Future<ProcessResult> check(String ref) => Process.run(
    'dart', [script, '--baseline', ref, '--patches', 'PATCHES.md'],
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
}
