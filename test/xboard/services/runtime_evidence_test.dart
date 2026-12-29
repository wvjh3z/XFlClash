import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:fl_clash/enum/enum.dart' show CoreStatus;
import 'package:fl_clash/xboard/services/crisp_chat_driver.dart';
import 'package:fl_clash/xboard/services/runtime_evidence.dart';
import 'package:fl_clash/xboard/services/sentry_bootstrap.dart';
import 'package:fl_clash/xboard/services/windows_disk_evidence.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  int now = 0;
  final reports = <(RuntimeSignal, Map<String, Object>)>[];
  late RuntimeEvidence evidence;
  late Scope scope;
  double draw = 0;
  setUp(() {
    now = 0;
    reports.clear();
    scope = Scope(SentryFlutterOptions());
    evidence = RuntimeEvidence(
      micros: () => now,
      random: () => draw,
      report: (signal, fields) => reports.add((signal, fields)),
      snapshot: (data) => SentryBootstrap.writeRuntimeSnapshot(scope, data),
    );
  });
  tearDown(RuntimeEvidence.stop);

  test(
    'NDK scope uses a single bounded snapshot, including resume and core timestamps',
    () {
      evidence.renderer(true);
      evidence.lifecycle(AppLifecycleState.resumed);
      evidence.core(CoreStatus.connected);
      evidence.vpn(true);
      evidence.memoryWarning();
      evidence.action(RuntimeAction.nodeSelection);
      evidence.lifecycle(AppLifecycleState.paused);
      // ignore: deprecated_member_use
      final snapshot = jsonDecode(scope.extra['xb_runtime'] as String) as Map;
      expect(snapshot['renderer'], 'impeller');
      expect(snapshot['core'], 'connected');
      expect(snapshot['vpn'], true);
      expect(snapshot['action'], 'nodeSelection');
      expect(snapshot['lifecycle'], 'paused');
      for (final k in [
        'core_at_ms',
        'action_at_ms',
        'resumed_at_ms',
        'memory_warning_at_ms',
      ]) {
        expect(snapshot[k], isA<int>());
      }
      expect(reports, isEmpty);
    },
  );

  test('1% boundary, independent failure budget and rolling day', () async {
    RuntimeEvidence.android = evidence;
    var reads = 0;
    Future<void> emit(bool ok) => evidence.chat(
      elapsedMs: 200,
      launchedMs: 30,
      failure: ok ? null : CrispChatFailure.webViewUnavailable,
      readHints: () async {
        reads++;
        return {'warm': 'private', 'major': '123 private', 'ip': 'secret'};
      },
    );
    draw = 0.01;
    await emit(true);
    expect(reads, 0);
    expect(reports, isEmpty);
    draw = 0.00999;
    await emit(true);
    await emit(false);
    await emit(false);
    expect(reads, 2);
    expect(reports.map((r) => r.$1), [
      RuntimeSignal.chatReady,
      RuntimeSignal.chatFailure,
    ]);
    expect(reports.toString(), isNot(contains('private')));
    expect(reports.toString(), isNot(contains('secret')));
    for (final minutes in [29, 30, 60, 120, 1439]) {
      now = Duration(minutes: minutes).inMicroseconds;
      await emit(false);
    }
    expect(reports, hasLength(3));
    now = Duration.microsecondsPerDay;
    await emit(false);
    expect(reports, hasLength(4));
  });

  test(
    'runtime IPC ages reset per connection, opt-out cancels queued report',
    () async {
      RuntimeEvidence.windows = evidence;
      evidence.connected();
      evidence.received();
      now = 100000;
      evidence.connected();
      now += 20000;
      evidence.sent();
      now += 30000;
      evidence.lost(false);
      expect(reports, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(reports.single.$2, {
        'phase': 'running',
        'reason': 'unexpected_disconnect',
        'connected_ms': 50,
        'last_tx_ms': 30,
      });
      now += Duration.microsecondsPerHour;
      evidence.lost(true);
      RuntimeEvidence.stop();
      await Future<void>.delayed(Duration.zero);
      expect(reports, hasLength(1));
    },
  );

  test(
    'macOS aggregates without per-event output, ignores long sleep gaps',
    () {
      for (var i = 0; i < 32000; i++) {
        final start = evidence.beginEvent(i.isEven);
        if (start != null) {
          now += 12;
          evidence.endEvent(start);
        }
      }
      evidence.title();
      expect(reports, isEmpty);
      now = 5600000;
      evidence.heartbeat();
      expect(reports.single.$2, {
        'window_ms': 5600,
        'timer_late_ms': 600,
        'core_events': 32000,
        'dns_events': 16000,
        'tray_attempts': 1,
        'sample_count': 1000,
        'dispatch_max_us': 12,
      });
      now += Duration.microsecondsPerHour;
      evidence.heartbeat();
      expect(reports, hasLength(1));
      now += 5500000;
      evidence.heartbeat();
      expect(reports.last.$2['core_events'], 0);
      expect(reports.last.$2['tray_attempts'], 0);
    },
  );

  test(
    'disk context is bounded, ignores other errors and never probes UNC',
    () {
      var enabled = true;
      var probes = 0;
      final processor = WindowsDiskEvidence(
        () => enabled,
        freeBytes: (drive) {
          expect(drive, 'C:\\');
          probes++;
          return 400;
        },
      );
      dynamic context(String path, int code) {
        final event = SentryEvent(
          throwable: FileSystemException(
            'Cannot write secret',
            path,
            OSError('secret', code),
          ),
        );
        expect(processor.apply(event, Hint()), same(event));
        return event.contexts['windows_disk'];
      }

      expect(context(r'C:\secret', 112), {
        'operation': 'write',
        'drive_free': 'lt64MiB',
      });
      expect(context(r'\\server\secret', 112)['drive_free'], 'unknown');
      expect(context(r'C:\secret', 1455), isNull);
      enabled = false;
      expect(context(r'C:\secret', 112), isNull);
      expect(probes, 1);
    },
  );
}
