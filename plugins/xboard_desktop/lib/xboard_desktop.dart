import 'package:flutter/services.dart';

/// The plugin owns neither the runner's window nor the support WebView.
/// The caller controls when to reveal the runner and when to retire a WebView.
abstract final class XboardDesktop {
  static const _channel = MethodChannel('xboard/desktop');

  /// A window may not yet be attached during early startup. Returning false
  /// lets the existing bounded startup probe retry without creating a window.
  static Future<bool> showStartupWindow({bool activate = false}) async {
    try {
      return await _channel.invokeMethod<bool>('showStartupWindow', activate) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// A failed focus must not be interpreted as reusing a working chat session.
  static Future<void> focusBorrowedWindow(int handle) async {
    if (handle <= 0) throw ArgumentError.value(handle, 'handle');
    final focused = await _channel.invokeMethod<bool>('focusBorrowedWindow', handle);
    if (focused != true) {
      throw PlatformException(code: 'window_unavailable');
    }
  }
}
