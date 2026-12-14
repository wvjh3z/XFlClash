/// 安装包下载 + 安装服务（self-update tier-2，跨平台）。
///
/// **支持平台**：Android（APK + 系统安装器）/ Windows（Inno Setup .exe 安装器）/
/// Linux（AppImage 自替换重启）。macOS 不走本服务（由调用方回退浏览器下载）。
///
/// **流程**：
/// 1. 逐源下载到临时目录（带进度回调）
/// 2. 按平台「应用」更新：
///    - Android：platform channel 调起系统安装器
///    - Windows：`Process.start` 拉起 .exe 安装器（安装器按品牌进程名处理旧进程），由安装器接管旧进程
///    - Linux：原子替换 AppImage，安排旧进程正常退出后启动新版
/// 3. 失败返回对应 [DownloadResult]，由界面显示重试或手动安装提示。
library;

import 'dart:io';
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'dart:ui' show AppLifecycleState;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../models/update_source_failures.dart';
import '../util/unix_update_abi.dart';
import 'sentry_bootstrap.dart';
import 'xb_appimage_install.dart';
import 'xb_update_lease.dart';
import 'xb_update_package.dart';
import 'xb_update_source_download.dart';
import '../storage/brand_paths.dart';
import 'xboard_release_dio.dart';

/// 下载进度回调。
typedef DownloadProgress = void Function(int received, int total);

/// 下载结果。
enum DownloadResult {
  success, networkError, httpError, invalidResponse, mixedSourceError, unexpectedError,
  storageError, installFailed, busy,
  installerDenied, installerInUse, installerMissing, installerCancelled,
}

@visibleForTesting
DownloadResult windowsInstallerFailure(Object error) => switch (error) {
  ProcessException(errorCode: 5 || 740) => DownloadResult.installerDenied,
  ProcessException(errorCode: 32 || 33) => DownloadResult.installerInUse,
  ProcessException(errorCode: 2 || 3) => DownloadResult.installerMissing,
  ProcessException(errorCode: 1223) => DownloadResult.installerCancelled,
  _ => DownloadResult.installFailed,
};

class XbApkDownloader {
  XbApkDownloader._();

  static final _gate = XbUpdateGate();

  static const _channel = MethodChannel('com.follow.clash/apk_installer');

  /// 当前平台是否支持应用内下载安装（Android/Windows/Linux）。macOS/其它 → false（调用方走浏览器）。
  static bool get isInAppInstallSupported =>
      Platform.isAndroid || Platform.isWindows || Platform.isLinux;

  /// 下载 → 安装。
  ///
  /// [urls] — 调用方已按地区优先、组内随机并去重的本轮固定列表；逐源失败切换，不在下载器内重排。
  /// [onProgress] — 进度回调（received, total bytes）。
  /// [cancelToken] — 取消令牌。
  ///
  /// Windows 成功后保留客户端，由安装器接管；Linux 成功后调用方应正常退出。
  static Future<DownloadResult> downloadAndInstall({
    required List<String> urls,
    required DownloadProgress onProgress,
    CancelToken? cancelToken,
    Future<void> Function()? requestLinuxExit,
  }) async {
    final lease = _gate.acquire();
    if (lease == null) return DownloadResult.busy;
    var heldByInstaller = false;
    try {
      return await _downloadAndInstall(
        urls: urls,
        onProgress: onProgress,
        cancelToken: cancelToken,
        requestLinuxExit: requestLinuxExit,
        onWindowsStarted: (process) {
          heldByInstaller = true;
          unawaited(
            xbWaitForInstaller(process, lease).catchError((Object _) {}),
          );
        },
      );
    } on FileSystemException catch (error, stack) {
      if (cancelToken?.isCancelled == true) return DownloadResult.networkError;
      SentryBootstrap.captureException(
        error,
        stackTrace: stack,
        where: 'self-update storage',
      );
      return DownloadResult.storageError;
    } catch (error, stack) {
      SentryBootstrap.captureException(
        error,
        stackTrace: stack,
        where: 'self-update preparation',
      );
      return DownloadResult.installFailed;
    } finally {
      if (!heldByInstaller) lease.release();
    }
  }

  static Future<DownloadResult> _downloadAndInstall({
    required List<String> urls,
    required DownloadProgress onProgress,
    required void Function(Process) onWindowsStarted,
    CancelToken? cancelToken,
    Future<void> Function()? requestLinuxExit,
  }) async {
    if (urls.isEmpty) return DownloadResult.networkError;
    if (!isInAppInstallSupported) return DownloadResult.installFailed;

    // 确定保存目录 + 文件名（按平台扩展名）。
    final Directory baseDir;
    if (Platform.isAndroid) {
      final cacheDir = await getExternalCacheDirectories();
      baseDir = cacheDir?.firstOrNull ?? await getTemporaryDirectory();
    } else {
      baseDir = await brandTemporaryDirectory();
    }
    final updateDir = Directory('${baseDir.path}/update');
    if (!updateDir.existsSync()) updateDir.createSync(recursive: true);
    // Never delete an executable an earlier installer may still be reading.
    final taskDirectory = await updateDir.createTemp('task-');
    final filePath = '${taskDirectory.path}/${_updateFileName()}';
    final target = Platform.isAndroid ? UpdatePackage.apk
        : Platform.isWindows ? UpdatePackage.windowsSetup
        : await unixUpdateAbi() == 'arm64' ? UpdatePackage.appImageArm64 : UpdatePackage.appImageX64;
    var handedOff = false;
    try {
      // 与 Bootstrap/加密订阅共用工厂，继承全局代理路由与证书/UA 策略。
      // connectTimeout 5s 快速切换死源；大文件 receiveTimeout 放宽至5分钟。
      final dio = buildReleasedIsolatedDio(timeout: const Duration(seconds: 5))
        ..options.receiveTimeout = const Duration(minutes: 5);

      bool downloaded = false;
      var network = 0;
      var invalidResponse = 0;
      final statuses = <int, int>{};
      try {
        bool foreground() {
          final state = SchedulerBinding.instance.lifecycleState;
          return state == null || state == AppLifecycleState.resumed;
        }
        for (final (index, url) in urls.indexed) {
          if (cancelToken?.isCancelled ?? false) return DownloadResult.networkError;
          if (index > 0 && !foreground()) return DownloadResult.networkError;
          try {
            if (index > 0) onProgress(0, -1);
            await xbDownloadUpdateSource(
              dio, url, File(filePath), onProgress: onProgress,
              canRecover: foreground, cancelToken: cancelToken,
            );
            if (await matchesUpdatePackage(File(filePath), target)) {
              downloaded = true;
              break;
            }
            invalidResponse++;
          } on DioException catch (e, stack) {
            if (CancelToken.isCancel(e) || cancelToken?.isCancelled == true) {
              return DownloadResult.networkError;
            }
            // Dio wraps local stream write failures. Switching mirrors cannot
            // repair a full disk or missing filesystem permissions.
            if (e.error case final FileSystemException failure) {
              Error.throwWithStackTrace(failure, stack);
            }
            final status = e.response?.statusCode;
            if (status != null && (status < 200 || status >= 300)) {
              statuses[status] = (statuses[status] ?? 0) + 1;
            } else if (e.error is FormatException || e.type == DioExceptionType.badResponse) {
              invalidResponse++;
            } else if (isUpdateTransportFailure(e)) {
              network++;
            } else {
              // Dio can wrap errors from its stream callbacks without
              // forwarding the original throw site to DioException.
              final cause = e.error ?? e;
              SentryBootstrap.captureException(
                cause,
                stackTrace: cause is Error ? cause.stackTrace ?? e.stackTrace : e.stackTrace,
                where: 'self-update unexpected',
              );
              return DownloadResult.unexpectedError;
            }
          }
          final partial = File(filePath);
          if (partial.existsSync()) partial.deleteSync();
        }
      } finally {
        dio.close(force: true);
      }

      if (!downloaded) {
        if (cancelToken?.isCancelled == true) return DownloadResult.networkError;
        final failure = UpdateSourceFailures(
          network: network, invalidResponse: invalidResponse, statuses: statuses,
        );
        SentryBootstrap.captureException(failure, where: 'self-update download');
        return switch (failure.category) {
          UpdateFailureKind.http => DownloadResult.httpError,
          UpdateFailureKind.invalidResponse => DownloadResult.invalidResponse,
          UpdateFailureKind.network => DownloadResult.networkError,
          UpdateFailureKind.mixed => DownloadResult.mixedSourceError,
        };
      }

      if (cancelToken?.isCancelled ?? false) return DownloadResult.networkError;
      final DownloadResult result;
      if (Platform.isAndroid) {
        result = await _installAndroid(filePath);
      } else if (Platform.isWindows) {
        result = await _installWindows(filePath, onWindowsStarted);
      } else if (Platform.isLinux && requestLinuxExit != null) {
        result = await _installLinux(filePath, requestLinuxExit);
      } else {
        result = DownloadResult.installFailed;
      }
      handedOff = result == DownloadResult.success;
      return result;
    } finally {
      if (!handedOff && await taskDirectory.exists()) {
        try {
          await taskDirectory.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  /// 临时文件名（按平台扩展名）。
  static String _updateFileName() {
    if (Platform.isWindows) return 'update.exe';
    if (Platform.isLinux) return 'update.AppImage';
    return 'update.apk';
  }

  /// Android：调 platform channel 触发系统安装器。
  static Future<DownloadResult> _installAndroid(String filePath) async {
    try {
      await _channel.invokeMethod('installApk', {'path': filePath});
      return DownloadResult.success;
    } on PlatformException catch (e, s) {
      debugPrint('[XbApkDownloader] install failed: ${e.message}');
      SentryBootstrap.captureException(
        e,
        stackTrace: s,
        where: 'self-update install (android)',
      );
      return DownloadResult.installFailed;
    }
  }

  /// Windows：拉起品牌 Inno Setup 安装器，由其按品牌进程名停止旧进程。
  /// 保留安装器进程句柄直到退出，防止重复启动；客户端由安装器准备安装时接管。
  static Future<DownloadResult> _installWindows(
    String filePath,
    void Function(Process) started,
  ) async {
    try {
      final process = await Process.start(
        filePath,
        const [], // 交互式安装（与 FlClash 安装器一致，用户可见进度/确认）。
        mode: ProcessStartMode.normal,
      );
      started(process);
      return DownloadResult.success;
    } catch (e, s) {
      final result = windowsInstallerFailure(e);
      if (result == DownloadResult.installerCancelled) return result;
      debugPrint('[XbApkDownloader] windows installer launch failed: $e');
      SentryBootstrap.captureException(
        e,
        stackTrace: s,
        where: 'self-update install (windows)',
      );
      return result;
    }
  }

  /// Linux（AppImage）：用新 AppImage 覆盖当前运行的 `$APPIMAGE` 文件 → chmod +x → 拉起新进程。
  /// 仅在以 AppImage 形式运行时可行（环境变量 `APPIMAGE` 存在）；否则返回 installFailed（走浏览器）。
  static Future<DownloadResult> _installLinux(
    String downloadedPath,
    Future<void> Function() requestExit,
  ) async {
    final appImagePath = Platform.environment['APPIMAGE'];
    if (appImagePath == null || appImagePath.isEmpty) {
      return DownloadResult.installFailed;
    }
    try {
      await xbInstallAppImage(
        downloadedPath: downloadedPath,
        appImagePath: appImagePath,
        requestExit: requestExit,
      );
      return DownloadResult.success;
    } catch (error, stack) {
      SentryBootstrap.captureException(
        error,
        stackTrace: stack,
        where: 'self-update install (linux)',
      );
      return DownloadResult.installFailed;
    }
  }
}
