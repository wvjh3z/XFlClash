/// SentryBootstrap：dsn null no-op、原始诊断、8 类 tag 与 opt-out。
library;

import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/core/desktop/startup_diagnostic.dart';
import 'package:fl_clash/core/desktop/helper_client.dart' show HelperException;
import 'package:fl_clash/xboard/services/desktop_startup_observers.dart' show DesktopStartupObservers, WindowsRecoveryOutcome;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fl_clash/xboard/models/update_source_failures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:fl_clash/xboard/services/sentry_bootstrap.dart';
import 'package:fl_clash/xboard/services/sdk_warning_budget.dart';
import 'package:fl_clash/xboard/services/sentry_process_tags.dart';
import 'package:fl_clash/xboard/services/windows_commit.dart';
import 'package:fl_clash/xboard/services/runtime_evidence.dart';

void main() {
  test('Helper diagnostics expose only bounded categories and recovery results', () {
    for (final code in ['transportError', 'invalidResponse', 'coreStopFailed', 'private-path?token=secret']) {
      final attempt = CoreStartupAttempt()..stage = CoreStartupStage.startProcess;
      final diagnostic = attempt.failure(HelperException(code: code, message: 'secret', details: 'private-path'));
      final event = SentryBootstrap.desktopCoreStartupEvent(diagnostic);
      expect(event.tags?['core.helper_failure'], code.contains('secret') ? 'other' : code);
      expect(event.tags?['core.recovery'], isNull);
      expect(jsonEncode(event.toJson()), isNot(contains('secret')));
      expect(jsonEncode(event.toJson()), isNot(contains('private-path')));
    }
    final event = SentryBootstrap.desktopCoreStartupEvent(
      const CoreStartupDiagnostic(stage: CoreStartupStage.handshake, reason: CoreStartupReason.handshakeTimeout,
          elapsedMs: 10000, leaseAcquired: true),
      recovery: WindowsRecoveryOutcome.recovered,
    );
    expect(event.tags?['core.recovery'], 'recovered');
    expect(event.tags?['core.helper_failure'], isNull);
  });

  test('desktop startup diagnostics cover Windows and macOS for both brands', () {
    for (final brand in ['brand_a', 'brand_b']) {
      for (final platform in ['windows', 'macos']) {
        expect(
          SentryBootstrap.supportsDesktopCoreStartup(brand, platform),
          isTrue,
          reason: '$brand / $platform',
        );
      }
      for (final platform in ['android', 'linux', 'unknown', null]) {
        expect(
          SentryBootstrap.supportsDesktopCoreStartup(brand, platform),
          isFalse,
          reason: '$brand / $platform',
        );
      }
    }
    for (final brand in [null, '', 'test']) {
      for (final platform in ['windows', 'macos']) {
        expect(
          SentryBootstrap.supportsDesktopCoreStartup(brand, platform),
          isFalse,
          reason: '$brand / $platform',
        );
      }
    }
  });

  test('desktop startup event exposes only the typed diagnostic', () {
    final event = SentryBootstrap.desktopCoreStartupEvent(
      const CoreStartupDiagnostic(
        stage: CoreStartupStage.startProcess,
        reason: CoreStartupReason.processCreationFailed,
        elapsedMs: 18,
        leaseAcquired: false,
        osError: 577,
        ipcReadyMs: 8,
      ),
    );
    expect(event.tags?['core.event'], 'desktop_core_start');
    expect(event.fingerprint, ['desktop_core_start', 'processCreationFailed']);
    expect(event.contexts['desktop_core_start'], {
      'elapsed_ms': 18,
      'lease_acquired': false,
      'ipc_ready_ms': 8,
      'os_error': 577,
    });
    expect(event.throwable, isNull);
  });

  test('Windows missing executable observation is independent of the OS error', () {
    final event = SentryBootstrap.desktopCoreStartupEvent(
      const CoreStartupDiagnostic(
        stage: CoreStartupStage.startProcess, reason: CoreStartupReason.processCreationFailed,
        elapsedMs: 5, leaseAcquired: false, osError: 2,
      ),
      executableTypeAtReport: CoreExecutableObservation.file,
    );
    expect(event.contexts['desktop_core_start'], containsPair('os_error', 2));
    expect(event.contexts['desktop_core_start'], containsPair('executable_type_at_report', 'file'));
  });

  late FakeSentryRuntime runtime;
  FlutterExceptionHandler? originalHandler;

  setUp(() {
    originalHandler = FlutterError.onError;
    SentryBootstrap.resetForTest();
    runtime = FakeSentryRuntime();
    SentryBootstrap.setRuntimeForTest(runtime);
  });
  tearDown(() async {
    runtime.failClose = false;
    if (!SentryBootstrap.restartRequired) {
      await SentryBootstrap.setUserOptOut(true);
    }
    SentryBootstrap.resetForTest();
    FlutterError.onError = originalHandler;
  });

  test('runtime diagnostics attach only to enabled Android and stop on opt-out', () async {
    runtime = _AndroidRuntime();
    SentryBootstrap.setRuntimeForTest(runtime);
    await SentryBootstrap.installEarly(
      dsn: 'https://x@sentry.invalid/1', release: 'fixture', environment: 'brand_b',
    );
    final monitor = RuntimeEvidence.android!;
    expect(RuntimeEvidence.mac, isNull);
    expect(RuntimeEvidence.windows, isNull);
    monitor.action(RuntimeAction.nodeSelection);
    // ignore: deprecated_member_use
    final captured = runtime.scope.extra['xb_runtime'];
    expect(jsonDecode(captured as String)['action'], 'nodeSelection');
    final closing = SentryBootstrap.setUserOptOut(true);
    expect(RuntimeEvidence.android, isNull);
    monitor.action(RuntimeAction.chat);
    // ignore: deprecated_member_use
    expect(runtime.scope.extra['xb_runtime'], captured);
    await closing;
  });

  test('IPC loss queued before opt-out is suppressed', () async {
    runtime = _WindowsRuntime();
    SentryBootstrap.setRuntimeForTest(runtime);
    await SentryBootstrap.installEarly(
      dsn: 'https://x@sentry.invalid/1', release: 'fixture', environment: 'brand_a',
    );
    RuntimeEvidence.windows!..connected()..received()..lost(true);
    await SentryBootstrap.setUserOptOut(true);
    await Future<void>.delayed(Duration.zero);
    expect(runtime.isolatedEvents, isEmpty);
    expect(RuntimeEvidence.windows, isNull);
  });

  test('commit pressure is isolated and gated by Windows and opt-out', () async {
    const sample = CommitSample(limit: 4096 << 20, used: 3900 << 20,
        physical: 4096 << 20, available: 500 << 20, systemThreads: 1200,
        privateBytes: 232 << 20, handles: 1063);
    void submit() => SentryBootstrap.recordCommitPressure(sample, sample, 60, 2 << 20);
    submit();
    expect(runtime.isolatedEvents, isEmpty);
    runtime = _WindowsRuntime();
    SentryBootstrap.setRuntimeForTest(runtime);
    await SentryBootstrap.installEarly(
      dsn: 'https://x@sentry.invalid/1', release: 'fixture', environment: 'brand_a',
    );
    SentryBootstrap.setTag('xb.platform', 'linux');
    submit();
    expect(runtime.isolatedEvents, isEmpty);
    SentryBootstrap.setTag('xb.platform', 'windows');
    SentryBootstrap.setTag('sensitive', 'secret');
    submit();
    await Future<void>.delayed(Duration.zero);
    final event = runtime.isolatedEvents.single;
    expect(event.fingerprint, ['windows_commit_pressure']);
    expect(jsonEncode(event.toJson()), isNot(contains('secret')));
    final fields = event.contexts['windows_commit'] as Map;
    expect(fields['app_private_mib'], 232);
    expect(fields['baseline_age_s'], 60);
    expect(fields['image_cache_before_mib'], 2);
    expect(fields['baseline'], sample.fields());
    final closing = SentryBootstrap.setUserOptOut(true);
    submit();
    await closing;
    expect(runtime.isolatedEvents, hasLength(1));
  });

  for (final optOut in [false, true]) {
    test('Windows pairs deferred recovery with the original event, optOut=$optOut', () async {
      SharedPreferences.setMockInitialValues({});
      runtime = _WindowsRuntime();
      SentryBootstrap.setRuntimeForTest(runtime);
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1', release: 'fixture', environment: 'brand_b',
      );
      final completion = Completer<WindowsRecoveryOutcome>();
      final close = DesktopStartupObservers.listenLocally((event) {
        DesktopStartupObservers.recovery[event] = completion.future;
      });
      addTearDown(close);
      const event = CoreStartupDiagnostic(stage: CoreStartupStage.handshake,
          reason: CoreStartupReason.handshakeTimeout, elapsedMs: 10000, leaseAcquired: true);
      desktopCoreStartupObserver!(event);
      await Future<void>.delayed(Duration.zero);
      expect(runtime.isolatedEvents, isEmpty);
      if (optOut) {
        await SentryBootstrap.setUserOptOut(true);
        await SentryBootstrap.setUserOptOut(false);
      }
      completion.complete(WindowsRecoveryOutcome.recovered);
      await Future<void>.delayed(Duration.zero);
      if (optOut) {
        expect(runtime.isolatedEvents, isEmpty);
      } else {
        expect(runtime.isolatedEvents.single.tags?['core.recovery'], 'recovered');
        desktopCoreStartupObserver!(event);
        await Future<void>.delayed(Duration.zero);
        expect(runtime.isolatedEvents, hasLength(1));
      }
      await SentryBootstrap.setUserOptOut(true);
    });
  }

  group('installEarly no-op', () {
    test('dsn null → 不启用', () async {
      await SentryBootstrap.installEarly(dsn: null, release: '1.0');
      expect(SentryBootstrap.isEnabled, isFalse);
      expect(runtime.initializations, 0);
    });
    test('dsn 空串 → 不启用', () async {
      await SentryBootstrap.installEarly(dsn: '', release: '1.0');
      expect(SentryBootstrap.isEnabled, isFalse);
      expect(runtime.initializations, 0);
    });
    test('dsn 非空 + 未 opt-out → 启用', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.io/1',
        release: '1.0',
      );
      expect(SentryBootstrap.isEnabled, isTrue);
      expect(runtime.initializations, 1);
      for (final tag in currentSentryProcessTags().entries) {
        expect(runtime.scope.tags[tag.key], tag.value);
      }
      expect(runtime.options!.beforeSend, isNull);
      expect(runtime.options!.beforeSendFeedback, isNull);
      expect(runtime.options!.beforeBreadcrumb, isNull);
      expect(runtime.options!.sendDefaultPii, isFalse);
      expect(runtime.options!.tracesSampleRate, 0.0);
      expect(runtime.options!.enableLogs, isFalse);
      expect(runtime.options!.replay.sessionSampleRate, isNull);
      expect(runtime.options!.replay.onErrorSampleRate, isNull);
      expect(runtime.options!.replay.networkDetailAllowUrls, isEmpty);
      expect(runtime.options!.attachScreenshot, isFalse);
      // ignore: experimental_member_use
      expect(runtime.options!.attachViewHierarchy, isFalse);
      expect(runtime.options!.enableAutoNativeBreadcrumbs, isTrue);
      expect(runtime.options!.enableNativeCrashHandling, isTrue);
    });
    test('dsn 非空但 userOptedOut → 不启用（κ-4）', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.io/1',
        release: '1.0',
        userOptedOut: true,
      );
      expect(SentryBootstrap.isEnabled, isFalse);
      expect(runtime.initializations, 0);
    });
  });

  group('application startup once before core initialization', () {
    test('preference timeout fails closed even if the late read allows reporting', () async {
      final read = Completer<bool>();
      await SentryBootstrap.installForApplicationStartup(dsn: 'https://public@sentry.invalid/1',
        release: '1', readEnabled: () => read.future, sharePreferenceWithSettings: true,
        preferenceBudget: const Duration(milliseconds: 10));
      expect(SentryBootstrap.takeInitialPreferenceRead, throwsA(isA<TimeoutException>()));
      read.complete(true);
      await pumpEventQueue();
      expect(runtime.initializations, 0);
      expect(SentryBootstrap.isEnabled, isFalse);
    });
    test('late native completion closes once and cannot enable or restart capture', () async {
      final delayed = _DelayedNativeRuntime();
      SentryBootstrap.setRuntimeForTest(delayed);
      Future<void> start() => SentryBootstrap.installForApplicationStartup(
        dsn: 'https://public@sentry.invalid/1', release: '1', readEnabled: () async => true,
        nativeBudget: const Duration(milliseconds: 20));
      await start();
      expect(SentryBootstrap.restartRequired, isTrue);
      expect(SentryBootstrap.isEnabled, isFalse);
      await start();
      await expectLater(SentryBootstrap.setUserOptOut(true), throwsA(isA<SentryRestartRequiredException>()));
      delayed.release.complete();
      await pumpEventQueue();
      expect(delayed.initializations, 1);
      expect(delayed.closes, 1);
      expect(SentryBootstrap.isEnabled, isFalse);
    });
    test('late native failure is contained after startup has continued', () async {
      final delayed = _DelayedNativeRuntime();
      SentryBootstrap.setRuntimeForTest(delayed);
      await SentryBootstrap.installForApplicationStartup(
        dsn: 'https://public@sentry.invalid/1', release: '1', readEnabled: () async => true,
        nativeBudget: const Duration(milliseconds: 20));
      delayed.release.completeError(StateError('late native error'));
      await pumpEventQueue();
      expect(delayed.initializations, 1);
      expect(delayed.closes, 1);
      expect(SentryBootstrap.restartRequired, isTrue);
      expect(SentryBootstrap.isEnabled, isFalse);
    });
    test(
      'pending saved choice blocks initialization and concurrent duplicate calls',
      () async {
        final choice = Completer<bool>();
        var reads = 0;
        Future<bool> readEnabled() {
          reads++;
          return choice.future;
        }

        final early = SentryBootstrap.installForApplicationStartup(
          dsn: 'https://public@sentry.invalid/1',
          release: '1',
          readEnabled: readEnabled,
        );
        final duplicate = SentryBootstrap.installForApplicationStartup(
          dsn: 'https://public@sentry.invalid/1',
          release: '1',
          readEnabled: readEnabled,
        );
        await pumpEventQueue();
        expect(reads, 1);
        expect(runtime.initializations, 0);
        choice.complete(true);
        await Future.wait([early, duplicate]);
        expect(runtime.initializations, 1);
        expect(runtime.closes, 0);
      },
    );
    test(
      'a repeated startup entry cannot undo a native restart requirement',
      () async {
        final nativeRuntime = _RestartPolicyRuntime();
        SentryBootstrap.setRuntimeForTest(nativeRuntime);
        Future<void> install() => SentryBootstrap.installForApplicationStartup(
          dsn: 'https://public@sentry.invalid/1',
          release: '1',
          readEnabled: () async => true,
        );
        await install();
        await expectLater(
          SentryBootstrap.setUserOptOut(true),
          throwsA(isA<SentryRestartRequiredException>()),
        );
        await install();
        expect(nativeRuntime.initializations, 1);
        expect(nativeRuntime.closes, 1);
        expect(SentryBootstrap.restartRequired, isTrue);
        expect(SentryBootstrap.isEnabled, isFalse);
      },
    );
  });

  group('DD-23 8 类 tag', () {
    test('repeated connectivity signals coalesce but failures can retry', () async {
      await SentryBootstrap.installEarly(dsn: 'https://x@sentry.invalid/1', release: '1');
      final before = runtime.scopeWrites;
      for (var i = 0; i < 100; i++) {
        SentryBootstrap.tagConnectivity(online: true);
      }
      await pumpEventQueue();
      expect(runtime.scopeWrites - before, 1);
      runtime.failReporting = true;
      SentryBootstrap.tagConnectivity(online: false);
      await pumpEventQueue();
      runtime.failReporting = false;
      SentryBootstrap.tagConnectivity(online: false);
      await pumpEventQueue();
      expect(runtime.scope.tags[SentryTagKeys.connectivityOnline], 'false');
    });
    test('tag 原值写入快照及 SDK scope，保留完整 URL 和字段', () async {
      const endpoint =
          'https://user:pass@example.com/api?custom=secret#details';
      SentryBootstrap.tagEndpoint(current: endpoint);
      SentryBootstrap.setTag('api_token', 'synthetic-before-init');
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      expect(runtime.scope.tags[SentryTagKeys.endpointCurrent], endpoint);
      expect(runtime.scope.tags['api_token'], 'synthetic-before-init');
      SentryBootstrap.setTag(
        'api_token',
        'Bearer synthetic-after-init test@example.com',
      );
      expect(
        runtime.scope.tags['api_token'],
        'Bearer synthetic-after-init test@example.com',
      );
      expect(
        SentryBootstrap.tagsSnapshot[SentryTagKeys.endpointCurrent],
        endpoint,
      );
    });
    test('tagBootstrap stage/source/failure', () {
      SentryBootstrap.tagBootstrap(
        stage: 'async',
        envelopeSource: 'cache',
        decryptionFailure: 'tagError',
      );
      final t = SentryBootstrap.tagsSnapshot;
      expect(t[SentryTagKeys.bootstrapStage], 'async');
      expect(t[SentryTagKeys.envelopeSource], 'cache');
      expect(t[SentryTagKeys.decryptionFailure], 'tagError');
    });
    test('tagEndpoint current/raceAttempts', () {
      SentryBootstrap.tagEndpoint(current: 'https://api', raceAttempts: 3);
      final t = SentryBootstrap.tagsSnapshot;
      expect(t[SentryTagKeys.endpointCurrent], 'https://api');
      expect(t[SentryTagKeys.endpointRaceAttempts], '3');
    });
  });

  group('opt-out（κ-4）', () {
    test('setUserOptOut(true) → 关闭', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.io/1',
        release: '1.0',
      );
      await SentryBootstrap.setUserOptOut(true);
      expect(SentryBootstrap.isEnabled, isFalse);
      expect(runtime.closes, 1);
    });
    test('setUserOptOut(false) 后恢复（dsn 仍在）', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.io/1',
        release: '1.0',
      );
      await SentryBootstrap.setUserOptOut(true);
      await SentryBootstrap.setUserOptOut(false);
      expect(SentryBootstrap.isEnabled, isTrue);
      expect(runtime.initializations, 2);
      expect(runtime.options!.release, '1.0');
    });
    test('启动关闭后在同一会话启用，恢复配置和 tag', () async {
      SentryBootstrap.tagFlavor('brand_a');
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: 'brand_a@1.0+1',
        environment: 'brand_a',
        userOptedOut: true,
      );
      await SentryBootstrap.setUserOptOut(false);
      expect(runtime.initializations, 1);
      expect(runtime.options!.environment, 'brand_a');
      expect(runtime.scope.tags[SentryTagKeys.flavorId], 'brand_a');
    });
    test('重复开启/关闭幂等，不重新初始化已启用的 SDK', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      await SentryBootstrap.setUserOptOut(false);
      expect(runtime.initializations, 1);
      await SentryBootstrap.setUserOptOut(true);
      await SentryBootstrap.setUserOptOut(true);
      expect(runtime.closes, 1);
    });
    test('缺少 DSN 不能开启', () async {
      await SentryBootstrap.installEarly(dsn: null, release: '1');
      await SentryBootstrap.setUserOptOut(false);
      expect(SentryBootstrap.isEnabled, isFalse);
      expect(runtime.initializations, 0);
    });
    test('初始化失败不伪装成功，可在失败清理后重试', () async {
      runtime.failInitialize = true;
      await expectLater(
        SentryBootstrap.installEarly(
          dsn: 'https://x@sentry.invalid/1',
          release: '1',
        ),
        throwsStateError,
      );
      expect(SentryBootstrap.isEnabled, isFalse);
      expect(runtime.closes, 1);
      runtime.failInitialize = false;
      await SentryBootstrap.setUserOptOut(false);
      expect(SentryBootstrap.isEnabled, isTrue);
    });
    test('关闭失败永久锁定本进程，二次空关闭不能伪装恢复', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      runtime.failClose = true;
      final needsRestart = throwsA(isA<SentryRestartRequiredException>());
      await expectLater(SentryBootstrap.setUserOptOut(true), needsRestart);
      expect(SentryBootstrap.isEnabled, isFalse);
      expect(SentryBootstrap.restartRequired, isTrue);
      await expectLater(SentryBootstrap.setUserOptOut(false), needsRestart);
      expect(runtime.initializations, 1);
      runtime.failClose = false;
      await expectLater(SentryBootstrap.setUserOptOut(true), needsRestart);
      expect(runtime.closes, 1);
      expect(SentryBootstrap.isEnabled, isFalse);
    });
    test('并发关闭/开启按顺序执行，不遗留关闭的伪启用 SDK', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      await Future.wait([
        SentryBootstrap.setUserOptOut(true),
        SentryBootstrap.setUserOptOut(false),
      ]);
      expect(runtime.closes, 1);
      expect(runtime.initializations, 2);
      expect(SentryBootstrap.isEnabled, isTrue);
    });
  });

  group('生产原生偏好重启策略（无原生初始化或网络）', () {
    test('原生初始化部分失败后，即使cleanup正常也需重启', () async {
      final nativeRuntime = _RestartPolicyRuntime()..failInitialize = true;
      SentryBootstrap.setRuntimeForTest(nativeRuntime);
      await expectLater(
        SentryBootstrap.installEarly(
          dsn: 'https://x@sentry.invalid/1',
          release: '1',
        ),
        throwsA(isA<SentryRestartRequiredException>()),
      );
      expect(nativeRuntime.closes, 1);
      expect(SentryBootstrap.restartRequired, isTrue);
      expect(SentryBootstrap.isEnabled, isFalse);
      nativeRuntime.failInitialize = false;
      await expectLater(
        SentryBootstrap.setUserOptOut(false),
        throwsA(isA<SentryRestartRequiredException>()),
      );
      expect(nativeRuntime.initializations, 1);
    });
    test('真实生产runtime从关闭启动后开启，要求下次进程初始化', () async {
      SentryBootstrap.resetForTest(); // Restore the actual production runtime.
      expect(SentryBootstrap.preferenceChangesRequireRestart, isTrue);
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
        userOptedOut: true,
      ); // Opted out: SentryFlutter.init is never invoked.
      await expectLater(
        SentryBootstrap.setUserOptOut(false),
        throwsA(isA<SentryRestartRequiredException>()),
      );
      expect(SentryBootstrap.isEnabled, isFalse);
      expect(SentryBootstrap.restartRequired, isTrue);
    });

    test('原生close吞错并正常返回也只能标记待重启，重复NoOp不能解锁', () async {
      final nativeRuntime = _RestartPolicyRuntime();
      SentryBootstrap.setRuntimeForTest(nativeRuntime);
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      expect(SentryBootstrap.isEnabled, isTrue);
      expect(SentryBootstrap.restartRequired, isFalse);
      final stopping = SentryBootstrap.setUserOptOut(true);
      expect(SentryBootstrap.isEnabled, isFalse, reason: '同步停止业务capture');
      final needsRestart = throwsA(isA<SentryRestartRequiredException>());
      await expectLater(stopping, needsRestart);
      expect(nativeRuntime.closes, 1);
      expect(SentryBootstrap.restartRequired, isTrue);
      await expectLater(SentryBootstrap.setUserOptOut(true), needsRestart);
      await expectLater(SentryBootstrap.setUserOptOut(false), needsRestart);
      await expectLater(
        SentryBootstrap.installEarly(
          dsn: 'https://x@sentry.invalid/1',
          release: '1',
        ),
        needsRestart,
      );
      expect(nativeRuntime.closes, 1);
      expect(nativeRuntime.initializations, 1);
      expect(SentryBootstrap.isEnabled, isFalse);
    });

    test('原生启动未初始化时，开启偏好也不在当前进程启动SDK', () async {
      final nativeRuntime = _RestartPolicyRuntime();
      SentryBootstrap.setRuntimeForTest(nativeRuntime);
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
        userOptedOut: true,
      );
      await expectLater(
        SentryBootstrap.setUserOptOut(false),
        throwsA(isA<SentryRestartRequiredException>()),
      );
      expect(nativeRuntime.initializations, 0);
      expect(nativeRuntime.closes, 0);
      expect(SentryBootstrap.restartRequired, isTrue);
    });

    test('没有改变已开启的偏好时，不关闭SDK也不要求重启', () async {
      final nativeRuntime = _RestartPolicyRuntime();
      SentryBootstrap.setRuntimeForTest(nativeRuntime);
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      await SentryBootstrap.setUserOptOut(false);
      expect(SentryBootstrap.isEnabled, isTrue);
      expect(SentryBootstrap.restartRequired, isFalse);
      expect(nativeRuntime.closes, 0);
      expect(nativeRuntime.initializations, 1);
      // Clean up the fake directly; the production policy intentionally cannot
      // be cleared by calling setUserOptOut in the same process.
      await nativeRuntime.close();
      SentryBootstrap.resetForTest();
      SentryBootstrap.setRuntimeForTest(runtime);
    });
  });

  group('FlutterError 链', () {
    test('重复重链只捕获一次，并保留底座处理器', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      var calls = 0;
      void baseHandler(FlutterErrorDetails details) => calls++;
      FlutterError.onError = baseHandler;
      SentryBootstrap.rechainFlutterError();
      SentryBootstrap.rechainFlutterError();
      final error = StateError('sample');
      final stack = StackTrace.current;
      FlutterError.onError!(
        FlutterErrorDetails(exception: error, stack: stack),
      );
      expect(calls, 1);
      expect(runtime.errors, hasLength(1));
      expect(runtime.errors.single.error, same(error));
      expect(runtime.errors.single.stackTrace, same(stack));
      await SentryBootstrap.setUserOptOut(true);
      expect(FlutterError.onError, same(baseHandler));
    });
    test('SDK 处理器未被覆盖时不添加重复捕获层', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      final sdkHandler = FlutterError.onError;
      SentryBootstrap.rechainFlutterError();
      expect(FlutterError.onError, same(sdkHandler));
    });
    test('底座后续再次覆盖，可针对新处理器重链', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      FlutterError.onError = (_) {};
      SentryBootstrap.rechainFlutterError();
      var latestCalls = 0;
      FlutterError.onError = (_) => latestCalls++;
      SentryBootstrap.rechainFlutterError();
      FlutterError.onError!(
        FlutterErrorDetails(exception: StateError('sample')),
      );
      expect(latestCalls, 1);
      expect(runtime.errors, hasLength(1));
    });
  });

  group('SDK bridge', () {
    const subscription = '[HttpService] API request failed: GET /api/v1/user/getSubscribe (receiveTimeout)';
    test('localized Winsock reset repeats are bounded but unknown OS codes remain visible', () {
      final budget = SdkWarningBudget(() => Duration.zero);
      for (final cause in ['connectionError/socket(os=10054)', 'socket(os=10054)']) {
        final message = subscription.replaceFirst('receiveTimeout', cause);
        expect(budget.admit(message), 0);
        expect(budget.admit(message), isNull);
      }
      final other = subscription.replaceFirst('receiveTimeout', 'connectionError/socket(os=99999)');
      expect(budget.admit(other), 0);
      expect(budget.admit(other), 0);
    });
    test('the next admitted warning carries the previous count without changing its title', () async {
      var now = Duration.zero;
      SentryBootstrap.setRuntimeForTest(runtime, warningClock: () => now);
      await SentryBootstrap.installEarly(dsn: 'https://x@sentry.invalid/1', release: 'fixture');
      for (var i = 0; i < 4; i++) {
        SentryBootstrap.captureFromSdk('warning', subscription);
      }
      now = const Duration(minutes: 10);
      SentryBootstrap.captureFromSdk('warning', subscription);
      expect(runtime.messages, [subscription, subscription]);
      expect(runtime.skippedCounts, [0, 3]);
      await SentryBootstrap.setUserOptOut(true);
      SentryBootstrap.captureFromSdk('warning', subscription);
      await SentryBootstrap.setUserOptOut(false);
      SentryBootstrap.captureFromSdk('warning', subscription);
      expect(runtime.skippedCounts, [0, 3, 0]);
    });
    test('fixed ten minute window counts repeats per route and reason', () {
      var now = Duration.zero;
      final budget = SdkWarningBudget(() => now);
      expect(budget.admit(subscription), 0);
      expect(budget.admit(subscription), isNull);
      now = const Duration(minutes: 9, seconds: 59);
      expect(budget.admit(subscription), isNull);
      expect(budget.admit(subscription.replaceFirst('receiveTimeout', 'connectionError/dnsLookup')), 0);
      for (final route in ['guest/app/version', 'user/notice/fetch']) {
        final other = subscription.replaceFirst('user/getSubscribe', route);
        expect(budget.admit(other), 0);
        expect(budget.admit(other), isNull);
      }
      now = const Duration(minutes: 10);
      expect(budget.admit(subscription), 2);
      expect(budget.admit(subscription), isNull);
      now += const Duration(minutes: 10);
      expect(budget.admit(subscription), 1);
    });

    test('only standalone transport warnings are coalesced, never exceptions or HTTP failures', () async {
      await SentryBootstrap.installEarly(dsn: 'https://x@sentry.invalid/1', release: 'fixture');
      SentryBootstrap.tagAuthState('authenticated');
      SentryBootstrap.captureFromSdk('warning', subscription);
      SentryBootstrap.tagAuthState('authenticated');
      SentryBootstrap.captureFromSdk('warning', subscription);
      expect(runtime.messages, [subscription]);
      SentryBootstrap.tagAuthState('unauthenticated');
      SentryBootstrap.captureFromSdk('warning', subscription);
      SentryBootstrap.captureFromSdk('error', subscription);
      SentryBootstrap.captureFromSdk('fatal', subscription);
      SentryBootstrap.captureFromSdk('warning', subscription, stackTrace: StackTrace.current);
      SentryBootstrap.captureFromSdk('warning', subscription, error: StateError('fixture'));
      expect(runtime.errors, hasLength(1));
      expect(runtime.messages, hasLength(5));
      for (final message in [
        subscription.replaceFirst('GET', 'POST'),
        subscription.replaceFirst('user/getSubscribe', 'user/order/detail'),
        for (final cause in ['HTTP 503', 'HTTP 403', 'tlsCertificateVerification',
          'responseFormat', 'unknown(unclassifiedCause)', 'responseBodyTruncated'])
          subscription.replaceFirst('receiveTimeout', cause),
      ]) {
        for (var i = 0; i < 2; i++) {
          SentryBootstrap.captureFromSdk('warning', message);
        }
        expect(runtime.messages.where((m) => m == message), hasLength(2));
      }
    });

    test('a recovered API retry leaves context but not an Issue', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: 'fixture',
      );
      const recovered = '[HttpService] API recovered: retry succeeded';
      runZoned(
        () => SentryBootstrap.captureFromSdk('info', recovered, proxyActive: true),
        zoneValues: {#xboardApiRecoveryV1: (3, 2, ['tlsHandshakeClosed'])},
      );
      SentryBootstrap.captureFromSdk('info', '$recovered extra text');
      await pumpEventQueue();
      expect(runtime.scope.breadcrumbs.single.category, 'sdk.http.recovered');
      expect(runtime.scope.breadcrumbs.single.data, {
        'eligible': 3, 'attempts': 2, 'tried_alternate': true,
        'failure_labels': ['tlsHandshakeClosed'], 'proxy_policy_active': true,
      });
      expect(runtime.messages, isEmpty);
      expect(runtime.errors, isEmpty);

      const failure = '[HttpService] API request failed: GET /api/v1/guest/app/version (HTTP 307)';
      runZoned(
        () => SentryBootstrap.captureFromSdk('warning', failure, proxyActive: false),
        zoneValues: {#xboardApiRecoveryV1: (2, 2, ['tlsHandshakeClosed', 'http307'])},
      );
      expect(runtime.messages, [failure]);
      expect(runtime.lastRecovery, {
        'eligible': 2, 'attempts': 2, 'tried_alternate': true,
        'failure_labels': ['tlsHandshakeClosed', 'http307'], 'proxy_policy_active': false,
      });
      await SentryBootstrap.setUserOptOut(true);
      SentryBootstrap.captureFromSdk('info', recovered);
      SentryBootstrap.captureFromSdk('warning', failure);
      await pumpEventQueue();
      expect(runtime.scope.breadcrumbs, hasLength(1));
      expect(runtime.messages, [failure]);
    });

    test(
      'business context retains original response without an Issue',
      () async {
        await SentryBootstrap.installEarly(
          dsn: 'https://x@sentry.invalid/1',
          release: 'fixture',
        );
        void record() => SentryBootstrap.recordBusinessRejection(
          category: 'business_rule',
          method: 'POST',
          path: '/api/v1/user/coupon/check',
          statusCode: 400,
          message: 'Invalid coupon',
          response: {'status': 'fail', 'message': 'Invalid coupon'},
        );
        record();
        await pumpEventQueue();
        expect(runtime.scope.breadcrumbs, hasLength(1));
        expect(runtime.scope.breadcrumbs.single.data!['response'], {
          'status': 'fail',
          'message': 'Invalid coupon',
        });
        expect(runtime.messages, isEmpty);
        expect(runtime.errors, isEmpty);
        runtime.failReporting = true;
        record();
        await pumpEventQueue();
        expect(runtime.reportingFailures, 1);
        runtime.failReporting = false;
        await SentryBootstrap.setUserOptOut(true);
        record();
        await pumpEventQueue();
        expect(runtime.scope.breadcrumbs, hasLength(1));
      },
    );

    test('reporter Future 失败被隔离，不产生新未捕获异常或上报循环', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      runtime.failReporting = true;
      SentryBootstrap.captureException(StateError('application error'));
      SentryBootstrap.captureFromSdk(
        'error',
        'SDK error',
        error: StateError('SDK'),
      );
      SentryBootstrap.captureFromSdk('warning', 'SDK warning');
      SentryBootstrap.setTag('stage', 'application');
      await pumpEventQueue();
      expect(runtime.reportingFailures, 4);
      expect(SentryBootstrap.isEnabled, isTrue);
    });
    test('保留原异常、堆栈、日志上下文与等级', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      final error = StateError('sdk failed Bearer synthetic-token');
      final stack = StackTrace.current;
      const message =
          'test@example.com uuid=123e4567-e89b-12d3-a456-426614174000 '
          'https://example.com/api?token=synthetic-token';
      SentryBootstrap.captureFromSdk(
        'error',
        message,
        error: error,
        stackTrace: stack,
      );
      expect(runtime.errors.single.error, same(error));
      expect(runtime.errors.single.stackTrace, same(stack));
      expect(runtime.errors.single.message, message);
      expect(runtime.errors.single.level, SentryLevel.error);
    });
    test('无异常对象时保留消息，debug/info 丢弃，关闭后不捕获', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      SentryBootstrap.captureFromSdk('warning', 'warning');
      SentryBootstrap.captureFromSdk('debug', 'debug');
      SentryBootstrap.captureFromSdk('info', 'info');
      expect(runtime.messages, ['warning']);
      await SentryBootstrap.setUserOptOut(true);
      SentryBootstrap.captureFromSdk('fatal', 'fatal');
      expect(runtime.messages, ['warning']);
    });
  });

  group('实际 SDK 事件序列化', () {
    test('download summaries group by failure kind, not changing status counts', () async {
      final transport = RecordingTransport();
      final hub = Hub(SentryOptions()
        ..dsn = 'https://x@sentry.invalid/1'
        ..sendClientReports = false
        ..transport = transport);
      addTearDown(hub.close);
      for (final statuses in [{503: 2}, {404: 1, 503: 1}]) {
        await hub.captureEvent(SentryBootstrap.updateSourcesEvent(
          UpdateSourceFailures(network: 1, invalidResponse: 1, statuses: statuses),
        ));
      }
      expect(transport.events, hasLength(2));
      for (final event in transport.events) {
        expect(event['level'], 'error');
        expect(event['fingerprint'], ['self-update download', 'mixed']);
        expect(event['contexts']['update_sources']['http_count'], 2);
      }
      expect(transport.events.last['contexts']['update_sources'], {
        'network_count': 1,
        'invalid_response_count': 1,
        'http_count': 2,
        'http_statuses': {'404': 1, '503': 1},
      });
    });
    test('suppression context is serialized only on the matching warning', () async {
      final transport = RecordingTransport();
      final hub = Hub(SentryOptions()
        ..dsn = 'https://x@sentry.invalid/1'
        ..sendClientReports = false
        ..transport = transport);
      addTearDown(hub.close);
      await hub.captureMessage('merged', level: SentryLevel.warning, withScope: sdkWarningScope(3, {'attempts': 2}));
      await hub.captureMessage('unrelated', level: SentryLevel.error, withScope: sdkWarningScope(0));
      expect(transport.events, hasLength(2));
      expect(transport.events.first['contexts']['sdk_warning_budget'], {
        'suppressed_count': 3,
        'window_seconds': 600,
      });
      expect(transport.events.last['contexts']?['sdk_warning_budget'], isNull);
      expect(transport.events.first['contexts']['sdk_api_recovery'], {'attempts': 2});
      expect(transport.events.last['contexts']?['sdk_api_recovery'], isNull);
    });
    test('未安装过滤器，事件、面包屑、身份字段和调试 ID 原值进入传输', () async {
      await SentryBootstrap.installEarly(
        dsn: 'https://x@sentry.invalid/1',
        release: '1',
      );
      const debugId = '123e4567-e89b-12d3-a456-426614174000';
      const message = 'Bearer synthetic-token email=test@example.com';
      final transport = RecordingTransport();
      final options = runtime.options!
        ..sendClientReports = false
        ..transport = transport;
      final client = SentryClient(options);
      addTearDown(client.close);
      await runtime.scope.addBreadcrumb(
        Breadcrumb(
          message: 'email=test@example.com',
          data: {'token': 'synthetic-token', 'uuid': debugId},
        ),
      );
      final event = SentryEvent.fromJson({
        'event_id': '12345678901234567890123456789012',
        'message': {'formatted': message},
        'user': {'id': debugId, 'email': 'test@example.com'},
        'request': {
          'url': 'https://example.com/api?token=synthetic-token',
          'headers': {'Authorization': 'Bearer synthetic-token'},
          'data': {'password': 'synthetic-password'},
        },
        'extra': {
          'data': [
            {'access_token': 'synthetic-token'},
          ],
        },
        'exception': {
          'values': [
            {
              'type': 'StateError',
              'value': message,
              'stacktrace': {
                'frames': [
                  {
                    'function': 'mtx_do_lock',
                    'filename': 'mutex.cpp',
                    'lineno': 103,
                    'vars': {'token': 'synthetic-token'},
                  },
                ],
              },
            },
          ],
        },
        'debug_meta': {
          'images': [
            {
              'type': 'pe',
              'debug_id': debugId,
              'code_id': '5f3759df1000',
              'image_addr': '0x10000000',
              'debug_file': 'deployment-check.pdb',
            },
          ],
        },
      });
      SentryBootstrap.setTag('api_token', 'synthetic-token');
      await client.captureEvent(event, scope: runtime.scope);
      final json = transport.events.single;
      expect(json['message']['formatted'], message);
      expect(json['user'], {'id': debugId, 'email': 'test@example.com'});
      expect(json['request'], event.toJson()['request']);
      expect(json['extra']['data'][0]['access_token'], 'synthetic-token');
      expect(json['tags']['api_token'], 'synthetic-token');
      expect(json['breadcrumbs'][0]['message'], 'email=test@example.com');
      expect(json['breadcrumbs'][0]['data'], {
        'token': 'synthetic-token',
        'uuid': debugId,
      });
      final exception = json['exception']['values'][0];
      expect(exception['value'], message);
      expect(exception['stacktrace']['frames'][0]['vars'], {
        'token': 'synthetic-token',
      });
      expect(json['debug_meta'], event.toJson()['debug_meta']);
    });
  });
}

class CapturedException {
  CapturedException(this.error, this.stackTrace, this.message, this.level);
  final Object error;
  final StackTrace? stackTrace;
  final String? message;
  final SentryLevel? level;
}

class _AndroidRuntime extends FakeSentryRuntime {
  @override
  Future<void> initialize(void Function(SentryFlutterOptions) configure) async {
    await super.initialize(configure);
    SentryBootstrap.setTag('xb.platform', 'android');
  }
}

class _WindowsRuntime extends FakeSentryRuntime {
  @override
  Future<void> initialize(void Function(SentryFlutterOptions) configure) async {
    await super.initialize(configure);
    SentryBootstrap.setTag('xb.platform', 'windows');
  }
}

class FakeSentryRuntime implements SentryBootstrapRuntime, SentryDiagnosticRuntime {
  final isolatedEvents = <SentryEvent>[];
  @override
  Future<void> captureIsolated(SentryEvent event) async => isolatedEvents.add(event);

  int scopeWrites = 0;
  int initializations = 0;
  int closes = 0;
  bool failInitialize = false;
  bool failClose = false;
  bool failReporting = false;
  int reportingFailures = 0;
  SentryFlutterOptions? options;
  Scope scope = Scope(SentryOptions());
  FlutterExceptionHandler? _previousHandler;
  final errors = <CapturedException>[];
  final messages = <String>[];
  final skippedCounts = <int>[];

  @override
  Future<void> initialize(void Function(SentryFlutterOptions) configure) async {
    initializations++;
    options = SentryFlutterOptions();
    configure(options!);
    scope = Scope(options!);
    if (failInitialize) throw StateError('controlled init failure');
    _previousHandler = FlutterError.onError;
    FlutterError.onError = (_) {};
  }

  @override
  Future<void> close() async {
    closes++;
    if (failClose) throw StateError('controlled close failure');
    FlutterError.onError = _previousHandler;
  }

  @override
  Future<void> configureScope(void Function(Scope) configure) async =>
      _configureScope(configure);

  void _configureScope(void Function(Scope) configure) {
    scopeWrites++;
    _checkReporting();
    configure(scope);
  }

  void _checkReporting() {
    if (failReporting) {
      reportingFailures++;
      throw StateError('controlled reporting failure');
    }
  }

  @override
  Future<void> captureException(
    Object error, {
    StackTrace? stackTrace,
    String? where,
    String? message,
    SentryLevel? level,
  }) async {
    _checkReporting();
    errors.add(CapturedException(error, stackTrace, message, level));
  }

  Map<String, dynamic>? lastRecovery;

  @override
  Future<void> captureMessage(String message, SentryLevel level, {int skipped = 0, Map<String, dynamic>? recovery}) async {
    _checkReporting();
    lastRecovery = recovery;
    skippedCounts.add(skipped);
    messages.add(message);
  }
}

/// Serializes with the real SDK but never opens a transport connection.
class RecordingTransport implements Transport {
  final events = <Map<String, dynamic>>[];

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    for (final item in envelope.items) {
      if (item.header.type == 'event') {
        events.add(
          jsonDecode(utf8.decode(await item.dataFactory()))
              as Map<String, dynamic>,
        );
      }
    }
    return envelope.header.eventId;
  }
}

class _RestartPolicyRuntime extends FakeSentryRuntime
    implements SentryBootstrapRuntimePolicy {
  @override
  bool get preferenceChangesRequireRestart => true;
}

class _DelayedNativeRuntime extends _RestartPolicyRuntime {
  final release = Completer<void>();
  @override
  Future<void> initialize(void Function(SentryFlutterOptions) configure) async {
    await super.initialize(configure);
    await release.future;
  }
}
