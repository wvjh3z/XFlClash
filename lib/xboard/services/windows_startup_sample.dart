import 'dart:async';
import 'dart:developer';
import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:fl_clash/core/desktop/startup_diagnostic.dart';

/// One foreground launch. Engine frame timestamps and Timeline.now use the
/// monotonic timeline clock; late batches must not move a frame into the window.
final class WindowsStartupSample {
  WindowsStartupSample(this.onComplete);

  final void Function(Map<String, int> summary) onComplete;
  final _start = Timeline.now;
  final _points = <String, int>{};
  Timer? _timeout;
  Timer? _frameWindow;
  bool _collectingFrames = false;
  bool _frameWindowComplete = false;
  int? _shown;
  int _frames = 0, _slow = 0, _worst = 0, _worstAt = 0;
  bool _closed = false;

  void start() {
    desktopColdStartPoint = _mark;
    _timeout = Timer(const Duration(seconds: 45), _finish);
  }

  void _mark(ColdStartPoint point) {
    if (_closed) return;
    _points.putIfAbsent('${point.name}_ms', () => (Timeline.now - _start) ~/ 1000);
    if (_frameWindowComplete && point == ColdStartPoint.peerSeen) _finish();
  }

  void shown() {
    if (_closed || _shown != null) return;
    _shown = Timeline.now;
    _collectingFrames = true;
    SchedulerBinding.instance.addTimingsCallback(_timings);
    // Allow one additional second for batched FrameTiming delivery.
    _frameWindow = Timer(const Duration(seconds: 11), () {
      _stopFrames();
      _frameWindowComplete = true;
      if (_points.containsKey('peerSeen_ms')) _finish();
    });
  }

  void _timings(List<FrameTiming> timings) {
    for (final timing in timings) {
      final offset = timing.timestampInMicroseconds(FramePhase.vsyncStart) - _shown!;
      if (offset < 0 || offset >= 10000000) continue;
      final duration = timing.totalSpan.inMicroseconds;
      _frames++;
      if (duration >= 32000) _slow++;
      if (duration > _worst) {
        _worst = duration;
        _worstAt = offset;
      }
    }
  }

  void _finish() {
    if (_closed) return;
    cancel();
    final shown = _shown;
    if (shown == null) return;
    onComplete({
      ..._points,
      'shown_ms': (shown - _start) ~/ 1000,
      'frame_window_complete': _frameWindowComplete ? 1 : 0,
      'frames': _frames,
      'frames_over_32ms': _slow,
      if (_frames > 0) 'worst_frame_us': _worst,
      if (_frames > 0) 'worst_frame_after_show_ms': _worstAt ~/ 1000,
    });
  }

  void cancel() {
    if (_closed) return;
    _closed = true;
    _timeout?.cancel();
    _frameWindow?.cancel();
    if (desktopColdStartPoint == _mark) desktopColdStartPoint = null;
    _stopFrames();
  }

  void _stopFrames() {
    if (!_collectingFrames) return;
    _collectingFrames = false;
    SchedulerBinding.instance.removeTimingsCallback(_timings);
  }
}
