import 'dart:math' as math;

import 'package:flutter/widgets.dart';

enum XbNodeArt { guest, empty, exhausted }

/// 与 brand-visual.js 的 nodeArt 共用 150 × 102 坐标系。
class XbNodeArtPainter extends CustomPainter {
  const XbNodeArtPainter(this.art, this.accent, this.surface);

  final XbNodeArt art;
  final Color accent;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = accent.withValues(alpha: .06);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.7
      ..color = accent.withValues(alpha: .45);
    void segment(double x, double y, double dx, double dy) =>
        canvas.drawLine(Offset(x, y), Offset(x + dx, y + dy), line);
    void disc(Offset center, double radius) {
      canvas.drawCircle(center, radius, fill..color = surface);
      canvas.drawCircle(center, radius, line);
    }

    canvas.drawCircle(const Offset(75, 51), 48, fill);
    segment(22, 30, 8, 0);
    segment(26, 26, 0, 8);
    segment(117, 29, 10, 0);
    segment(122, 24, 0, 10);
    canvas.drawCircle(const Offset(30, 74), 2, line);
    canvas.drawCircle(const Offset(129, 63), 2, line);
    line
      ..color = accent
      ..strokeWidth = 2.3;
    switch (art) {
      case XbNodeArt.guest:
        canvas.drawCircle(const Offset(75, 50), 31, line);
        canvas.drawOval(const Rect.fromLTRB(61, 19, 89, 81), line);
        segment(47, 38, 56, 0);
        segment(44, 50, 62, 0);
        segment(47, 62, 56, 0);
        disc(const Offset(99, 70), 16);
        canvas.drawRRect(
          RRect.fromLTRBR(92, 68, 106, 78, const Radius.circular(3)),
          line,
        );
        canvas.drawArc(const Rect.fromLTRB(95, 61, 103, 69), math.pi, math.pi, false, line);
        segment(95, 65, 0, 3);
        segment(103, 65, 0, 3);
      case XbNodeArt.empty:
        for (final y in [23.0, 48.0]) {
          canvas.drawRRect(
            RRect.fromLTRBR(47, y, 103, y + 20, const Radius.circular(6)),
            line,
          );
          segment(56, y + 10, 6, 0);
        }
        canvas.drawCircle(const Offset(91, 33), 2, line);
        segment(75, 68, 0, 12);
        segment(59, 80, 32, 0);
        disc(const Offset(100, 67), 15);
        segment(94, 61, 12, 12);
        segment(106, 61, -12, 12);
      case XbNodeArt.exhausted:
        canvas.drawArc(const Rect.fromLTRB(43, 23, 107, 87),
            math.pi * .86, math.pi * 1.28, false, line..strokeWidth = 6);
        line.strokeWidth = 3;
        segment(75, 64, 20, -22);
        line.strokeWidth = 2.3;
        disc(const Offset(75, 64), 5);
        segment(63, 81, 24, 0);
    }
  }

  @override
  bool shouldRepaint(XbNodeArtPainter oldDelegate) =>
      art != oldDelegate.art || accent != oldDelegate.accent || surface != oldDelegate.surface;
}
