import 'dart:async';
import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/pages/error.dart';
import 'package:fl_clash/providers/config.dart' show appSettingProvider;
import 'package:fl_clash/xboard/config/xboard_config.dart';
import 'package:fl_clash/xboard/providers/xboard_providers.dart'
    show subscriptionFirstFrameProvider;
import 'package:fl_clash/xboard/sdk/secure_storage_token_storage.dart';
import 'package:fl_clash/xboard/shell/adapters/xb_ui_compatibility.dart' show xbPrismSurfaceTheme;
import 'package:fl_clash/xboard/startup/windows_data_activation.dart';
import 'package:fl_clash/xboard/startup/xb_launch_session.dart';
import 'package:fl_clash/xboard/storage/brand_paths.dart' show isolatedDesktopBrand;
import 'package:fl_clash/xboard/storage/committed_preferences_store.dart';
import 'package:fl_clash/xboard/storage/legacy_brand_migration.dart';
import 'package:fl_clash/xboard/xboard_module.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/rust_api.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'application.dart';
import 'bootstrap.dart' show Bootstrap, xbDataDirectoryLock;
import 'common/app_data.dart';
import 'common/common.dart';
import 'common/window.dart';

void main() => startClient(initializeRust: RustLib.init);

@visibleForTesting
void startClient({
  required Future<void> Function() initializeRust,
  ({int version, Bootstrap bootstrap})? runtime,
}) {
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
      final bootstrap = runtime?.bootstrap ?? Bootstrap();
      final launch = XbLaunchSession(
        initializeRust: initializeRust,
        onExit: _exitAfterInitFailure,
      );
      try {
        final xboardConfig = XboardConfig.fromEnvironment();
        if (xboardConfig.formA) {
          launch.showPlaceholder(
            xboardConfig.appName,
            onActivate: bootstrap.requestWindowOnAttach,
          );
        }

        // Both UI modes share the same data and runtime initialization.
        if (system.isDesktop) {
          final acquired = Platform.isWindows && xboardConfig.formA
              ? await claimWindowsDataDirectory(xbDataDirectoryLock, launch)
              : Platform.isLinux && xboardConfig.formA
              ? await claimLinuxDataDirectory(xbDataDirectoryLock, launch)
              : await xbDataDirectoryLock.acquire();
          if (!acquired) exit(0);
        }
        if (launch.exitRequested) return;
        if (Platform.isWindows || Platform.isLinux) {
          SharedPreferencesStorePlatform.instance = CommittedPreferencesStore(
            appPath.sharedPreferencesPath,
          );
        }
        await XboardModule.initializeMonitoringEarly(config: xboardConfig);
        if (launch.exitRequested) return;
        await migrateOwnedDesktopPreference();
        if (launch.exitRequested) return;

        await launch.waitForRust();
        if (launch.exitRequested) return;
        final version = runtime?.version ?? await system.init();
        if (launch.exitRequested) return;
        final container = await bootstrap.init(
          version,
          onSilentLaunchKnown: xboardConfig.formA
              ? launch.setSilentLaunch
              : null,
        );
        if (launch.exitRequested) return;
        if (xboardConfig.formA) {
          final firstFrame = launch.prepareHandoff(
            isSilent: () => container.read(appSettingProvider).silentLaunch,
          );
          container
              .read(subscriptionFirstFrameProvider.notifier)
              .waitForApplication(firstFrame);
        }

        await FlClashHttpOverrides.trustCoreRoots();
        if (launch.exitRequested) return;
        HttpOverrides.global = FlClashHttpOverrides(container);
        request.attach(container.read);
        try {
          await XboardModule.bootstrap(container, config: xboardConfig);
        } catch (error, stackTrace) {
          XboardModule.captureStartupFailure(
            'main Xboard bootstrap',
            error,
            stackTrace,
          );
        }
        if (launch.exitRequested) return;
        runApp(
          UncontrolledProviderScope(
            container: container,
            child: launch.handoff(const Application()),
          ),
        );
        unawaited(XboardModule.bootstrapAsync(container));
      } catch (e, s) {
        if (launch.exitRequested) return;
        XboardModule.captureStartupFailure('main initialization', e, s);
        launch.showFailure(initFailureApp(e, s, onExit: launch.exit));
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
Widget initFailureApp(
  Object error,
  StackTrace stack, {
  Future<void> Function() onExit = _exitAfterInitFailure,
  bool? isAndroid,
}) {
  commonPrint.log('Startup failed: $error\n$stack', logLevel: LogLevel.error);
  return InitErrorApp(
    lightThemeBuilder: XboardConfig.brandShellEnabled ? xbPrismSurfaceTheme : null,
    error: error,
    stack: stack,
    onClearData: () async {
      if (system.isDesktop && !xbDataDirectoryLock.isHeld) {
        throw StateError('Data directory lock unavailable');
      }
      if (isAndroid ?? Platform.isAndroid) {
        await SecureStorageTokenStorage.resetForAndroidStartupRecovery(
          namespace: XboardConfig.fromEnvironment().flavorId,
        );
      } else if (Platform.isWindows || Platform.isLinux) {
        final store = SharedPreferencesStorePlatform.instance;
        if (store is CommittedPreferencesStore) {
          await store.resetForStartupRecovery();
        }
      } else if (Platform.isMacOS && isolatedDesktopBrand) {
        await blockLegacyImportForMacReset(await appPath.homeDirPath);
      }
      await clearAppData();
    },
    onExit: onExit,
  );
}

Future<void> _exitAfterInitFailure() async {
  await system.exit();
  window?.forceExit();
}
