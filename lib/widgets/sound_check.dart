import 'dart:async';

import 'package:flutter/material.dart';

import '../sound.dart';
import '../theme.dart';
import 'kit.dart';

String? soundProblem(SoundState? s, {required bool driver}) => switch (s) {
      SoundState.blocked => 'إشعارات باصك مسكّرة، فما رح يوصلك تنبيه',
      SoundState.muted => 'تنبيهات باصك صامتة بإعدادات الموبايل',
      SoundState.silent => 'موبايلك عالصامت أو الرجّاج، فما رح تسمع التنبيه',
      SoundState.volume =>
        driver ? 'صوت المنبّه عالموبايل صفر. علّيه' : 'صوت الإشعارات عالموبايل صفر. علّيه',
      SoundState.dnd => 'وضع «عدم الإزعاج» شغّال، وممكن يكتم التنبيه',
      SoundState.ok || null => null,
    };

/// «جرّب صوت التنبيه» مع سبب الصمت إذا في. [warnOnly] ما بيبين إشي إلا إذا في مشكلة.
class SoundCheck extends StatefulWidget {
  const SoundCheck({super.key, required this.driver, this.warnOnly = false});

  final bool driver;
  final bool warnOnly;

  @override
  State<SoundCheck> createState() => _SoundCheckState();
}

class _SoundCheckState extends State<SoundCheck> {
  SoundState? _state;
  bool _tested = false;
  late final AppLifecycleListener _resume = AppLifecycleListener(onResume: _refresh);

  @override
  void initState() {
    super.initState();
    _resume;
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _resume.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final s = await soundState(driver: widget.driver);
    if (mounted) setState(() => _state = s);
  }

  Future<void> _test() async {
    await testSound(driver: widget.driver);
    await _refresh();
    if (mounted) setState(() => _tested = true);
  }

  void _settings() => unawaited(openSoundSettings(driver: widget.driver));

  @override
  Widget build(BuildContext context) {
    final problem = soundProblem(_state, driver: widget.driver);
    // الصامت والصوت بتصلحوا من أزرار الموبايل، مش من الإعدادات.
    final fixable = _state == SoundState.blocked || _state == SoundState.muted;
    if (widget.warnOnly) {
      if (problem == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: InkWell(
          onTap: fixable ? _settings : _test,
          child: Text('$problem. ${fixable ? 'اكبس وصلّحها' : 'اكبس وجرّب'}',
              textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w700, color: C.red)),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Btn('جرّب صوت التنبيه', kind: Kind.soft, icon: Icons.volume_up_rounded, onTap: _test),
      if (problem != null) ...[
        const SizedBox(height: 8),
        Notice(problem, background: C.redSoft, foreground: C.red),
      ] else if (_tested) ...[
        const SizedBox(height: 8),
        Text('ما سمعته؟ افتح الإعدادات وشغّل الصوت', textAlign: TextAlign.center, style: ts(14, color: C.muted)),
      ],
      if (fixable || (problem == null && _tested))
        Center(child: LinkText('إعدادات صوت التنبيه', onTap: _settings)),
    ]);
  }
}
