import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

// The machine cannot change while this process is running. Share the result
// (including a fallback) between update checks and AppImage verification.
final _hostAbi = probeUnixUpdateAbi(() => Process.start('uname', ['-m']));
Future<String> unixUpdateAbi() => _hostAbi;

String resolveUnixUpdateAbi(String machine, Abi running) {
  switch (machine.trim().toLowerCase()) {
    case 'aarch64':
    case 'arm64':
      return 'arm64';
    case 'amd64':
    case 'x86_64':
      return 'x64';
  }
  return switch (running) {
    Abi.linuxArm64 || Abi.macosArm64 => 'arm64',
    // macosArm64e was added after the package's minimum Dart SDK.
    _ when running.toString() == 'macos_arm64e' => 'arm64',
    _ => 'x64',
  };
}

Future<String> probeUnixUpdateAbi(
  Future<Process> Function() start, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final fallback = resolveUnixUpdateAbi('', Abi.current());
  Process? child;
  var expired = false;
  Future<String> readMachine() async {
    final process = await start();
    child = process;
    // The deadline includes spawning. A late start must also be reaped.
    if (expired) process.kill(ProcessSignal.sigkill);
    final (code, machine, _) = await (
      process.exitCode,
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.drain<void>(),
    ).wait;
    return code == 0 ? resolveUnixUpdateAbi(machine, Abi.current()) : fallback;
  }

  try {
    return await readMachine().timeout(
      timeout,
      onTimeout: () {
        expired = true;
        child?.kill(ProcessSignal.sigkill);
        return fallback;
      },
    );
  } on ProcessException {
    return fallback;
  } on ParallelWaitError {
    return fallback;
  }
}
