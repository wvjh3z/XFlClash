import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'xb_appimage_restart.dart';

/// AppImageKit 5735cc5 execs AppRun with the mount open on fd 1023 and
/// the read end of a keepalive pipe. The daemonized FUSE writer still runs
/// the original image. Neither the mount name nor APPIMAGE proves its path.
class XbAppImageRuntime {
  const XbAppImageRuntime({this.proc = '/proc', this.environment});

  final String proc;
  final Map<String, String>? environment;

  Future<Link> identify(String path) async {
    final daemon = await Isolate.run(() => _findDaemon(path));
    if (daemon == null) throw StateError('Cannot identify running AppImage');
    return Link(daemon);
  }

  String? _findDaemon(String path) {
    final env = environment ?? Platform.environment;
    final root = env['APPDIR'];
    final exe = env['XBOARD_APPIMAGE_EXECUTABLE'];
    if (!Platform.isLinux ||
        !path.startsWith('/') ||
        path.endsWith(' (deleted)') ||
        path != env['APPIMAGE'] ||
        root == null ||
        !root.startsWith('/') ||
        root != env['XBOARD_APPIMAGE_ROOT'] ||
        exe == null ||
        File(exe).parent.path != root ||
        _readLink('$proc/self/exe') != exe ||
        _readLink('$proc/self/fd/1023') != root ||
        !_isImageMount(root)) {
      return null;
    }

    final started = _started('$proc/self');
    final readers = _descriptors('$proc/self', access: 0);
    if (readers.isEmpty) return null;
    // The FUSE daemon is reparented, not a child of the Flutter process.
    // Inspect descriptors only for processes executing the exact target.
    for (final entry in Directory(proc).listSync(followLinks: false)) {
      if (entry is! Directory ||
          int.tryParse(entry.path.substring(proc.length + 1)) == null) {
        continue;
      }
      final daemon = '${entry.path}/exe';
      if (_readLink(daemon) != path) continue;
      try {
        // A pipe inherited from an outer AppImage predates our exec chain.
        if (_started(entry.path) < started) continue;
        final writers = _descriptors(entry.path, access: 1);
        if (writers.contains('/dev/fuse') && writers.any(readers.contains)) {
          return daemon;
        }
      } on FileSystemException {
        // A different instance may already have exited.
      }
    }
    return null;
  }

  int _started(String process) {
    final stat = File('$process/stat').readAsStringSync(encoding: latin1);
    return int.parse(xbParseAppImageProcess(stat).started);
  }

  bool _isImageMount(String root) {
    final id = _fdField('$proc/self/fdinfo/1023', 'mnt_id');
    if (id == null) return false;
    final escaped = root
        .replaceAll(r'\', r'\134')
        .replaceAll(' ', r'\040')
        .replaceAll('\t', r'\011')
        .replaceAll('\n', r'\012');
    final lines = File('$proc/self/mountinfo').readAsLinesSync(
      encoding: const Utf8Codec(allowMalformed: true),
    );
    for (final line in lines) {
      if (!line.startsWith('$id ')) continue;
      final fields = line.split(' ');
      final separator = fields.indexOf('-');
      return separator >= 6 &&
          separator + 1 < fields.length &&
          fields[3] == '/' &&
          fields[4] == escaped &&
          fields[5].split(',').contains('ro') &&
          fields[separator + 1].split('.').first == 'fuse';
    }
    return false;
  }

  Set<String> _descriptors(String process, {required int access}) {
    final result = <String>{};
    for (final fd in Directory('$process/fd').listSync(followLinks: false)) {
      final target = _readLink(fd.path);
      if (target == '/dev/fuse' && access == 1) {
        result.add('/dev/fuse');
      } else if (target != null && target.startsWith('pipe:[')) {
        final name = fd.uri.pathSegments.last;
        final flags = _fdField('$process/fdinfo/$name', 'flags');
        final mode = int.tryParse(flags ?? '', radix: 8);
        if (mode != null && mode & 3 == access) result.add(target);
      }
    }
    return result;
  }
}

String? _fdField(String path, String key) {
  try {
    for (final line in File(path).readAsLinesSync()) {
      if (line.startsWith('$key:')) return line.substring(key.length + 1).trim();
    }
  } on FileSystemException {
    // A transient descriptor may have closed during enumeration.
  }
  return null;
}

String? _readLink(String path) {
  try {
    return Link(path).targetSync();
  } on FileSystemException {
    return null;
  }
}
