import 'package:flutter/services.dart';

/// Only AppKit broadcasts the same notification to both observers during
/// binding. The other platforms route an activation to exactly one owner.
enum StartupSignal { activate, reopen, terminate, handoff }

/// The plugin owns neither the runner's window nor the support WebView.
/// The caller controls when to reveal the runner and when to retire a WebView.
abstract final class XboardDesktop {
  static const _channel = MethodChannel('xboard/desktop');
  static const _startup = MethodChannel('xboard/desktop/startup');
  static void Function(StartupSignal)? _receiver;
  static void Function()? _windowsOwner;

  static Future<void> _receive(MethodCall call) async {
    final onSignal = _receiver;
    if (call.method == 'activateWindowsOwner' && _windowsOwner != null) {
      if (onSignal != null) {
        onSignal(StartupSignal.activate);
      } else {
        _windowsOwner!();
      }
      return;
    }
    if (onSignal == null) throw MissingPluginException();
    switch (call.method) {
      case 'activate':
        onSignal(StartupSignal.activate);
      case 'reopen':
        onSignal(StartupSignal.reopen);
      case 'terminate':
        onSignal(StartupSignal.terminate);
      case 'handoff':
        onSignal(StartupSignal.handoff);
      default:
        throw MissingPluginException();
    }
  }

  /// Install the receiver before native code flushes its registration backlog.
  /// Startup must also work with an older runner or no plugin (widget tests).
  /// True keeps the receiver through binding until GTK reports replacement,
  /// Rust delivers an activation, or the launch session releases ownership.
  /// Older plugins return null and retire on successful binding.
  static Future<bool> listenForStartupSignals(
    void Function(StartupSignal) onSignal,
  ) async {
    _receiver = onSignal;
    _startup.setMethodCallHandler(_receive);
    try {
      return await _startup.invokeMethod<bool>('listen') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  static void removeStartupSignalHandler() {
    _receiver = null;
    if (_windowsOwner == null) _startup.setMethodCallHandler(null);
  }

  /// Only the engine holding the data lock publishes its runner. The owner
  /// outlives the short-lived Rust fallback on the same ordered channel.
  static Future<bool> registerWindowsDataOwner(
    String identity,
    void Function() afterStartup,
  ) async {
    if (_windowsOwner != null) return false;
    _windowsOwner = afterStartup;
    _startup.setMethodCallHandler(_receive);
    var registered = false;
    try {
      final result = await _startup.invokeMethod<bool>(
        'registerWindowsDataOwner',
        identity,
      );
      registered = result == true;
      return registered;
    } finally {
      if (!registered) {
        _windowsOwner = null;
        if (_receiver == null) _startup.setMethodCallHandler(null);
      }
    }
  }

  /// False means the owner hasn't published yet. Null means no safely
  /// retryable answer (e.g. delivery may already be in progress).
  static Future<bool?> activateWindowsDataOwner(String identity) =>
      _startup.invokeMethod<bool>('activateWindowsDataOwner', identity);

  /// The reply follows any activation already sent on this channel.
  static Future<void> cancelStartupSignals() =>
      _startup.invokeMethod<void>('cancel');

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
    final focused = await _channel.invokeMethod<bool>(
      'focusBorrowedWindow',
      handle,
    );
    if (focused != true) {
      throw PlatformException(code: 'window_unavailable');
    }
  }
}
