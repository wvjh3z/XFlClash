import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:math' as math;

import 'package:emoji_regex/emoji_regex.dart';
import 'package:fl_clash/enum/enum.dart' show CoreStatus;
import 'package:fl_clash/providers/app.dart' show coreStatusProvider;
import 'package:fl_clash/ui/icons/icons.dart' show AppGlyphs, GlyphIcon;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderListenableSelect;
import 'package:material_ui/material_ui.dart' as material;
import 'package:prism_ui/prism_ui.dart' as prism;

import '../../widgets/xb_theme.dart' show XbTokens;
import 'xb_nodes_adapter.dart' show XbGroupSummary;

// Invalidate toolbar progress on the disconnect edge, even if the old
// native requests have not returned by the time the Core reconnects.
final xbGroupCoreConnected = coreStatusProvider.select(
  (status) => status == CoreStatus.connected,
);

enum XbGroupPolicy {
  rule, global;

  static final _emoji = emojiRegex();

  bool allows(String name) => this != global || name == 'GLOBAL';
  String? badge(String name) => switch ((this, name)) {
    (global, 'GLOBAL') => '唯一策略',
    (rule, _) when name.contains('手动选择') && name.replaceAll(_emoji, '').trim() == '手动选择' => '主策略',
    _ => null,
  };
}

/// Uses the pinned upstream Prism popup, press surfaces and page transition.
/// The strip's measurements/reveal follow v0.9.3 views/proxies/group_tabs.dart;
/// ownership guards remain local so no upstream popup/source patch is needed.
class XbGroupTabs extends StatelessWidget {
  const XbGroupTabs({
    super.key,
    required this.groups,
    required this.selected,
    required this.onSelected,
    required this.groupBuilder,
    this.targetNonce = 0,
    this.policy = XbGroupPolicy.rule,
    this.header,
    this.headerBuilder,
    this.toolbarBuilder,
  });

  final List<XbGroupSummary> groups;
  final String selected;
  final ValueChanged<String> onSelected;
  final Widget Function(BuildContext context, XbGroupSummary group)
  groupBuilder;
  final int targetNonce;
  final XbGroupPolicy policy;
  final Widget? header;
  final Widget Function(BuildContext, XbGroupSummary)? headerBuilder;
  final Widget Function(BuildContext, XbGroupSummary, Widget)? toolbarBuilder;

  @override
  Widget build(BuildContext context) {
    if (groups.isEmpty) return const SizedBox.shrink();
    final brand = material.Theme.of(context);
    final native = prism.Theme.of(context);
    final colors = brand.colorScheme;
    return prism.Theme(
      data: native.copyWith(
        platform: brand.platform,
        fontFamily: brand.textTheme.bodyMedium?.fontFamily,
        fontFamilyFallback: brand.textTheme.bodyMedium?.fontFamilyFallback,
        colorScheme: native.colorScheme.copyWith(
          brightness: colors.brightness,
          primary: colors.primary,
          onPrimary: colors.onPrimary,
          surface: brand.scaffoldBackgroundColor,
          // Prism 的浅色 Card 读取 surfaceBright，不能残留宿主配色。
          surfaceBright: colors.brightness == material.Brightness.light
              ? colors.surfaceBright
              : native.colorScheme.surfaceBright,
          onSurface: colors.onSurface,
          onSurfaceVariant: colors.onSurfaceVariant,
          // Prism uses surfaceContainer for a light page, not for the inset.
          surfaceContainer: colors.brightness == material.Brightness.light
              ? brand.scaffoldBackgroundColor
              : colors.surfaceContainer,
          surfaceContainerLow: colors.surfaceContainerLow,
          surfaceContainerHigh: colors.surfaceContainerHigh,
          surfaceContainerHighest: colors.surfaceContainerHighest,
          outline: colors.outline,
          outlineVariant: colors.outlineVariant,
        ),
      ),
      child: _GroupPager(
        // Names/order changes retire the whole local menu owner and controller.
        // A menu opened against an old list cannot choose a different new group.
        key: ValueKey(jsonEncode(groups.map((group) => group.name).toList())),
        groups: groups,
        selected: selected,
        onSelected: onSelected,
        groupBuilder: groupBuilder,
        targetNonce: targetNonce,
        policy: policy,
        header: header,
        headerBuilder: headerBuilder,
        toolbarBuilder: toolbarBuilder,
      ),
    );
  }
}

class _GroupPager extends StatefulWidget {
  const _GroupPager({
    super.key,
    required this.groups,
    required this.selected,
    required this.onSelected,
    required this.groupBuilder,
    required this.targetNonce,
    required this.policy,
    required this.header,
    required this.headerBuilder,
    required this.toolbarBuilder,
  });

  final List<XbGroupSummary> groups;
  final String selected;
  final ValueChanged<String> onSelected;
  final Widget Function(BuildContext, XbGroupSummary) groupBuilder;
  final int targetNonce;
  final XbGroupPolicy policy;
  final Widget? header;
  final Widget Function(BuildContext, XbGroupSummary)? headerBuilder;
  final Widget Function(BuildContext, XbGroupSummary, Widget)? toolbarBuilder;

  @override
  State<_GroupPager> createState() => _GroupPagerState();
}

class _GroupPagerState extends State<_GroupPager>
    with SingleTickerProviderStateMixin {
  final _navigator = GlobalKey<NavigatorState>();
  final _menuOpen = ValueNotifier(false);
  late final _GroupMenuObserver _menuObserver;
  bool _disposing = false;
  late final _OwnedTabController _controller;
  late String _reported;
  bool _syncing = false;
  int _generation = 0;

  int get _selectedIndex {
    final index = widget.groups.indexWhere(
      (group) => group.name == widget.selected,
    );
    return index < 0 ? 0 : index;
  }

  @override
  void initState() {
    super.initState();
    _menuObserver = _GroupMenuObserver((open) {
      if (!_disposing && mounted) _menuOpen.value = open;
    });
    _reported = widget.groups[_selectedIndex].name;
    _controller = _OwnedTabController(
      initialIndex: _selectedIndex,
      length: widget.groups.length,
      vsync: this,
    )..addListener(_selectionChanged);
  }

  void _selectionChanged() {
    if (!mounted || _syncing) return;
    final name = widget.groups[_controller.index].name;
    if (name == _reported) return;
    _reported = name;
    final generation = ++_generation;
    // Like upstream ProxiesTabView, publish outside layout/scroll notification
    // dispatch. A newer swipe/target or retired owner invalidates this report.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          generation == _generation &&
          widget.groups[_controller.index].name == name) {
        widget.onSelected(name);
      }
    });
  }

  @override
  void didUpdateWidget(_GroupPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selected == widget.selected &&
        oldWidget.targetNonce == widget.targetNonce) {
      return;
    }
    final generation = ++_generation;
    final index = _selectedIndex;
    _reported = widget.groups[index].name;
    final externalTarget =
        oldWidget.targetNonce != widget.targetNonce ||
        _controller.index != index;
    if (_controller.index != index) {
      _syncing = true;
      _controller.animateTo(index);
      _syncing = false;
    }
    // External navigation (e.g. the home line card) invalidates an open menu's
    // checked snapshot. Close only this local navigator's popup, after build.
    if (externalTarget && (_navigator.currentState?.canPop() ?? false)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && generation == _generation) {
          _navigator.currentState?.popUntil((route) => route.isFirst);
        }
      });
    }
  }

  @override
  void dispose() {
    _disposing = true;
    _generation++;
    _controller.removeListener(_selectionChanged);
    _controller.dispose();
    _menuOpen.dispose();
    super.dispose();
  }

  Widget _strip({bool toolbar = false}) => _GroupStrip(
    controller: _controller,
    names: [for (final group in widget.groups) group.name],
    toolbar: toolbar,
    menuOpen: _menuOpen,
    hasPolicyControls: widget.policy == XbGroupPolicy.global ||
        widget.groups.any((group) => widget.policy.badge(group.name) != null),
    policy: widget.policy,
  );

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _menuOpen,
    builder: (context, open, child) => TapRegion(
      enabled: open,
      consumeOutsideTaps: true,
      onTapOutside: (_) {
        final navigator = _navigator.currentState;
        if (navigator != null && navigator.canPop()) navigator.pop();
      },
      child: child!,
    ),
    child: NavigatorPopHandler<void>(
      onPopWithResult: (_) => _navigator.currentState?.pop(),
      child: Navigator(
        key: _navigator,
        observers: [_menuObserver],
        pages: [
          _GroupRootPage(
            key: const ValueKey('brand-group-pager'),
            child: Column(
              children: [
                if (widget.toolbarBuilder != null)
                  AnimatedBuilder(
                    animation: _controller,
                    child: _strip(toolbar: true),
                    builder: (context, strip) => widget.toolbarBuilder!(
                      context,
                      widget.groups[_controller.index],
                      strip!,
                    ),
                  )
                else if (widget.headerBuilder != null)
                  AnimatedBuilder(
                    animation: _controller,
                    builder: (context, _) => widget.headerBuilder!(
                      context,
                      widget.groups[_controller.index],
                    ),
                  )
                else if (widget.header != null)
                  widget.header!,
                if (widget.toolbarBuilder == null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _strip(),
                  ),
                Expanded(
                  child: widget.policy == XbGroupPolicy.global
                      ? widget.groupBuilder(context, widget.groups[_selectedIndex])
                      : prism.TabBarView(
                    controller: _controller,
                    children: [
                      for (final group in widget.groups)
                        KeyedSubtree(
                          key: ValueKey(group.name),
                          child: Builder(
                            builder: (context) =>
                                widget.groupBuilder(context, group),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        onDidRemovePage: (_) {},
      ),
    ),
  );
}

class _GroupMenuObserver extends NavigatorObserver {
  _GroupMenuObserver(this.onChanged);
  final ValueChanged<bool> onChanged;
  final _menus = <Route<dynamic>>{};

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route.settings is! Page) {
      _menus.add(route);
      onChanged(true);
    }
  }

  void _retire(Route<dynamic> route) {
    if (!_menus.contains(route)) return;
    void finish() {
      _menus.remove(route);
      onChanged(_menus.isNotEmpty);
    }

    if (route is TransitionRoute<dynamic>) {
      // Keep outside taps consumed until the returning popup has landed.
      unawaited(route.completed.whenComplete(finish));
    } else {
      finish();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _retire(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _retire(route);
}

/// The local navigator owns popups, not the shell's content page. A repeated
/// menu action before repaint must not consume the page under the popup.
class _GroupRootPage extends Page<void> {
  const _GroupRootPage({super.key, required this.child});
  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => _GroupRootRoute<void>(this);
}

class _GroupRootRoute<T> extends PageRoute<T> {
  _GroupRootRoute(_GroupRootPage page) : super(settings: page);

  @override
  Duration get transitionDuration => Duration.zero;
  @override
  bool get maintainState => true;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool didPop(T? result) {
    // Navigator marks an entry "popping" before calling didPop; isFirst can
    // already be false then. Identify our content page by its stable settings.
    if (settings is _GroupRootPage) return false;
    return super.didPop(result);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => (settings as _GroupRootPage).child;
}

/// Upstream popup selection is deferred until its closing animation finishes.
/// A retired owner must ignore that callback rather than animate a dead ticker.
class _OwnedTabController extends prism.TabController {
  _OwnedTabController({
    required super.initialIndex,
    required super.length,
    required super.vsync,
  });

  bool _disposed = false;

  @override
  void animateTo(int value, {Duration? duration, Curve curve = Curves.ease}) {
    if (_disposed || value < 0 || value >= length) return;
    super.animateTo(value, duration: duration, curve: curve);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Label-only adaptation of the upstream GroupTabs strip. All menu rendering,
/// opening/return springs, selection checkmarks and press tracking are Prism's.
class _GroupStrip extends StatefulWidget {
  const _GroupStrip({
    required this.controller,
    required this.names,
    required this.toolbar,
    required this.menuOpen,
    required this.policy,
    required this.hasPolicyControls,
  });
  final bool toolbar;
  final bool hasPolicyControls;
  final XbGroupPolicy policy;
  final ValueNotifier<bool> menuOpen;
  final prism.TabController controller;
  final List<String> names;

  @override
  State<_GroupStrip> createState() => _GroupStripState();
}

class _GroupStripState extends State<_GroupStrip> {
  final _scroll = ScrollController();
  final _hasMore = ValueNotifier(false);
  final _fade = ValueNotifier(0.0);
  late final _selected = ValueNotifier(widget.controller.index);
  _GroupExtents? _extents;
  double? _toolbarWidth;

  double _badgeInset(BuildContext context) => !widget.hasPolicyControls
      ? 0 : MediaQuery.textScalerOf(context).scale(10) * .65 + 1;

  @override
  void initState() {
    super.initState();
    widget.controller.animation!.addListener(_followSelection);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(jump: true));
  }

  @override
  void dispose() {
    widget.controller.animation?.removeListener(_followSelection);
    _scroll.dispose();
    _hasMore.dispose();
    _fade.dispose();
    _selected.dispose();
    super.dispose();
  }

  void _followSelection() {
    final controller = widget.controller;
    final index = controller.indexIsChanging
        ? controller.index
        : controller.animation!.value.round();
    if (_selected.value == index) return;
    _selected.value = index;
    _reveal();
  }

  void _reveal({bool jump = false}) {
    final extents = _extents;
    if (!mounted || extents == null || !_scroll.hasClients) return;
    final position = _scroll.position;
    final index = _selected.value;
    if (!position.hasContentDimensions ||
        index < 0 ||
        index >= extents.widths.length) {
      return;
    }
    final center = 16 + extents.starts[index] + extents.widths[index] / 2;
    final offset = (center - position.viewportDimension / 2).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (jump) {
      position.jumpTo(offset);
    } else {
      unawaited(
        position.animateTo(
          offset,
          duration: prism.commonDuration,
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  bool _metrics(ScrollMetrics metrics) {
    _fade.value = (metrics.extentAfter / 24).clamp(0.0, 1.0);
    final more = metrics.maxScrollExtent > 0;
    if (!widget.toolbar && _hasMore.value != more) {
      _hasMore.value = more;
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(jump: true));
    }
    return false;
  }

  void _select(int index) {
    // PopupMenu invokes this only after the return animation. The strip may
    // already have been retired by a new group list, mode or account.
    if (!mounted || index < 0 || index >= widget.names.length) return;
    if (!widget.policy.allows(widget.names[index])) return;
    widget.controller.animateTo(index);
  }

  Future<void> _openDesktopMenu(BuildContext anchor) async {
    final navigator = Navigator.of(anchor);
    final box = anchor.findRenderObject() as RenderBox;
    final overlay = navigator.overlay!.context.findRenderObject() as RenderBox;
    final index = await material.showGeneralDialog<int>(
      context: anchor,
      useRootNavigator: false,
      barrierDismissible: true,
      barrierLabel: '收起全部分组',
      barrierColor: const Color(0x00000000),
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (context, _, _) => LayoutBuilder(
        builder: (context, bounds) {
          if (!box.attached || !overlay.attached) {
            // A resize can retire the arrow while keeping the pager alive.
            final route = ModalRoute.of(context);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (navigator.mounted && route?.isCurrent == true) {
                navigator.pop();
              }
            });
            return const SizedBox.shrink();
          }
          final corner = box.localToGlobal(
            box.size.bottomRight(Offset.zero),
            ancestor: overlay,
          );
          final platform = material.Theme.of(anchor).platform;
          final mobile = !widget.toolbar &&
              (platform == TargetPlatform.android || platform == TargetPlatform.iOS);
          final scale = MediaQuery.textScalerOf(context);
          final rowHeight = mobile
              ? math.max(44.0, scale.scale(20) + 24)
              : math.max(36.0, scale.scale(20) + 12);
          final inset = mobile ? 8.0 : 4.0;
          var desiredWidth = 200.0;
          if (mobile) {
            desiredWidth = 160;
            for (final (i, name) in widget.names.indexed) {
              final labelWidth = prism.EmojiText.widthOf(context, name, const TextStyle(fontSize: 15));
              final badge = widget.policy.badge(name);
              final badgeWidth = badge == null ? 0.0 :
                  prism.EmojiText.widthOf(context, badge, const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)) + 12;
              desiredWidth = math.max(desiredWidth,
                  labelWidth + badgeWidth + 2 * inset + (i == widget.controller.index ? 48 : 24));
            }
            desiredWidth = math.min(desiredWidth, 280);
          }
          final width = math.min(desiredWidth, bounds.maxWidth);
          final right = (bounds.maxWidth - corner.dx).clamp(
            0.0,
            bounds.maxWidth - width,
          );
          final top = mobile ? math.max(0.0, corner.dy - box.size.height - 8) : corner.dy;
          final available = math.max(0.0, bounds.maxHeight - top);
          return Stack(
            children: [
              Positioned(
                right: right,
                top: top,
                width: width,
                child: _DesktopGroupMenu(
                  names: widget.names,
                  policy: widget.policy,
                  selected: widget.controller.index,
                  availableHeight: mobile ? math.min(available, 7.5 * rowHeight + 2 * inset) : available,
                  rowHeight: rowHeight,
                  inset: inset,
                  onSelect: (i) => navigator.pop(i),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted || index == null) return;
    if (index == widget.controller.index) {
      // Re-selecting does not notify the tab controller.
      _reveal();
    } else {
      _select(index);
    }
  }

  Widget _desktopMoreButton() => Builder(
    builder: (anchor) {
      final colors = material.Theme.of(context).colorScheme;
      return ValueListenableBuilder<bool>(
        valueListenable: widget.menuOpen,
        builder: (_, open, _) => material.Material(
          color: colors.surfaceBright,
          shape: material.CircleBorder(
            side: material.BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: material.IconButton(
            constraints: const BoxConstraints.tightFor(width: 34, height: 34),
            padding: EdgeInsets.zero,
            tooltip: open ? '收起全部分组' : '展开全部分组',
            onPressed: () => _openDesktopMenu(anchor),
            icon: RotatedBox(
              quarterTurns: open ? 2 : 0,
              child: const GlyphIcon(AppGlyphs.chevronDown, size: 15),
            ),
          ),
        ),
      );
    },
  );

  Widget _moreButton() => prism.TonalButtonTheme(
    size: prism.TonalButtonSize.section,
    child: prism.ElasticPress(
      child: prism.PopupAnchor(
        targetBuilder: (open) => prism.IconButton(
          tooltip: '线路分组',
          onPressed: open,
          icon: const GlyphIcon(AppGlyphs.chevronDown),
        ),
        popupBuilder: (_) => prism.PopupMenu(
          maxVisibleItems: 7,
          items: [
            for (final (index, name) in widget.names.indexed)
              prism.PopupMenuItem(
                label: name,
                checked: index == widget.controller.index,
                onPressed: () => _select(index),
              ),
          ],
        ),
      ),
    ),
  );

  Widget _strip(_GroupExtents extents, bool more) {
    final list = _chipList(extents, more);
    if (!widget.hasPolicyControls) return list;
    // Let badges paint above the strip. Its bottom edge and the toolbar's
    // layout height stay fixed, so the inset inside each item moves no chip.
    return LayoutBuilder(builder: (context, bounds) {
      final height = bounds.maxHeight + _badgeInset(context);
      return OverflowBox(
        alignment: Alignment.bottomCenter,
        minHeight: height,
        maxHeight: height,
        child: list,
      );
    });
  }

  Widget _chipList(_GroupExtents extents, bool more) => ListView.custom(
    controller: _scroll,
    scrollDirection: Axis.horizontal,
    padding: EdgeInsetsDirectional.only(start: 16, end: more ? 0 : 16),
    itemExtentBuilder: (index, _) => index < extents.widths.length
        ? extents.widths[index] + (index < widget.names.length - 1 ? 8 : 0)
        : null,
    childrenDelegate: _GroupTabsDelegate(
      (_, index) => Padding(
        padding: EdgeInsetsDirectional.only(
          end: index < widget.names.length - 1 ? 8 : 0,
        ),
        child: ValueListenableBuilder<int>(
          valueListenable: _selected,
          builder: (context, selected, _) {
            final on = selected == index;
            final colors = prism.Theme.of(context).colorScheme;
            final enabled = widget.policy.allows(widget.names[index]);
            final badge = widget.policy.badge(widget.names[index]);
            final Widget chip;
            if (widget.toolbar) {
              chip = material.Material(
                color: colors.surfaceBright,
                shape: material.StadiumBorder(
                  side: material.BorderSide(
                    color: on ? colors.primary : colors.outlineVariant,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: material.Ink(
                  decoration: on
                      ? BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color.alphaBlend(
                                const Color(0x24ffffff),
                                colors.primary,
                              ),
                              colors.primary,
                            ],
                          ),
                        )
                      : null,
                  child: material.InkWell(
                    onTap: enabled ? () => _select(index) : null,
                    child: Center(
                      child: prism.EmojiText(
                        widget.names[index],
                        maxLines: 1,
                        style: prism.AppTextStyle.subheadline
                            .of(context, emphasized: true)
                            .copyWith(
                              color: on ? colors.onPrimary : colors.onSurface,
                            ),
                      ),
                    ),
                  ),
                ),
              );
            } else {
              chip = prism.Card(
                isSelected: on,
                fillsSelection: true,
                shape: prism.AppShape.full,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                onPressed: enabled ? () => _select(index) : null,
                child: AnimatedDefaultTextStyle(
                  duration: prism.midDuration,
                  style: prism.AppTextStyle.subheadline
                      .of(context, emphasized: true)
                      .copyWith(color: on ? colors.onPrimary : colors.onSurfaceVariant),
                  child: prism.EmojiText(widget.names[index], maxLines: 1),
                ),
              );
            }
            if (!widget.hasPolicyControls) return chip;
            return Stack(fit: StackFit.expand, children: [
              Padding(
                padding: EdgeInsets.only(top: _badgeInset(context)),
                child: enabled ? chip : Opacity(opacity: .48, child: chip),
              ),
              if (badge != null)
                PositionedDirectional(top: 0, end: 0, child: IgnorePointer(child: _PolicyBadge(badge))),
            ]);
          },
        ),
      ),
      childCount: widget.names.length,
      extent: extents.total,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final extents = _extents = _GroupExtents.of(
      context,
      widget.names,
      _extents,
    );
    if (widget.toolbar) {
      return LayoutBuilder(
        builder: (context, bounds) {
          final more = extents.total + 32 > bounds.maxWidth;
          if (_toolbarWidth != bounds.maxWidth) {
            _toolbarWidth = bounds.maxWidth;
            WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(jump: true));
          }
          return SizedBox(
            height: 33,
            child: Row(
              children: [
                Expanded(
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context)
                        .copyWith(scrollbars: false),
                    child: _strip(extents, more),
                  ),
                ),
                if (more) _desktopMoreButton(),
              ],
            ),
          );
        },
      );
    }
    return SizedBox(
      height: prism.TonalButtonSize.section.button,
      child: ValueListenableBuilder<bool>(
        valueListenable: _hasMore,
        child: !widget.hasPolicyControls ? _moreButton() : _desktopMoreButton(),
        builder: (context, more, button) => Row(
          children: [
            Expanded(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (event) => _metrics(event.metrics),
                child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: (event) => _metrics(event.metrics),
                  child: ValueListenableBuilder<double>(
                    valueListenable: _fade,
                    child: _strip(extents, more),
                    builder: (context, fade, child) => ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (bounds) =>
                          LinearGradient(
                            begin: AlignmentDirectional.centerStart,
                            end: AlignmentDirectional.centerEnd,
                            colors: [
                              const Color(0xff000000),
                              Color.fromRGBO(0, 0, 0, 1 - fade),
                            ],
                            stops: [math.max(0.0, 1 - 24 / bounds.width), 1],
                          ).createShader(
                            bounds,
                            textDirection: Directionality.of(context),
                          ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
            if (more)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 8, end: 16),
                child: button,
              ),
          ],
        ),
      ),
    );
  }
}

/// Anchored group menu with space for policy badges and disabled rows.
class _DesktopGroupMenu extends StatefulWidget {
  const _DesktopGroupMenu({
    required this.names,
    required this.selected,
    required this.policy,
    required this.availableHeight,
    required this.rowHeight,
    required this.inset,
    required this.onSelect,
  });
  final List<String> names;
  final int selected;
  final XbGroupPolicy policy;
  final double availableHeight;
  final double rowHeight;
  final double inset;
  final ValueChanged<int> onSelect;

  @override
  State<_DesktopGroupMenu> createState() => _DesktopGroupMenuState();
}

class _DesktopGroupMenuState extends State<_DesktopGroupMenu> {
  late final _scroll = ScrollController(initialScrollOffset: _initialOffset());

  double _initialOffset() {
    final maximum = math.max(0.0, widget.names.length * widget.rowHeight + 2 * widget.inset - widget.availableHeight);
    final center = widget.inset + (widget.selected + .5) * widget.rowHeight;
    return (center - widget.availableHeight / 2).clamp(0.0, maximum);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = material.Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: widget.availableHeight),
      child: material.Material(
        key: const ValueKey('desktop-group-menu'),
        color: colors.surfaceBright,
        borderRadius: prism.AppRadius.md,
        clipBehavior: Clip.antiAlias,
        elevation: 4,
        child: ListView.builder(
          controller: _scroll,
          shrinkWrap: true,
          itemExtent: widget.rowHeight,
          padding: EdgeInsets.all(widget.inset),
          itemCount: widget.names.length,
          itemBuilder: (_, i) {
            final selected = i == widget.selected;
            final name = widget.names[i];
            final badge = widget.policy.badge(name);
            final enabled = widget.policy.allows(name);
            return material.ListTile(
              minTileHeight: widget.rowHeight,
              contentPadding: EdgeInsets.symmetric(horizontal: widget.inset == 8 ? 12 : 16),
              dense: true,
              selected: selected,
              enabled: enabled,
              selectedColor: colors.primary,
              shape: material.RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(XbTokens.rGroupMenuItem),
                side: selected
                    ? material.BorderSide(color: colors.primary.withValues(alpha: .21))
                    : material.BorderSide.none,
              ),
              titleTextStyle: TextStyle(
                fontSize: 14,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
              selectedTileColor: colors.primary.withValues(alpha: .07),
              title: Row(children: [
                Flexible(child: prism.EmojiText(name, maxLines: 1, overflow: TextOverflow.ellipsis)),
                if (badge != null)
                  Transform.translate(offset: const Offset(2, -5), child: _PolicyBadge(badge)),
              ]),
              trailing: selected
                  ? material.Icon(material.Icons.check, size: 16, color: colors.primary)
                  : null,
              onTap: enabled ? () => widget.onSelect(i) : null,
            );
          },
        ),
      ),
    );
  }
}

class _PolicyBadge extends StatelessWidget {
  const _PolicyBadge(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: const Color(0xffffedc8),
      border: Border.all(color: const Color(0xffdcb875)),
      borderRadius: BorderRadius.circular(XbTokens.rPolicyBadge),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(text, style: const TextStyle(fontSize: 10, height: 1.3,
          fontWeight: FontWeight.w700, color: Color(0xff69440d))),
    ),
  );
}

class _GroupExtents {
  _GroupExtents(this.key, this.widths) {
    var offset = 0.0;
    for (final width in widths) {
      starts.add(offset);
      offset += width + 8;
    }
  }
  final Object key;
  final List<double> widths;
  final List<double> starts = [];
  double get total => widths.isEmpty ? 0 : starts.last + widths.last;

  static _GroupExtents of(
    BuildContext context,
    List<String> names,
    _GroupExtents? previous,
  ) {
    final style = prism.AppTextStyle.subheadline.of(context, emphasized: true);
    final minimum = prism.Card.minimumOf(context).minWidth;
    final padding = prism.Card.paddingOf(
      context,
      const EdgeInsets.symmetric(horizontal: 16),
    ).horizontal;
    final key = (
      jsonEncode(names),
      style,
      MediaQuery.boldTextOf(context),
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
      Localizations.maybeLocaleOf(context),
      minimum,
      padding,
    );
    if (previous != null && previous.key == key) return previous;
    return _GroupExtents(key, [
      for (final name in names)
        math.max(
          minimum,
          prism.EmojiText.widthOf(context, name, style).ceilToDouble() +
              padding,
        ),
    ]);
  }
}

class _GroupTabsDelegate extends SliverChildBuilderDelegate {
  _GroupTabsDelegate(
    super.builder, {
    required super.childCount,
    required this.extent,
  }) : super(addAutomaticKeepAlives: false);
  final double extent;

  @override
  double? estimateMaxScrollOffset(
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => extent;
}
