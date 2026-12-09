import 'dart:async';
import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/xboard_module.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart' show subscriptionFirstFrameProvider;
import 'package:fl_clash/xboard/widgets/xb_startup_screen.dart';
import 'package:fl_clash/providers/config.dart' show appSettingProvider;
import 'package:fl_clash/xboard/storage/legacy_brand_migration.dart';
import 'package:fl_clash/pages/error.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/rust_api.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:rust_api/window.dart' show desktopWindow;

import 'application.dart';
import 'bootstrap.dart';
import 'common/app_data.dart';
import 'common/common.dart';
import 'common/preferences_store.dart';
import 'common/window.dart';

void main() => startClient(initializeRust: RustLib.init);

@visibleForTesting
void startClient({required Future<void> Function() initializeRust}) {
  runZonedGuarded(
    () async {
      WidgetsFlutterBinding.ensureInitialized();
      FlutterError.onError = (details) {
        Future.microtask(() {
          commonPrint.log(
            'exception: ${details.exception} stack: ${details.stack}',
            logLevel: LogLevel.warning,
          );
        });
      };
      var initializing = true;
      var exitRequested = false;
      try {
        final xboardConfig = XboardConfig.fromEnvironment();
        final appFrame = Completer<void>();
        late final Future<void> rustReady = initializeRust();
        Future<void>? windowBinding;
        Future<void> bindStartupWindow() {
          return windowBinding ??= rustReady
              .then((_) => desktopWindow.ensureInitialized())
              .catchError((Object error, StackTrace stack) {
                windowBinding = null;
                Error.throwWithStackTrace(error, stack);
              });
        }
        ProviderContainer? prepared;
        if (xboardConfig.formA) {
          runApp(XbStartupScreen(
            name: xboardConfig.appName,
            activate: system.isDesktop ? () => _revealSlowStartup(
              () => initializing && !exitRequested, bindStartupWindow, activate: true,
            ) : null,
            onExit: () {
              if (!initializing || exitRequested) return;
              exitRequested = true;
              unawaited(_exitAfterInitFailure());
            },
            revealIfNeeded: () => _revealSlowStartup(() =>
                initializing && !exitRequested && prepared?.read(appSettingProvider).silentLaunch != true, bindStartupWindow),
          ));
          if (system.isDesktop) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              // Subscribe to activate/quit without waiting for the data lock.
              // The reveal timer retries a failed binding.
              if (initializing && !exitRequested) bindStartupWindow().ignore();
            });
          }
        }
        if (system.isDesktop && !await singleInstanceLock.acquire()) exit(0);
        if (Platform.isWindows || Platform.isLinux) {
          SharedPreferencesStorePlatform.instance = AtomicFilePreferencesStore(
            appPath.sharedPreferencesPath,
          );
        }
        await XboardModule.initializeMonitoringEarly(config: xboardConfig);
        if (exitRequested) return;
        await migrateOwnedDesktopPreference();
        if (exitRequested) return;
        await rustReady;
        final version = await system.init();
        final container = await bootstrap.init(version);
        if (exitRequested) return;
        prepared = container;
        if (xboardConfig.formA) {
          container.read(subscriptionFirstFrameProvider.notifier).waitForApplication(
            appFrame.future.then((_) => WidgetsBinding.instance.waitUntilFirstFrameRasterized),
          );
        }
        await FlClashHttpOverrides.trustCoreRoots();
        HttpOverrides.global = FlClashHttpOverrides(container);
        request.attach(container.read);
        try {
          await XboardModule.bootstrap(container, config: xboardConfig);
        } catch (error, stackTrace) {
          XboardModule.captureStartupFailure('main Xboard bootstrap', error, stackTrace);
        }
        if (exitRequested) return;
        if (xboardConfig.formA) {
          unawaited(appFrame.future.then<void>((_) { initializing = false; }));
        }
        runApp(
          UncontrolledProviderScope(
            container: container,
            child: xboardConfig.formA
                ? XbApplicationFrame(ready: appFrame, child: const Application())
                : const Application(),
          ),
        );
        unawaited(XboardModule.bootstrapAsync(container));
      } catch (e, s) {
        initializing = false;
        if (exitRequested) return;
        XboardModule.captureStartupFailure('main initialization', e, s);
        runApp(initFailureApp(e, s));
        unawaited(window?.showInitFailure(onExit: _exitAfterInitFailure));
      }
    },
    (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    },
  );
}

@visibleForTesting
Widget initFailureApp(Object error, StackTrace stack) {
  commonPrint.log('Startup failed: $error\n$stack', logLevel: LogLevel.error);
  return InitErrorApp(
    error: error,
    stack: stack,
    onClearData: clearAppData,
    onExit: _exitAfterInitFailure,
  );
}

Future<void> _exitAfterInitFailure() async {
  await system.exit();
  window?.forceExit();
}

Future<bool> _revealSlowStartup(bool Function() stillWaiting, Future<void> Function() bindWindow, {bool activate = false}) async {
  if (window == null || !stillWaiting()) return true;
  try {
    const probeBudget = Duration(seconds: 2);
    // A lost readiness reply must not prevent the first actual show request.
    await bindWindow().timeout(probeBudget, onTimeout: () {});
    if (!stillWaiting()) return true;
    if (!activate && await desktopWindow.isVisible().timeout(probeBudget, onTimeout: () => false)) return true;
    if (!stillWaiting()) return true;
    await window?.show();
    return !stillWaiting() || await desktopWindow.isVisible().timeout(probeBudget, onTimeout: () => false);
  } catch (error) {
    commonPrint.log('Startup window not ready: ${error.runtimeType}', logLevel: LogLevel.debug);
    return !stillWaiting();
  }
}
