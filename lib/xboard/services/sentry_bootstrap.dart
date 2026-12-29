/// Sentry crash 上报装配（NFR-7 / DD-14 链式 / DD-23 8 类 tag / κ-4 GDPR opt-out / 决策 #5）。
///
/// **改用 `SentryFlutter.init`**（2026-06-29 修订；原决策 #5 用基础 `Sentry.init` 不接管）：
/// 在主 Flutter 进程安装原生崩溃处理器；Android `:remote` 服务和 Linux 独立 Go 内核进程
/// 不由此初始化，不能据此声称其崩溃已自动捕获。main 读取持久化选择后、创建根容器前装配；
/// Flutter binding、偏好读取及桌面等待页可能先行触发的 Rust 初始化不保证有此层覆盖。
/// v0.9.1 在 main 的早期监测初始化前设置底座 handler；bootstrap.attach 不再覆盖它。
/// [rechainFlutterError] 保留为 initProvider 就绪时的幂等兜底，不重复包裹 SDK handler。
///
/// **当前配置**：sendDefaultPii=false；仅 Windows 手动冷启动采样例外，其他 trace 默认关闭。事件、面包屑和标签
/// 保留原始诊断内容，不安装自定义脱敏回调。`dsn==null`（dev / 用户 opt-out）全 no-op。
///
/// **DD-23 8 类 tag**：bootstrap.stage / envelope_source / decryption_failure / endpoint.current /
/// endpoint.race_attempts / auth.state / connectivity.online / flavor.id。
///
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:fl_clash/core/desktop/startup_diagnostic.dart';
import 'package:flutter/foundation.dart'
    show
        FlutterError,
        FlutterErrorDetails,
        FlutterExceptionHandler,
        kIsWeb,
        visibleForTesting;
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/update_source_failures.dart';
import 'core_startup_report_budget.dart';
import 'desktop_startup_observers.dart';
import 'sdk_warning_budget.dart';
import 'sentry_native_storage.dart';
import 'sentry_process_tags.dart';
import 'windows_startup_sample.dart';
import 'windows_commit.dart';
import 'windows_disk_evidence.dart';
import 'runtime_evidence.dart';

export 'desktop_startup_observers.dart' show CoreExecutableObservation;

enum OfficialSiteFailureReason {
  noWinner, invalidConfig, untrustedSelection, envelope, missingUrl, invalidUrl,
  originMismatch, loginRoute, verifyParameter, redirectParameter, invalidEncoding,
}

/// Sentry tag key（DD-23 8 类）。
class SentryTagKeys {
  static const bootstrapStage = 'bootstrap.stage';
  static const envelopeSource = 'bootstrap.envelope_source';
  static const decryptionFailure = 'bootstrap.decryption_failure';
  static const endpointCurrent = 'endpoint.current';
  static const endpointRaceAttempts = 'endpoint.race_attempts';
  static const authState = 'auth.state';
  static const connectivityOnline = 'connectivity.online';
  static const flavorId = 'flavor.id';
}

/// Narrow SDK boundary, allowing tests to exercise configuration without native
/// initialization, background sessions or a real network transport.
@visibleForTesting
abstract interface class SentryBootstrapRuntime {
  Future<void> initialize(void Function(SentryFlutterOptions) configure);
  Future<void> close();
  Future<void> configureScope(void Function(Scope) configure);
  Future<void> captureException(
    Object error, {
    StackTrace? stackTrace,
    String? where,
    String? message,
    SentryLevel? level,
  });
  Future<void> captureMessage(String message, SentryLevel level, {
    int skipped = 0, Map<String, dynamic>? recovery,
  });
}

/// Saved preference is durable, but this process cannot confirm that every
/// native crash handler stopped. A fresh process must apply the saved choice.
class SentryRestartRequiredException implements Exception {
  const SentryRestartRequiredException();

  @override
  String toString() =>
      'Restart the application to apply crash reporting changes.';
}

@visibleForTesting
abstract interface class SentryBootstrapRuntimePolicy {
  bool get preferenceChangesRequireRestart;
}

@visibleForTesting
abstract interface class SentryDiagnosticRuntime {
  Future<void> captureIsolated(SentryEvent event);
}

/// Attach request data to this event only, never the global scope.
ScopeCallback? sdkWarningScope(int skipped, [Map<String, dynamic>? recovery]) {
  if (skipped == 0 && recovery == null) return null;
  return (scope) async {
    if (recovery != null) await scope.setContexts('sdk_api_recovery', recovery);
    if (skipped > 0) {
      await scope.setContexts('sdk_warning_budget', {
        'suppressed_count': skipped,
        'window_seconds': SdkWarningBudget.window.inSeconds,
      });
    }
  };
}

class _SdkRuntime
    implements
        SentryBootstrapRuntime,
        SentryBootstrapRuntimePolicy,
        SentryDiagnosticRuntime {
  const _SdkRuntime();

  // Native integration shutdown can swallow errors and some crash handlers
  // survive sentry_close(). Never use a successful Future as proof of shutdown.
  @override
  bool get preferenceChangesRequireRestart => !kIsWeb;

  @override
  Future<void> initialize(void Function(SentryFlutterOptions) configure) async {
    final nativeDatabasePath = await prepareXbSentryNativeDatabase();
    if (SentryBootstrap.restartRequired) return; // The startup budget expired during local I/O.
    SentryFlutterOptions? configured;
    await SentryFlutter.init((options) {
      configured = options;
      configure(options);
      if (nativeDatabasePath != null) {
        options.nativeDatabasePath = nativeDatabasePath;
      }
    });
    if (!Sentry.isEnabled) {
      throw StateError('Sentry Dart initialization did not complete.');
    }
    final options = configured;
    if (options != null &&
        options.platform.supportsNativeIntegration &&
        options.autoInitializeNativeSdk &&
        !options.sdk.integrations.contains('nativeSdkIntegration')) {
      throw StateError(
        'Sentry native integration did not complete installation.',
      );
    }
    // The marker is necessary, not proof of native capture: native safe-call
    // helpers may log and swallow failures before the marker is registered.
  }

  @override
  Future<void> close() => Sentry.close();

  @override
  Future<void> configureScope(void Function(Scope) configure) async {
    await Sentry.configureScope(configure);
  }

  @override
  Future<void> captureException(
    Object error, {
    StackTrace? stackTrace,
    String? where,
    String? message,
    SentryLevel? level,
  }) async {
    await Sentry.captureEvent(
      error is UpdateSourceFailures
          ? SentryBootstrap.updateSourcesEvent(error)
          : SentryEvent(
              throwable: error,
              message: message == null ? null : SentryMessage(message),
              level: level,
            ),
      stackTrace: stackTrace,
      withScope: where == null
          ? null
          : (scope) => scope.setTag('swallowed.where', where),
    );
  }

  @override
  Future<void> captureMessage(String message, SentryLevel level, {
    int skipped = 0, Map<String, dynamic>? recovery,
  }) async {
    await Sentry.captureMessage(
      message,
      level: level,
      withScope: sdkWarningScope(skipped, recovery),
    );
  }

  @override
  Future<void> captureIsolated(SentryEvent event) async {
    await Sentry.captureEvent(
      event,
      // A cloned, event-local scope: don't inherit console breadcrumbs,
      // business tags, account identity or attachments from another feature.
      withScope: (scope) async {
        await scope.clear();
        // SDK 9.30.1's clear() does not remove custom contexts.
        for (final key in scope.contexts.keys) {
          await scope.removeContexts(key);
        }
      },
    );
  }
}

class _SentryConfiguration {
  const _SentryConfiguration({
    required this.dsn,
    required this.release,
    required this.environment,
    required this.sendDefaultPii,
    required this.tracesSampleRate,
  });

  final String dsn;
  final String release;
  final String? environment;
  final bool sendDefaultPii;
  final double tracesSampleRate;
}

class _StartupPreferenceRead {
  const _StartupPreferenceRead.enabled(this.enabled)
    : error = null,
      stackTrace = null;
  const _StartupPreferenceRead.failed(this.error, this.stackTrace)
    : enabled = null;

  final bool? enabled;
  final Object? error;
  final StackTrace? stackTrace;

  bool resolve() {
    if (error != null) Error.throwWithStackTrace(error!, stackTrace!);
    return enabled!;
  }
}

/// Sentry 装配（纯逻辑 + 装配；dsn null 全 no-op）。
class SentryBootstrap {
  SentryBootstrap._();

  static bool _enabled = false;
  static final _clock = Stopwatch()..start();
  static SdkWarningBudget _sdkWarnings = SdkWarningBudget(() => _clock.elapsed);
  static bool _initialized = false;
  static bool _restartRequired = false;
  static bool _userOptedOut = false;
  static _SentryConfiguration? _configuration;
  static SentryBootstrapRuntime _runtime = const _SdkRuntime();
  static const _coreStartupBudgetKey = 'xb_sentry_core_start_budget_v1';
  static CoreStartupReportBudget _coreStartupBudget = _newCoreStartupBudget();
  static final _officialReports = <OfficialSiteFailureReason, Duration>{};
  static int _diagnosticGeneration = 0;
  static const _startupOp = 'app.start.windows';
  static final _startupPerformanceBudget = _newCoreStartupBudget('xb_win_start_perf_v1');
  static WindowsStartupSample? _sample;
  static bool _consideredLaunch = false;
  static Future<void> _pending = Future.value();
  static Future<void>? _applicationStartup;
  static _StartupPreferenceRead? _initialPreferenceRead;
  static FlutterExceptionHandler? _wrapper;
  static FlutterExceptionHandler? _chainedHandler;
  static FlutterExceptionHandler? _sdkHandler;
  static final Map<String, String> _tags = {};
  static final _failedTags = <String>{};

  /// Whether application capture is allowed now; this is separate from the
  /// saved preference and cannot prove that native crash handlers are stopped.
  static bool get isEnabled => _enabled;

  /// Sticky for this process. Only a fresh process can apply a native change.
  static bool get restartRequired => _restartRequired;

  @visibleForTesting
  static bool get preferenceChangesRequireRestart =>
      _runtime is SentryBootstrapRuntimePolicy &&
      (_runtime as SentryBootstrapRuntimePolicy)
          .preferenceChangesRequireRestart;

  /// 当前 tag 快照（测试 / 调试用）。
  static Map<String, String> get tagsSnapshot => Map.unmodifiable(_tags);

  /// Install once for the application process, before native/core initialization.
  /// The saved choice must be read before Sentry can process native caches or
  /// install handlers. A read failure disables reporting for this startup.
  ///
  /// Main has no ProviderContainer yet. Its initial read is handed to the first
  /// settings provider build so both paths observe the same decision/error.
  /// An independent module entry can read that provider directly instead.
  static Future<void> installForApplicationStartup({
    required String? dsn,
    required String release,
    required Future<bool> Function() readEnabled,
    String? environment,
    bool sharePreferenceWithSettings = false,
    Duration preferenceBudget = const Duration(milliseconds: 500),
    Duration nativeBudget = const Duration(milliseconds: 750),
  }) => _applicationStartup ??= _installForApplicationStartup(
    dsn: dsn,
    release: release,
    environment: environment,
    readEnabled: readEnabled,
    sharePreferenceWithSettings: sharePreferenceWithSettings,
    preferenceBudget: preferenceBudget,
    nativeBudget: nativeBudget,
  );

  static Future<void> _installForApplicationStartup({
    required String? dsn,
    required String release,
    required String? environment,
    required Future<bool> Function() readEnabled,
    required bool sharePreferenceWithSettings,
    required Duration preferenceBudget,
    required Duration nativeBudget,
  }) async {
    late _StartupPreferenceRead preference;
    try {
      preference = _StartupPreferenceRead.enabled(await readEnabled().timeout(preferenceBudget));
    } catch (error, stackTrace) {
      preference = _StartupPreferenceRead.failed(error, stackTrace);
    }
    if (sharePreferenceWithSettings) _initialPreferenceRead = preference;
    await installEarly(
      dsn: dsn,
      release: release,
      environment: environment,
      userOptedOut: preference.enabled != true,
    ).timeout(nativeBudget, onTimeout: () {
      // Stop waiting, not the serialized native operation. Never start a
      // second SDK while a partially installed crash handler may exist.
      _restartRequired = true;
      _enabled = false;
    });
  }

  /// Consume the pre-container read once. An explicit provider reload after
  /// this point reads storage again, preserving the settings retry behavior.
  static bool? takeInitialPreferenceRead() {
    final preference = _initialPreferenceRead;
    _initialPreferenceRead = null;
    return preference?.resolve();
  }

  /// SDK 装配原语。应用启动使用 [installForApplicationStartup] 保证只装一次。
  /// dsn==null → no-op（dev / opt-out，§ C）。
  ///
  /// `SentryFlutter.init`（仅 dsn 非空时）装原生崩溃 + Dart 错误集成（FlutterError /
  /// PlatformDispatcher.onError 由 SDK 自动装，链式调 init 前旧 handler）。把同步阶段已累积的
  /// tag 灌进 scope。`initProvider` 就绪时由 [rechainFlutterError] 检查错误处理链。
  static Future<void> installEarly({
    required String? dsn,
    required String release,
    String? environment,
    bool sendDefaultPii = false, // κ-4 默认 false
    double tracesSampleRate = 0.0, // v0.1 = 0
    bool userOptedOut = false, // κ-4 opt-out（默认 ON → false）
  }) => _serialize(() async {
    if (_restartRequired) throw const SentryRestartRequiredException();
    await _stop();
    _userOptedOut = userOptedOut;
    _configuration = dsn == null || dsn.trim().isEmpty
        ? null
        : _SentryConfiguration(
            dsn: dsn,
            release: release,
            environment: environment,
            sendDefaultPii: sendDefaultPii,
            tracesSampleRate: tracesSampleRate,
          );
    if (!userOptedOut) await _start();
  });

  static Future<void> _serialize(Future<void> Function() operation) {
    final next = _pending.then((_) => operation());
    _pending = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  static Future<void> _start() async {
    final configuration = _configuration;
    if (_initialized) {
      if (_enabled) return;
      throw StateError('Sentry shutdown did not complete; retry or restart.');
    }
    if (configuration == null) return;
    try {
      _tags.addAll(currentSentryProcessTags());
      await _runtime.initialize((options) {
        options.dsn = configuration.dsn;
        options.release = configuration.release;
        if (configuration.environment?.isNotEmpty ?? false) {
          options.environment = configuration.environment;
        }
        options.sendDefaultPii = configuration.sendDefaultPii;
        options.tracesSampleRate = configuration.tracesSampleRate;
        if (_tags['xb.platform'] == 'windows') {
          options.addEventProcessor(WindowsDiskEvidence(() => _enabled));
          options.tracesSampler = (context) =>
              context.transactionContext.operation == _startupOp ? 1.0 : 0.0;
          options.beforeSendTransaction = (transaction, _) {
            if (!_enabled || transaction.transaction != 'windows.cold_start') return null;
            final trace = transaction.contexts.trace;
            transaction.contexts = Contexts()..trace = trace;
            transaction.tags = {
              if (transaction.tags?['startup.scene'] case final String scene)
                'startup.scene': scene,
            };
            transaction.user = null;
            transaction.request = null;
            transaction.breadcrumbs = null;
            // The numeric summary is already on contexts.trace.data.
            // ignore: deprecated_member_use
            transaction.extra = null;
            return transaction;
          };
        }
        options.attachScreenshot = false;
        // Keep the existing automatic collection scope explicit.
        // ignore: experimental_member_use
        options.attachViewHierarchy = false;
        // Preserve original diagnostics, including native breadcrumbs. No
        // application beforeSend/feedback/breadcrumb redaction is installed.
        options.enableAutoNativeBreadcrumbs = true;
      });
      _sdkHandler = FlutterError.onError;
      _initialized = true;
      if (!_restartRequired) {
        await _runtime.configureScope((scope) => _tags.forEach(scope.setTag));
      }
      _enabled = !_restartRequired;
      if (_enabled) _installRuntimeEvidence(configuration.environment);
      if (_enabled && supportsDesktopCoreStartup(
        configuration.environment,
        _tags['xb.platform'],
      )) {
        DesktopStartupObservers.report = _recordDesktopCoreStartup;
      }
    } catch (_) {
      _enabled = false;
      // init can fail after installing integrations; clean them up before a
      // later attempt rather than leaving half an SDK running.
      _initialized = true;
      final needsRestart = preferenceChangesRequireRestart;
      if (needsRestart) _restartRequired = true;
      await _stop();
      if (needsRestart) throw const SentryRestartRequiredException();
      rethrow;
    }
    if (_restartRequired) await _stop();
  }

  static Future<void> _stop() async {
    RuntimeEvidence.stop();
    _diagnosticGeneration++;
    _officialReports.clear();
    _enabled = false;
    _sdkWarnings.clear();
    _sample?.cancel();
    _sample = null;
    DesktopStartupObservers.report = null;
    if (identical(FlutterError.onError, _wrapper) && _wrapper != null) {
      FlutterError.onError = _chainedHandler;
    }
    _wrapper = null;
    _chainedHandler = null;
    if (!_initialized) return;
    final current = FlutterError.onError;
    final preserveCurrent = !identical(current, _sdkHandler);
    try {
      await _runtime.close();
      _initialized = false;
      _sdkHandler = null;
    } catch (_) {
      // Sentry.close swaps to NoOpHub before teardown. A second successful
      // close may therefore be empty work; only restarting clears this lock.
      _restartRequired = true;
      throw const SentryRestartRequiredException();
    } finally {
      // SDK integration teardown restores its original handler; keep a newer
      // handler if another integration replaced it after initialization.
      if (preserveCurrent) FlutterError.onError = current;
    }
  }

  /// 仅在已有错误处理链被替换时补回 Sentry 上报。
  ///
  /// v0.9.1 的 handler 安装早于 Sentry，attach 不再赋值。initProvider 就绪时
  /// 检查 SDK handler 身份并直接返回；仅后续第三方替换 handler 时才补回上报链。
  /// dsn 空时 no-op；重复调用不会重复捕获同一个异常。
  static void rechainFlutterError() {
    if (!_enabled) return;
    final flclashHandler = FlutterError.onError;
    if ((_wrapper != null && identical(flclashHandler, _wrapper)) ||
        (_sdkHandler != null && identical(flclashHandler, _sdkHandler))) {
      return;
    }
    _chainedHandler = flclashHandler;
    _wrapper = (FlutterErrorDetails details) {
      captureException(details.exception, stackTrace: details.stack);
      flclashHandler?.call(details);
    };
    FlutterError.onError = _wrapper;
  }

  /// 上报「永不抛」层吞掉的异常（#2：bootstrap / 反腐层吞前尽力上报，避免静默失败盲飞）。
  /// dsn 空 → no-op。[where] 作 tag `swallowed.where`，便于在 Sentry 按吞咽点聚合。
  static void captureException(
    Object error, {
    StackTrace? stackTrace,
    String? where,
  }) {
    if (!_enabled) return;
    _bestEffort(
      () => _runtime.captureException(
        error,
        stackTrace: stackTrace,
        where: where,
      ),
    );
  }

  static CoreStartupReportBudget _newCoreStartupBudget([String key = _coreStartupBudgetKey]) =>
      CoreStartupReportBudget(
        read: () async => (await SharedPreferences.getInstance()).getString(
          key,
        ),
        write: (value) async => (await SharedPreferences.getInstance()).setString(
          key,
          value,
        ),
      );

  static void considerWindowsLaunch({
    required bool silent,
    required bool firstGuest,
    required bool authenticated,
  }) {
    if (_consideredLaunch || _tags['xb.platform'] != 'windows') return;
    _consideredLaunch = true;
    if (silent || !_enabled ||
        !supportsDesktopCoreStartup(_configuration?.environment, 'windows') ||
        Random().nextDouble() >= 0.05) {
      return;
    }
    final scene = authenticated ? 'authenticated' : firstGuest ? 'first_guest' : 'guest';
    final started = DateTime.now().toUtc();
    final sample = WindowsStartupSample((fields) {
      _bestEffort(() async {
        final owner = _sample;
        if (owner == null || !_enabled ||
            !await _startupPerformanceBudget.reserve('startup') ||
            !_enabled || !identical(owner, _sample)) {
          return;
        }
        final transaction = Sentry.startTransaction('windows.cold_start', _startupOp,
            startTimestamp: started, bindToScope: false);
        transaction.setTag('startup.scene', scene);
        for (final entry in fields.entries) {
          transaction.setData(entry.key, entry.value);
        }
        await transaction.finish();
      });
    });
    _sample = sample;
    sample.start();
  }

  static void windowsLaunchShown() => _sample?.shown();

  @visibleForTesting
  static bool supportsDesktopCoreStartup(
    String? environment,
    String? platform,
  ) =>
      (environment == 'brand_a' || environment == 'brand_b') &&
      (platform == 'windows' || platform == 'macos');

  static void _installRuntimeEvidence(String? brand) {
    if (brand != 'brand_a' && brand != 'brand_b') return;
    final Object runtime = _runtime;
    if (runtime is! SentryDiagnosticRuntime) return;
    final platform = _tags['xb.platform'];
    final generation = _diagnosticGeneration;
    bool current() => _enabled && _diagnosticGeneration == generation;
    final evidence = RuntimeEvidence(
      snapshot: (data) {
        if (!current()) return;
        _bestEffort(() => _runtime.configureScope((scope) {
          if (current()) writeRuntimeSnapshot(scope, data);
        }));
      },
      report: (signal, fields) {
        if (!current()) return;
        if (signal == RuntimeSignal.ipcLost) {
          try {
            final sample = WindowsCommitReader.read();
            if (sample != null) {
              if (sample.remaining < (128 << 20)) return;
              fields.addAll(sample.fields());
            }
          } catch (_) {
            // Keep the IPC classification even when counters are unavailable.
          }
        }
        _bestEffort(() => runtime.captureIsolated(SentryEvent(
          message: SentryMessage('Client runtime: ${signal.name}'),
          level: signal == RuntimeSignal.chatReady ? SentryLevel.info : SentryLevel.warning,
          fingerprint: ['xb_runtime', signal.name],
          tags: {
            'xb.platform': ?platform, 'xb.arch': ?_tags['xb.arch'],
            'xb.signal': signal.name,
          },
          contexts: Contexts()..['xb_runtime'] = fields,
        )));
      },
    );
    switch (platform) {
      case 'android':
        RuntimeEvidence.android = evidence;
        evidence.renderer(ImageFilter.isShaderFilterSupported);
      case 'windows':
        RuntimeEvidence.windows = evidence;
      case 'macos':
        RuntimeEvidence.mac = evidence..startHeartbeat();
    }
  }

  @visibleForTesting
  static void writeRuntimeSnapshot(Scope scope, Map<String, Object> data) {
    // sentry-android-ndk 8.56.0 mirrors extras but not custom contexts.
    // A single replacement also keeps timestamps out of indexed tags.
    // ignore: deprecated_member_use
    _bestEffort(() => scope.setExtra('xb_runtime', jsonEncode(data)));
  }

  static void recordCommitPressure(
    CommitSample current, CommitSample? before, int seconds, int cacheBytes,
  ) {
    final Object runtime = _runtime;
    if (!_enabled || runtime is! SentryDiagnosticRuntime ||
        _tags['xb.platform'] != 'windows' ||
        !supportsDesktopCoreStartup(_configuration?.environment, 'windows')) {
      return;
    }
    _bestEffort(() => runtime.captureIsolated(SentryEvent(
      message: SentryMessage('Windows system commit pressure'),
      fingerprint: ['windows_commit_pressure'],
      level: SentryLevel.warning,
      tags: {'xb.platform': 'windows', 'xb.arch': ?_tags['xb.arch']},
      contexts: Contexts()..['windows_commit'] = {
        ...current.fields(),
        'image_cache_before_mib': cacheBytes >> 20,
        if (before != null) ...{
          'baseline_age_s': seconds,
          'baseline': before.fields(),
        },
      },
    )));
  }

  static void recordOfficialSiteFailure(OfficialSiteFailureReason reason) {
    final Object runtime = _runtime;
    if (!_enabled || runtime is! SentryDiagnosticRuntime || reason == OfficialSiteFailureReason.noWinner) return;
    final now = _clock.elapsed;
    if (now < (_officialReports[reason] ?? Duration.zero)) return;
    _officialReports[reason] = now + const Duration(minutes: 10);
    _bestEffort(() => runtime.captureIsolated(SentryEvent(
      message: SentryMessage('Official site validation rejected'),
      level: SentryLevel.warning,
      fingerprint: ['official_site_validation', reason.name],
      tags: {
        'official.reason': reason.name,
        'xb.platform': ?_tags['xb.platform'],
        'xb.arch': ?_tags['xb.arch'],
      },
    )));
  }

  static void _recordDesktopCoreStartup(CoreStartupDiagnostic diagnostic) {
    final Object runtime = _runtime;
    final configuration = _configuration;
    if (!_enabled ||
        !supportsDesktopCoreStartup(
          configuration?.environment,
          _tags['xb.platform'],
        ) ||
        DesktopStartupObservers.report != _recordDesktopCoreStartup ||
        runtime is! SentryDiagnosticRuntime) {
      return;
    }
    final reason = diagnostic.reason;
    final generation = _diagnosticGeneration;
    final recovery = DesktopStartupObservers.recovery[diagnostic];
    _bestEffort(() async {
      if (!await _coreStartupBudget.reserve(reason.name) ||
          !_enabled || generation != _diagnosticGeneration ||
          !identical(configuration, _configuration) ||
          DesktopStartupObservers.report != _recordDesktopCoreStartup) {
        return;
      }
      // Record only a file type, never a path or a raw launch exception.
      CoreExecutableObservation? executableType;
      if (_tags['xb.platform'] == 'windows' &&
          (reason == CoreStartupReason.helperStartFailed ||
              (reason == CoreStartupReason.processCreationFailed && diagnostic.osError == 2))) {
        executableType = await observeCoreExecutable();
      }
      final outcome = await recovery?.timeout(
        const Duration(seconds: 30),
        onTimeout: () => WindowsRecoveryOutcome.observationTimeout,
      );
      if (!_enabled || generation != _diagnosticGeneration || !identical(configuration, _configuration) ||
          DesktopStartupObservers.report != _recordDesktopCoreStartup) {
        return;
      }
      await runtime.captureIsolated(
        desktopCoreStartupEvent(
          diagnostic,
          recovery: outcome,
          executableTypeAtReport: executableType,
          processTags: {
            'xb.platform': _tags['xb.platform']!,
            'xb.arch': _tags['xb.arch']!,
          },
        ),
      );
    });
  }

  @visibleForTesting
  static SentryEvent updateSourcesEvent(UpdateSourceFailures failure) => SentryEvent(
    throwable: failure,
    level: SentryLevel.error,
    contexts: Contexts()..['update_sources'] = failure.context,
    fingerprint: ['self-update download', failure.category.name],
  );

  @visibleForTesting
  static SentryEvent desktopCoreStartupEvent(
    CoreStartupDiagnostic diagnostic, {
    Map<String, String> processTags = const {},
    CoreExecutableObservation? executableTypeAtReport,
    WindowsRecoveryOutcome? recovery,
  }) => SentryEvent(
    message: SentryMessage('Desktop Core startup failed'),
    level: SentryLevel.error,
    fingerprint: ['desktop_core_start', diagnostic.reason.name],
    tags: {
      ...processTags,
      'core.event': 'desktop_core_start',
      'core.reason': diagnostic.reason.name,
      'core.stage': diagnostic.stage.name,
      'core.launcher': diagnostic.owner?.name ?? 'unknown',
      'core.helper_failure': ?diagnostic.helperFailure?.name,
      'core.recovery': ?recovery?.name,
    },
    contexts: Contexts()
      ..['desktop_core_start'] = {
        'elapsed_ms': diagnostic.elapsedMs,
        'lease_acquired': diagnostic.leaseAcquired,
        'ipc_ready_ms': ?diagnostic.ipcReadyMs,
        'lease_acquired_ms': ?diagnostic.leaseAcquiredMs,
        'ipc_peer_seen_ms': ?diagnostic.peerSeenMs,
        'os_error': ?diagnostic.osError,
        'executable_type_at_report': ?executableTypeAtReport?.name,
        'exit_code': ?diagnostic.exitCode,
      },
  );

  /// 设 tag（DD-23）。dsn null 时仅记内存快照（no-op 不发）；启用后同步推 Sentry scope。
  static void setTag(String key, String value) {
    if (_tags[key] == value && !_failedTags.contains(key)) return;
    _tags[key] = value;
    _failedTags.remove(key);
    if (_enabled) {
      _bestEffort(() async {
        try {
          await _runtime.configureScope((scope) => scope.setTag(key, value));
        } catch (_) {
          if (_tags[key] == value) _failedTags.add(key);
        }
      });
    }
  }

  /// bootstrap 阶段 tag（DD-23）。
  static void tagBootstrap({
    String? stage,
    String? envelopeSource,
    String? decryptionFailure,
  }) {
    if (stage != null) setTag(SentryTagKeys.bootstrapStage, stage);
    if (envelopeSource != null) {
      setTag(SentryTagKeys.envelopeSource, envelopeSource);
    }
    if (decryptionFailure != null) {
      setTag(SentryTagKeys.decryptionFailure, decryptionFailure);
    }
  }

  /// endpoint 阶段 tag（DD-23）。
  static void tagEndpoint({String? current, int? raceAttempts}) {
    if (current != null) setTag(SentryTagKeys.endpointCurrent, current);
    if (raceAttempts != null) {
      setTag(SentryTagKeys.endpointRaceAttempts, '$raceAttempts');
    }
  }

  /// 登录态 tag（DD-23 auth.state）。值取 `AuthState.name`（unauthenticated/authenticating/authenticated）。
  static void tagAuthState(String state) {
    if (_tags[SentryTagKeys.authState] != state) _sdkWarnings.clear();
    setTag(SentryTagKeys.authState, state);
  }

  /// 连通性 tag（DD-23 connectivity.online）。W5.4 connectivity provider 接入后由其调用。
  static void tagConnectivity({required bool online}) =>
      setTag(SentryTagKeys.connectivityOnline, online ? 'true' : 'false');

  /// flavor tag（DD-23 flavor.id）。bootstrap step 1 绑定 flavor 后调用。
  static void tagFlavor(String flavorId) =>
      setTag(SentryTagKeys.flavorId, flavorId);

  /// SDK 日志桥接（String 翻译，避免 import SDK LogLevel，第 4 轮 Property 2）。
  /// 已分类的业务拒绝通过 [recordBusinessRejection] 保留上下文。
  /// Budget only repeated, allowlisted warning messages. Recovery stays an info breadcrumb.
  static void captureFromSdk(
    String levelStr,
    String message, {
    bool? proxyActive,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!_enabled) return;
    final round = Zone.current[#xboardApiRecoveryV1];
    final recovery = round is (int, int, List<String>) &&
            message.startsWith('[HttpService] API ')
        ? <String, dynamic>{
            'eligible': round.$1,
            'attempts': round.$2,
            'tried_alternate': round.$2 > 1,
            'failure_labels': round.$3,
            'proxy_policy_active': ?proxyActive,
          }
        : null;
    if (levelStr == 'info' &&
        message == '[HttpService] API recovered: retry succeeded') {
      _bestEffort(
        () => _runtime.configureScope((scope) {
          _bestEffort(
            () => scope.addBreadcrumb(
              Breadcrumb(
                category: 'sdk.http.recovered',
                type: 'http',
                level: SentryLevel.info,
                message: 'API recovered after a retry',
                data: recovery,
              ),
            ),
          );
        }),
      );
      return;
    }
    final level = switch (levelStr) {
      'fatal' => SentryLevel.fatal,
      'error' => SentryLevel.error,
      'warning' => SentryLevel.warning,
      _ => null, // debug / info 不上报
    };
    if (level == null) return;
    if (error != null) {
      _bestEffort(
        () => _runtime.captureException(
          error,
          stackTrace: stackTrace,
          message: message,
          level: level,
        ),
      );
    } else {
      final skipped = level == SentryLevel.warning && stackTrace == null
          ? _sdkWarnings.admit(message)
          : 0;
      if (skipped == null) return;
      _bestEffort(() => _runtime.captureMessage(
        message, level, skipped: skipped, recovery: recovery,
      ));
    }
  }

  /// Only the SDK's structured, reviewed business classification enters here.
  /// Does not change beforeSend, backend settings, or exception capture policy.
  static void recordBusinessRejection({
    required String category,
    required String method,
    required String path,
    required int statusCode,
    required String message,
    required Map<String, dynamic> response,
  }) {
    if (!_enabled) return;
    _bestEffort(
      () => _runtime.configureScope((scope) {
        _bestEffort(
          () => scope.addBreadcrumb(
            Breadcrumb(
              category: 'sdk.http.business_rejection',
              type: 'http',
              level: SentryLevel.info,
              message: message,
              data: {
                'reason': category,
                'method': method,
                'path': path,
                'status_code': statusCode,
                'response': response,
              },
            ),
          ),
        );
      }),
    );
  }

  static void _bestEffort(Future<void> Function() operation) {
    try {
      unawaited(
        operation().then<void>(
          (_) {},
          // Reporting its own delivery error can cause an endless capture loop.
          onError: (Object _, StackTrace _) {},
        ),
      );
    } catch (_) {
      // A synchronous SDK boundary failure must not affect application logic.
    }
  }

  /// Apply the saved preference. Native platforms require a fresh process;
  /// SDK shutdown cannot prove that every native crash handler was removed.
  static Future<void> setUserOptOut(bool optedOut) {
    if (_restartRequired) return Future.error(const SentryRestartRequiredException());
    if (optedOut ||
        (preferenceChangesRequireRestart && _userOptedOut != optedOut)) {
      RuntimeEvidence.stop();
      _enabled = false;
    }
    return _serialize(() async {
      if (_restartRequired) throw const SentryRestartRequiredException();
      final changed = _userOptedOut != optedOut;
      _userOptedOut = optedOut;
      if (changed && preferenceChangesRequireRestart) {
        _restartRequired = true;
        await _stop();
        throw const SentryRestartRequiredException();
      }
      if (optedOut) {
        await _stop();
      } else {
        await _start();
      }
    });
  }

  @visibleForTesting
  static void setRuntimeForTest(SentryBootstrapRuntime runtime, {Duration Function()? warningClock}) {
    assert(!_initialized);
    _runtime = runtime;
    _sdkWarnings = SdkWarningBudget(warningClock ?? () => _clock.elapsed);
  }

  /// 测试重置。
  static void resetForTest() {
    RuntimeEvidence.stop();
    _diagnosticGeneration++;
    _officialReports.clear();
    _sdkWarnings = SdkWarningBudget(() => _clock.elapsed);
    _sample?.cancel();
    _sample = null;
    _consideredLaunch = false;
    if (_wrapper != null && identical(FlutterError.onError, _wrapper)) {
      FlutterError.onError = _chainedHandler;
    }
    _configuration = null;
    _enabled = false;
    _initialized = false;
    _restartRequired = false;
    _userOptedOut = false;
    _runtime = const _SdkRuntime();
    _coreStartupBudget = _newCoreStartupBudget();
    DesktopStartupObservers.report = null;
    _pending = Future.value();
    _applicationStartup = null;
    _initialPreferenceRead = null;
    _wrapper = null;
    _chainedHandler = null;
    _sdkHandler = null;
    _tags.clear();
    _failedTags.clear();
  }
}
