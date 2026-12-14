import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/auth_state_provider.dart';
import '../../providers/subscription_expiry.dart';
import '../../providers/subscription_sync_status.dart';
import '../../providers/user_profile_provider.dart';
import '../../providers/xboard_connectivity_provider.dart';
import '../../providers/xboard_providers.dart';
import '../../services/xboard_subscription_service.dart';
import '../../widgets/xb_announcement.dart' show XbNoticeVisibility;
import '../../widgets/xb_components.dart' show XbSpinner;
import '../../widgets/xb_theme.dart';
import '../../widgets/xb_ui_kit.dart' show XbGradientAction, XbSecondaryAction;
import '../adapters/xb_nodes_adapter.dart';

enum _Step { waiting, busy, done, failed }

typedef _ProgressDetail = ({
  String lineStatus,
  _Step package,
  _Step line,
  String message,
  IconData icon,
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
  int? _session;
  Timer? _delay, _slowTimer, _waitTimer;
  Timer? _readyTimer;
  int? _readyRevision;
  bool _folded = false, _delayed = false, _slow = false, _overdue = false;
  bool _retrying = false;

  @override
  void initState() {
    super.initState();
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
    _session = null;
    _folded = _delayed = _retrying = false;
  }

  @override
  void dispose() {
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
      if (!_current(revision)) return;
      final notify = _delayed && ModalRoute.of(context)?.isCurrent != false;
      setState(() {
        _reset();
        if (!notify) return;
        _readyRevision = revision;
        _readyTimer = Timer(const Duration(seconds: 2), () {
          if (mounted && _readyRevision == revision) {
            setState(() => _readyRevision = null);
          }
        });
      });
    });
  }

  Future<void> _retry(int revision) async {
    if (!_current(revision) ||
        _retrying ||
        ref.read(interfaceUnavailableProvider)) {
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
    var show = false;
    var holdNotices = false;
    var lineStatus = '';
    var message = '';
    var line = _Step.waiting;
    var icon = Icons.lan_outlined;
    if (revision != null && _current(revision)) {
      final nodes = ref.watch(xbNodesAdapterProvider);
      final hasLines = nodes.hasLoginRoutes(ref);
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
      } else if (hasLines) {
        _ready(revision);
      } else {
        package = profile.isLoading
            ? _Step.busy
            : profile.hasError
            ? _Step.failed
            : _Step.done;
        final offline = ref.watch(interfaceUnavailableProvider);
        final waiting =
            phase == NodeReadPhase.waitingForCore ||
            phase == NodeReadPhase.coreUnavailable;
        final disconnected =
            waiting && ref.watch(subscriptionCoreDisconnectedProvider);
        final failed = !_retrying && phase == NodeReadPhase.failed;
        final noRoutes = !_retrying && _overdue && phase == NodeReadPhase.idle;
        if (offline) {
          icon = Icons.wifi_off;
          lineStatus = '等待联网';
          info = (
            title: '网络已断开',
            detail: '联网后继续同步线路',
            busy: false,
            retry: null,
          );
        } else if (failed || noRoutes) {
          icon = Icons.cloud_off_rounded;
          line = _Step.failed;
          lineStatus = failed ? '获取失败' : '暂无线路';
          info = (
            title: failed ? '未能获取线路' : '暂未获取到线路',
            detail: '无需重新登录，请重试',
            busy: false,
            retry: () => _retry(revision),
          );
        } else if (disconnected) {
          lineStatus = '内核未连接';
          info = (
            title: '代理内核未连接',
            detail: '请重启代理内核后再试',
            busy: false,
            retry: null,
          );
        } else {
          final applying =
              phase == NodeReadPhase.idle && outcome == XbSyncOutcome.ok;
          final syncingPlan =
              package == _Step.busy &&
              phase == NodeReadPhase.idle &&
              !applying &&
              !_retrying;
          final String title, detail;
          line = _Step.busy;
          if (waiting) {
            title = '正在等待代理内核';
            lineStatus = '等待内核';
            detail = '内核就绪后自动继续';
          } else if (phase == NodeReadPhase.refreshQueued) {
            title = '线路刷新已排队';
            lineStatus = '已排队';
            detail = '当前任务结束后自动刷新';
          } else if (applying) {
            title = '正在应用线路';
            lineStatus = '应用中';
            detail = '线路就绪后可连接';
          } else if (syncingPlan) {
            title = '正在同步套餐';
            lineStatus = '等待中';
            line = _Step.waiting;
            icon = Icons.sync;
            detail = '已登录，正在获取套餐信息';
            message = '已登录，正在获取你的套餐信息。';
          } else if (_slow) {
            title = '线路获取较慢';
            lineStatus = '仍在获取';
            icon = Icons.schedule;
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
      line: line,
      message: message,
      icon: icon,
    );
    return XbLoginProgress._(
      info: info,
      overlayVisible: show,
      readyRevision: _readyRevision,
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
                  color: Color(0x6111141B),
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
    final (:lineStatus, :package, :line, :message, :icon) = detail;
    final description = embedded
        ? failed
              ? '请检查网络后重新获取线路。'
              : info.detail
        : failed
        ? '账号已登录，无需重新登录。'
        : !info.busy
        ? info.detail
        : message;
    final accent = failed
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.primary;
    final content = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: embedded ? 424 : 372),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(21),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .11),
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Icon(icon, color: accent, size: 26),
                ),
                const SizedBox(width: 13),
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
                      const SizedBox(height: 3),
                      Text(
                        description,
                        style: TextStyle(color: t.onv, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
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
            _step(context, '可用线路', lineStatus, line),
            if (!embedded || failed) const SizedBox(height: 18),
            if (embedded && failed)
              XbGradientAction(
                onPressed: info.retry,
                child: const Text('重新获取线路'),
              )
            else if (!embedded && failed) ...[
              Text('请检查网络连接后重试。', style: TextStyle(color: t.onv)),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: XbSecondaryAction(
                      onPressed: onFold,
                      child: const Text('先逛逛'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: XbGradientAction(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 6,
                      ),
                      onPressed: info.retry,
                      child: const Text('重新获取线路', textAlign: TextAlign.center),
                    ),
                  ),
                ],
              ),
            ] else if (!embedded)
              XbSecondaryAction(
                onPressed: onFold,
                child: Text(info.busy ? '收起，后台继续' : '先逛逛'),
              ),
          ],
        ),
      ),
    );
    if (embedded) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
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
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      child: content,
    );
  }

  Widget _step(BuildContext context, String label, String status, _Step step) {
    final t = XbTokens.of(context);
    final color = switch (step) {
      _Step.done => t.onOk,
      _Step.busy =>
        Theme.of(context).brightness == Brightness.dark
            ? Color.lerp(
                Theme.of(context).colorScheme.primary,
                Colors.white,
                .45,
              )!
            : Theme.of(context).colorScheme.primary,
      _Step.failed => Theme.of(context).colorScheme.error,
      _Step.waiting => t.onv,
    };
    return Semantics(
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            if (step == _Step.busy)
              XbSpinner(color: color, size: 19)
            else
              Icon(
                step == _Step.done
                    ? Icons.check_circle_rounded
                    : step == _Step.failed
                    ? Icons.error_rounded
                    : Icons.schedule,
                size: 19,
                color: color,
              ),
            const SizedBox(width: 12),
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
