import 'package:flutter/material.dart';

import '../core/arabic.dart';
import '../models.dart';
import '../theme.dart';

/// محطات الرحلة من فوق لتحت، مع وقت كل محطة.
class RouteTimeline extends StatelessWidget {
  const RouteTimeline({
    super.key,
    required this.stations,
    required this.lastReached,
    required this.timeAt,
    this.busAfter,
    this.stale = false,
    this.dark = false,
    this.note,
    this.eta,
    this.status = true,
  });

  /// عمود «الجاية/لسا»: ما إله معنى بجدول المواعيد بدون رحلة.
  final bool status;

  /// تقدير الوصول للمحطات اللي لسا، أثناء الرحلة.
  final DateTime? Function(int index)? eta;

  final List<Station> stations;
  final int lastReached;
  final DateTime? Function(int index) timeAt;
  final int? busAfter;
  final bool stale;
  final bool dark;
  final String? Function(int index)? note;

  @override
  Widget build(BuildContext context) {
    final ink = dark ? C.white : C.navy;
    final sub = dark ? C.mutedDark : C.muted;
    final base = dark ? C.navy3 : C.line;
    final done = dark ? C.bus : C.teal;
    return Column(children: [
      for (var i = 0; i < stations.length; i++)
        _row(i, ink: ink, sub: sub, base: base, done: done),
    ]);
  }

  Widget _row(int i, {required Color ink, required Color sub, required Color base, required Color done}) {
    final passed = i <= lastReached;
    final next = i == lastReached + 1;
    final last = i == stations.length - 1;
    final time = passed ? timeAt(i) : null;
    final extra = note?.call(i);
    final schedule = scheduleText(stations[i].arrive, stations[i].depart);
    final expected = passed ? null : eta?.call(i);
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 30,
          child: Stack(alignment: Alignment.topCenter, children: [
            if (!last)
              Positioned(
                top: 14,
                bottom: -6,
                child: Container(width: 8, color: i < lastReached ? done : base),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: passed
                  ? Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(color: done, shape: BoxShape.circle),
                      child: Icon(Icons.check_rounded, size: 16, color: dark ? C.navy : C.white),
                    )
                  : Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        color: dark ? C.navy : C.white,
                        shape: BoxShape.circle,
                        border: Border.all(color: next ? C.bus : base, width: 4),
                      ),
                    ),
            ),
            if (busAfter == i && !last)
              Positioned(
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.all(1),
                  decoration: BoxDecoration(
                    color: stale ? C.white : C.bus,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: stale ? C.coral : C.navy, width: 1.5),
                  ),
                  child: Icon(Icons.directions_bus_rounded, size: 15, color: stale ? C.coralDark : C.navy),
                ),
              ),
          ]),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: last ? 30 : 48),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(last && stations.length > 1 ? '${stations[i].name} (مقر العمل)' : stations[i].name,
                  style: ts(16, weight: passed || next ? FontWeight.w700 : FontWeight.w400, color: passed || next ? ink : sub)),
              if (schedule != null) Text(schedule, style: ts(13, color: sub)),
              if (extra != null) Text(extra, style: ts(13, weight: FontWeight.w700, color: dark ? C.bus : const Color(0xFF8A5A00))),
            ]),
          ),
        ),
        const SizedBox(width: 10),
        !status
            ? const SizedBox.shrink()
            : passed
            ? Text(time == null ? '—' : clock(time, period: false),
                textDirection: TextDirection.ltr, style: ts(15, weight: FontWeight.w700, color: ink))
            : expected != null
                ? Text('تقريباً ${clock(expected, period: false)}', style: ts(13, weight: FontWeight.w700, color: ink))
                : Text(next ? 'الجاية' : 'لسا', style: ts(13, color: sub)),
      ]),
    );
  }
}
