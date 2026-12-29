import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows x64 and ARM64. SIZE_T is pointer-sized; DWORD is always 32 bits.
final class _Performance extends Struct {
  @Uint32()
  external int cb;
  @UintPtr()
  external int committed;
  @UintPtr()
  external int limit;
  @UintPtr()
  external int peak;
  @UintPtr()
  external int physical;
  @UintPtr()
  external int available;
  // SystemCache, KernelTotal, KernelPaged, KernelNonpaged.
  @Array(4)
  external Array<UintPtr> kernel;
  @UintPtr()
  external int pageSize;
  @Uint32()
  external int handles;
  @Uint32()
  external int processes;
  @Uint32()
  external int threads;
}

final class _Counters extends Struct {
  @Uint32()
  external int cb;
  @Uint32()
  external int faults;
  // PeakWorkingSetSize through PeakPagefileUsage.
  @Array(8)
  external Array<UintPtr> sizes;
  @UintPtr()
  external int privateUsage;
}

class CommitSample {
  const CommitSample({
    required this.limit,
    required this.used,
    required this.physical,
    required this.available,
    required this.systemThreads,
    this.privateBytes,
    this.handles,
  });

  // Memory values in bytes, converted only when reporting.
  final int limit, used, physical, available, systemThreads;
  final int? privateBytes, handles;
  int get remaining => limit - used;

  Map<String, int> fields() => {
    'commit_limit_mib': limit >> 20,
    'commit_used_mib': used >> 20,
    'ram_mib': physical >> 20,
    'ram_available_mib': available >> 20,
    'system_threads': systemThreads,
    if (privateBytes != null) 'app_private_mib': privateBytes! >> 20,
    'app_handles': ?handles,
  };
}

/// Only current-process counters and aggregate system totals. No enumeration.
class WindowsCommitReader {
  static final _kernel = DynamicLibrary.open('kernel32.dll');
  static final _performance = _kernel
      .lookupFunction<
        Int32 Function(Pointer<_Performance>, Uint32),
        int Function(Pointer<_Performance>, int)
      >('K32GetPerformanceInfo');
  static final _memory = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<_Counters>, Uint32),
        int Function(int, Pointer<_Counters>, int)
      >('K32GetProcessMemoryInfo');
  static final _handles = _kernel
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetProcessHandleCount');

  static CommitSample? read() {
    if (!Platform.isWindows) return null;
    return using((arena) {
      final p = arena<_Performance>();
      p.ref.cb = sizeOf<_Performance>();
      if (_performance(p, p.ref.cb) == 0) return null;
      final info = p.ref;
      final page = info.pageSize;
      if (page <= 0 || info.limit <= 0) return null;
      final counters = arena<_Counters>();
      counters.ref.cb = sizeOf<_Counters>();
      final count = arena<Uint32>();
      const currentProcess = -1; // GetCurrentProcess pseudo-handle.
      return CommitSample(
        used: info.committed * page,
        limit: info.limit * page,
        physical: info.physical * page,
        available: info.available * page,
        systemThreads: info.threads,
        privateBytes: _memory(currentProcess, counters, counters.ref.cb) != 0
            ? counters.ref.privateUsage
            : null,
        handles: _handles(currentProcess, count) != 0 ? count.value : null,
      );
    });
  }
}

/// Retain a bounded history for comparing system growth and app growth.
class CommitPressure {
  CommitPressure({required this.trim, required this.report});
  final int Function() trim;
  final void Function(CommitSample, CommitSample?, int, int) report;
  final _history = <(Duration, CommitSample)>[];
  bool active = false;
  int _good = 0, _missing = 0;
  final _reports = <Duration>[];
  Duration? _nextTrim;
  (CommitSample, CommitSample?, int, int)? _pending;

  void observe(
    Duration now,
    CommitSample? sample, {
    required bool diagnostics,
  }) {
    if (!diagnostics) {
      _history.clear();
      _pending = null;
    }
    _history.removeWhere((e) => now - e.$1 > const Duration(minutes: 1));
    if (sample == null) {
      _good = 0;
      if (++_missing >= 3) {
        active = false;
        _pending = null;
      }
      return;
    }
    _missing = 0;
    final threshold = (sample.limit ~/ 20).clamp(512 << 20, 1024 << 20);
    if (sample.remaining <= threshold) {
      _good = 0;
      if (!active) {
        active = true;
        var cached = 0;
        if (now >= (_nextTrim ?? Duration.zero)) {
          _nextTrim = now + const Duration(minutes: 5);
          try {
            cached = trim();
          } catch (_) {
            // Cache eviction is best effort, independent of the pressure gate.
          }
        }
        _reports.removeWhere((time) => now - time >= const Duration(days: 1));
        if (diagnostics &&
            _reports.length < 2 &&
            (_reports.isEmpty ||
                now - _reports.last >= const Duration(minutes: 30))) {
          final baseline = _history.firstOrNull;
          _pending = (
            sample,
            baseline?.$2,
            baseline == null ? 0 : (now - baseline.$1).inSeconds,
            cached,
          );
        }
      }
    } else if (active) {
      _good = sample.remaining >= threshold + (256 << 20) ? _good + 1 : 0;
      if (_good >= 3) active = false;
    }
    final pending = _pending;
    // At near-exhaustion even a diagnostic send can require a new VM worker.
    if (pending != null && sample.remaining >= (128 << 20)) {
      _pending = null;
      _reports.add(now);
      report(pending.$1, pending.$2, pending.$3, pending.$4);
    }
    if (diagnostics) {
      if (_history.length == 12) _history.removeAt(0);
      _history.add((now, sample));
    }
  }
}
