import 'dart:math';

import 'package:flutter/material.dart';

import '../theme.dart';

/// خريطة مبسطة للخط، مرسومة من المحطات. ما بتحمّل أي صور من النت.
class SchematicMap extends StatelessWidget {
  const SchematicMap({
    super.key,
    required this.names,
    this.lastReached = -1,
    this.fraction = 0,
    this.showBus = false,
    this.stale = false,
    this.dim = false,
  });

  final List<String> names;
  final int lastReached;
  final double fraction;
  final bool showBus;
  final bool stale;
  final bool dim;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'خريطة مبسطة لخط الباص',
        image: true,
        child: CustomPaint(
          size: Size.infinite,
          painter: _MapPainter(names, lastReached, fraction, showBus, stale, dim),
        ),
      );
}

class _MapPainter extends CustomPainter {
  _MapPainter(this.names, this.lastReached, this.fraction, this.showBus, this.stale, this.dim);

  final List<String> names;
  final int lastReached;
  final double fraction;
  final bool showBus;
  final bool stale;
  final bool dim;

  /// الانطلاق على اليمين والشغل على اليسار، بخط متعرج.
  List<Offset> _points(Size s) {
    final n = names.length;
    const zig = [0.0, 0.55, 0.3, 0.8, 0.6];
    final top = min(96.0, s.height * 0.38);
    final span = max(0.0, s.height - top - 64);
    return [
      for (var i = 0; i < n; i++)
        Offset(
          n == 1 ? s.width / 2 : s.width - 52 - (s.width - 104) * i / (n - 1),
          top + span * zig[i % zig.length],
        )
    ];
  }

  Path _segment(Offset a, Offset b) {
    final mx = (a.dx + b.dx) / 2;
    return Path()
      ..moveTo(a.dx, a.dy)
      ..cubicTo(mx, a.dy, mx, b.dy, b.dx, b.dy);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFE7ECF3));
    final park = Paint()..color = const Color(0xFFD8EBDD);
    for (final r in [Rect.fromLTWH(size.width * .73, size.height * .6, 120, 90), Rect.fromLTWH(-20, size.height * .16, 120, 76)]) {
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(22)), park);
    }
    final road = Paint()
      ..color = C.white
      ..strokeWidth = 11
      ..style = PaintingStyle.stroke;
    void line(double x1, double y1, double x2, double y2) => canvas.drawLine(Offset(x1, y1), Offset(x2, y2), road);
    line(-10, size.height * .82, size.width + 10, size.height * .62);
    line(size.width * .6, -10, size.width * .51, size.height + 10);
    line(size.width * .22, -10, size.width * .31, size.height + 10);
    line(-10, 62, size.width + 10, 104);

    final pts = _points(size);
    if (pts.isEmpty) return;
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    for (var i = 0; i + 1 < pts.length; i++) {
      final seg = _segment(pts[i], pts[i + 1]);
      canvas.drawPath(seg, stroke(C.white, 13));
      if (dim) {
        for (final m in seg.computeMetrics()) {
          for (var d = 0.0; d < m.length; d += 13) {
            canvas.drawPath(m.extractPath(d, d + 2), stroke(const Color(0xFF9AA7BD), 6));
          }
        }
      } else {
        canvas.drawPath(seg, stroke(const Color(0xFF9AA7BD), 6));
        if (i < lastReached) canvas.drawPath(seg, stroke(C.navy, 7));
      }
    }

    Offset? bus;
    if (showBus) {
      if (lastReached < 0) {
        bus = pts.first;
      } else if (lastReached >= pts.length - 1) {
        bus = pts.last;
      } else {
        final m = _segment(pts[lastReached], pts[lastReached + 1]).computeMetrics().first;
        if (!dim) canvas.drawPath(m.extractPath(0, m.length * fraction), stroke(C.navy, 7));
        bus = m.getTangentForOffset(m.length * fraction)!.position;
      }
    }

    for (var i = 0; i < pts.length; i++) {
      final passed = !dim && i <= lastReached;
      canvas.drawCircle(pts[i], 10, Paint()..color = passed ? C.teal : C.white);
      canvas.drawCircle(pts[i], 10, stroke(passed ? C.white : C.navy, 3.5));
    }

    // أسماء أول وآخر محطة بس، عشان ما تتزاحم.
    for (final i in {0, pts.length - 1}) {
      final text = TextPainter(
        text: TextSpan(text: names[i], style: ts(12, weight: FontWeight.w700, color: C.white, height: 1.3)),
        textDirection: TextDirection.rtl,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 110);
      final w = text.width + 20;
      final left = (pts[i].dx - w / 2).clamp(8.0, max<double>(8.0, size.width - w - 8)).toDouble();
      final topY = i == 0 ? pts[i].dy + 18 : pts[i].dy - 40;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(left, topY, w, 21), const Radius.circular(10)),
        Paint()..color = C.navy,
      );
      text.paint(canvas, Offset(left + 10, topY + 2));
    }

    if (bus != null) {
      final ring = stale ? C.coral : C.bus;
      canvas.drawCircle(bus, 32, Paint()..color = ring.withValues(alpha: 0.22));
      canvas.drawCircle(bus, 21, Paint()..color = stale ? C.white : C.bus);
      canvas.drawCircle(bus, 21, stroke(stale ? C.coral : C.navy, 3));
      final icon = Icons.directions_bus_rounded;
      final glyph = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(icon.codePoint),
          style: TextStyle(fontFamily: icon.fontFamily, fontSize: 26, color: stale ? C.coralDark : C.navy),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      glyph.paint(canvas, bus - Offset(glyph.width / 2, glyph.height / 2));
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.names.join('|') != names.join('|') ||
      old.lastReached != lastReached ||
      old.fraction != fraction ||
      old.showBus != showBus ||
      old.stale != stale ||
      old.dim != dim;
}
