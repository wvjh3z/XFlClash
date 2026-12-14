import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/window.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/xboard/widgets/xb_startup_screen.dart';
import 'package:flutter/widgets.dart';
import 'package:rust_api/window.dart' show desktopWindow, WindowListener;
import 'package:xboard_desktop/xboard_desktop.dart';

typedef _RustFailure = ({Object error, StackTrace stack});

enum _Phase { starting, waiting, failure, handedOff, exited }

/// Identity is the cancellation token. Explicit intent survives silent mode
/// and a late first binding, but not a new owner or a newer activation.
final class _Reveal {
  _Reveal(this.explicit);
  final bool explicit;
  int retries = 0;
  bool pending = false;
}

/// Owns the startup window until Application takes over, including the gap
/// between the placeholder and an error page. Never owns the data container.
final class XbLaunchSession with WindowListener {
  XbLaunchSession({
    required Future<void> Function() initializeRust,
    required Future<void> Function() onExit,
  }) : _initializeRust = initializeRust,
       _onExit = onExit;

  static const _budget = Duration(seconds: 2);
  static const _backoff = [1, 2, 4, 8];
  final Future<void> Function() _initializeRust;
  final Future<void> Function() _onExit;
  final _frame = Completer<void>();
  _Phase _phase = _Phase.starting;
  VoidCallback? _onPlaceholderActivate;
  _Reveal? _request;
  Timer? _retry;
  bool Function()? _isSilent;
  bool _rustAvailable = false;
  bool _bound = false;
  Future<bool>? _binding;
  Future<void>? _failureChrome;

  bool get exitRequested => _phase == _Phase.exited;
  bool get _ownsWindow => _phase == _Phase.waiting || _phase == _Phase.failure;
  bool _wanted(_Reveal request) =>
      _ownsWindow &&
      identical(request, _request) &&
      (request.explicit || _isSilent?.call() != true);

  void _transition(_Phase next) {
    _retry?.cancel();
    _request = null;
    _onPlaceholderActivate = null;
    if (system.isDesktop && _ownsWindow && next != _Phase.failure) {
      desktopWindow.removeListener(this);
    }
    _phase = next;
  }

  void setSilentLaunch(bool silent) => _isSilent = () => silent;

  Future<void> exit() async {
    if (exitRequested || _phase == _Phase.handedOff) return;
    _transition(_Phase.exited);
    await _onExit();
  }

  @override
  void onWindowShouldTerminate() {
    if (_ownsWindow) unawaited(exit());
  }

  @override
  void onWindowClose() {
    if (_phase == _Phase.failure) unawaited(exit());
  }

  @override
  void onWindowActivate() {
    _onPlaceholderActivate?.call();
    if (_ownsWindow) _requestWindow(explicit: true);
  }

  // The frame callback and the entry point may run in different error zones.
  // Start lazily and deliver failures only to the entry point's catch.
  late final Future<_RustFailure?> _rustReady =
      Future<void>.sync(_initializeRust).then<_RustFailure?>(
        (_) {
          _rustAvailable = true;
          return null;
        },
        onError: (Object error, StackTrace stack) =>
            (error: error, stack: stack),
      );

  Future<void> waitForRust() async {
    final failure = await _rustReady;
    if (failure != null) {
      Error.throwWithStackTrace(failure.error, failure.stack);
    }
  }

  Future<bool> _bindWindow() => _binding ??= _bind();

  Future<bool> _bind() async {
    if (await _rustReady != null || !_ownsWindow) return false;
    try {
      await desktopWindow.ensureInitialized();
      _bound = true;
      if (_phase == _Phase.failure) _prepareErrorWindow();
      return true;
    } catch (error) {
      // Only binding can be retried, never Rust initialization.
      _binding = null;
      _log(error);
      return false;
    }
  }

  void showPlaceholder(String name, {VoidCallback? onActivate}) {
    _transition(_Phase.waiting);
    _onPlaceholderActivate = onActivate;
    if (system.isDesktop) desktopWindow.addListener(this);
    runApp(
      XbStartupScreen(
        name: name,
        onSlow: () {
          if (_phase == _Phase.waiting) _requestWindow(explicit: false);
        },
        onExit: () {
          if (_phase == _Phase.waiting) unawaited(exit());
        },
        onDispose: () {
          if (_phase == _Phase.waiting) _transition(_Phase.handedOff);
        },
      ),
    );
    if (system.isDesktop) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_ownsWindow) _bindWindow().ignore();
      });
    }
  }

  /// Register this future with subscriptions, never await it before runApp.
  Future<void> prepareHandoff({required bool Function() isSilent}) {
    _isSilent = isSilent;
    return _frame.future.then(
      (_) => WidgetsBinding.instance.waitUntilFirstFrameRasterized,
    );
  }

  Widget handoff(Widget child) => _phase == _Phase.waiting
      ? XbApplicationFrame(ready: _frame, child: child)
      : child;

  void showFailure(Widget failure) {
    if (_phase != _Phase.starting && _phase != _Phase.waiting) return;
    final branded = _phase == _Phase.waiting;
    final explicit = _request?.explicit ?? false;
    _transition(_Phase.failure);
    runApp(failure);
    if (!system.isDesktop) return;
    if (!branded) {
      unawaited(window?.showInitFailure(onExit: exit));
      return;
    }
    // Keep the existing listener even when Rust is still starting. Once the
    // binding finishes, reopen/quit signals reach the same owner.
    if (_bound) {
      _prepareErrorWindow();
    } else {
      _bindWindow().ignore();
    }
    _requestWindow(explicit: explicit);
  }

  void _prepareErrorWindow() {
    _failureChrome ??= _restoreChrome();
  }

  Future<void> _restoreChrome() async {
    var valid = true;
    try {
      await window!
          .prepareBoundInitFailure(
            wanted: () => valid && _phase == _Phase.failure,
          )
          .timeout(_budget);
    } catch (error) {
      _log(error);
    } finally {
      valid = false;
    }
  }

  void _requestWindow({required bool explicit}) {
    if (window == null) return;
    final previous = _request;
    if (previous != null &&
        (!explicit || previous.explicit && previous.pending)) {
      return;
    }
    _retry?.cancel();
    final request = _request = _Reveal(explicit);
    unawaited(_attempt(request));
  }

  void _schedule(_Reveal request, Future<void> Function(_Reveal) retry) {
    if (!_wanted(request)) return;
    if (_phase == _Phase.failure && request.retries >= _backoff.length) {
      commonPrint.log(
        'Startup error window unavailable',
        logLevel: LogLevel.warning,
      );
      return;
    }
    final delay = _backoff[request.retries.clamp(0, _backoff.length - 1)];
    request.retries++;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: delay), () => unawaited(retry(request)));
  }

  Future<bool> _visible() =>
      desktopWindow.isVisible().timeout(_budget, onTimeout: () => false);

  Future<void> _attempt(_Reveal request) async {
    if (!_wanted(request)) return;
    request.pending = true;
    try {
      var bound = _bound;
      // Only a routine slow-start probe waits for binding. Activation and
      // errors must be able to use the native channel immediately.
      if (!bound && _phase == _Phase.waiting && !request.explicit) {
        bound = await _bindWindow().timeout(_budget, onTimeout: () => false);
      }
      if (!bound && _phase == _Phase.failure && request.retries > 0) {
        // Retry a rejected binding without delaying the native fallback.
        _bindWindow().ignore();
      }
      if (!_wanted(request)) return;
      final nativeFirst = _phase == _Phase.failure && request.explicit;
      if (bound && !nativeFirst && await _showBound(request)) return;
      if (!_wanted(request)) return;
      final shown = await XboardDesktop.showStartupWindow(
        activate: request.explicit,
      ).timeout(_budget, onTimeout: () => false);
      if (!_wanted(request)) return;
      if (shown) {
        if (!bound) unawaited(_confirmAfterBinding(request));
        return;
      }
      if (nativeFirst && _bound && await _showBound(request)) return;
    } catch (error) {
      _log(error);
    } finally {
      request.pending = false;
    }
    _schedule(request, _attempt);
  }

  Future<bool> _showBound(_Reveal request) async {
    bool valid = true;
    bool wanted() => valid && _wanted(request);
    try {
      if (_phase == _Phase.failure) {
        await _failureChrome;
        if (!wanted()) return true;
        await window!.showBoundInitFailure(wanted).timeout(_budget);
      } else {
        if (!request.explicit && await _visible()) return true;
        if (!wanted()) return true;
        await window!.showWhile(wanted, timeout: _budget);
      }
      return !wanted() || await _visible();
    } catch (error) {
      _log(error);
      return false;
    } finally {
      valid = false;
    }
  }

  // Win32 hides its HWND on first binding. This observer must not occupy the
  // activation slot or replay a successful activation on a visible window.
  Future<void> _confirmAfterBinding(_Reveal request) async {
    if (!_wanted(request)) return;
    final bound = await _bindWindow();
    if (!_wanted(request)) return;
    if (!bound) {
      if (_rustAvailable) _schedule(request, _confirmAfterBinding);
      return;
    }
    try {
      if (await _visible()) return;
    } catch (error) {
      _log(error);
    }
    if (_wanted(request)) await _attempt(request);
  }

  void _log(Object error) => commonPrint.log(
    'Startup window not ready: ${error.runtimeType}',
    logLevel: LogLevel.debug,
  );
}
