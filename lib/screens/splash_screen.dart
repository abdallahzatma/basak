import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.child});

  final Widget child;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  bool _done = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 1200), () => setState(() => _done = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _done ? widget.child : const SplashScreen();
}

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.navy,
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Image.asset('assets/logo/basak-icon.png', width: 188),
            const SizedBox(height: 34),
            Image.asset('assets/logo/basak-word-white.png', height: 118),
            const SizedBox(height: 18),
            Text('باص الشغل وين صار', style: ts(17, weight: FontWeight.w500, color: C.mutedDark)),
          ]),
        ),
      );
}
