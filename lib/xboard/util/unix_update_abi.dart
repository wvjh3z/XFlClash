import 'dart:io';

/// Keep manifest selection and the Linux handoff on the same host ABI policy.
Future<String> unixUpdateAbi() async {
  try {
    final result = await Process.run('uname', ['-m']);
    final machine = (result.stdout as String).trim().toLowerCase();
    return machine == 'aarch64' || machine == 'arm64' ? 'arm64' : 'x64';
  } catch (_) {
    return 'x64';
  }
}
