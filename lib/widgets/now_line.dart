import 'dart:async';

import 'package:flutter/material.dart';

import '../core/arabic.dart';
import '../core/report.dart';
import '../theme.dart';

/// «السبت 26 كانون الأول، 8:05 م»، وبتتحدث لحالها.
class NowLine extends StatefulWidget {
  const NowLine({super.key, this.size = 14, this.color = C.navy});

  final double size;
  final Color color;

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
  Widget build(BuildContext context) => Text('${dayName(_now)}، ${clock(_now)}',
      textAlign: TextAlign.center, style: ts(widget.size, weight: FontWeight.w800, color: widget.color));
}
