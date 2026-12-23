import 'package:fl_clash/core/desktop/startup_diagnostic.dart';

/// Share the existing desktop observation slot. Local startup handling must
/// neither enable reporting nor disappear when a user turns reporting off.
abstract final class DesktopStartupObservers {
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
