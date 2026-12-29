import 'dart:io';

import 'package:fl_clash/common/path.dart' show appPath;
import 'package:fl_clash/core/desktop/startup_diagnostic.dart';

enum CoreExecutableObservation { file, notFound, other, unavailable }

enum WindowsRecoveryOutcome {
  recovered, restartFailed, configurationFailed, authorizationRequired,
  superseded, alreadyConnected, safeMode, observationTimeout,
}

Future<CoreExecutableObservation> observeCoreExecutable() async {
  try {
    final type = await FileSystemEntity.type(appPath.corePath);
    if (type == FileSystemEntityType.file) return CoreExecutableObservation.file;
    if (type == FileSystemEntityType.notFound) return CoreExecutableObservation.notFound;
    return CoreExecutableObservation.other;
  } catch (_) {
    return CoreExecutableObservation.unavailable;
  }
}

/// Share the existing desktop observation slot. Local startup handling must
/// neither enable reporting nor disappear when a user turns reporting off.
abstract final class DesktopStartupObservers {
  // The local observer runs first. Pair only the original cold-start failure
  // with its outcome; a second launch must never inherit the first result.
  static final recovery = Expando<Future<WindowsRecoveryOutcome>>();
  static CoreStartupObserver? _report;
  static CoreStartupObserver? _local;
  static CoreStartupObserver? _installed;

  static CoreStartupObserver? get report => _report;
  static set report(CoreStartupObserver? value) {
    _report = value;
    _bind();
  }

  static void Function() listenLocally(CoreStartupObserver listener) {
    _local = listener;
    _bind();
    return () {
      if (!identical(_local, listener)) return;
      _local = null;
      _bind();
    };
  }

  static void _bind() {
    final report = _report;
    final local = _local;
    if (report == null && local == null) {
      if (identical(desktopCoreStartupObserver, _installed)) {
        desktopCoreStartupObserver = null;
      }
      _installed = null;
      return;
    }
    // The lifecycle captures this callback at launch, before awaiting IPC.
    // A listener installed later must not receive an earlier launch's result.
    _installed = (diagnostic) {
      try {
        if (identical(local, _local)) local?.call(diagnostic);
      } finally {
        if (identical(report, _report)) report?.call(diagnostic);
      }
    };
    desktopCoreStartupObserver = _installed;
  }
}
