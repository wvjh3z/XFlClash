import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/loading.dart' show ActivityIndicator;
import 'package:prism_ui/shape.dart' show AppShape;
import 'package:prism_ui/typography.dart' show AppTextStyle;

import '../../../../ui/icons/icons.dart' show AppGlyphs, GlyphIcon;
import '../../../sdk/xboard_service.dart';
import '../../../services/official_site_race.dart';
import '../../../widgets/xb_theme.dart';
import '../../../widgets/xb_ui_kit.dart' show XbGradientAction;

/// One modal owns the operation through browser handoff. Closing the route
/// invalidates it immediately, including during the reverse animation.
class OfficialSiteDialog extends StatefulWidget {
  const OfficialSiteDialog({
    super.key,
    required this.service,
    required this.quickLogin,
    required this.current,
    required this.launch,
  });

  final XboardService service;
  final bool quickLogin;
  final bool Function() current;
  final Future<bool> Function(Uri) launch;

  @override
  State<OfficialSiteDialog> createState() => _OfficialSiteDialogState();
}

class _OfficialSiteDialogState extends State<OfficialSiteDialog> with WidgetsBindingObserver {
  OfficialSiteRace? _race;
  int _done = 0;
  int _total = 0;
  String? _winner;
  String? _failure;
  bool _opening = false;
  bool _abandoned = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _abandon();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _abandon();
    }
  }

  void _abandon() {
    if (_abandoned || !mounted) return;
    _abandoned = true;
    _race?.cancel();
    final route = ModalRoute.of(context);
    scheduleMicrotask(() {
      if (route != null && route.isActive) route.navigator?.removeRoute(route);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _race?.cancel();
    super.dispose();
  }

  void _cancel() {
    _race?.cancel();
    _race = null;
    Navigator.of(context).pop();
  }

  Future<void> _start() async {
    final route = ModalRoute.of(context)!;
    if (_abandoned || !route.isCurrent || _race != null) return;
    final race = OfficialSiteRace();
    setState(() {
      _race = race;
      _done = _total = 0;
      _failure = _winner = null;
      _opening = false;
    });
    bool owns() => mounted && !_abandoned && identical(_race, race) && route.isCurrent;
    Object? panel;
    bool current() => owns() && widget.current() && panel == widget.service.officialSiteContext;
    var reason = '暂时无法获取官网地址，请稍后重试。';
    try {
      panel = widget.service.officialSiteContext;
      final result = await widget.service.getOfficialSiteUrl(
        quickLogin: widget.quickLogin,
        isActive: current,
        select: (sites) async {
          reason = '所有官网均未连接成功，请检查网络后重试。';
          final winner = await race.run(sites, current: current, progress: (done, total) {
            if (current()) {
              setState(() {
                _done = done;
                _total = total;
              });
            }
          });
          if (current() && winner != null) {
            reason = '快捷登录链接获取失败，请重新检测。';
            setState(() => _winner = winner.name);
          }
          return winner;
        },
      );
      final uri = result.dataOrNull;
      if (current() && uri != null) {
        setState(() => _opening = true);
        // Paint the success state without imposing a fixed delay on a fast site.
        await WidgetsBinding.instance.endOfFrame;
        if (!current()) return;
        reason = '未能打开系统浏览器，请重新检测。';
        if (await widget.launch(uri)) {
          if (owns()) _cancel();
          return;
        }
      }
    } catch (_) {
      // Do not surface exceptions containing a one-time browser URL.
    } finally {
      race.cancel();
      if (owns()) {
        if (!widget.current()) {
          _cancel();
        } else {
          setState(() {
            _race = null;
            _failure = panel != widget.service.officialSiteContext ? '网络或面板已变化，请重新检测。' : reason;
            _opening = false;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final failed = _failure != null;
    final found = !failed && _winner != null;
    final ink = failed ? t.ipWarningInk : found ? t.onOk : Theme.of(context).colorScheme.primary;
    final desktop = MediaQuery.sizeOf(context).width >= 760;
    final caption = AppTextStyle.footnote.of(context).copyWith(color: t.onv);
    return Dialog(
      backgroundColor: t.card,
      shape: AppShape.lg,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: SizedBox(
        width: desktop ? 396 : 310,
        child: SingleChildScrollView(
          padding: EdgeInsets.all(desktop ? 28 : 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox.square(
              dimension: 82,
              child: Stack(alignment: Alignment.center, children: [
                if (!failed && !found)
                  ActivityIndicator(size: 82, color: ink),
                DecoratedBox(
                  decoration: BoxDecoration(shape: BoxShape.circle, color: ink.withValues(alpha: .09)),
                  child: Padding(
                    padding: const EdgeInsets.all(15),
                    child: GlyphIcon(
                      failed ? AppGlyphs.wifiOff : found ? AppGlyphs.check : AppGlyphs.language,
                      size: 34, color: ink,
                    ),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 17),
            Semantics(
              liveRegion: true,
              child: Text(
                failed ? '暂时无法访问官网' : found ? '探测到快速可达官网' : '正在检测官网',
                style: AppTextStyle.title3.of(context, emphasized: true),
                textAlign: TextAlign.center,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              _failure ?? (found
                  ? _opening || !widget.quickLogin ? '正在通过系统浏览器打开…' : '正在获取快捷登录链接…'
                  : '检测到快速可达官网时，将自动在浏览器打开。'),
              style: caption, textAlign: TextAlign.center,
            ),
            if (found) ...[
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                GlyphIcon(AppGlyphs.openExternal, size: 16, color: ink),
                const SizedBox(width: 6),
                Flexible(child: Text(_winner!, maxLines: 2, overflow: TextOverflow.ellipsis,
                    style: caption.copyWith(color: ink))),
              ]),
            ] else if (!failed) ...[
              const SizedBox(height: 18),
              Row(children: [
                Expanded(child: Text(_total == 0 ? '正在获取官网列表…' : '已检测站点', style: caption)),
                if (_total > 0) Text('$_done / $_total', style: caption),
              ]),
              const SizedBox(height: 7),
              if (_total > 0 && _total <= 12)
                Row(children: [
                  for (var i = 0; i < _total; i++) ...[
                    if (i > 0) const SizedBox(width: 5),
                    Expanded(child: LinearProgressIndicator(value: i < _done ? 1 : 0, minHeight: 5,
                      color: ink, backgroundColor: t.line, borderRadius: BorderRadius.circular(4))),
                  ],
                ])
              else
                LinearProgressIndicator(value: _total == 0 ? null : _done / _total, minHeight: 5,
                    color: ink, backgroundColor: t.line),
            ],
            if (!_opening) ...[
              const SizedBox(height: 22),
              Row(children: [
                Expanded(child: TextButton(
                  style: TextButton.styleFrom(backgroundColor: t.sfc, foregroundColor: t.on,
                    minimumSize: const Size(0, 44), shape: AppShape.md),
                  onPressed: _cancel, child: const Text('取消'),
                )),
                if (failed) ...[
                  const SizedBox(width: 10),
                  Expanded(child: XbGradientAction(
                    onPressed: _start, height: 44, child: const Text('重新检测'),
                  )),
                ],
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}
