import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/xboard/storage/data_directory_lock.dart';
import 'package:fl_clash/xboard/storage/linux_data_activation.dart';

Future<void> main(List<String> args) async {
  final lock = DataDirectoryLock(lockFilePath: () async => args[0]);
  final signal = Platform.isLinux ? LinuxDataActivation(args[0], args[2]) : null;
  try {
    // Same object, concurrent/repeated acquisition must keep the original handle.
    final acquired = await Future.wait([lock.acquire(), lock.acquire()]);
    if (!acquired.every((value) => value)) {
      if (signal != null && await signal.notify()) stdout.writeln('notified');
      stdout.writeln('occupied');
      return;
    }
    // Represents initialization after the gate; a loser must never write here.
    await File(args[1]).writeAsString(args[2], mode: FileMode.append);
    final server = await signal?.listen(() => stdout.writeln('activated'));
    stdout.writeln('ready');
    await stdin.transform(utf8.decoder).transform(const LineSplitter()).first;
    await server?.close();
    await lock.release();
    stdout.writeln('released');
  } catch (error) {
    stderr.writeln(error.runtimeType);
    exitCode = 2;
  }
}
