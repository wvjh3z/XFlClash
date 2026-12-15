// Standalone native test executable. Never invokes a compiler or real rustup.
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final control = File(
    '${File(Platform.resolvedExecutable).parent.path}/control.json',
  );
  final config = jsonDecode(control.readAsStringSync()) as Map;
  if (args.isNotEmpty && args.first == 'env') {
    stdout.writeln(
      jsonEncode({'GOVERSION': 'go${config['go_pin']}', 'GOWORK': 'off'}),
    );
    return;
  }
  if (args.isNotEmpty && args.first == 'list') {
    // Let Go select files by build constraints in the synthetic module only.
    // All build commands still use the controlled executable below.
    final go = config['goList'];
    if (go is String) {
      final result = Process.runSync(
        go,
        args,
        environment: const {
          'GOWORK': 'off',
          'GOPROXY': 'off',
          'GOTOOLCHAIN': 'local',
        },
        stdoutEncoding: null,
        stderrEncoding: null,
      );
      stdout.add(result.stdout as List<int>);
      stderr.add(result.stderr as List<int>);
      exitCode = result.exitCode;
      return;
    }
    // The fixture package can acquire another compilation unit between runs.
    for (final entry in Directory('cmd/core').listSync(followLinks: false)) {
      if (entry is File && entry.path.endsWith('.go')) {
        stdout.writeln(entry.absolute.path);
      }
    }
    return;
  }
  if (args.isNotEmpty && args.first == 'build') {
    File(
      '${control.parent.path}/go-arguments.json',
    ).writeAsStringSync(jsonEncode(args));
    final output = File(args[args.indexOf('-o') + 1]);
    output.parent.createSync(recursive: true);
    if (config['failBuild'] == true) {
      output.writeAsStringSync('partial staging file');
      exit(23);
    }
    output.writeAsStringSync(
      'runtime:${Platform.environment['GOOS']}:${Platform.environment['GOARCH']}|PRIVATE',
    );
    return;
  }
  if (args.contains('--extract-go')) {
    final binary = File(args[args.indexOf('--extract-go') + 1]);
    final output = args[args.indexOf('--output') + 1];
    final dwarf = File('$output/Contents/Resources/DWARF/FlClashCore');
    dwarf.parent.createSync(recursive: true);
    dwarf.writeAsBytesSync(binary.readAsBytesSync());
    File('$output/Contents/Info.plist').writeAsStringSync('controlled fixture');
    return;
  }
  if (args.isNotEmpty &&
      (args.first == '--strip-debug' || args.first == 'strip')) {
    final binary = File(args.last);
    binary.writeAsStringSync(binary.readAsStringSync().split('|').first);
    return;
  }
  final pin = config['pin'] as String;
  if (args.length < 3 || args[0] != 'run' || args[1] != pin) {
    stderr.writeln('unfixed toolchain rejected');
    exit(91);
  }
  if (args[2] == 'rustc' && args.contains('--print')) {
    stdout.writeln(control.parent.path);
  } else if (args[2] == 'rustc') {
    stdout.writeln(
      'rustc ${config['wrongVersion'] == true ? '0.0.0' : pin} (fixture)',
    );
  } else if (args.contains('--version')) {
    stdout.writeln('cargo $pin (fixture)');
  } else {
    if (config['failBuild'] == true) exit(23);
    final target = args[args.indexOf('--target') + 1];
    final targetDir = Platform.environment['CARGO_TARGET_DIR'] ?? 'target';
    final directory = Directory('$targetDir/$target/release')
      ..createSync(recursive: true);
    final suffix = target.contains('windows') ? '.exe' : '';
    File('${directory.path}/helper$suffix').writeAsStringSync('binary:$target');
    if (suffix.isNotEmpty && config['omitPdb'] != true) {
      File('${directory.path}/helper.pdb').writeAsStringSync('symbols:$target');
    }
    File(
      '${control.parent.path}/builds.log',
    ).writeAsStringSync('$target\n', mode: FileMode.append);
  }
}
