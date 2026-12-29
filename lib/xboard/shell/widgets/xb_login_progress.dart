import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../../ui/icons/icons.dart' show AppGlyphs, Glyph, GlyphIcon;

import '../../providers/auth_state_provider.dart';
import '../../providers/subscription_expiry.dart';
import '../../providers/subscription_sync_status.dart';
import '../../providers/user_profile_provider.dart';
import '../../providers/xboard_connectivity_provider.dart';
import '../../providers/xboard_providers.dart';
import '../../services/xboard_subscription_service.dart';
import '../../widgets/xb_announcement.dart' show XbNoticeVisibility;
import '../../widgets/xb_components.dart' show XbSpinner;
import '../../widgets/xb_feedback.dart' show xbToast;
import '../../widgets/xb_theme.dart';
import '../../widgets/xb_ui_kit.dart'
    show XbGradientAction, XbIconBadge, XbSecondaryAction;
import '../adapters/xb_core_startup_recovery.dart';
import '../adapters/xb_nodes_adapter.dart';

enum _Step { waiting, busy, done, failed }

const _configurationRecoveryFailed = '恢复未完成，请检查线路配置和连接状态';
const _missingCore = '未找到代理内核文件，请检查安全软件隔离区或重新安装客户端。';

typedef _ProgressDetail = ({
  String lineStatus,
  _Step package,
  XbLoginCorePhase core,
  _Step line,
  String message,
  Glyph glyph,
});

/// One session owns the overlay and all three tab presentations.
class XbLoginProgress extends InheritedWidget {
  const XbLoginProgress._({
    required this.info,
    required bool overlayVisible,
    required int? readyRevision,
    required _ProgressDetail? detail,
    required super.child,
  }) : _overlayVisible = overlayVisible,
       _detail = detail,
       _readyRevision = readyRevision;

  final LoginLineInfo? info;
  final bool _overlayVisible;
  final int? _readyRevision;
  final _ProgressDetail? _detail;

  // Read at dispatch time: both pop handlers receive the same blocked pop.
  static bool handlesBack(BuildContext context) =>
      context.getInheritedWidgetOfExactType<XbLoginProgress>()?._overlayVisible ??
      false;

  static int? readyRevisionOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<XbLoginProgress>()
      ?._readyRevision;

  static LoginLineInfo? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<XbLoginProgress>()?.info;

  static LoginLineInfo? foldedOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<XbLoginProgress>();
    return scope?._detail == null ? null : scope?.info;
  }

  static Widget? nodesPanel(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<XbLoginProgress>();
    final data = scope?._detail;
    if (data == null) return null;
    return _ProgressPanel(info: scope!.info!, detail: data);
  }

  @override
  bool updateShouldNotify(XbLoginProgress oldWidget) =>
      oldWidget.info != info ||
      oldWidget._overlayVisible != _overlayVisible ||
      oldWidget._detail != _detail ||
      oldWidget._readyRevision != _readyRevision;
}

typedef LoginLineInfo = ({
  String title,
  String detail,
  bool busy,
  VoidCallback? retry,
});

/// Only a committed interactive session starts progress. Switching accounts can
/// pass through guest cleanup before the new session becomes authenticated.
class XbLoginProgressHost extends ConsumerStatefulWidget {
  const XbLoginProgressHost({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<XbLoginProgressHost> createState() => _LoginProgressHostState();
}

class _LoginProgressHostState extends ConsumerState<XbLoginProgressHost> {
  VoidCallback? _stopCoreRecovery;
  int? _session;
  Timer? _delay, _slowTimer, _waitTimer;
  Timer? _readyTimer;
  int? _readyRevision;
  int? _readyProfileId;
  bool _folded = false, _delayed = false, _slow = false, _overdue = false;
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
    _stopCoreRecovery = listenForWindowsCoreRecovery(ref, () {
      if (!mounted) return;
      xbToast(context, ref.read(subscriptionCoreDisconnectedProvider)
          ? '代理内核未连接，请前往节点页手动重启内核'
          : _configurationRecoveryFailed);
    }, onMissing: () {
      if (mounted) xbToast(context, _missingCore);
    });
    ref.listenManual(authStateProvider, (_, next) {
      _reset();
      final revision = ref
          .read(authStateProvider.notifier)
          .interactiveSessionRevision;
      if (next == AuthState.authenticated && revision != null) {
        _session = revision;
        // Avoid flashing the overlay for an already usable local profile.
        _delay = Timer(const Duration(milliseconds: 350), () {
          setState(() => _delayed = true);
        });
        _startWait();
      }
      setState(() {});
    });
    ref.listenManual(nodeReadPhaseProvider, (previous, phase) {
      // Waiting for Core must not consume the next download or validation's
      // slow-network and retry windows.
      if (_session != null &&
          (phase == NodeReadPhase.coreUnavailable ||
              (phase == NodeReadPhase.loading && previous == NodeReadPhase.waitingForCore) ||
              (phase == NodeReadPhase.idle && previous == NodeReadPhase.applying))) {
        _startWait();
      }
    });
  }

  void _startWait() {
    _slow = _overdue = false;
    _slowTimer?.cancel();
    _waitTimer?.cancel();
    _slowTimer = Timer(
      const Duration(seconds: 6),
      () => setState(() => _slow = true),
    );
    _waitTimer = Timer(
      const Duration(seconds: 20),
      () => setState(() => _overdue = true),
    );
  }

  void _reset() {
    _delay?.cancel();
    _slowTimer?.cancel();
    _waitTimer?.cancel();
    _readyTimer?.cancel();
    _readyRevision = null;
    _readyProfileId = null;
    _session = null;
    _folded = _delayed = _retrying = false;
  }

  @override
  void dispose() {
    _stopCoreRecovery?.call();
    _reset();
    super.dispose();
  }

  bool _current(int revision) =>
      mounted &&
      _session == revision &&
      ref.read(authStateProvider) == AuthState.authenticated &&
      ref.read(authStateProvider.notifier).sessionRevision == revision;

  void _ready(int revision) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_current(revision) ||
          !ref.read(authStateProvider.notifier).isSessionCurrent(revision) ||
          ref.read(loginProfileKindProvider) != LoginProfileKind.subscription) {
        return;
      }
      final notify = _delayed && ModalRoute.of(context)?.isCurrent != false;
      setState(() {
        _reset();
        if (!notify) return;
        _readyRevision = revision;
        _readyProfileId = ref.read(loginSelectionProvider);
        _readyTimer = Timer(const Duration(seconds: 2), () {
          if (mounted && _readyRevision == revision) {
            setState(() => _readyRevision = null);
          }
        });
      });
    });
  }

  bool _canRetry(NodeReadPhase phase) =>
      !_retrying &&
      switch (phase) {
        NodeReadPhase.failed || NodeReadPhase.storageFull => true,
        NodeReadPhase.idle || NodeReadPhase.coreUnavailable => _overdue,
        _ => false,
      };

  Future<void> _retry(int revision) async {
    if (!_current(revision) || ref.read(interfaceUnavailableProvider)) {
      return;
    }
    final phase = ref.read(nodeReadPhaseProvider);
    if (!_canRetry(phase) || ref.read(xbCoreRefreshBlockedProvider)) {
      return;
    }
    try {
      final sync = ref.read(subscriptionServiceProvider);
      if (sync.isSyncing) return;
      setState(() {
        _retrying = true;
        _startWait();
      });
      // The service owns progress, completion, retries and session checks.
      await sync.sync(force: true);
    } catch (_) {
      if (_current(revision)) {
        ref.read(nodeReadPhaseProvider.notifier).set(NodeReadPhase.failed);
      }
    } finally {
      if (_current(revision)) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final revision = _session;
    final visible = ModalRoute.isCurrentOf(context) != false;
    LoginLineInfo? info;
    var package = _Step.busy;
    var core = XbLoginCorePhase.starting;
    var show = false;
    var holdNotices = false;
    var lineStatus = '';
    var message = '';
    var line = _Step.waiting;
    var glyph = AppGlyphs.connections;
    if (revision != null && _current(revision)) {
      final phase = ref.watch(nodeReadPhaseProvider);
      final status = ref.watch(subscriptionSyncStatusProvider);
      final outcome = status?.revision == revision ? status?.outcome : null;
      final profile = ref.watch(userProfileProvider);
      final restriction = ref.watch(nodeSubscriptionProvider);
      final expired = ref.watch(subscriptionExpiryProvider(restriction.deadline)).expired;
      final denied = switch (restriction.denial) {
        XbSyncOutcome.subscriptionExpired => '套餐已到期',
        XbSyncOutcome.noSubscription => '暂无可用套餐',
        XbSyncOutcome.authExpired => '登录已过期',
        _ when expired => '套餐已到期',
        XbSyncOutcome.trafficExhausted => '套餐流量已用尽',
        _ => null,
      };
      if (denied != null) {
        info = (title: denied, detail: '前往节点页查看详情', busy: false, retry: null);
      } else if (ref.watch(xbNodesAdapterProvider).hasLoginRoutes(ref)) {
        _ready(revision);
      } else {
        package = profile.isLoading
            ? _Step.busy
            : profile.hasError
            ? _Step.failed
            : _Step.done;
        final offline = ref.watch(interfaceUnavailableProvider);
        final unavailable = phase == NodeReadPhase.coreUnavailable;
        final waiting = phase == NodeReadPhase.waitingForCore;
        core = ref.watch(xbLoginCorePhaseProvider);
        if (core == XbLoginCorePhase.restarting) {
          glyph = AppGlyphs.sync;
          lineStatus = '等待中';
          message = '请稍候，恢复后即可刷新线路。';
          info = (title: '正在重启代理内核', detail: message, busy: true, retry: null);
        } else if (offline) {
          glyph = AppGlyphs.wifiOff;
          lineStatus = '等待联网';
          info = (
            title: '网络已断开',
            detail: '联网后继续同步线路',
            busy: false,
            retry: null,
          );
        } else if (core == XbLoginCorePhase.disconnected) {
          lineStatus = '等待中';
          info = (
            title: '代理内核未连接',
            detail: defaultTargetPlatform == TargetPlatform.windows
                ? '请重启代理内核后再试'
                : '请重新打开应用后再试',
            busy: false,
            retry: null,
          );
        } else if (_canRetry(phase)) {
          final failed = phase == NodeReadPhase.failed;
          line = _Step.failed;
          if (phase == NodeReadPhase.storageFull) {
            glyph = AppGlyphs.dns;
            lineStatus = '保存失败';
            message = '请释放空间后重试。若仍失败，请完全退出客户端后重新打开。';
            info = (
              title: '本机存储空间不足',
              detail: message,
              busy: false,
              retry: () => _retry(revision),
            );
          } else if (unavailable) {
            lineStatus = '校验未完成';
            message = '请确认代理内核已就绪后重试。';
            info = (
              title: '本机代理内核未就绪',
              detail: message,
              busy: false,
              retry: () => _retry(revision),
            );
          } else {
            glyph = AppGlyphs.cloudSync;
            lineStatus = failed ? '获取失败' : '暂无线路';
            info = (
              title: failed ? '未能获取线路' : '暂未获取到线路',
              detail: '无需重新登录，请重试',
              busy: false,
              retry: () => _retry(revision),
            );
          }
        } else {
          final applying = phase == NodeReadPhase.applying ||
              (phase == NodeReadPhase.idle && outcome == XbSyncOutcome.ok);
          final syncingPlan =
              package == _Step.busy &&
              phase == NodeReadPhase.idle &&
              !applying &&
              !_retrying;
          final String title, detail;
          line = _Step.busy;
          if (waiting) {
            final starting = core == XbLoginCorePhase.starting;
            title = starting ? '正在启动代理内核' : '正在准备线路';
            lineStatus = '等待中';
            line = _Step.waiting;
            detail = starting ? '内核就绪后会继续准备线路。' : '正在等待线路同步。';
          } else if (unavailable && !_retrying) {
            title = '线路校验暂未完成';
            lineStatus = '等待校验';
            line = _Step.waiting;
            detail = '正在等待线路校验。';
          } else if (phase == NodeReadPhase.refreshQueued) {
            title = '线路刷新已排队';
            lineStatus = '已排队';
            detail = '当前任务结束后自动刷新';
          } else if (applying) {
            title = '正在应用线路配置';
            lineStatus = '应用中';
            detail = '线路就绪后可连接';
          } else if (syncingPlan) {
            title = '正在同步套餐';
            lineStatus = '等待中';
            line = _Step.waiting;
            glyph = AppGlyphs.sync;
            detail = '已登录，正在获取套餐信息';
            message = '已登录，正在获取你的套餐信息。';
          } else if (_slow) {
            title = '线路获取较慢';
            lineStatus = '仍在获取';
            glyph = AppGlyphs.clock;
            detail = '后台仍在获取，可先浏览其他页面';
            message = '可以先浏览其他页面，后台会继续获取。';
          } else {
            title = '正在获取线路';
            lineStatus = '获取中';
            detail = switch (package) {
              _Step.done => '套餐已同步，正在准备节点',
              _Step.failed => '账号资料稍后可在「我的」刷新',
              _ => '正在同步套餐信息',
            };
            if (package == _Step.done) message = '套餐已同步，线路就绪后可连接。';
          }
          if (message.isEmpty) message = detail;
          info = (title: title, detail: detail, busy: true, retry: null);
        }
        holdNotices = !_folded;
        show = _delayed && holdNotices && visible;
      }
    }
    void fold() {
      if (revision != null && _current(revision)) {
        setState(() => _folded = true);
      }
    }

    final detail = (
      lineStatus: lineStatus,
      package: package,
      core: core,
      line: line,
      message: message,
      glyph: glyph,
    );
    return XbLoginProgress._(
      info: info,
      overlayVisible: show,
      readyRevision: _readyRevision != null && ref.watch(loginSelectionProvider) == _readyProfileId
          ? _readyRevision : null,
      detail: _folded && lineStatus.isNotEmpty ? detail : null,
      child: XbNoticeVisibility(
        visible: visible,
        deferPrompt: holdNotices,
        child: PopScope(
          canPop: !show,
          onPopInvokedWithResult: (popped, _) {
            if (!popped && show) fold();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExcludeFocus(
                excluding: show,
                child: ExcludeSemantics(excluding: show, child: widget.child),
              ),
              if (show) ...[
                const ModalBarrier(
                  dismissible: false,
                  color: XbTokens.loginScrim,
                ),
                _ProgressPanel(info: info!, detail: detail, onFold: fold),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class XbCoreRestartAction extends ConsumerWidget {
  const XbCoreRestartAction({super.key, this.primary = false});

  final bool primary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (defaultTargetPlatform != TargetPlatform.windows ||
        ref.watch(authStateProvider) != AuthState.authenticated) {
      return const SizedBox.shrink();
    }
    final busy = ref.watch(xbCoreResumingProvider);
    if (!busy && !ref.watch(subscriptionCoreDisconnectedProvider)) {
      return const SizedBox.shrink();
    }
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    Future<void> restart() async {
      final applied = await ref.read(xbCoreRestartProvider.notifier).restart(revision);
      if (context.mounted && applied == false) {
        final missing = await windowsCoreMissingAfterRestart(ref, revision);
        if (!context.mounted || missing == null) return;
        xbToast(context, missing ? _missingCore : ref.read(subscriptionCoreDisconnectedProvider)
            ? '代理内核未连接，请检查系统服务后重试'
            : _configurationRecoveryFailed);
      }
    }

    if (primary) {
      return FilledButton.icon(
        onPressed: busy ? null : restart,
        style: FilledButton.styleFrom(
          minimumSize: const Size(156, 46),
          disabledBackgroundColor: XbTokens.busyActionFill(Theme.of(context).colorScheme.primary),
          disabledForegroundColor: Colors.white,
        ),
        icon: busy
            ? const XbSpinner(color: Colors.white)
            : const GlyphIcon(AppGlyphs.refresh, size: 19, color: Colors.white, fill: 1),
        label: Text(busy ? '重启中…' : '重启内核'),
      );
    }
    return XbSecondaryAction(
      height: 36,
      busyLabel: busy ? '重启中…' : null,
      onPressed: restart,
      child: const Text('重启内核'),
    );
  }
}

class _ProgressPanel extends StatelessWidget {
  const _ProgressPanel({required this.info, required this.detail, this.onFold});
  final LoginLineInfo info;
  final _ProgressDetail detail;
  final VoidCallback? onFold;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final failed = info.retry != null;
    final embedded = onFold == null;
    final (:lineStatus, :package, :core, :line, :message, :glyph) = detail;
    final (coreLabel, coreStep) = switch (core) {
      XbLoginCorePhase.starting => ('启动中', _Step.busy),
      XbLoginCorePhase.ready => ('已就绪', _Step.done),
      XbLoginCorePhase.restarting => ('重启中', _Step.busy),
      XbLoginCorePhase.disconnected => ('未连接', _Step.failed),
    };
    final String description;
    if (failed) {
      description = !embedded
          ? '账号已登录，无需重新登录。'
          : message.isEmpty
          ? '请检查网络后重新获取线路。'
          : message;
    } else {
      description = embedded || !info.busy ? info.detail : message;
    }
    final accent = failed
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.primary;
    final content = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: embedded
            ? XbTokens.progressEmbeddedWidth
            : XbTokens.progressPanelWidth,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(XbTokens.progressInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                XbIconBadge(
                  glyph: glyph,
                  size: XbTokens.progressBadgeSize,
                  radius: XbTokens.progressBadgeRadius,
                  background: XbTokens.loginBadgeFill(accent),
                  iconColor: accent,
                  iconSize: XbTokens.progressBadgeIcon,
                ),
                const SizedBox(width: XbTokens.progressBadgeGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        info.title,
                        style: TextStyle(
                          color: t.on,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: XbTokens.progressTitleGap),
                      Text(
                        description,
                        style: TextStyle(color: t.onv, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: XbTokens.progressSectionGap),
            _step(context, '账号登录', '已完成', _Step.done),
            _step(
              context,
              '套餐信息',
              package == _Step.done
                  ? '已同步'
                  : package == _Step.failed
                  ? '同步失败'
                  : '同步中',
              package,
            ),
            _step(context, '代理内核', coreLabel, coreStep),
            _step(context, '可用线路', lineStatus, line),
            if (!embedded || failed)
              const SizedBox(height: XbTokens.progressSectionGap),
            if (embedded && !failed)
              const XbCoreRestartAction(primary: true)
            else if (embedded && failed)
              XbGradientAction(
                onPressed: info.retry,
                child: const Text('重新获取线路'),
              )
            else if (!embedded && failed) ...[
              Text(
                message.isEmpty ? '请检查网络连接后重试。' : message,
                style: TextStyle(color: t.onv),
              ),
              const SizedBox(height: XbTokens.s3),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: XbSecondaryAction(
                      onPressed: onFold,
                      child: const Text('先逛逛'),
                    ),
                  ),
                  const SizedBox(width: XbTokens.s2),
                  Expanded(
                    flex: 3,
                    child: XbGradientAction(
                      padding: const EdgeInsets.all(
                        XbTokens.progressActionInset,
                      ),
                      onPressed: info.retry,
                      child: const Text('重新获取线路', textAlign: TextAlign.center),
                    ),
                  ),
                ],
              ),
            ] else if (!embedded) ...[
              const XbCoreRestartAction(),
              XbSecondaryAction(
                onPressed: onFold,
                child: Text(info.busy ? '收起，后台继续' : '先逛逛'),
              ),
            ],
          ],
        ),
      ),
    );
    if (embedded) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: XbTokens.progressSectionGap,
            vertical: XbTokens.s3,
          ),
          child: Card(
            key: const ValueKey('login-nodes-progress'),
            color: t.card,
            elevation: 0,
            margin: EdgeInsets.zero,
            child: content,
          ),
        ),
      );
    }
    return Dialog(
      backgroundColor: t.card,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: XbTokens.s5,
        vertical: XbTokens.s6,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(XbTokens.rLg),
      ),
      child: content,
    );
  }

  Widget _step(BuildContext context, String label, String status, _Step step) {
    final t = XbTokens.of(context);
    final color = switch (step) {
      _Step.done => t.onOk,
      _Step.busy => t.progressInk(Theme.of(context).colorScheme.primary),
      _Step.failed => Theme.of(context).colorScheme.error,
      _Step.waiting => t.onv,
    };
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          vertical: XbTokens.progressStepInset,
        ),
        child: Row(
          children: [
            if (step == _Step.busy)
              XbSpinner(color: color, size: XbTokens.progressStepIcon)
            else
              Icon(
                step == _Step.done
                    ? Icons.check_circle_rounded
                    : step == _Step.failed
                    ? Icons.error_rounded
                    : Icons.schedule,
                size: XbTokens.progressStepIcon,
                color: color,
              ),
            const SizedBox(width: XbTokens.s3),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: t.on,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
            Expanded(
              child: Text(
                status,
                textAlign: TextAlign.end,
                style: TextStyle(color: color, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
