import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class XbOfficialBadge extends StatelessWidget {
  const XbOfficialBadge({super.key});

  static const _vip = 'VIP';
  static const _exclusive = '官方客户端专属';
  static const _verticalPadding = 1.0;
  static const _borderWidth = 1.0;
  static const _textStyle = TextStyle(
    fontSize: 11,
    height: 1.4,
    fontWeight: FontWeight.w600,
  );

  static double measureHeight(TextPainter painter, BuildContext context) {
    final style = MediaQuery.boldTextOf(context)
        ? _textStyle.copyWith(fontWeight: FontWeight.bold)
        : _textStyle;
    var height = 0.0;
    for (final label in [_vip, _exclusive]) {
      painter.text = TextSpan(text: label, style: style);
      painter.layout();
      height = math.max(height, painter.height);
    }
    return height + 2 * (_verticalPadding + _borderWidth);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final edge = dark ? const Color(0xff705838) : const Color(0xffeee0c4);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: edge,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: edge, width: _borderWidth),
      ),
      child: DefaultTextStyle(
        style: _textStyle.copyWith(
          color: dark ? const Color(0xfff6e5bf) : const Color(0xff735624),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColoredBox(
              color: dark ? const Color(0xff705838) : const Color(0xffeee0c4),
              child: const Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: _verticalPadding,
                ),
                child: Text(_vip),
              ),
            ),
            ColoredBox(
              color: dark ? const Color(0xff493b28) : const Color(0xfffaf4e9),
              child: const Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 4,
                  vertical: _verticalPadding,
                ),
                child: Text(_exclusive),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
