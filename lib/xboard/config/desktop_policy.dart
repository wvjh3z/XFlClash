import 'dart:ui' show Size;

import 'xboard_config.dart';

/// Desktop hosts select these policies after the launch configuration is
/// bound. A null size policy keeps the upstream display-fitting algorithm.
extension XbDesktopPolicy on XboardConfig {
  ({Size initial, Size minimum})? get desktopWindowSizes => formA
      ? (initial: const Size(1280, 800), minimum: const Size(1000, 680))
      : null;

  /// The manager and the tray must agree about which commands are registered.
  bool get disableDesktopShortcuts => formA;
}
