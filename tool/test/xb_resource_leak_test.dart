@TestOn('linux')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/xboard/services/exit_ip_probe.dart';
import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:fl_clash/xboard/storage/committed_preferences_store.dart';
import 'package:fl_clash/xboard/storage/data_directory_lock.dart';
import 'package:fl_clash/xboard/storage/profile_database_access.dart';
import 'package:fl_clash/xboard/widgets/xb_startup_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_api/window.dart';

import '../../test/helpers/fake_desktop_window.dart';
import 'fixtures/linux_resource_probe.dart';

const _rounds = int.fromEnvironment('XB_LEAK_ROUNDS', defaultValue: 5);
const _batch = int.fromEnvironment('XB_LEAK_BATCH', defaultValue: 8);
const _report = String.fromEnvironment('XB_LEAK_REPORT');
const _negative = bool.fromEnvironment('XB_LEAK_NEGATIVE');
const _diagnose = bool.fromEnvironment('XB_RSS_DIAGNOSTICS');
const _scenario = String.fromEnvironment(
  'XB_LEAK_SCENARIO',
  defaultValue: 'mixed',
);
const _mixed = _scenario == 'mixed';
const _launchEnabled = _mixed || _scenario == 'launch';
const _storageEnabled = _mixed || _scenario == 'storage';
const _networkEnabled = _mixed || _scenario == 'network';
const _mib = 1024 * 1024;

// Render the same placeholder without a launch session, platform window,
// storage or HTTP. This control still includes the Flutter test harness.
Future<void> _widget(
  WidgetTester tester,
  LifetimeChecks checks,
  int index,
) async {
  await tester.pumpWidget(
    XbStartupScreen(name: 'Fixture', onSlow: () {}, onExit: () {}),
  );
  checks.watch('placeholder', tester.state(find.byType(XbStartupScreen)));
  if (index % 4 == 1) await tester.pump(const Duration(seconds: 5));
  await tester.pumpWidget(const SizedBox());
}

Future<void> _launch(
  WidgetTester tester,
  FakeDesktopWindow desktop,
  LifetimeChecks checks,
  int index,
  List<Object> held,
) async {
  final rust = Completer<void>();
  final session = XbLaunchSession(
    initializeRust: () => rust.future,
    onExit: () async {},
  );
  checks.watch('launch', session);
  if (_negative && index == 0) held.add(session);
  session.showPlaceholder('Fixture');
  await tester.pump();
  await tester.pump();
  checks.watch('placeholder', tester.state(find.byType(XbStartupScreen)));
  expect(desktop.listeners, [session]);
  switch (index % 4) {
    case 0:
      rust.complete();
      await tester.pump();
      await tester.pumpWidget(session.handoff(const SizedBox()));
    case 1:
      // The method channel refuses the slow reveal. Exit with a retry pending.
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 2));
      desktop.emit(WindowEvent.shouldTerminate);
      rust.complete();
    case 2:
      session.showFailure(const SizedBox());
      await tester.pump();
      rust.complete();
      await tester.pump();
      desktop.emit(WindowEvent.activate);
      await tester.pump();
      desktop.emit(WindowEvent.close);
    case 3:
      session.setSilentLaunch(true);
      rust.complete();
      await tester.pump();
      desktop.emit(WindowEvent.activate);
      await tester.pump();
      await tester.pumpWidget(session.handoff(const SizedBox()));
  }
  await tester.pumpWidget(const SizedBox());
  expect(
    desktop.listeners,
    isEmpty,
    reason: 'startup listener survived disposal',
  );
  desktop.calls.clear();
}

Future<void> _storage(Directory root, LifetimeChecks checks, int index) async {
  final lock = DataDirectoryLock(
    lockFilePath: () async => '${root.path}/data.lock',
  );
  checks.watch('lock', lock);
  if (!await lock.acquire()) {
    throw StateError('Test data directory still locked');
  }
  try {
    final prefs = CommittedPreferencesStore(
      Future.value('${root.path}/prefs.json'),
    );
    checks.watch('preferences', prefs);
    if (!await prefs.setValue('Int', 'flutter.cycle', index)) {
      throw StateError('Fixture preference write failed');
    }
    final db = Database(
      openProfileDatabase(File('${root.path}/profiles.sqlite')),
    );
    checks.watch('database', db);
    try {
      await db.customSelect('SELECT 1').getSingle();
    } finally {
      await db.close();
    }
  } finally {
    await lock.release();
  }
}

Future<void> _network(LifetimeChecks checks, bool cancel) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  // This SDK's _HttpServer._maybePerformCleanup removes the VM service
  // registry entry only when a session manager exists. Initialize it through
  // the public setter, and check that even the fixture itself is collected.
  server.sessionTimeout = 30;
  checks.watch('httpServer', server);
  final probe = XbExitIpProbe(
    timeout: const Duration(seconds: 2),
    sources: [XbExitIpSource('http://127.0.0.1:${server.port}/', 'ip', 'cc')],
  );
  checks.watch('ipProbe', probe);
  try {
    final request = server.first.timeout(const Duration(seconds: 3));
    final result = probe.run();
    final incoming = await request;
    if (cancel) {
      probe.cancel();
      if (await result != null) throw StateError('Probe ignored cancellation');
    } else {
      incoming.response.write('{"ip":"192.0.2.1","cc":"US"}');
      await incoming.response.close();
      if ((await result)?.ip != '192.0.2.1') {
        throw StateError('Loopback probe failed');
      }
    }
  } finally {
    probe.cancel();
    await server.close(force: true);
  }
}

// Require sustained growth across the last three post-GC samples. RSS is
// diagnostic only: a Flutter engine is allowed to keep reusable native pages.
List<String> _growth(List<Map<String, int>> samples) {
  const allowance = {
    'heapBytes': 8 * _mib,
    'externalBytes': 4 * _mib,
    'fds': 2,
    'sockets': 0,
    'isolates': 0,
    'children': 0,
    'threads': 4,
  };
  final tail = samples.skip(samples.length - 3);
  return [
    for (final limit in allowance.entries)
      if (tail.every(
        (sample) =>
            sample[limit.key]! > samples.first[limit.key]! + limit.value,
      ))
        'sustained ${limit.key} growth',
    if (tail.every(
      (s) => s['rssBytes']! > samples.first['rssBytes']! + 64 * _mib,
    ))
      'warning: RSS grew by more than 64 MiB',
  ];
}

void main() {
  testWidgets(
    'released launch, storage and HTTP resources return to baseline',
    (tester) async {
      if (!const {
            'mixed',
            'idle',
            'launch',
            'widget',
            'storage',
            'network',
          }.contains(_scenario) ||
          (_negative && !_mixed)) {
        throw ArgumentError('Invalid resource scenario or negative control');
      }
      if (_rounds < 3 || _rounds > 100 || _batch < 4 || _batch > 100) {
        throw ArgumentError('XB_LEAK_ROUNDS=3..100, XB_LEAK_BATCH=4..100');
      }
      final desktop = FakeDesktopWindow(
        (c) => c.method == 'isVisible' ? true : null,
      )..install();
      const channel = MethodChannel('xboard/desktop');
      final messenger = tester.binding.defaultBinaryMessenger;
      var pluginRequests = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        pluginRequests++;
        return false;
      });
      final root = Directory.systemTemp.createTempSync('xb-resource-');
      final held = <Object>[];
      final samples = <Map<String, int>>[];
      final problems = <String>{};
      LinuxResourceProbe? vm;
      RandomAccessFile? leakedFile;
      ServerSocket? leakedSocket;
      try {
        // Batch -1 primes Flutter, Drift, the VM service and the HTTP stack.
        // Batch 0 establishes the post-GC baseline under the same workload.
        for (var batch = -1; batch <= _rounds; batch++) {
          final checks = LifetimeChecks();
          for (var i = 0; i < _batch; i++) {
            if (_launchEnabled) await _launch(tester, desktop, checks, i, held);
            if (_scenario == 'widget') await _widget(tester, checks, i);
          }
          final lastRequest = pluginRequests;
          await tester.pump(const Duration(seconds: 45));
          expect(
            pluginRequests,
            lastRequest,
            reason: 'retry after session disposal',
          );
          expect(
            desktop.calls,
            isEmpty,
            reason: 'late native operation after disposal',
          );
          final http = LoopbackHttp();
          final sample = await tester.runAsync(
            () => HttpOverrides.runWithHttpOverrides(() async {
              vm ??= await LinuxResourceProbe.connect();
              // The VM client is intentionally long-lived. Only measure the
              // application clients created by each request.
              http.checks = checks;
              for (var i = 0; i < _batch; i++) {
                if (_storageEnabled) await _storage(root, checks, i);
                if (_networkEnabled) await _network(checks, i.isOdd);
              }
              if (_negative) {
                leakedFile ??= File(
                  '${root.path}/negative-control',
                ).openSync(mode: FileMode.write);
                if (batch == 1) {
                  // Start after the baseline so growth checks also have a
                  // positive control. Never dial an external endpoint.
                  leakedSocket = await ServerSocket.bind(
                    InternetAddress.loopbackIPv4,
                    0,
                  );
                  held.add(List<int>.filled(3 * _mib, 42));
                }
              }
              return vm!.sample(root, diagnose: _diagnose);
            }, http),
          );
          if (sample == null) throw StateError('Resource sample unavailable');
          final retained = checks.survivors(_batch);
          expect(
            retained.keys,
            unorderedEquals([
              if (_launchEnabled) 'launch',
              if (_launchEnabled || _scenario == 'widget') 'placeholder',
              if (_storageEnabled) ...['lock', 'preferences', 'database'],
              if (_networkEnabled) ...['httpServer', 'httpClient', 'ipProbe'],
            ]),
          );
          if (batch < 0) continue;
          samples.add({
            ...sample,
            for (final e in retained.entries) 'live_${e.key}': e.value,
          });
          for (final entry in retained.entries) {
            if (entry.value > 0) problems.add('retained ${entry.key}');
          }
          if (sample['openFixtureFiles'] != 0) {
            problems.add('fixture descriptor still open');
          }
          // Only counts are emitted. Never print VM service URLs or FD targets.
          // ignore: avoid_print
          print('XB_RESOURCE $batch ${jsonEncode(samples.last)}');
        }
        problems.addAll(_growth(samples));
        final errors = problems
            .where((p) => !p.startsWith('warning:'))
            .toList();
        final report = {
          'schema': 1,
          'scenario': _scenario,
          if (_diagnose) 'trimAtEnd': LinuxResourceProbe.trimAtEnd(),
          'warmupCycles': _scenario == 'idle' ? 0 : _batch,
          'measuredCycles': _scenario == 'idle' ? 0 : (_rounds + 1) * _batch,
          'batch': _batch,
          'negativeControl': _negative,
          'samples': samples,
          'findings': problems.toList(),
          'passed': errors.isEmpty,
        };
        if (_report.isNotEmpty) {
          final file = File(_report)..createSync(exclusive: true);
          file.writeAsStringSync(
            '${const JsonEncoder.withIndent('  ').convert(report)}\n',
          );
        }
        expect(errors, isEmpty, reason: 'Leak check failed');
      } finally {
        held.clear();
        if (leakedSocket != null) {
          await tester.runAsync(() => leakedSocket!.close());
        }
        leakedFile?.closeSync();
        vm?.close();
        messenger.setMockMethodCallHandler(channel, null);
        root.deleteSync(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 15)),
  );
}
