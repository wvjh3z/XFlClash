import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/shape.dart' show AppShape;
import 'package:prism_ui/typography.dart' show AppTextStyle;

import '../../ui/icons/icons.dart';
import '../providers/xboard_connectivity_provider.dart';
import '../providers/xboard_providers.dart';
import '../services/endpoint_race_controller.dart';
import 'xb_theme.dart';

/// One hit target; the full explanation is also available on hover/long press.
class XbStatusPill extends StatelessWidget {
  const XbStatusPill({
    super.key,
    required this.title,
    required this.detail,
    required this.action,
    required this.onTap,
    this.urgent = false,
  });

  final String title;
  final String detail;
  final String action;
  final VoidCallback? onTap;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final ink = t.alertInk;
    const text = AppTextStyle.footnote;
    return Semantics(
      liveRegion: true,
      child: Tooltip(
        message: detail,
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
            foregroundColor: ink,
            disabledForegroundColor: t.onv,
            backgroundColor: Color.alphaBlend(ink.withValues(alpha: .07), t.actionSurface),
            side: BorderSide(color: ink.withValues(alpha: .18)),
            shape: AppShape.full,
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: XbTokens.s3),
            tapTargetSize: MaterialTapTargetSize.padded,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              GlyphIcon(urgent ? AppGlyphs.warning : AppGlyphs.error, size: 16, color: ink),
              const SizedBox(width: XbTokens.s1),
              Text(title, style: text.of(context).copyWith(color: t.on)),
              Container(
                margin: const EdgeInsets.symmetric(horizontal: XbTokens.s2),
                width: 1, height: 13, color: ink.withValues(alpha: .25),
              ),
              Text(action, style: text.of(context, emphasized: true).copyWith(color: onTap == null ? t.onv : ink)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One home notice: offline takes precedence, then a recent failed probe,
/// then the account/notice-specific feedback. No background polling.
class XbPanelNotice extends ConsumerWidget {
  const XbPanelNotice({super.key, this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fallback = child ?? const SizedBox.shrink();
    if (ref.watch(interfaceUnavailableProvider)) {
      return _OfflinePill(fallback: fallback);
    }
    final race = ref.watch(injectedRaceControllerProvider);
    if (race == null) return fallback;
    return ValueListenableBuilder<PanelCheck?>(
      valueListenable: race.panelCheck,
      builder: (_, check, _) {
        if (check == null || check.reachable) return fallback;
        return _FailedProbe(
          key: ValueKey((race, check.at)),
          race: race,
          at: check.at,
          fallback: fallback,
        );
      },
    );
  }
}

class _OfflinePill extends StatefulWidget {
  const _OfflinePill({required this.fallback});
  final Widget fallback;

  @override
  State<_OfflinePill> createState() => _OfflinePillState();
}

class _OfflinePillState extends State<_OfflinePill> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) => _dismissed
      ? widget.fallback
      : XbStatusPill(
          title: '网络断开',
          detail: '未检测到网络连接，请检查网络设置。',
          action: '知道了',
          onTap: () => setState(() => _dismissed = true),
        );
}

class _FailedProbe extends StatefulWidget {
  const _FailedProbe({
    super.key,
    required this.race,
    required this.at,
    required this.fallback,
  });
  final EndpointRaceController race;
  final DateTime at;
  final Widget fallback;

  @override
  State<_FailedProbe> createState() => _FailedProbeState();
}

class _FailedProbeState extends State<_FailedProbe> {
  Timer? _expiry;
  bool _expired = false;
  Object? _owner;
  bool get _busy => _owner != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Kept-alive tabs share a route. Returning must not revive an old probe.
    if (!TickerMode.valuesOf(context).enabled ||
        ModalRoute.isCurrentOf(context) == false) {
      _owner = null;
    }
  }

  @override
  void initState() {
    super.initState();
    const lifetime = Duration(minutes: 5);
    final age = DateTime.now().difference(widget.at);
    _expired = age.isNegative || age >= lifetime;
    if (!_expired) {
      _expiry = Timer(lifetime - age, () => setState(() => _expired = true));
    }
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_busy || !TickerMode.valuesOf(context).enabled) return;
    final route = ModalRoute.of(context);
    final owner = Object();
    setState(() => _owner = owner);
    try {
      await widget.race.recheckApi(
        current: () => mounted && _owner == owner && route?.isCurrent != false,
      );
    } finally {
      if (mounted && _owner == owner) setState(() => _owner = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_expired && !_busy) return widget.fallback;
    return XbStatusPill(
      title: _busy ? '服务线路' : '面板异常',
      detail: _busy ? '正在检测服务线路' : '暂时无法连接面板，账号资料和公告可能不是最新的',
      action: _busy ? '检测中' : '重试',
      onTap: _busy ? null : _check,
    );
  }
}
