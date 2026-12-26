import 'dart:async';

import 'package:flutter/material.dart';

import '../art/scenes.dart';
import '../theme.dart';
import '../widgets/kit.dart';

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
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < 700;
    return Scaffold(
        backgroundColor: const Color(0xFFF4B59F),
        body: Stack(children: [
          ArtView(splashScene()),
          SafeArea(
            child: Align(
              alignment: const Alignment(0, -.92),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                LogoBadge(size: short ? 50 : 72),
                SizedBox(height: short ? 4 : 10),
                Text('باصك', style: ts(short ? 44 : 64, weight: FontWeight.w800, color: C.navy, height: 1.1)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text('اعرف وين الباص وقديش بدو ليوصلك، حتى على نت ضعيف',
                      textAlign: TextAlign.center, style: ts(short ? 13 : 16, weight: FontWeight.w700, color: C.navy)),
                ),
              ]),
            ),
          ),
        ]),
      );
  }
}
