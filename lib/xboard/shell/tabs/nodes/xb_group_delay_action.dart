import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../ui/icons/icons.dart' show AppGlyphs;
import '../../../providers/auth_state_provider.dart';
import '../../../widgets/xb_components.dart' show XbSpinner;
import '../../../widgets/xb_theme.dart' show XbTokens;
import '../../../widgets/xb_feedback.dart' show xbToast;
import '../../adapters/xb_group_tabs.dart' show xbGroupCoreConnected;
import '../../adapters/xb_layout_adapter.dart' show xbWindowVisibleProvider;
import '../../adapters/xb_nodes_adapter.dart';
import 'xb_node_capsule_action.dart';

// Shared across groups and tab lifetimes. Use monotonic elapsed time, not wall time.
final _cooldown = ValueNotifier<Stopwatch?>(null);

int _remaining() {
  final clock = _cooldown.value;
  return clock == null ? 0 : (60 - clock.elapsed.inSeconds).clamp(0, 60);
}

typedef _Progress = ({int done, int total});

// The pager replaces its toolbar when group names/order change. Keep the
// original group's action alive until completion, independently of its views.
final _groupDelay = NotifierProvider.autoDispose.family<_GroupDelay, _Progress?, String>(
  _GroupDelay.new,
);

class _GroupDelay extends Notifier<_Progress?> {
  _GroupDelay(this.name);

  final String name;
  XbDelaySession? _active;

  @override
  _Progress? build() {
    ref.watch(authStateProvider);
    ref.watch(xbGroupCoreConnected);
    ref.onDispose(() {
      _active?.close();
      _active = null;
    });
    return null;
  }

  Future<void> run(WidgetRef view, int total, XbDelaySession session) async {
    final hold = ref.keepAlive();
    final auth = ref.read(authStateProvider.notifier);
    final revision = auth.sessionRevision;
    final authenticated = ref.read(authStateProvider) == AuthState.authenticated;
    _active = session;
    bool current() => identical(_active, session) && session.current &&
        auth.sessionRevision == revision &&
        (!authenticated || auth.isSessionCurrent(revision));

    state = (done: 0, total: total);
    try {
      await ref.read(xbNodesAdapterProvider).testGroupDelay(
        view,
        name,
        onProgress: (done, total) {
          if (current()) state = (done: done, total: total);
        },
      );
    } catch (_) {
      // Preserve the existing group action's error/cooldown policy.
    } finally {
      // A replacement may already be running under the same group name.
      if (identical(_active, session)) {
        final completed = current();
        session.close();
        _active = null;
        state = null;
        if (completed) _cooldown.value = Stopwatch()..start();
      }
      hold.close();
    }
  }
}

/// The same group test and cooldown for the Android toolbar and desktop text action.
class XbGroupDelayAction extends ConsumerStatefulWidget {
  const XbGroupDelayAction({
    super.key,
    required this.group,
    this.compact = false,
  });

  final XbGroupSummary group;
  final bool compact;

  @override
  ConsumerState<XbGroupDelayAction> createState() => _XbGroupDelayActionState();
}

class _XbGroupDelayActionState extends ConsumerState<XbGroupDelayAction> {
  Timer? _ticker;
  int _seconds = 0;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _cooldown.addListener(_cooldownChanged);
  }

  void _cooldownChanged() {
    if (!mounted || !_visible) return;
    setState(() => _seconds = _remaining());
    _startTicker();
  }

  void _startTicker() {
    _ticker?.cancel();
    if (!_visible || _seconds == 0) return;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final next = _remaining();
      if (next != _seconds) setState(() => _seconds = next);
      if (_seconds == 0) _ticker?.cancel();
    });
  }

  @override
  void dispose() {
    _cooldown.removeListener(_cooldownChanged);
    _ticker?.cancel();
    super.dispose();
  }

  void _test() {
    final group = widget.group;
    final delay = _groupDelay(group.name);
    if (ref.read(delay) != null) {
      if (widget.compact) {
        xbToast(context, '测速中，请稍候');
      }
      return;
    }
    if (_remaining() > 0) {
      xbToast(context, '延迟刚刚测试过，请勿频繁测试，您可以点击单个节点进行测试延迟');
      return;
    }
    if (group.nodes.isEmpty || !ref.read(xbNodesAdapterProvider).canUseNodes(ref)) return;
    final session = XbDelaySession.start(ProviderScope.containerOf(context, listen: false));
    if (session == null) {
      xbToast(context, '代理内核未连接，请稍后再试');
      return;
    }
    unawaited(ref.read(delay.notifier).run(ref, group.nodes.length, session));
  }

  @override
  Widget build(BuildContext context) {
    final visible = TickerMode.valuesOf(context).enabled && ref.watch(xbWindowVisibleProvider);
    if (_visible != visible) {
      _visible = visible;
      _seconds = _remaining();
      _startTicker();
    }
    final scheme = Theme.of(context).colorScheme;
    final progress = ref.watch(_groupDelay(widget.group.name));
    final testing = progress != null;
    final cooling = !testing && _seconds > 0;
    const idle = '测延迟';
    const busy = '测速中';
    if (!widget.compact) {
      final label = testing
          ? '$idle ${progress.done}/${progress.total}'
          : cooling
          ? '$idle ${_seconds}s'
          : idle;
      final color = cooling
          ? scheme.onSurfaceVariant.withValues(alpha: 0.5)
          : scheme.primary;
      return TextButton.icon(
        onPressed: testing || widget.group.nodes.isEmpty ? null : _test,
        icon: testing ? const XbSpinner(color: XbTokens.warn, size: 16, stroke: 2) : Icon(Icons.bolt, size: 16, color: color),
        label: Text(label),
        style: TextButton.styleFrom(
          foregroundColor: color,
          disabledForegroundColor: scheme.primary.withValues(alpha: 0.7),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
    }

    final description = testing ? busy : cooling ? '测速冷却 $_seconds 秒' : idle;
    return XbNodeCapsuleAction(
      surfaceKey: const ValueKey('node-delay-press-surface'),
      glyph: AppGlyphs.bolt,
      iconSize: 15,
      label: testing && Theme.of(context).platform != TargetPlatform.android
          ? busy
          : idle,
      description: '${widget.group.name} · $description',
      onTap: widget.group.nodes.isEmpty ? null : _test,
      busy: testing,
      cooling: cooling,
      countdownSeconds: cooling ? _seconds : null,
    );
  }
}
