import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:fl_clash/xboard/storage/brand_paths.dart';
import 'package:fl_clash/xboard/storage/data_directory_lock.dart';
import 'package:path/path.dart' as p;
import 'package:xboard_desktop/xboard_desktop.dart';

/// Windows form A only, after showPlaceholder installs the startup receiver.
/// The lock is authoritative. Registration and notification cannot turn a
/// duplicate into an owner or a platform failure into a second startup page.
Future<bool> claimWindowsDataDirectory(
  DataDirectoryLock lock,
  XbLaunchSession launch, {
  String brandId = nativeBrandId,
  Future<String> Function()? lockFilePath,
}) async {
  final acquired = await lock.acquire();
  if (brandId.isEmpty || launch.exitRequested) return acquired;

  try {
    final path = await (lockFilePath?.call() ?? appPath.lockFilePath);
    if (!p.windows.isAbsolute(path) || launch.exitRequested) return acquired;
    // Neither the executable path nor a mutable window title identifies this
    // user data directory. Keep the profile path out of Win32's atom table.
    final normalized = p.windows.normalize(path).toLowerCase();
    final scope = utf8.encode('$brandId\u0000$normalized');
    final identity = sha256.convert(scope).toString();
    final activate = dataOwnerActivation(WeakReference(launch), lock);
    final elapsed = Stopwatch()..start();
    // Registration can precede SetChildContent. The duplicate may also
    // arrive before publication. Retry only an explicit negative response.
    for (var attempt = 0; attempt < 20; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final remaining = const Duration(seconds: 1) - elapsed.elapsed;
      if (launch.exitRequested ||
          lock.isHeld != acquired ||
          remaining <= Duration.zero) {
        break;
      }
      final call = acquired
          ? XboardDesktop.registerWindowsDataOwner(identity, activate)
          : XboardDesktop.activateWindowsDataOwner(identity);
      const limit = Duration(milliseconds: 500);
      if (await call.timeout(remaining < limit ? remaining : limit) != false) {
        break;
      }
    }
  } catch (_) {
    // A missing/older plugin or unavailable peer cannot change lock ownership.
  }
  return acquired;
}
