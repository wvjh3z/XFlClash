import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:prism_ui/shape.dart' show AppShape;
import 'package:prism_ui/typography.dart' show AppTextStyle;

import 'xb_theme.dart';
import 'xb_ui_kit.dart' show XbGradientAction, XbSecondaryAction;

enum _Phase { idle, writing, copied, failed }

/// One active row for a list with a shared status line.
class XbCopyGroup extends ChangeNotifier {
  _Phase _phase = _Phase.idle;
  int? _activeRow;
  Timer? _timer;
  int _revision = 0;

  int? get copiedRow => _phase == _Phase.copied ? _activeRow : null;
  int? get failedRow => _phase == _Phase.failed ? _activeRow : null;

  void reset() {
    _revision++;
    _timer?.cancel();
    _phase = _Phase.idle;
    _activeRow = null;
  }

  @override
  void dispose() {
    reset();
    super.dispose();
  }

  Future<void> _copy(String text, int? row) async {
    if (_phase == _Phase.writing || text.isEmpty) return;
    final revision = ++_revision;
    _timer?.cancel();
    _activeRow = row;
    _phase = _Phase.writing;
    notifyListeners();
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      if (revision != _revision) return;
      _phase = _Phase.failed;
      notifyListeners();
      return;
    }
    if (revision != _revision) return;
    _phase = _Phase.copied;
    _timer = Timer(const Duration(seconds: 3), () {
      reset();
      notifyListeners();
    });
    notifyListeners();
  }
}

/// One clipboard payload per row. The manual fallback uses the exact same text.
class XbCopyAction extends StatefulWidget {
  const XbCopyAction({
    super.key,
    required this.label,
    required this.text,
    required this.builder,
    this.primary = false,
    this.showCaption = false,
    this.group,
  });

  final String label;
  final String text;
  final Widget Function(Widget button) builder;
  final bool primary;
  final bool showCaption;
  final ({XbCopyGroup controller, int row})? group;

  @override
  State<XbCopyAction> createState() => _XbCopyActionState();
}

class _XbCopyActionState extends State<XbCopyAction> {
  XbCopyGroup? _local;
  XbCopyGroup get _group => widget.group?.controller ?? (_local ??= XbCopyGroup());

  @override
  void didUpdateWidget(XbCopyAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.text != oldWidget.text || widget.label != oldWidget.label || widget.group != oldWidget.group) {
      _local?.reset();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false ||
        !TickerMode.valuesOf(context).enabled) {
      _local?.reset();
    }
  }

  @override
  void dispose() {
    _local?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _group,
    builder: (context, _) => _buildButton(context),
  );

  Widget _buildButton(BuildContext context) {
    final phase = _group._activeRow == widget.group?.row ? _group._phase : _Phase.idle;
    final (icon, caption, description) = switch (phase) {
      _Phase.idle => (Icons.content_copy, '复制', '复制${widget.label}'),
      _Phase.writing => (null, '正在复制…', '正在复制${widget.label}'),
      _Phase.copied => (Icons.check, '已复制', '${widget.label}已复制'),
      _Phase.failed => (Icons.refresh, '重试', '重试复制${widget.label}'),
    };
    final onPressed = _group._phase == _Phase.writing || widget.text.isEmpty
        ? null
        : () => _group._copy(widget.text, widget.group?.row);
    final theme = Theme.of(context);
    final tokens = XbTokens.of(context);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) Icon(icon, size: 15),
        if (icon != null && (phase != _Phase.idle || widget.primary || widget.showCaption))
          const SizedBox(width: 5),
        if (phase != _Phase.idle || widget.primary || widget.showCaption) Text(caption),
      ],
    );
    final button = Semantics(
      label: description,
      liveRegion: phase != _Phase.idle,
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
                foregroundColor: phase == _Phase.copied
                    ? tokens.shareSuccess
                    : tokens.shareAccent(theme.colorScheme.primary),
                backgroundColor: switch (phase) {
                  _Phase.failed => Colors.transparent,
                  _Phase.copied => tokens.shareSuccess.withValues(alpha: .11),
                  _ => tokens.shareButtonFill,
                },
                side: phase == _Phase.failed ? BorderSide(color: tokens.line) : null,
                minimumSize: const Size(64, 38),
                tapTargetSize: MaterialTapTargetSize.padded,
                visualDensity: VisualDensity.standard,
                textStyle: AppTextStyle.caption1.of(context, emphasized: true),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                shape: AppShape.all(XbTokens.shareButtonRadius),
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
        // Grouped rows show the selectable link directly under the site name.
        if (phase == _Phase.failed && widget.group == null) ...[
          const SizedBox(height: 8),
          Text(
            MediaQuery.sizeOf(context).width >= 600
                ? '复制未成功，请选中以下内容手动复制。'
                : '复制未成功，请长按以下内容手动复制。',
            style: TextStyle(color: theme.colorScheme.error),
          ),
          SelectableText(
            widget.text,
            style: widget.showCaption
                ? AppTextStyle.caption1.of(context).copyWith(color: tokens.onv)
                : TextStyle(color: tokens.on),
          ),
        ],
      ],
    );
  }
}
