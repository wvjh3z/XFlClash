import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/shape.dart' show AppShape;

import 'xb_theme.dart';
import 'xb_ui_kit.dart' show XbGradientAction, XbSecondaryAction;

enum _Phase { idle, writing, copied, failed }

/// One clipboard payload per row. The manual fallback uses the exact same text.
class XbCopyAction extends StatefulWidget {
  const XbCopyAction({
    super.key,
    required this.label,
    required this.text,
    required this.builder,
    this.primary = false,
    this.showCaption = false,
  });

  final String label;
  final String text;
  final Widget Function(Widget button) builder;
  final bool primary;
  final bool showCaption;

  @override
  State<XbCopyAction> createState() => _XbCopyActionState();
}

class _XbCopyActionState extends State<XbCopyAction> {
  _Phase _phase = _Phase.idle;
  Timer? _timer;
  int _revision = 0;

  void _reset() {
    _revision++;
    _timer?.cancel();
    _phase = _Phase.idle;
  }

  @override
  void didUpdateWidget(XbCopyAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text || widget.label != oldWidget.label) {
      _reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false ||
        !TickerMode.valuesOf(context).enabled) {
      _reset();
    }
  }

  @override
  void dispose() {
    _reset();
    super.dispose();
  }

  Future<void> _copy() async {
    if (_phase == _Phase.writing || widget.text.isEmpty) return;
    final revision = ++_revision;
    _timer?.cancel();
    setState(() => _phase = _Phase.writing);
    try {
      await Clipboard.setData(ClipboardData(text: widget.text));
    } catch (_) {
      if (mounted && revision == _revision) {
        setState(() => _phase = _Phase.failed);
      }
      return;
    }
    if (!mounted || revision != _revision) return;
    setState(() => _phase = _Phase.copied);
    _timer = Timer(const Duration(seconds: 3), () => setState(_reset));
  }

  @override
  Widget build(BuildContext context) {
    final (icon, caption, description) = switch (_phase) {
      _Phase.idle => (Icons.content_copy, '复制', '复制${widget.label}'),
      _Phase.writing => (null, '正在复制…', '正在复制${widget.label}'),
      _Phase.copied => (Icons.check, '已复制', '${widget.label}已复制'),
      _Phase.failed => (Icons.refresh, '重试', '重试复制${widget.label}'),
    };
    final onPressed = _phase == _Phase.writing || widget.text.isEmpty
        ? null
        : _copy;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) Icon(icon, size: 15),
        if (icon != null && (_phase != _Phase.idle || widget.primary || widget.showCaption))
          const SizedBox(width: 5),
        if (_phase != _Phase.idle || widget.primary || widget.showCaption) Text(caption),
      ],
    );
    final button = Semantics(
      label: description,
      liveRegion: _phase != _Phase.idle,
      child: widget.primary
          ? XbGradientAction(
              height: 40,
              radius: 12,
              padding: const EdgeInsets.symmetric(horizontal: 15),
              keepMaterialDisabled: true,
              onPressed: onPressed,
              child: content,
            )
          : widget.showCaption
          ? TextButton(
              style: TextButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: .09),
                minimumSize: const Size(44, 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: AppShape.sm,
              ),
              onPressed: onPressed,
              child: content,
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 40),
              child: XbSecondaryAction(
                height: 40,
                labelSize: 13,
                onPressed: onPressed,
                child: content,
              ),
            ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        widget.builder(button),
        if (_phase == _Phase.failed) ...[
          const SizedBox(height: 8),
          Text(
            MediaQuery.sizeOf(context).width >= 600
                ? '复制未成功，请选中以下内容手动复制。'
                : '复制未成功，请长按以下内容手动复制。',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          SelectableText(
            widget.text,
            style: TextStyle(color: XbTokens.of(context).on),
          ),
        ],
      ],
    );
  }
}
