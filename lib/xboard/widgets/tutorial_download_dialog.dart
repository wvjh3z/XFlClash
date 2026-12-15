import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_xboard_sdk/flutter_xboard_sdk.dart' show AppUpdateModel;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/tutorial_package.dart';
import '../providers/xboard_providers.dart';
import '../services/xb_update_probe.dart';
import '../services/xb_update_sources.dart';
import 'xb_theme.dart' show XbTokens;

final tutorialManifestProvider = Provider<Future<AppUpdateModel?> Function(TutorialPackage)>((ref) {
  final sdk = ref.watch(xboardSdkProvider);
  return (package) async {
    if (sdk == null) throw StateError('Version service not ready');
    return sdk.appUpdate.getDownloadManifest(
      platform: package.platform, abi: package.abi, format: package.format,
    );
  };
});
final tutorialLaunchProvider = Provider<Future<bool> Function(Uri)>((_) =>
    (uri) => launchUrl(uri, mode: LaunchMode.externalApplication));

enum _Phase { fetching, checking, unavailable, failed, manual, opened }

class TutorialDownloadDialog extends ConsumerStatefulWidget {
  const TutorialDownloadDialog({
    super.key,
    required this.package,
    required this.ownerActive,
    this.waitForReader,
  });
  final TutorialPackage? package;
  final bool Function() ownerActive;
  /// Null means ready now. Recheck after each handoff, including a stale
  /// snapshot immediately invalidated for its background refresh.
  final Future<void>? Function()? waitForReader;
  @override
  ConsumerState<TutorialDownloadDialog> createState() => _DownloadState();
}

class _DownloadState extends ConsumerState<TutorialDownloadDialog> {
  _Phase phase = _Phase.fetching;
  XbUpdateSourceProbe? probe;
  Map<String,String> mirrors = {};
  String? opened;
  bool launching = false;
  bool _checkOwner() {
    if (!mounted) return false;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return false;
    if (widget.ownerActive()) return true;
    if (route is PopupRoute) route.navigator?.removeRoute(route);
    return false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(load()); });
  }
  @override
  void dispose() { probe?.cancel(); super.dispose(); }

  Future<AppUpdateModel?> _manifest(TutorialPackage package) async {
    final route = ModalRoute.of(context)!;
    final sdk = ref.read(xboardSdkProvider);
    final fetch = ref.read(tutorialManifestProvider);
    var pending = true;
    bool current() => pending && mounted && route.isActive && widget.ownerActive();
    try {
      final request = sdk == null
          ? fetch(package)
          : sdk.httpService.withRequestValidity(current, () => fetch(package));
      return await request.timeout(const Duration(seconds: 15));
    } finally {
      // Each retry owns its own validity; it cannot revive a timed-out round.
      pending = false;
    }
  }

  Future<void> load() async {
    if (!_checkOwner()) return;
    setState(() { phase = _Phase.fetching; mirrors = {}; });
    final package = widget.package;
    if (package == null) { setState(() => phase = _Phase.unavailable); return; }
    try {
      final info = await _manifest(package);
      if (!_checkOwner()) return;
      final urls = info == null ? <String>[] : xbSortedUpdateUrls(info).where(package.accepts).toSet().toList();
      if (info == null || urls.isEmpty) { setState(() => phase = _Phase.unavailable); return; }
      mirrors = {for (final m in info.downloads) if (urls.contains(m.url.trim())) m.url.trim(): m.region};
      setState(() => phase = _Phase.checking);
      final round = probe = ref.read(xbUpdateSourceProbeFactoryProvider)();
      final ordered = await round.run(urls);
      if (!mounted || !_checkOwner()) return;
      if (round.hasConfirmedSource && ordered.isNotEmpty &&
          ModalRoute.of(context)?.isCurrent == true) {
        await open(ordered.first);
      } else {
        setState(() => phase = _Phase.manual);
      }
    } catch (_) { if (_checkOwner()) setState(() => phase = _Phase.failed); }
  }

  Future<void> open(String url) async {
    if (!_checkOwner() || ModalRoute.of(context)?.isCurrent != true || launching || !mirrors.containsKey(url)) return;
    setState(() => launching = true);
    while (true) {
      final pending = widget.waitForReader?.call();
      if (pending == null) break;
      await pending;
      if (!mounted || !_checkOwner()) return;
      if (ModalRoute.of(context)?.isCurrent != true) {
        setState(() { launching = false; phase = _Phase.manual; });
        return;
      }
    }
    var ok = false;
    try { ok = await ref.read(tutorialLaunchProvider)(Uri.parse(url)); } catch (_) { /* show manual choices */ }
    if (_checkOwner()) setState(() { launching = false; opened = ok ? url : null; phase = ok ? _Phase.opened : _Phase.manual; });
  }

  @override
  Widget build(BuildContext context) {
    final waiting = phase == _Phase.fetching || phase == _Phase.checking;
    final tokens = XbTokens.of(context);
    const padding = EdgeInsets.symmetric(horizontal: 8, vertical: 8);
    return AlertDialog(scrollable: true, title: const Text('客户端下载'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (widget.package case final package?) Text(package.label, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 12),
        Text(switch (phase) {
          _Phase.fetching => '正在获取下载线路…', _Phase.checking => '正在检测下载线路…',
          _Phase.failed => '读取下载线路失败，请重试。', _Phase.unavailable => '当前安装包暂无下载。',
          _Phase.manual => '自动下载未完成，请选择一条线路下载。', _Phase.opened => '已打开下载链接。如果下载没有开始，可以再次打开。',
        }),
        if (waiting) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
        if (phase == _Phase.manual) for (final group in ['cn', 'overseas', 'unknown'])
          if (mirrors.values.any((r) => _group(r) == group)) ...[
            const SizedBox(height: 12), Text(switch (group) { 'cn' => '国内线路', 'overseas' => '海外线路', _ => '备用线路' }),
            Wrap(spacing: 6, children: [for (final (i, entry) in mirrors.entries.where((e) => _group(e.value) == group).indexed)
              OutlinedButton(onPressed: launching ? null : () => open(entry.key), child: Text('线路 ${i+1}'))]),
          ],
      ]),
      actionsPadding: const EdgeInsets.fromLTRB(24, 4, 24, 20),
      actions: [IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: tokens.on, backgroundColor: tokens.sf2,
              side: BorderSide(color: tokens.line), minimumSize: const Size(0, 48), padding: padding),
          onPressed: () => Navigator.of(context).pop(), child: const Text('返回教程', textAlign: TextAlign.center))),
        if (phase == _Phase.failed || phase == _Phase.opened) ...[
          const SizedBox(width: 8),
          Expanded(child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48), padding: padding),
            onPressed: phase == _Phase.failed ? load : launching ? null : () => open(opened!),
            child: Text(phase == _Phase.failed ? '重新获取' : '打开下载链接', textAlign: TextAlign.center))),
        ],
      ]))]);
  }
  String _group(String region) => region == 'cn' || region == 'overseas' ? region : 'unknown';
}
