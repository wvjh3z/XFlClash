/// 形态 A 连接球（spec `xboard-form-a-ui-revamp` / W3.1 / R2.1·R2.3·R2.4·R2.5·R8.5）。
///
/// **现代扁平风**（非拟物玻璃球，R8.5）：细轨道环 + 留白核心 + 主题色进度环 + 图标/文字表达状态。
/// 已连接用**主题色**（`colorScheme.primary`，非绿色语义色，R2.3）。
///
/// **五态**（读 `XbConnectAdapter.connState`，design 风险②叠加 coreStatus）：
/// - booting：启动中，操作禁用（R2.5），转圈
/// - disconnected：核心留白 + 中性色图标/「未连接」
/// - connecting：主题色进度弧转动（R2.4），操作进行中
/// - connected：主题色完整环 + 主题色图标/「已连接」（R2.3）
/// - paused：中性暂停图标，无已保护提示；点击主动断开。
///
/// **适配层铁律**：本文件在 `lib/xboard/shell/tabs/`，**禁止**直接 import lib/views/**；
/// 一切内核交互经 `XbConnectAdapter`（W2.1）。点击 → 捕获目标、执行门禁、`adapter.setStatus`。
///
/// **文案约束（R2.5）**：不出现「节点 / 优选 / 线路 / 竞速」等技术词。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../widgets/xb_motion.dart';
import '../../../widgets/xb_feedback.dart';
import '../../adapters/xb_connect_adapter.dart';
import '../../adapters/xb_nodes_adapter.dart' show xbNodesAdapterProvider;
import '../../widgets/xb_login_progress.dart';

/// 连接拦截原因（首页连接球点击 gate）：未登录 / 无可用线路 / 线路准备中。
enum XbConnectBlock {
  /// 未登录 → 提示先登录。
  notLoggedIn,

  /// 已登录但无可用线路（profile 无 proxy-group，套餐到期/未生效）→ 提示刷新/购买。
  noNodes,

  /// 已登录、线路正在准备（订阅 sync in-flight，profile 还没生成）→ 提示稍候。
  preparing,
}

/// 连接球五态外形，暂停保留按需恢复意图。
class XbConnectOrb extends ConsumerStatefulWidget {
  const XbConnectOrb({
    super.key,
    this.size = 177,
    this.showLock = false,
    this.guest = false,
    this.expired = false,
    this.connectedWarning,
    this.blockedWithoutNodes = false,
    this.onBlocked,
    this.statusBelow = false,
  });

  /// 连接球直径。
  final double size;

  /// 游客态：核心右下角显示锁徽章（原型 guest orb）。
  final bool showLock;

  /// 游客态：登录操作在球下方，球内只说明状态。
  final bool guest;
  final bool expired;
  final String? connectedWarning;
  final bool blockedWithoutNodes;

  /// 连接拦截回调（HomeTab 注入）：返回拦截原因则**不连接**、走该回调（弹居中提示）；
  /// 返回 null 表示放行 → 正常 toggle。仅在「未连接 → 发起连接」方向拦截（断开不拦）。
  final FutureOr<XbConnectBlock?> Function()? onBlocked;

  /// 桌面 hero 模式：核心圆只放图标，大号状态文字「已连接 / 数据已加密保护」渲染在球**下方**
  /// （原型 .herocard：`.stt{display:none}` + `.statusbig`/`.statussub`）。移动端默认 false（文字在球内）。
  final bool statusBelow;

  @override
  ConsumerState<XbConnectOrb> createState() => _XbConnectOrbState();
}

class _XbConnectOrbState extends ConsumerState<XbConnectOrb>
    with SingleTickerProviderStateMixin {
  bool _pressed = false;
  int _actionGeneration = 0;
  bool _checkingStart = false;

  /// 用户是否主动发起了连接（点击连接球/线路卡连接）。
  ///
  /// **为何需要**：FlClash 的 `coreStatus==connecting` 在**冷启动预热 clash 核心**时也会出现
  /// （`connectCore()`，与用户连 VPN 无关）。若直接映射成「连接中」，冷启动没开 VPN 也会闪一下
  /// 「正在建立加密隧道」。故仅在用户主动连接时才认作「连接中」，否则核心预热 → 显示「准备中」。
  bool _connectIntent = false;

  /// 800ms 防抖窗口；使用计时器，不受系统时间校准影响。
  /// 防止「未连接→发起连接」后手抖再点把刚建立的连接立刻 toggle 掐断；窗口外仍可点（允许主动取消）。
  Timer? _tapDebounce;

  /// 连上瞬间的回弹 pop（一次性）：scale 0.9 → 1.08 → 1.0。
  /// 静止值 = 1.0（controller 初始 value=1.0 → TweenSequence 末态 1.0），
  /// 未触发时核心保持原尺寸；forward(from:0) 才播放回弹。
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 560),
    value: 1.0,
  );
  late final Animation<double> _popScale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 0.9, end: 1.08), weight: 45),
    TweenSequenceItem(tween: Tween(begin: 1.08, end: 1.0), weight: 55),
  ]).animate(CurvedAnimation(parent: _pop, curve: Curves.easeOut));

  XbConnState? _prevState;

  @override
  void dispose() {
    _tapDebounce?.cancel();
    _pop.dispose();
    super.dispose();
  }

  void _set(bool v) {
    if (_pressed != v) setState(() => _pressed = v);
  }

  @override
  Widget build(BuildContext context) {
    final adapter = ref.watch(xbConnectAdapterProvider);
    final raw = adapter.connState(ref);
    // 冷启动核心预热（connecting，但既非用户发起、VPN 也未开启）→ 当作「准备中」，
    // 不显示「连接中/建立加密隧道」。用户发起连接(_connectIntent) 或 VPN 已开(startIntended) 才认作连接中。
    final state =
        (raw == XbConnState.connecting &&
            !_connectIntent &&
            !adapter.startIntended(ref))
        ? XbConnState.booting
        : raw;
    final scheme = Theme.of(context).colorScheme;
    final size = widget.size;
    final reduced = XbMotion.reduced(context);
    final mobileOrb = !widget.statusBelow && Theme.of(context).platform == TargetPlatform.android;

    // 状态跃迁 → 连上瞬间触发 pop（reduce-motion 跳过）。
    if (_prevState != null &&
        _prevState != XbConnState.connected &&
        state == XbConnState.connected &&
        !reduced) {
      _pop.forward(from: 0);
    }
    _prevState = state;

    final progress = !widget.guest && state == XbConnState.disconnected
        ? XbLoginProgress.of(context) : null;
    final manual = progress != null &&
        ref.watch(xbNodesAdapterProvider).hasManualRoutes(ref);
    final waiting = progress == null || manual ? null : progress.busy ? '等待线路就绪'
        : progress.retry != null ? '请先重试获取线路' : progress.title;
    final enabled = state != XbConnState.booting && waiting == null;
    final hint = waiting ?? switch (state) {
      XbConnState.connected => widget.connectedWarning ?? (widget.expired ? '套餐已过期' : null),
      XbConnState.disconnected when widget.expired => '续费后可连接',
      XbConnState.disconnected when widget.blockedWithoutNodes => '暂无可用线路',
      _ => null,
    };
    final connecting = state == XbConnState.connecting;
    final pressScale = (_pressed && !reduced) ? 0.96 : 1.0;

    final Widget orb = Semantics(
      button: true,
      enabled: enabled,
      label: state == XbConnState.connected && hint != null
          ? '${_semanticLabel(state)}，$hint' : hint ?? _semanticLabel(state),
      child: GestureDetector(
        onTap: enabled ? () => _handleTap(ref) : null,
        onTapDown: enabled ? (_) => _set(true) : null,
        onTapUp: enabled ? (_) => _set(false) : null,
        onTapCancel: () => _set(false),
        child: AnimatedScale(
          scale: pressScale,
          duration: XbMotion.fast,
          curve: XbMotion.standard,
          child: SizedBox(
            width: size,
            height: size,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                if (mobileOrb)
                  Positioned(
                    // The 255 dp aura begins 24 dp above the 177 dp orb.
                    top: -size * 24 / 177,
                    width: size * 255 / 177,
                    height: size * 255 / 177,
                    child: state != XbConnState.connected
                        ? const _AuraGradient(color: Color(0xff788296), neutral: true)
                        : !reduced && TickerMode.valuesOf(context).enabled &&
                            ModalRoute.isCurrentOf(context) != false
                        ? _ConnectedAura(color: scheme.primary)
                        : _AuraGradient(color: scheme.primary),
                  ),
                // 连接中：向外扩散的声呐脉冲（比单纯转圈更"正在建立连接"）。
                if (connecting && !reduced)
                  _SonarLayer(size: size, color: scheme.primary),
                // 轨道环（静态细环，留白底）。
                _TrackRing(size: size, color: scheme.surfaceContainerHighest),
                // 进度环（连接态主题色满环 / 连接中主题色弧转动）。
                _ProgressRing(size: size, state: state, color: scheme.primary, mobile: mobileOrb),
                // 核心（留白 + 图标 + 状态文字）；连上回弹 pop。
                ScaleTransition(
                  scale: _popScale,
                  child: _OrbCore(
                    size: size * 0.79,
                    state: state,
                    scheme: scheme,
                    guest: widget.guest,
                    waiting: hint,
                    // 桌面 hero：核心只放图标，大字在球下方。
                    showText: !widget.statusBelow,
                  ),
                ),
                // 游客锁徽章（右下角，原型 guest orb）。
                if (widget.showLock)
                  Positioned(
                    right: size * 0.08,
                    bottom: size * 0.04,
                    child: Container(
                      width: size * 0.18,
                      height: size * 0.18,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: scheme.surfaceContainerLow,
                        border: Border.all(color: scheme.outlineVariant),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.18),
                            blurRadius: 12,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: Icon(
                        Icons.lock,
                        size: size * 0.085,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (!widget.statusBelow) return orb;

    // 桌面 hero：球下方渲染大号状态文字（原型 .statusbig / .statussub）。
    final connectedOrConnecting =
        state == XbConnState.connected || state == XbConnState.connecting;
    final guestIdle = widget.guest && state == XbConnState.disconnected;
    final bigColor = connectedOrConnecting
        ? scheme.primary
        : scheme.onSurfaceVariant;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        orb,
        const SizedBox(height: 18),
        Text(
          guestIdle ? '未登录' : _orbStatusText(state),
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
            color: bigColor,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          guestIdle ? '登录后开启加密保护' : hint ?? _orbSubText(state),
          style: TextStyle(fontSize: 13.5, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }

  /// 点击处理：仅在「未连接 → 连接」方向先过拦截 gate；已连接（断开）/ 连接中直接放行。
  Future<void> _handleTap(WidgetRef ref) async {
    if (!mounted) return;
    final adapter = ref.read(xbConnectAdapterProvider);
    if (!adapter.canToggle(ref)) return;
    final initiatingConnect = adapter.nextStartTarget(ref);
    // An external start while checking ownership must still be stoppable.
    if (_tapDebounce?.isActive == true && (initiatingConnect || !_checkingStart)) {
      return;
    }
    _tapDebounce?.cancel();
    _tapDebounce = Timer(const Duration(milliseconds: 800), () {});
    final generation = ++_actionGeneration;
    _checkingStart = false;
    try {
      if (initiatingConnect && widget.onBlocked != null) {
        final block = widget.onBlocked!();
        if (block is Future<XbConnectBlock?>) {
          _checkingStart = true;
          final reason = await block;
          if (!mounted || generation != _actionGeneration) return;
          _checkingStart = false;
          if (reason != null || !adapter.nextStartTarget(ref)) return;
        } else if (block != null) {
          return;
        }
      }
      // 记录连接意图：发起连接 → true（让 connecting 态认作真实连接中）；断开 → false。
      _connectIntent = initiatingConnect;
      await adapter.setStatus(ref, start: initiatingConnect);
    } catch (error) {
      // Never expose native exception bodies (paths/configuration) in the UI.
      debugPrint('[Xboard connection] action failed: ${error.runtimeType}');
      if (!mounted || generation != _actionGeneration) return;
      _checkingStart = false;
      setState(() => _connectIntent = false);
      xbToastSafe(
        initiatingConnect ? '连接失败，请重试；如持续失败，请联系客服。' : '断开失败，请重试；请确认 VPN 已停止。',
      );
      return;
    }
    // Home observes the actual connected state, regardless of start source.
    // Exit IP follows actual running/suspend/route changes in its notifier.
  }

  String _semanticLabel(XbConnState state) => switch (state) {
    XbConnState.booting => '准备中',
    XbConnState.disconnected => '未连接，点击连接',
    XbConnState.connecting => '连接中',
    XbConnState.connected => '已连接，点击断开',
    XbConnState.paused => '已暂停，点击断开并取消自动恢复',
  };
}

/// One full breath takes 3.6 seconds. Only the decorative layer repaints.
class _AuraGradient extends StatelessWidget {
  const _AuraGradient({required this.color, this.neutral = false});
  final Color color;
  final bool neutral;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: RadialGradient(
          // CSS circle uses the farthest corner; soften its outer tail
          // without a live blur filter or an off-screen layer per frame.
          radius: .7071,
          stops: [0, .42, neutral ? .64 : .66, .80],
          colors: [
            color.withValues(alpha: neutral ? .10 : .22), color.withValues(alpha: neutral ? .035 : .08),
            color.withValues(alpha: neutral ? .007 : .015), color.withValues(alpha: 0),
          ],
        ),
      ),
    ),
  );
}

class _ConnectedAura extends StatefulWidget {
  const _ConnectedAura({required this.color});
  final Color color;

  @override
  State<_ConnectedAura> createState() => _ConnectedAuraState();
}

class _ConnectedAuraState extends State<_ConnectedAura>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  late final _wave = CurvedAnimation(parent: _pulse, curve: Curves.easeInOut);
  late final _opacity = Tween(begin: 0.7, end: 1.0).animate(_wave);
  late final _scale = Tween(begin: 0.96, end: 1.06).animate(_wave);
  ScrollPosition? _scroll;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context, axis: Axis.vertical)?.position;
    if (_scroll != position) {
      _scroll?.removeListener(_afterLayout);
      _scroll = position;
      _scroll?.addListener(_afterLayout);
    }
    _afterLayout();
  }

  void _afterLayout() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _sync();
    });
  }

  @override
  void didChangeMetrics() => _afterLayout();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _afterLayout();
    } else {
      _pulse.stop();
    }
  }

  void _sync() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    var visible = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    final scroll = _scroll;
    final box = context.findRenderObject();
    if (visible && scroll != null && scroll.hasContentDimensions && box is RenderBox && box.hasSize) {
      final viewport = RenderAbstractViewport.maybeOf(box);
      if (viewport != null) {
        final top = viewport.getOffsetToReveal(box, 0).offset;
        visible = top < scroll.pixels + scroll.viewportDimension &&
            top + box.size.height > scroll.pixels;
      }
    }
    if (visible && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!visible && _pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: RepaintBoundary(
      child: FadeTransition(
        key: const ValueKey('home-connected-breath'),
        opacity: _opacity,
        child: ScaleTransition(
          scale: _scale,
          child: _AuraGradient(color: widget.color),
        ),
      ),
    ),
  );

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll?.removeListener(_afterLayout);
    _wave.dispose();
    _pulse.dispose();
    super.dispose();
  }
}

/// 连接中声呐脉冲层：两层向外扩散的环，仅在 connecting 时挂载。
class _SonarLayer extends StatefulWidget {
  const _SonarLayer({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  State<_SonarLayer> createState() => _SonarLayerState();
}

class _SonarLayerState extends State<_SonarLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        return CustomPaint(
          size: Size(widget.size, widget.size),
          painter: _SonarPainter(progress: _c.value, color: widget.color),
        );
      },
    );
  }
}

class _SonarPainter extends CustomPainter {
  _SonarPainter({required this.progress, required this.color});

  /// 0→1 循环进度。
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final baseR = size.width / 2;
    // 两层错相（相差半个周期）。
    for (final phase in [0.0, 0.5]) {
      final t = (progress + phase) % 1.0;
      final r = baseR * (0.72 + 0.62 * t); // 0.72→1.34 扩散
      final opacity = (0.5 * (1 - t)).clamp(0.0, 0.5);
      if (opacity <= 0.01) continue;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color.withValues(alpha: opacity);
      canvas.drawCircle(center, r, paint);
    }
  }

  @override
  bool shouldRepaint(_SonarPainter old) =>
      old.progress != progress || old.color != color;
}

class _TrackRing extends StatelessWidget {
  const _TrackRing({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 3),
      ),
    );
  }
}

class _ProgressRing extends StatefulWidget {
  const _ProgressRing({
    required this.size,
    required this.state,
    required this.color,
    required this.mobile,
  });

  final double size;
  final XbConnState state;
  final Color color;
  final bool mobile;

  @override
  State<_ProgressRing> createState() => _ProgressRingState();
}

class _ProgressRingState extends State<_ProgressRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  );

  bool _reduced = false;
  bool get _isSpinning => !(widget.mobile && _reduced) &&
      (widget.state == XbConnState.connecting || widget.state == XbConnState.booting);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = XbMotion.reduced(context);
    _syncSpin();
  }

  @override
  void didUpdateWidget(_ProgressRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSpin();
  }

  void _syncSpin() {
    if (_isSpinning && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!_isSpinning && _spin.isAnimating) {
      _spin.stop();
      if (widget.mobile && _reduced) _spin.value = 0;
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mobile) {
      final state = widget.state;
      final partial = state == XbConnState.booting || state == XbConnState.connecting;
      if (!partial && state != XbConnState.connected) return const SizedBox.shrink();
      final extent = widget.size * (partial ? 1 : 205 / 177);
      final ring = RepaintBoundary(key: const ValueKey('home-mobile-progress-ring'), child: CustomPaint(
        size: Size.square(extent),
        painter: _MobileRingPainter(state, widget.color),
      ));
      if (!partial) {
        return SizedBox.square(
          dimension: widget.size,
          child: OverflowBox(
            minWidth: extent, maxWidth: extent, minHeight: extent, maxHeight: extent,
            child: ring,
          ),
        );
      }
      return !_reduced ? RotationTransition(turns: _spin, child: ring) : ring;
    }
    return AnimatedBuilder(
      animation: _spin,
      builder: (context, _) {
        return CustomPaint(
          size: Size(widget.size, widget.size),
          painter: _ProgressPainter(
            state: widget.state,
            color: widget.color,
            rotation: _spin.value,
          ),
        );
      },
    );
  }
}

/// Static angular shader; the compositor rotates the small cached ring.
class _MobileRingPainter extends CustomPainter {
  const _MobileRingPainter(this.state, this.brand);
  final XbConnState state;
  final Color brand;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final full = state == XbConnState.connected;
    // Full rings reserve 14 dp for the static glow on each side.
    final scale = size.shortestSide / (full ? 205 : 177);
    final radius = 88.5 * scale;
    final connecting = state == XbConnState.connecting;
    final light = brand == const Color(0xffd92e1a)
        ? const Color(0xffff5a44) : Color.lerp(brand, Colors.white, .16)!;
    final clear = brand.withValues(alpha: 0);
    final gradient = full
        ? SweepGradient(colors: [light, brand, light],
            transform: const GradientRotation(-math.pi / 2))
        : SweepGradient(colors: [clear, brand, clear, clear],
            stops: [0, (connecting ? 120 : 110) / 360, (connecting ? 200 : 180) / 360, 1],
            transform: const GradientRotation(-math.pi));
    final paint = Paint()..style = PaintingStyle.stroke;
    if (full) {
      paint
        ..strokeWidth = 3.5 * scale
        ..color = brand.withValues(alpha: .45)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4.5 * scale);
      canvas.drawCircle(rect.center, radius - 1.75 * scale, paint);
    }
    paint
      ..maskFilter = null
      ..shader = gradient.createShader(rect);
    // Inner 2 dp radial mask ramps from clear at 83 to opaque at 85.
    for (var i = 0; i < 3; i++) {
      final width = (i == 2 ? 3.5 : 1.0) * scale;
      paint
        ..color = Colors.white.withValues(alpha: [0.25, 0.75, 1.0][i])
        ..strokeWidth = width;
      canvas.drawCircle(rect.center, (83 + i) * scale + width / 2, paint);
    }
  }

  @override
  bool shouldRepaint(_MobileRingPainter old) => old.state != state || old.brand != brand;
}

class _ProgressPainter extends CustomPainter {
  _ProgressPainter({
    required this.state,
    required this.color,
    required this.rotation,
  });

  final XbConnState state;
  final Color color;
  final double rotation;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 3.5;
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = (size.width - stroke) / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = color;

    switch (state) {
      case XbConnState.connected:
        // 主题色完整环。
        canvas.drawCircle(center, radius, paint);
      case XbConnState.connecting:
      case XbConnState.booting:
        // 主题色弧（约 120°）随 rotation 旋转。
        final start = rotation * 2 * 3.1415926535;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          start,
          2.094, // ~120°
          false,
          paint
            ..color = color.withValues(
              alpha: state == XbConnState.booting ? 0.5 : 1.0,
            ),
        );
      case XbConnState.paused:
      case XbConnState.disconnected:
        // 无进度环（仅轨道环可见）。
        break;
    }
  }

  @override
  bool shouldRepaint(_ProgressPainter old) =>
      old.state != state || old.rotation != rotation || old.color != color;
}

class _OrbCore extends StatelessWidget {
  const _OrbCore({
    required this.size,
    required this.state,
    required this.scheme,
    this.waiting,
    this.guest = false,
    this.showText = true,
  });

  final double size;
  final XbConnState state;
  final ColorScheme scheme;
  final bool guest;
  final String? waiting;

  /// 是否在核心圆内渲染状态文字（移动端 true）；桌面 hero 大字在球下方 → 传 false，核心只放图标。
  final bool showText;

  @override
  Widget build(BuildContext context) {
    final connected = state == XbConnState.connected;
    final active = connected || state == XbConnState.connecting;
    final iconColor = active ? scheme.primary : scheme.onSurfaceVariant;
    // 游客点连接仍由现有连接拦截处理。
    final guestIdle = guest && state == XbConnState.disconnected;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 18;
    final hint = Text(
      guestIdle ? '登录后同步线路' : waiting ?? _orbSubText(state),
      style: TextStyle(fontSize: 11.5, color: scheme.onSurfaceVariant),
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: scheme.surfaceContainerLowest,
        border: Border.all(
          color: active
              ? scheme.primary.withValues(alpha: 0.18)
              : scheme.outlineVariant,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: active
                ? scheme.primary.withValues(alpha: 0.22)
                : Colors.black.withValues(alpha: 0.12),
            blurRadius: 30,
            spreadRadius: -8,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(_orbIcon(state), size: size * (largeText && showText ? .22 : .316), color: iconColor),
          if (showText) ...[
            SizedBox(height: largeText ? 4 : 10),
            Text(
              guestIdle ? '未登录' : _orbStatusText(state),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                letterSpacing: 2,
                color: active ? scheme.primary : scheme.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            if (largeText)
              Flexible(child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: FittedBox(fit: BoxFit.scaleDown, child: hint),
              ))
            else
              hint,
          ],
        ],
      ),
    );
  }
}

IconData _orbIcon(XbConnState state) => switch (state) {
  XbConnState.connected => Icons.verified_user,
  XbConnState.paused => Icons.pause_circle_outline,
  XbConnState.connecting => Icons.shield_outlined,
  XbConnState.booting => Icons.power_settings_new,
  XbConnState.disconnected => Icons.power_settings_new,
};

String _orbStatusText(XbConnState state) => switch (state) {
  XbConnState.connected => '已连接',
  XbConnState.paused => '已暂停',
  XbConnState.connecting => '连接中',
  XbConnState.booting => '准备中',
  XbConnState.disconnected => '未连接',
};

String _orbSubText(XbConnState state) => switch (state) {
  XbConnState.connected => '数据已加密保护',
  XbConnState.paused => '离开此 Wi-Fi 后自动恢复',
  XbConnState.connecting => '正在建立加密隧道…',
  XbConnState.booting => '正在准备服务',
  XbConnState.disconnected => '点击连接',
};
