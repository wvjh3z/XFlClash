import 'dart:async';
import 'dart:math';

/// Keep the synchronous Core hooks independent of the SDK and of UI state.
enum RuntimeAction { nodeSelection, networkChange, vpnStart, vpnStop, chat }

enum RuntimeSignal { ipcLost, mainDelay, chatFailure, chatReady }

typedef RuntimeReport = void Function(RuntimeSignal, Map<String, Object>);

class RuntimeEvidence {
  RuntimeEvidence({
    required this.report,
    required this.snapshot,
    int Function()? micros,
    double Function()? random,
  }) : _micros = micros ?? _elapsed,
       _random = random ?? Random().nextDouble;

  static final _clock = Stopwatch()..start();
  static int _elapsed() => _clock.elapsedMicroseconds;
  final int Function() _micros;
  final double Function() _random;
  final RuntimeReport report;
  final void Function(Map<String, Object>) snapshot;

  // Only the active platform has a sink, and only while reporting is enabled.
  static RuntimeEvidence? android, windows, mac;
  static void stop() {
    mac?._timer?.cancel();
    android = windows = mac = null;
  }

  final _budget = <RuntimeSignal, List<int>>{};
  bool _reserve(RuntimeSignal signal) {
    final now = _micros();
    final times = _budget[signal] ??= [];
    times.removeWhere((t) => now - t >= Duration.microsecondsPerDay);
    if (times.length >= 2 ||
        (times.isNotEmpty &&
            now - times.last < 30 * Duration.microsecondsPerMinute)) {
      return false;
    }
    times.add(now);
    return true;
  }

  final _state = <String, Object>{
    'monitor_start_ms': DateTime.now().millisecondsSinceEpoch,
    if (const bool.hasEnvironment('FLUTTER_VERSION'))
      'flutter': const String.fromEnvironment('FLUTTER_VERSION'),
  };
  void _update(String key, Object value, {bool stamp = false}) {
    if (!stamp && _state[key] == value) return;
    _state[key] = value;
    if (stamp) _state['${key}_at_ms'] = DateTime.now().millisecondsSinceEpoch;
    snapshot(Map.unmodifiable(_state));
  }

  void action(RuntimeAction action) =>
      _update('action', action.name, stamp: true);
  void lifecycle(Enum state) {
    if (state.name == 'resumed') {
      _state['resumed_at_ms'] = DateTime.now().millisecondsSinceEpoch;
    }
    _update('lifecycle', state.name, stamp: true);
  }

  void core(Enum phase) => _update('core', phase.name, stamp: true);
  void memoryWarning() => _update('memory_warning', true, stamp: true);
  void vpn(bool active) => _update('vpn', active);
  void renderer(bool impeller) =>
      _update('renderer', impeller ? 'impeller' : 'skia');
  void network(Enum? kind) => _update('network', kind?.name ?? 'multiple');

  Future<void> chat({
    required int elapsedMs,
    required int? launchedMs,
    required Enum? failure,
    required Future<Object?> Function() readHints,
  }) async {
    final signal = failure == null
        ? RuntimeSignal.chatReady
        : RuntimeSignal.chatFailure;
    if (failure == null && _random() >= .01) return;
    if (!_reserve(signal)) return;
    String preheat = 'unknown';
    int? webView;
    try {
      final hints = await readHints().timeout(const Duration(seconds: 1));
      if (hints is Map) {
        final state = hints['warm'];
        if (state == 'ready' || state == 'failed' || state == 'skipped') {
          preheat = state as String;
        }
        final major = hints['major'];
        if (major is int && major > 0 && major < 1000) webView = major;
      }
    } catch (_) {
      // Older WebViews and detached activities may not provide hints.
    }
    if (!identical(android, this)) return;
    report(signal, {
      'preheat': preheat,
      'webview_major': ?webView,
      'launch_ms': ?launchedMs,
      'elapsed_ms': elapsedMs,
      'failure': ?failure?.name,
    });
  }

  int? _connected, _rx, _tx;
  void connected() {
    _connected = _micros();
    _rx = _tx = null;
  }

  void received() => _rx = _micros();
  void sent() => _tx = _micros();
  void lost(bool transportFailed) {
    if (!_reserve(RuntimeSignal.ipcLost)) return;
    final now = _micros();
    final data = <String, Object>{
      'phase': 'running',
      'reason': transportFailed ? 'transport_failed' : 'unexpected_disconnect',
      if (_connected case final int t) 'connected_ms': (now - t) ~/ 1000,
      if (_rx case final int t) 'last_rx_ms': (now - t) ~/ 1000,
      if (_tx case final int t) 'last_tx_ms': (now - t) ~/ 1000,
    };
    // Let lifecycle cleanup proceed before any SDK or system call.
    scheduleMicrotask(() {
      if (identical(windows, this)) report(RuntimeSignal.ipcLost, data);
    });
  }

  int _events = 0, _dns = 0, _titles = 0, _maxUs = 0, _samples = 0;
  Timer? _timer;
  int _last = 0;
  int? beginEvent(bool dns) {
    if (dns) _dns++;
    return (++_events & 31) == 1 ? _micros() : null;
  }

  void endEvent(int start) {
    _samples++;
    _maxUs = max(_maxUs, _micros() - start);
  }

  void title() => _titles++;
  void startHeartbeat() {
    _last = _micros();
    _timer ??= Timer.periodic(const Duration(seconds: 5), (_) => heartbeat());
  }

  void heartbeat() {
    final now = _micros();
    final elapsed = (now - _last) ~/ 1000;
    _last = now;
    // Long sleep/resume gaps are not a useful main-isolate latency signal.
    if (elapsed >= 5500 &&
        elapsed <= 15000 &&
        _reserve(RuntimeSignal.mainDelay)) {
      report(RuntimeSignal.mainDelay, {
        'window_ms': elapsed,
        'timer_late_ms': elapsed - 5000,
        'core_events': _events,
        'dns_events': _dns,
        'tray_attempts': _titles,
        'sample_count': _samples,
        'dispatch_max_us': _maxUs,
      });
    }
    _events = _dns = _titles = _maxUs = _samples = 0;
  }
}
