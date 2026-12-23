import 'dart:ffi' show Abi;
import 'dart:io' show Platform;

import 'package:fl_clash/enum/enum.dart' show CoreStatus;
import 'package:fl_clash/providers/app.dart' show coreStatusProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/subscription_sync_status.dart';
import '../../providers/update_diagnostic.dart';
import '../../providers/xboard_connectivity_provider.dart';
import '../../providers/xboard_providers.dart';
import '../../services/xb_apk_downloader.dart';
import '../../services/xboard_subscription_service.dart';
import '../../util/app_version.dart';
import 'xb_takeover_adapter.dart';

String _time(DateTime value) {
  final local = value.toUtc().add(const Duration(hours: 8));
  return '${local.toString().substring(0, 19)} CST';
}

/// Snapshot only public build metadata and fixed labels. Do not query APIs,
/// inspect OS settings, or interpolate free-form error/connection data.
String xbSupportDiagnostic(WidgetRef ref) {
  const build = int.fromEnvironment('XB_BUILD_NUMBER');
  final core = switch (ref.read(coreStatusProvider)) {
    CoreStatus.connected => '已连接',
    CoreStatus.connecting => '连接中',
    CoreStatus.disconnected => '未连接',
  };
  final queue = ref.read(xbProxyQueueProvider);
  final proxy = switch (queue?.result.value) {
    null => '未确认',
    SystemProxyResult.applying => '处理中',
    SystemProxyResult.enabled => '设置成功',
    SystemProxyResult.disabled => '关闭成功',
    SystemProxyResult.enableFailed => '设置未完成',
    SystemProxyResult.disableFailed => '关闭未完成',
  };
  final readPhase = ref.read(nodeReadPhaseProvider);
  final sync = ref.read(nodeReadPhaseProvider.notifier);
  final phase = switch (readPhase) {
    NodeReadPhase.idle => switch (sync.outcome) {
      XbSyncOutcome.ok => '同步成功',
      XbSyncOutcome.confirmationPending => '等待确认',
      XbSyncOutcome.noSubscription ||
      XbSyncOutcome.subscriptionExpired ||
      XbSyncOutcome.trafficExhausted => '暂无可用订阅',
      _ => '空闲',
    },
    NodeReadPhase.loading => '同步中',
    NodeReadPhase.applying => '正在应用线路配置',
    NodeReadPhase.failed => '同步失败',
    NodeReadPhase.storageFull => '本机存储空间不足',
    NodeReadPhase.refreshQueued => '等待刷新',
    NodeReadPhase.waitingForCore => '等待内核',
    NodeReadPhase.coreUnavailable => '内核暂不可用',
  };
  final changed = sync.changedAt;
  String updateLabel(DownloadResult? result) => switch (result) {
    null => '暂无记录',
    DownloadResult.success => '已交给安装程序',
    DownloadResult.networkError => '网络异常',
    DownloadResult.httpError => '服务器错误',
    DownloadResult.invalidResponse => '安装包响应异常',
    DownloadResult.mixedSourceError => '多类下载错误',
    DownloadResult.unexpectedError => '处理异常',
    DownloadResult.storageError => '保存失败',
    DownloadResult.installerDenied => '安装权限不足',
    DownloadResult.installerInUse => '安装包被占用',
    DownloadResult.installerMissing => '安装包缺失',
    DownloadResult.installerCancelled => '取消安装',
    DownloadResult.busy => '安装中',
    DownloadResult.installFailed => '启动安装失败',
  };
  final offline = ref.read(interfaceUnavailableProvider);
  final panel = ref.read(injectedRaceControllerProvider)?.panelCheck.value;
  final update = updateLabel(ref.read(updateDiagnosticProvider));
  final failures = <(DateTime, String)>[
    if (queue?.lastFailure case final failure?)
      (
        failure.at,
        failure.result == SystemProxyResult.enableFailed
            ? '系统代理设置未完成'
            : '系统代理关闭未完成',
      ),
    if (sync.lastFailure case final failure?)
      (
        failure.at,
        switch (failure.phase) {
          NodeReadPhase.storageFull => '本机存储空间不足',
          NodeReadPhase.failed => '订阅同步失败',
          _ => '订阅校验时内核暂不可用',
        },
      ),
    if (ref.read(updateDiagnosticProvider.notifier).lastFailure
        case final failure?)
      (failure.at, '更新：${updateLabel(failure.result)}'),
    if (panel != null && !panel.reachable && !offline)
      (panel.at, '面板公共配置探测未通过'),
  ]..sort((a, b) => b.$1.compareTo(a.$1));
  return [
    '生成时间：${_time(DateTime.now())}',
    '客户端：${myClientVersionLabel()}${build > 0 ? ' (build $build)' : ''}',
    '平台：${Platform.operatingSystem} / ${Abi.current().toString().split('_').last}',
    '网络接口：${offline ? '未检测到连接' : '未报告断开'}',
    if (panel != null && !offline)
      '上次面板探测：${panel.reachable ? '公共配置可达' : '未通过'}（${_time(panel.at)}）',
    '内核通信：$core',
    if (queue != null) '系统代理操作：$proxy',
    '订阅同步：$phase',
    if (changed != null) '状态时间：${_time(changed)}',
    '最近应用内更新：$update',
    if (failures.isNotEmpty)
      '最近记录的异常：${failures.first.$2}（${_time(failures.first.$1)}）',
  ].join('\n');
}
