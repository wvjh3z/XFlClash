import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

/// A GApplication without a session bus cannot forward a second launch.
/// The socket carries only a wakeup, never arguments or profile data.
class LinuxDataActivation {
  LinuxDataActivation(String lockPath, String brand)
    : _directory = File(lockPath).absolute.parent,
      _name =
          '.xb-${sha256.convert(utf8.encode(brand)).toString().substring(0, 20)}.sock';

  final Directory _directory;
  final String _name;

  Future<T> _withAddress<T>(Future<T> Function(InternetAddress) use) async {
    Directory? alias;
    try {
      var path = p.join(_directory.path, _name);
      if (utf8.encode(path).length > 107) {
        // sockaddr_un has a byte limit. A private, temporary alias keeps the
        // socket itself inside the protected data root even for long paths.
        alias = await Directory('/tmp').createTemp('xb-');
        final link = await Link('${alias.path}/d').create(_directory.path);
        path = p.join(link.path, _name);
      }
      return await use(InternetAddress(path, type: InternetAddressType.unix));
    } finally {
      await alias?.delete(recursive: true);
    }
  }

  /// Only the exclusive lock holder may replace a stale socket after a crash.
  Future<ServerSocket> listen(void Function() activate) async {
    final path = p.join(_directory.path, _name);
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.unixDomainSock) {
      await File(path).delete();
    } else if (type != FileSystemEntityType.notFound) {
      throw const FileSystemException('Unexpected activation endpoint');
    }
    final server = await _withAddress(
      (address) => ServerSocket.bind(address, 0),
    );
    server.listen((peer) async {
      peer.done.ignore();
      try {
        activate();
        peer.add(const [1]);
        await peer.flush();
      } on SocketException {
        // The requesting process may already have exited.
      } finally {
        peer.destroy();
      }
    }, onError: (_) {});
    return server;
  }

  Future<bool> notify() => _withAddress((address) async {
    // A competing launch may arrive between lock acquisition and bind.
    for (var attempt = 0; attempt < 10; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final Socket peer;
      try {
        peer = await Socket.connect(
          address,
          0,
          timeout: const Duration(milliseconds: 100),
        );
      } on SocketException {
        continue;
      }
      // Never replay a delivered wakeup just because the reply was lost.
      try {
        final reply = await peer.first.timeout(
          const Duration(milliseconds: 500),
        );
        return reply.isNotEmpty && reply.first == 1;
      } on Exception {
        return false;
      } on StateError {
        return false;
      } finally {
        peer.destroy();
      }
    }
    return false;
  });
}
