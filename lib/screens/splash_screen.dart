import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/kit.dart';
import '../widgets/now_line.dart';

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
    _timer = Timer(const Duration(milliseconds: 1600), () => setState(() => _done = true));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: anim(context, 350),
        child: _done ? KeyedSubtree(key: const ValueKey('app'), child: widget.child) : const SplashScreen(),
      );
}

/// اللوجو بينرسم: المحطة، الخط، المحطة، وبعدها الباص.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.status == AnimationStatus.dismissed) motionOn(context) ? _c.forward() : _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.white,
        body: SafeArea(
          child: SizedBox.expand(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final words = ((_c.value - .55) / .45).clamp(0.0, 1.0);
                return Column(children: [
                  const Spacer(flex: 4),
                  BrandMark(size: 136, t: _c.value),
                  Opacity(
                    opacity: words,
                    child: Transform.translate(
                      offset: Offset(0, 12 * (1 - words)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(children: [
                          Text('باصك', style: ts(56, weight: FontWeight.w800, color: C.navy, height: 1.35)),
                          const SizedBox(height: 8),
                          Text('نقل موظفي الجمعية', style: ts(16, weight: FontWeight.w800, color: C.ink)),
                          const SizedBox(height: 4),
                          Text('وين الباص ومتى بيوصلك، حتى على نت ضعيف',
                              textAlign: TextAlign.center, style: ts(16, color: C.muted)),
                        ]),
                      ),
                    ),
                  ),
                  const Spacer(flex: 5),
                  const NowLine(period: false, weight: FontWeight.w500),
                  const SizedBox(height: 20),
                ]);
              },
            ),
          ),
        ),
      );
}
