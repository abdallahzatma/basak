import 'package:flutter/material.dart';

import '../core/smart.dart';
import '../rider_controller.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import '../widgets/sound_check.dart';
import 'walk_picker.dart';
import 'bus_alarm_sheet.dart';
import 'permissions_screen.dart';

/// «نبّهني»: متى بدك إشعار.
Future<void> showAlertsSheet(BuildContext context, RiderController c) => showAppSheet<void>(
      context,
      title: 'نبّهني',
      builder: (sheet) => _Alerts(c),
    );

class _Alerts extends StatefulWidget {
  const _Alerts(this.c);

  final RiderController c;

  @override
  State<_Alerts> createState() => _AlertsState();
}

class _AlertsState extends State<_Alerts> {
  late RiderAlert _choice = widget.c.alert ?? RiderAlert.leave;
  bool _busy = false;

  static const _options = [
    (RiderAlert.leave, 'لما لازم أطلع من البيت', 'بيتعدل لحاله إذا الباص تأخر'),
    (RiderAlert.start, 'لما الباص يطلع', '«الباص طلع»'),
    (RiderAlert.two, 'لما يكون قبلي بمحطتين', 'عشان تلحق تجهز'),
    (RiderAlert.one, 'لما يكون قبلي بمحطة', '«الباص قرّب، جهّز حالك»'),
  ];

  Future<void> _save() async {
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    widget.c.walk ??= kDefaultWalk;
    final sent = await widget.c.setAlert(_choice);
    navigator.pop();
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(sent ? 'تمام، بنبعتلك إشعار' : 'ما في نت. بنحفظ اختيارك لما يرجع', textAlign: TextAlign.center)));
  }

  Widget _option(RiderAlert value, String label, String detail) {
    final on = _choice == value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: on,
        child: Press(
          radius: 16,
          color: on ? C.mustSoft : C.white,
          side: BorderSide(color: on ? C.ink : C.line, width: 2),
          onTap: () => setState(() => _choice = value),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: ts(16, weight: FontWeight.w800, color: C.ink)),
                  Text(detail, style: ts(14, color: C.muted)),
                ]),
              ),
              const SizedBox(width: 12),
              AnimatedContainer(
                duration: anim(context, 160),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                    color: C.white, shape: BoxShape.circle, border: Border.all(color: on ? C.ink : C.line, width: on ? 7 : 2)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(widget.c.pushToken == null ? 'الإشعارات مش مجهزة بهالنسخة' : 'إشعار على موبايلك، بدو نت',
            style: ts(14, color: C.muted)),
        const SizedBox(height: 10),
        for (final (value, label, detail) in _options) _option(value, label, detail),
        if (_choice == RiderAlert.leave) Padding(padding: const EdgeInsets.only(bottom: 10), child: WalkPicker(widget.c)),
        const SizedBox(height: 6),
        const SoundCheck(driver: false),
        const SizedBox(height: 10),
        Btn(_busy ? 'لحظة...' : 'احفظ', onTap: _busy ? null : _save),
        const SizedBox(height: 6),
        Text('بدك SMS بدون نت؟ اطلب من المسؤول يضيف رقمك', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
        Center(
          child: LinkText('منبّه يذكرك بالباص', onTap: () {
            final navigator = Navigator.of(context);
            final outer = navigator.context;
            navigator.pop();
            showBusAlarmSheet(outer, widget.c);
          }),
        ),
        Center(
          child: LinkText('أذونات التطبيق', onTap: () {
            final navigator = Navigator.of(context);
            navigator.push(MaterialPageRoute<void>(builder: (_) => PermissionsScreen(role: null, onDone: navigator.pop)));
          }),
        ),
      ]);
}
