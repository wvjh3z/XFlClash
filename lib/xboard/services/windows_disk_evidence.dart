import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Annotate the existing exception only. Never copy a path or exception
/// message into the diagnostic, or probe a UNC/removable drive.
class WindowsDiskEvidence implements EventProcessor {
  WindowsDiskEvidence(this.enabled, {this.freeBytes = _freeBytes});
  final bool Function() enabled;
  final int? Function(String drive) freeBytes;

  static int? _freeBytes(String drive) => using((arena) {
    final kernel = DynamicLibrary.open('kernel32.dll');
    final type = kernel
        .lookupFunction<
          Uint32 Function(Pointer<Utf16>),
          int Function(Pointer<Utf16>)
        >('GetDriveTypeW');
    final path = drive.toNativeUtf16(allocator: arena);
    if (type(path) != 3) return null;
    final free = kernel
        .lookupFunction<
          Int32 Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          ),
          int Function(
            Pointer<Utf16>,
            Pointer<Uint64>,
            Pointer<Uint64>,
            Pointer<Uint64>,
          )
        >('GetDiskFreeSpaceExW');
    final bytes = arena<Uint64>();
    return free(path, bytes, nullptr, nullptr) == 0 ? null : bytes.value;
  });

  @override
  SentryEvent apply(SentryEvent event, Hint hint) {
    try {
      if (!enabled()) return event;
      final error = event.throwable;
      final os = error is FileSystemException ? error.osError : error;
      if (os is! OSError || os.errorCode != 112) return event;
      final file = error is FileSystemException ? error : null;
      final operation = file?.message.toLowerCase() ?? '';
      final path = file?.path ?? '';
      final drive = RegExp(r'^[A-Za-z]:[\\/]').firstMatch(path);
      final bytes = drive == null ? null : freeBytes('${path[0]}:\\');
      event.contexts['windows_disk'] = {
        'operation': [
          'write',
          'create',
          'copy',
          'rename',
          'open',
          'flush',
        ].firstWhere(operation.contains, orElse: () => 'unknown'),
        'drive_free': switch (bytes) {
          null => 'unknown',
          < 67108864 => 'lt64MiB',
          < 1073741824 => 'lt1GiB',
          _ => 'ge1GiB',
        },
      };
    } catch (_) {
      // The original event must survive a failed probe.
    }
    return event;
  }
}
