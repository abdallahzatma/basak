import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';
import 'kit.dart';

// ---------- الباص الصغير ----------

class _BusPainter extends CustomPainter {
  const _BusPainter(this.body, this.ink, this.dashed);

  final Color body;
  final Color ink;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final outer = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(s / 3));
    canvas.drawRRect(outer, Paint()..color = body);
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = dashed ? 2 : 3
      ..color = dashed ? ink : C.white;
    final path = Path()..addRRect(outer.deflate(border.strokeWidth / 2));
    if (dashed) {
      for (final m in path.computeMetrics()) {
        for (var at = 0.0; at < m.length; at += 8) {
          canvas.drawPath(m.extractPath(at, at + 4.5), border);
        }
      }
    } else {
      canvas.drawPath(path, border);
    }
    final k = (s - 12) / 24;
    canvas.translate(6, 6);
    canvas.scale(k);
    final fill = Paint()..color = ink;
    final hole = Paint()..color = body;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(4, 2, 16, 17), const Radius.circular(4)), fill);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(6.5, 5, 11, 6), const Radius.circular(1.5)), hole);
    canvas.drawCircle(const Offset(8.5, 15), 1.6, hole);
    canvas.drawCircle(const Offset(15.5, 15), 1.6, hole);
    final legs = Paint()
      ..color = ink
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(7, 19), const Offset(7, 22), legs);
    canvas.drawLine(const Offset(17, 19), const Offset(17, 22), legs);
  }

  @override
  bool shouldRepaint(_BusPainter old) => old.body != body || old.ink != ink || old.dashed != dashed;
}

/// الباص على الطريق. «متقطع» يعني مكانه قديم.
class BusGlyph extends StatelessWidget {
  const BusGlyph({super.key, this.size = 32, this.color = C.must, this.stale = false});

  final double size;
  final Color color;
  final bool stale;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _BusPainter(stale ? C.white : color, C.ink, stale));
}

// ---------- شريط الطريق ببطاقة الموظف ----------

/// من أول الخط (يمين) لمحطتك (يسار)، والباص بيمشي عليه بنعومة.
class ProgressStrip extends StatelessWidget {
  const ProgressStrip(this.fraction, {super.key, required this.track, required this.fill, this.stale = false});

  final double fraction;
  final Color track;
  final Color fill;
  final bool stale;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: fraction.clamp(0.0, 1.0)),
          duration: anim(context, 900),
          curve: Curves.easeInOutCubic,
          builder: (context, f, _) => SizedBox(
            height: 24,
            child: LayoutBuilder(builder: (context, box) {
              final w = box.maxWidth - 16;
              Widget at(double start, double top, double width, double height, Decoration d) => PositionedDirectional(
                  start: start, top: top, width: width, height: height, child: DecoratedBox(decoration: d));
              Decoration bar(Color c) => BoxDecoration(color: c, borderRadius: BorderRadius.circular(4));
              return Stack(children: [
                at(8, 9, w, 6, bar(track)),
                at(8, 9, w * f, 6, bar(fill)),
                at(box.maxWidth - 16, 4, 16, 16, const BoxDecoration(color: C.red, shape: BoxShape.circle)),
                at(
                    w * f - 2,
                    2,
                    20,
                    20,
                    BoxDecoration(
                        color: stale ? C.white : C.must,
                        shape: BoxShape.circle,
                        border: Border.all(color: stale ? const Color(0xFFB98A1E) : C.white, width: 3))),
              ]);
            }),
          ),
        ),
      );
}

// ---------- الطريق العمودي ----------

/// وقت بعمود الوصول أو المغادرة. التقدير بيبين بـ ~ ولون أخف.
class TimeCell {
  const TimeCell(this.text, {this.estimate = false, this.planned = false});

  final String text;
  final bool estimate;

  /// موعد الجدول: لون أخف بدون ~.
  final bool planned;
}

class RoadStop {
  const RoadStop(this.name,
      {this.note, this.done = false, this.mine = false, this.arrive, this.depart, this.trailing, this.onTap});

  final VoidCallback? onTap;

  final String name;
  final String? note;
  final bool done;
  final bool mine;
  final TimeCell? arrive;
  final TimeCell? depart;
  final Widget? trailing;
}

class _RoadPainter extends CustomPainter {
  _RoadPainter(this.stops, this.row, this.center);

  final List<RoadStop> stops;
  final double row;

  /// بُعد خط الوسط عن يمين القائمة.
  final double center;

  @override
  void paint(Canvas canvas, Size size) {
    if (stops.isEmpty) return;
    final x = size.width - center;
    double y(int i) => i * row + row / 2;
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTRB(x - 8, y(0) - 8, x + 8, y(stops.length - 1) + 8), const Radius.circular(8)),
        Paint()..color = C.road);
    final dash = Paint()..color = C.white.withValues(alpha: .75);
    for (var i = 0; i < stops.length - 1; i++) {
      for (var top = 13.0; top + 6 < row - 6; top += 11) {
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x - 1, y(i) + top, 2, 6), const Radius.circular(1)), dash);
      }
    }
    for (var i = 0; i < stops.length; i++) {
      final s = stops[i];
      final at = Offset(x, y(i));
      final (double radius, Color fill, Color ring, double width) = s.mine
          ? (11, C.red, C.white, 4)
          : s.done
              ? (9, C.green, C.white, 3)
              : (9, C.white, C.road, 3);
      canvas.drawCircle(at, radius, Paint()..color = fill);
      canvas.drawCircle(
          at,
          radius - width / 2,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = width
            ..color = ring);
    }
  }

  @override
  bool shouldRepaint(_RoadPainter old) => true;
}

/// محطات الخط من فوق لتحت، مع الباص ومواعيد الوصول والمغادرة.
class RoadList extends StatelessWidget {
  const RoadList({super.key, required this.stops, this.bus, this.stale = false, this.row = 50, this.columns = false});

  final List<RoadStop> stops;

  /// مكان الباص برقم المحطة: 1.5 يعني بنص الطريق بين التانية والتالتة.
  final double? bus;
  final bool stale;
  final double row;
  final bool columns;

  static const _center = 22.0;

  /// عناوين عمودي الوقت.
  static Widget header(String title) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(children: [
          Expanded(child: Text(title, style: ts(13, weight: FontWeight.w800, color: C.muted))),
          for (final t in const ['وصول', 'مغادرة'])
            SizedBox(width: 56, child: Text(t, textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.muted))),
        ]),
      );

  Widget _time(TimeCell? t) => SizedBox(
        width: 56,
        child: t == null
            ? null
            : FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(t.estimate ? '~${t.text}' : t.text,
                    textDirection: TextDirection.ltr,
                    style: ts(13,
                        weight: t.estimate || t.planned ? FontWeight.w500 : FontWeight.w800,
                        color: t.estimate || t.planned ? C.muted : C.ink)),
              ),
      );

  Widget _tappable(RoadStop s, Widget child) => s.onTap == null
      ? child
      : Semantics(
          button: true,
          selected: s.mine,
          child: InkWell(borderRadius: BorderRadius.circular(16), onTap: s.onTap, child: child),
        );

  @override
  Widget build(BuildContext context) {
    // الخط الكبير بإعدادات الموبايل: الصف بيكبر معه.
    final h = row * (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(1.0, 1.5);
    return SizedBox(
      height: stops.length * h,
      child: Stack(children: [
        for (var i = 0; i < stops.length; i++)
          if (stops[i].mine)
            Positioned(
              top: i * h + 3,
              left: 0,
              right: 0,
              height: h - 6,
              child: DecoratedBox(decoration: BoxDecoration(color: C.mustSoft, borderRadius: BorderRadius.circular(16))),
            ),
        Positioned.fill(child: CustomPaint(painter: _RoadPainter(stops, h, _center))),
        Column(children: [
          for (final s in stops)
            _tappable(
              s,
              SizedBox(
              height: h,
              child: Row(children: [
                const SizedBox(width: _center * 2),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ts(16,
                            weight: s.mine || !s.done ? FontWeight.w800 : FontWeight.w700,
                            color: !s.done || s.mine ? C.ink : C.muted,
                            height: s.note != null ? 1.3 : 1.5)),
                    if (s.note != null)
                      Text(s.note!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ts(13, weight: FontWeight.w700, color: s.mine ? C.red : C.muted, height: 1.3)),
                  ]),
                ),
                if (columns) ...[_time(s.arrive), _time(s.depart)],
                ?s.trailing,
              ]),
            )),
        ]),
        if (bus != null && stops.isNotEmpty)
          AnimatedPositionedDirectional(
            duration: anim(context, 900),
            curve: Curves.easeInOutCubic,
            start: _center - 16,
            top: math.min(bus!, stops.length - 1.0) * h + h / 2 - 16,
            child: ExcludeSemantics(child: BusGlyph(stale: stale)),
          ),
      ]),
    );
  }
}

/// سطر «مباشر، قبل 20 ثانية» مع إشارة بتنبض.
class LiveLine extends StatefulWidget {
  const LiveLine(this.label, {super.key, required this.color, this.icon = Icons.rss_feed_rounded, this.iconColor, this.pulse = false});

  final String label;
  final Color color;
  final IconData icon;
  final Color? iconColor;
  final bool pulse;

  @override
  State<LiveLine> createState() => _LiveLineState();
}

class _LiveLineState extends State<LiveLine> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100), value: 1);

  void _sync() => widget.pulse && motionOn(context) ? (_c.isAnimating ? null : _c.repeat(reverse: true)) : _c.value = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(LiveLine old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        FadeTransition(
          opacity: Tween(begin: .3, end: 1.0).animate(_c),
          child: Icon(widget.icon, size: 18, color: widget.iconColor ?? widget.color),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(widget.label,
              textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w700, color: widget.color)),
        ),
      ]);
}
