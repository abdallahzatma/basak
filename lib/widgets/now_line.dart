import 'dart:async';

import 'package:flutter/material.dart';

import '../core/arabic.dart';
import '../core/report.dart';
import '../theme.dart';

/// «السبت 26 كانون الأول، 8:05 م»، وبتتحدث لحالها.
class NowLine extends StatefulWidget {
  const NowLine({super.key, this.size = 13, this.color = C.muted, this.period = true, this.weight = FontWeight.w700, this.align = TextAlign.center});

  final double size;
  final Color color;
  final bool period;
  final FontWeight weight;
  final TextAlign align;

  @override
  State<NowLine> createState() => _NowLineState();
}

class _NowLineState extends State<NowLine> {
  late final Timer _tick;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 2), (_) {
      final now = DateTime.now();
      if (now.minute != _now.minute) setState(() => _now = now);
    });
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text('${dayName(_now)}، ${clock(_now, period: widget.period)}',
      textAlign: widget.align, style: ts(widget.size, weight: widget.weight, color: widget.color));
}
