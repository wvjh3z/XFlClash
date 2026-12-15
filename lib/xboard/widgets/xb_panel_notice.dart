import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/xboard_connectivity_provider.dart';
import '../providers/xboard_providers.dart';
import '../services/endpoint_race_controller.dart';
import 'xb_plan_notice_card.dart';

/// One home notice: offline takes precedence, then a recent failed probe,
/// then the account/notice-specific feedback. No background polling.
class XbPanelNotice extends ConsumerWidget {
  const XbPanelNotice({super.key, this.centered = false, this.child});
  final bool centered;
  final Widget? child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(interfaceUnavailableProvider)) {
      return const Text('未检测到网络连接，请检查网络设置。');
    }
    final race = ref.watch(injectedRaceControllerProvider);
    final fallback = child ?? const SizedBox.shrink();
    if (race == null) return fallback;
    return ValueListenableBuilder<PanelCheck?>(
      valueListenable: race.panelCheck,
      builder: (_, check, _) {
        if (check == null || check.reachable) return fallback;
        return _FailedProbe(
          key: ValueKey((race, check.at)),
          race: race,
          at: check.at,
          centered: centered,
          fallback: fallback,
        );
      },
    );
  }
}

class _FailedProbe extends StatefulWidget {
  const _FailedProbe({
    super.key,
    required this.race,
    required this.at,
    required this.centered,
    required this.fallback,
  });
  final EndpointRaceController race;
  final DateTime at;
  final bool centered;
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
    return XbPlanNoticeCard(
      centered: widget.centered,
      urgent: false,
      icon: Icons.cloud_off_outlined,
      title: _busy ? '正在检测服务线路' : '暂时无法连接面板',
      desc: '账号资料和公告可能不是最新的',
      actionLabel: _busy ? '检测中' : '重新检测',
      onTap: _busy ? null : _check,
    );
  }
}
