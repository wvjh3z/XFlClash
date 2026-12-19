import 'dart:io';

import 'xb_appimage_owner.dart';
import 'xb_appimage_restart.dart';

void _requireImage(File target, Link image) {
  if (FileSystemEntity.typeSync(target.path, followLinks: false) !=
          FileSystemEntityType.file ||
      target.resolveSymbolicLinksSync() != target.path ||
      image.targetSync() != target.path) {
    throw StateError('AppImage target changed');
  }
}

/// Keep the old image until preparation and the exit request have succeeded.
/// All rollback artifacts stay beside the target (same filesystem).
Future<void> xbInstallAppImage({
  required String downloadedPath,
  required String appImagePath,
  required Future<void> Function() requestExit,
  Future<XbAppImageRestartTicket> Function(String)? prepareRestart,
  XbAppImageRuntime runtime = const XbAppImageRuntime(),
}) async {
  final target = File(appImagePath);
  final image = await runtime.identify(appImagePath);
  _requireImage(target, image);
  final staging = await target.parent.createTemp('.xb_appimage_update-');
  final backup = File('${staging.path}/previous.AppImage');
  XbAppImageRestartTicket? ticket;
  var replaced = false;
  var restoreFailed = false;
  var committed = false;
  RandomAccessFile? pinned;
  late Link installed;
  try {
    final replacement = await File(
      downloadedPath,
    ).copy('${staging.path}/replacement');
    final chmod = await Process.run('chmod', ['+x', replacement.path]);
    if (chmod.exitCode != 0) {
      throw StateError('Cannot make AppImage executable');
    }
    // Copy from the kernel's reference, not a second lookup of APPIMAGE.
    await File(image.path).copy(backup.path);
    // Track the staged inode through rename for rollback. A different file
    // subsequently placed at the same path must not be overwritten either.
    pinned = await replacement.open();
    installed = Directory('/proc/self/fd')
        .listSync(followLinks: false)
        .whereType<Link>()
        .firstWhere((fd) {
          try {
            return fd.targetSync() == replacement.path;
          } on FileSystemException {
            return false;
          }
        });
    ticket = await (prepareRestart != null
        ? prepareRestart(appImagePath)
        : xbPrepareAppImageRestart(
            appImagePath,
            backupPath: backup.path,
            replacementPath: replacement.path,
          ));
    _requireImage(replacement, installed);
    _requireImage(target, image);
    replacement.renameSync(appImagePath);
    replaced = true;
    await ticket.commit();
    await requestExit();
    committed = true;
  } catch (_) {
    // The old app is still alive when an exit request fails. Cancel its waiter
    // before restoring the original path; never leave a late restart armed.
    Object? cancelFailure;
    try {
      await ticket?.cancel();
    } catch (error) {
      cancelFailure = error;
    }
    if (replaced) {
      try {
        _requireImage(target, installed);
        backup.renameSync(appImagePath);
      } catch (_) {
        restoreFailed = true;
        throw StateError('AppImage recovery retained at ${backup.path}');
      }
    }
    if (cancelFailure != null) {
      throw StateError(
        'AppImage restored but restart cancellation failed: $cancelFailure',
      );
    }
    rethrow;
  } finally {
    await pinned?.close();
    // Real handleExit normally terminates the process rather than returning.
    // Preserve the backup then; a failed restore must never delete it.
    if (!restoreFailed && (!replaced || !committed)) {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }
}
