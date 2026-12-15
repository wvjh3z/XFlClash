/// 首页公告入口：实时未读自动提醒，详情首帧才记录对应版本为已读。
library;

import 'dart:async';

import 'package:fl_clash/xboard/widgets/xb_emoji_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_html_svg/flutter_html_svg.dart';
import 'package:flutter_html_table/flutter_html_table.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/xb_notice.dart';
import '../providers/notice_provider.dart';
import '../providers/display_snapshot.dart';
import '../providers/auth_state_provider.dart';
import '../providers/xboard_providers.dart';
import '../config/xboard_config.dart';
import '../util/format.dart' show xbDateMinute;
import '../util/html_link.dart';
import '../util/html_text.dart' show kXbEmojiClass;
import '../util/notice_html.dart';
import 'xb_ui_kit.dart' show XbGradientAction;
import 'xb_network_read_recovery.dart';
import 'xb_html_contrast.dart' show xbReadableHtmlColor;
import 'xb_theme.dart' show XbTokens, xbShowDialog;

Future<void> _showNoticeDialog(BuildContext context, WidgetBuilder builder) =>
    xbShowDialog<void>(
      context: context,
      brandColor: Color(XboardConfig.current.brandColor),
      customLayout: true,
      builder: builder,
    );

// Prompt suppression is session-only. Reading a detail is persisted separately.
typedef _Progress = ({String owner, Map<int, int> prompted, Map<int, int> read});
final _progress = NotifierProvider<_NoticeProgress, _Progress>(_NoticeProgress.new);

class _NoticeProgress extends Notifier<_Progress> {
  @override
  _Progress build() {
    ref.watch(authStateProvider);
    ref.watch(displaySnapshotKeyProvider);
    return (owner: '', prompted: {}, read: {});
  }

  void shown(XbNoticeState feed) {
    final versions = <int, int>{if (state.owner == feed.userIdHash) ...state.prompted};
    for (final notice in feed.notices) {
      if ((versions[notice.id] ?? -1) < notice.updatedAt) {
        versions[notice.id] = notice.updatedAt;
      }
    }
    state = (
      owner: feed.userIdHash,
      prompted: versions,
      read: state.owner == feed.userIdHash ? state.read : {},
    );
  }

  void opened(XbNoticeState feed, XbNotice n) {
    state = (
      owner: feed.userIdHash,
      prompted: state.prompted,
      read: {...state.read, n.id: n.updatedAt},
    );
  }
}

final noticeClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

/// Root dialogs cover the shell but do not change its nested home route.
class XbNoticeVisibility extends InheritedWidget {
  const XbNoticeVisibility({super.key, required this.visible, this.deferPrompt = false, required super.child});
  final bool visible;
  final bool deferPrompt;

  @override
  bool updateShouldNotify(XbNoticeVisibility oldWidget) =>
      oldWidget.visible != visible || oldWidget.deferPrompt != deferPrompt;
}

/// 首页标题旁的未读公告入口。
class XbNoticePill extends ConsumerStatefulWidget {
  const XbNoticePill({super.key, this.large = false, this.slotBuilder});

  final bool large;
  /// Keep the feed's recovery listener and polling timer mounted while the
  /// home header temporarily displays a different action.
  final Widget Function(Widget pill)? slotBuilder;

  @override
  ConsumerState<XbNoticePill> createState() => _XbNoticePillState();
}

class _XbNoticePillState extends ConsumerState<XbNoticePill> {
  bool _opening = false;
  bool _visible = false;
  bool _deferPrompt = false;
  late final NoticeReadGate _gate;
  Timer? _timer;
  late final DateTime Function() _now;
  DateTime? _success, _retryAt;
  int _failures = 0;
  XbNoticeState? _last;
  Object? _owner;
  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  bool get _active =>
      mounted &&
      _visible &&
      _foreground &&
      !_opening &&
      ref.read(authStateProvider) == AuthState.authenticated &&
      ref.read(bootstrapReadyProvider);

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _gate = ref.read(noticeReadGateProvider);
    _now = ref.read(noticeClockProvider);
    _lifecycle = AppLifecycleListener(
      onStateChange: (_) {
        _gate.setVisible(this, _visible && _foreground);
        _schedule(returning: true);
        if (mounted && _foreground) setState(() {});
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = context.dependOnInheritedWidgetOfExactType<XbNoticeVisibility>();
    _deferPrompt = shell?.deferPrompt ?? false;
    final visible =
        shell?.visible != false &&
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.of(context)?.isCurrent != false;
    if (visible != _visible) {
      _visible = visible;
      _gate.setVisible(this, visible && _foreground);
      _timer?.cancel();
      if (visible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _schedule(returning: true);
        });
      }
    }
  }

  void _schedule({bool returning = false}) {
    _timer?.cancel();
    if (!_active) return;
    final state = ref.read(noticeStateProvider);
    if (state.isLoading || (state.hasError && !xbIsRecoverableReadError(state.error))) {
      return;
    }
    final now = _now();
    final due = _retryAt ?? (_success ?? now).add(const Duration(minutes: 5));
    final onReturn =
        returning &&
        _retryAt == null &&
        _success != null &&
        now.difference(_success!) >= const Duration(minutes: 1);
    _timer = Timer(onReturn || !due.isAfter(now) ? Duration.zero : due.difference(now), () {
      if (_active && !ref.read(noticeStateProvider).isLoading) {
        ref.invalidate(noticeStateProvider);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _gate.setVisible(this, false);
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _open(XbNoticeState feed, {bool automatic = false}) async {
    if (!mounted || _opening) return;
    _opening = true;
    _timer?.cancel();
    final revision = ref.read(authStateProvider.notifier).sessionRevision;
    final snapshotKey = ref.read(displaySnapshotKeyProvider);
    try {
      await _showNoticeDialog(
        context,
        (_) => Consumer(
          builder: (_, dialogRef, _) {
            bool current() =>
                dialogRef.read(authStateProvider) == AuthState.authenticated &&
                dialogRef.read(authStateProvider.notifier).sessionRevision == revision &&
                dialogRef.read(displaySnapshotKeyProvider) == snapshotKey;
            dialogRef.watch(authStateProvider);
            dialogRef.watch(displaySnapshotKeyProvider);
            if (!current()) {
              return const _NoticeDialog(
                key: ValueKey('session-changed'),
                notices: [],
                unread: {},
                automatic: false,
                status: '账号状态已变化，请关闭后重试。',
              );
            }
            final progress = dialogRef.watch(_progress);
            final ids = {...feed.unreadIds};
            if (progress.owner == feed.userIdHash) {
              ids.removeWhere(
                (id) =>
                    feed.notices.any((n) => n.id == id && (progress.read[id] ?? -1) >= n.updatedAt),
              );
            }
            return _NoticeDialog(
              notices: feed.notices,
              unread: ids,
              automatic: automatic,
              onShown: () {
                if (current()) dialogRef.read(_progress.notifier).shown(feed);
              },
              onRead: (n) {
                if (!current()) return;
                dialogRef.read(_progress.notifier).opened(feed, n);
                unawaited(
                  dialogRef.read(noticeReadStoreProvider).markRead([
                    n,
                  ], userIdHash: feed.userIdHash),
                );
              },
            );
          },
        ),
      );
    } finally {
      _opening = false;
      if (mounted) {
        _schedule(returning: true);
        setState(() {}); // A newer notice may have arrived while this sheet was open.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pill = _buildPill(context);
    return widget.slotBuilder?.call(pill) ?? pill;
  }

  Widget _buildPill(BuildContext context) {
    final auth = ref.watch(authStateProvider);
    final owner = (
      auth,
      ref.read(authStateProvider.notifier).sessionRevision,
      ref.watch(displaySnapshotKeyProvider),
    );
    if (_owner != owner) {
      _owner = owner;
      _last = null;
      _success = null;
      _retryAt = null;
      _failures = 0;
      _timer?.cancel();
    }
    final result = ref.watch(noticeStateProvider);
    final disk = ref.watch(noticeDiskSnapshotProvider).asData?.value;
    if (!result.isLoading && !result.hasError && result.asData != null) {
      _last = result.asData!.value;
    }
    ref.listen(noticeStateProvider, (_, next) {
      if (next.isLoading) return;
      if (next.hasError) {
        _failures = (_failures + 1).clamp(1, 6);
        _retryAt = _now().add(Duration(minutes: (1 << (_failures - 1)).clamp(1, 30)));
        if (!xbIsRecoverableReadError(next.error)) _last = null;
      } else {
        _success = _now();
        _retryAt = null;
        _failures = 0;
      }
      _schedule();
    });
    xbListenForPendingReadRecovery(
      context,
      ref,
      state: () => ref.read(noticeStateProvider),
      future: () => ref.read(noticeStateProvider.future),
      current: () => _active,
      retry: () => ref.invalidate(noticeStateProvider),
    );
    if (auth != AuthState.authenticated) return const SizedBox.shrink();
    final s = result.hasError && !xbIsRecoverableReadError(result.error) ? null : _last ?? disk;
    final progress = ref.watch(_progress);
    if (s == null || s.notices.isEmpty) return const SizedBox.shrink();
    final sameOwner = progress.owner == s.userIdHash;
    final unread = s.notices
        .where(
          (n) =>
              s.unreadIds.contains(n.id) &&
              (!sameOwner || (progress.read[n.id] ?? -1) < n.updatedAt),
        )
        .toList();
    if (unread.any((n) => !sameOwner || (progress.prompted[n.id] ?? -1) < n.updatedAt) &&
        _active && !_deferPrompt &&
        !result.isLoading &&
        identical(result.asData?.value, s)) {
      final revision = ref.read(authStateProvider.notifier).sessionRevision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_active || _deferPrompt ||
            revision != ref.read(authStateProvider.notifier).sessionRevision ||
            ref.read(availableUpdateProvider) != null ||
            ModalRoute.of(context)?.isCurrent == false ||
            ModalRoute.of(Navigator.of(context).context)?.isCurrent == false) {
          return;
        }
        final latest = ref.read(noticeStateProvider);
        if (!latest.isLoading && identical(latest.asData?.value, s)) {
          unawaited(_open(s, automatic: true));
        }
      });
    }
    return TextButton.icon(
      onPressed: () => _open(s),
      style: TextButton.styleFrom(
        padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 0, 8),
        alignment: AlignmentDirectional.centerEnd,
      ),
      icon: const Icon(Icons.campaign_outlined, size: 16),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('查看公告', style: TextStyle(fontSize: widget.large ? 14 : 13)),
          if (unread.isNotEmpty)
            Padding(padding: const EdgeInsets.only(left: 4), child: _UnreadDot()),
        ],
      ),
    );
  }
}

class _UnreadDot extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Semantics(
    label: '未读',
    child: Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary,
        shape: BoxShape.circle,
      ),
    ),
  );
}

/// Standalone preview of the same list/detail route.
Future<void> showXbNoticeSheet(BuildContext context, List<XbNotice> notices) => _showNoticeDialog(
  context,
  (_) => _NoticeDialog(
    notices: notices,
    unread: {for (final n in notices) n.id},
    automatic: false,
  ),
);

class _NoticeDialog extends StatefulWidget {
  const _NoticeDialog({
    super.key,
    required this.notices,
    required this.unread,
    required this.automatic,
    this.onShown,
    this.onRead,
    this.status,
  });
  final List<XbNotice> notices;
  final Set<int> unread;
  final bool automatic;
  final String? status;
  final VoidCallback? onShown;
  final ValueChanged<XbNotice>? onRead;
  @override
  State<_NoticeDialog> createState() => _NoticeDialogState();
}

class _NoticeDialogState extends State<_NoticeDialog> {
  static int newestFirst(XbNotice a, XbNotice b) {
    final byDate = b.createdAt.compareTo(a.createdAt);
    return byDate != 0 ? byDate : b.id.compareTo(a.id);
  }

  @override
  void initState() {
    super.initState();
    if (widget.automatic) {
      final unread = widget.notices.where((n) => widget.unread.contains(n.id)).toList()
        ..sort(newestFirst);
      if (unread.isNotEmpty) {
        detail = unread.first;
        markAfterDisplay(unread.first);
      }
    }
  }

  late bool onlyUnread = widget.automatic;
  XbNotice? detail;
  final _detailScroll = ScrollController();
  final opened = <int, int>{};
  bool reported = false;
  @override
  void dispose() {
    _detailScroll.dispose();
    super.dispose();
  }

  void select(XbNotice n) {
    setState(() => detail = n);
    markAfterDisplay(n);
  }

  void markAfterDisplay(XbNotice n) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || detail != n || ModalRoute.of(context)?.isCurrent != true ||
          !widget.unread.contains(n.id) || (opened[n.id] ?? -1) >= n.updatedAt) {
        return;
      }
      setState(() => opened[n.id] = n.updatedAt);
      widget.onRead?.call(n);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!reported && widget.onShown != null) {
      reported = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          widget.onShown?.call();
        }
      });
    }
    final all = [...widget.notices]..sort(newestFirst);
    final unread = all
        .where((n) => widget.unread.contains(n.id) && (opened[n.id] ?? -1) < n.updatedAt)
        .toList();
    final rows = onlyUnread ? unread : all;
    final n = detail;
    return Builder(
        builder: (ctx) {
          final t = XbTokens.of(ctx);
          final brand = Theme.of(ctx).colorScheme.primary;
          final surface = Color.alphaBlend(brand.withValues(alpha: .05), t.sf2);
          return LayoutBuilder(
            builder: (_, bounds) => Dialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16),
              backgroundColor: t.sf2,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              child: ConstrainedBox(
                key: const ValueKey('notice-dialog-surface'),
                constraints: BoxConstraints(maxWidth: 540, maxHeight: bounds.maxHeight * .7),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _NoticeHeader(onBack: n == null ? null : () => setState(() => detail = null)),
                      if (n == null)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border(bottom: BorderSide(color: t.hair)),
                          ),
                          child: Row(
                            children: [
                              for (final filter in [false, true])
                                MergeSemantics(
                                  child: Semantics(
                                    selected: onlyUnread == filter,
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: onlyUnread == filter ? brand : t.onv,
                                      ),
                                      onPressed: () => setState(() => onlyUnread = filter),
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          border: Border(
                                            bottom: BorderSide(
                                              width: 2,
                                              color: onlyUnread == filter
                                                  ? brand
                                                  : Colors.transparent,
                                            ),
                                          ),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(vertical: 4),
                                          child: Text(filter ? '未读 ${unread.length}' : '全部'),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      Flexible(
                        child: n != null
                            ? RawScrollbar(
                                controller: _detailScroll,
                                thumbVisibility: true,
                                scrollbarOrientation: ScrollbarOrientation.right,
                                thickness: 4,
                                radius: const Radius.circular(2),
                                thumbColor: t.onv.withValues(alpha: .65),
                                child: ScrollConfiguration(
                                  behavior: ScrollConfiguration.of(ctx).copyWith(scrollbars: false),
                                  child: SingleChildScrollView(
                                    key: PageStorageKey('detail-${n.id}'),
                                    controller: _detailScroll,
                                    padding: const EdgeInsets.only(right: 8),
                                    child: ScrollConfiguration(
                                      behavior: ScrollConfiguration.of(ctx),
                                      child: _NoticeItem(
                                        notice: n,
                                        quoteBg: surface,
                                        linkInk: xbReadableHtmlColor(
                                          xbReadableHtmlColor(brand, t.sf2),
                                          surface,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            : SingleChildScrollView(
                                key: PageStorageKey('list-$onlyUnread'),
                                child: rows.isEmpty
                                    ? Padding(
                                        padding: const EdgeInsets.all(20),
                                        child: onlyUnread && all.isNotEmpty && widget.status == null
                                            ? Column(mainAxisSize: MainAxisSize.min, children: [
                                                Icon(Icons.mark_email_read_outlined, color: t.onOk, size: 32),
                                                const SizedBox(height: XbTokens.s2),
                                                Semantics(liveRegion: true, child: const Text('公告已全部读完')),
                                                TextButton.icon(
                                                  onPressed: () => setState(() => onlyUnread = false),
                                                  label: const Text('查看全部公告'),
                                                  icon: const Icon(Icons.arrow_forward, size: 16),
                                                ),
                                              ])
                                            : Center(child: Text(widget.status ?? '暂无公告')),
                                      )
                                    : Column(
                                        children: [
                                          for (final row in rows) ...[
                                            if (row != rows.first)
                                              Divider(height: 1, thickness: 1, color: t.hair),
                                            _NoticeRow(
                                              notice: row,
                                              unread: unread.contains(row),
                                              onTap: () => select(row),
                                            ),
                                          ],
                                        ],
                                      ),
                              ),
                      ),
                      const SizedBox(height: 10),
                      XbGradientAction(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('我知道了'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
    );
  }
}

class _NoticeHeader extends StatelessWidget {
  const _NoticeHeader({required this.onBack});
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final title = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Center(
        child: Text(
          onBack == null ? '公告列表' : '公告详情',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      ),
    );
    if (onBack == null) return title;
    final back = Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton.icon(
        icon: const Icon(Icons.chevron_left, size: 16),
        label: const Text('返回列表'),
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
        onPressed: onBack,
      ),
    );
    // Equal side columns keep the title centered. If the leading control
    // doesn't fit, put it on its own line instead of shrinking the type.
    return LayoutBuilder(
      builder: (context, bounds) {
        final scale = MediaQuery.textScalerOf(context);
        final backWidth = 4 * scale.scale(14) + 32;
        if (bounds.maxWidth < 2 * backWidth + 4 * scale.scale(18)) {
          return Column(mainAxisSize: MainAxisSize.min, children: [back, title]);
        }
        return Row(
          children: [
            Expanded(child: back),
            title,
            const Spacer(),
          ],
        );
      },
    );
  }
}

class _NoticeRow extends StatelessWidget {
  const _NoticeRow({required this.notice, required this.unread, required this.onTap});
  final XbNotice notice;
  final bool unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = XbTokens.of(context);
    final published = notice.createdAt.toLocal();
    final scale = MediaQuery.textScalerOf(context);
    final title = XbEmojiText(
      notice.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
        color: t.on,
      ),
    );
    final date = Text(
      '${published.month}月${published.day}日发布',
      textAlign: TextAlign.end,
      style: TextStyle(
        fontSize: 12,
        color: t.onv,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    final trailing = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(width: 7, child: unread ? _UnreadDot() : null),
        const SizedBox(width: 8),
        SizedBox(width: scale.scale(12) * 7, child: date),
        const SizedBox(width: 6),
        Icon(Icons.chevron_right, size: 15, color: t.onv),
      ],
    );
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: LayoutBuilder(
            builder: (_, bounds) {
              if (bounds.maxWidth < scale.scale(14) * 4 + scale.scale(12) * 7 + 44) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    title,
                    Align(alignment: AlignmentDirectional.centerEnd, child: trailing),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: title),
                  const SizedBox(width: 8),
                  trailing,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 单条公告：标题行(标题 ←→ 日期) + flutter_html 富文本正文（复用 §6.5 框架）。
class _NoticeItem extends ConsumerWidget {
  const _NoticeItem({required this.notice, required this.quoteBg, required this.linkInk});

  final XbNotice notice;
  final Color quoteBg;
  final Color linkInk;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = XbTokens.of(context);
    final brand = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          XbEmojiText(
            notice.title,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: t.on),
          ),
          Text(
            '发布时间：${xbDateMinute(notice.createdAt.toLocal())}',
            style: TextStyle(fontSize: 12, color: t.onv),
          ),
          const SizedBox(height: 8),
          // 正文：emoji 分流 + 正文清洗（§6.5）；链接走统一框架（base=当前 API endpoint）。
          Html(
            data: noticeDetailHtml(notice.content, ref.watch(apiEndpointProvider)),
            style: {
              'body': Style(
                margin: Margins.zero,
                padding: HtmlPaddings.zero,
                fontSize: FontSize(13),
                lineHeight: const LineHeight(1.65),
                color: t.on,
              ),
              'h4': Style(
                fontSize: FontSize(13.5),
                fontWeight: FontWeight.w700,
                margin: Margins.only(top: 10, bottom: 4),
              ),
              'p': Style(margin: Margins.symmetric(vertical: 6)),
              'ul': Style(
                margin: Margins.symmetric(vertical: 6),
                padding: HtmlPaddings.only(left: 20),
              ),
              'li': Style(margin: Margins.symmetric(vertical: 2)),
              'strong': Style(fontWeight: FontWeight.w700, color: linkInk),
              'a': Style(color: linkInk, textDecoration: TextDecoration.none),
              'blockquote': Style(display: Display.block, color: t.onv),
              '.notice-warning': Style(
                display: Display.block,
                padding: HtmlPaddings.all(10),
                backgroundColor: Color.alphaBlend(XbTokens.warn.withValues(alpha: .12), t.sf2),
                border: const Border(left: BorderSide(color: XbTokens.warn, width: 3)),
                color: t.onWarn,
              ),
              'td': Style(
                padding: HtmlPaddings.all(6),
                border: Border.all(color: t.line),
              ),
              'th': Style(
                padding: HtmlPaddings.all(6),
                border: Border.all(color: t.line),
                backgroundColor: t.sfc,
              ),
              'code': Style(fontFamily: 'JetBrainsMono', fontSize: FontSize(12)),
              '.$kXbEmojiClass': Style(fontFamily: 'Twemoji'),
            },
            // flutter_html 3.0.0 的普通 inline TextSpan 不绘制内边距/圆角；
            // 沿用解析后的子 spans，保留内嵌链接、强调和 emoji。
            extensions: [
              const _ScrollableNoticeTable(),
              TagWrapExtension(
                tagsToWrap: {'img', 'svg'},
                builder: (image) => Semantics(
                  button: true,
                  label: '放大图片',
                  child: GestureDetector(
                    onTap: () => _showNoticeImage(context, ref, image),
                    child: image,
                  ),
                ),
              ),
              const SvgHtmlExtension(),
              TagExtension.inline(
                tagsToExtend: const {'code', 'blockquote'},
                builder: (ctx) {
                  final code = ctx.elementName == 'code';
                  final content = Text.rich(
                    TextSpan(
                      style: ctx.style!.generateTextStyle(),
                      children: ctx.inlineSpanChildren!,
                    ),
                  );
                  return WidgetSpan(
                    alignment: code ? PlaceholderAlignment.baseline : PlaceholderAlignment.bottom,
                    baseline: TextBaseline.alphabetic,
                    child: code
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: t.sfc,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: content,
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: ClipRRect(
                              borderRadius: const BorderRadius.horizontal(
                                right: Radius.circular(8),
                              ),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                                decoration: BoxDecoration(
                                  color: quoteBg,
                                  border: Border(
                                    left: BorderSide(
                                      width: 3,
                                      color: Color.lerp(brand, t.line, .5)!,
                                    ),
                                  ),
                                ),
                                child: content,
                              ),
                            ),
                          ),
                  );
                },
              ),
            ],
            onLinkTap: (url, _, _) => openHtmlLink(url, base: ref.read(apiEndpointProvider)),
          ),
        ],
      ),
    );
  }
}

class _ScrollableNoticeTable extends TableHtmlExtension {
  const _ScrollableNoticeTable();

  @override
  InlineSpan build(ExtensionContext context) {
    final span = super.build(context);
    if (context.elementName != 'table' || span is! WidgetSpan) return span;
    return WidgetSpan(
      child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: span.child),
    );
  }
}

void _showNoticeImage(BuildContext context, WidgetRef ref, Widget image) {
  final revision = ref.read(authStateProvider.notifier).sessionRevision;
  final owner = ref.read(displaySnapshotKeyProvider);
  unawaited(
    _showNoticeDialog(
      context,
      (ctx) => Consumer(
        builder: (_, viewerRef, _) {
          final visible =
              viewerRef.watch(authStateProvider) == AuthState.authenticated &&
              viewerRef.watch(displaySnapshotKeyProvider) == owner &&
              viewerRef.read(authStateProvider.notifier).sessionRevision == revision;
          return Dialog.fullscreen(
            backgroundColor: Colors.black,
            child: SafeArea(
              child: Stack(
                children: [
                  if (visible)
                    Positioned.fill(
                      child: InteractiveViewer(
                        maxScale: 6,
                        child: LayoutBuilder(
                          builder: (_, bounds) => FittedBox(
                            fit: BoxFit.contain,
                            child: ConstrainedBox(constraints: bounds.loosen(), child: image),
                          ),
                        ),
                      ),
                    ),
                  PositionedDirectional(
                    top: 4,
                    end: 4,
                    child: IconButton(
                      tooltip: '关闭图片',
                      color: Colors.white,
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
}
