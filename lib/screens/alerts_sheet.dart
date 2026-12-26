import 'package:flutter/material.dart';

import '../core/smart.dart';
import '../rider_controller.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import 'sms_sheet.dart';

/// «نبّهني»: متى بدك إشعار.
Future<void> showAlertsSheet(BuildContext context, RiderController c) => showAppSheet<void>(
      context,
      title: 'نبّهني',
      builder: (sheet) => _Alerts(c, () {
        Navigator.of(sheet).pop();
        showSmsSheet(context, c);
      }),
    );

class _Alerts extends StatefulWidget {
  const _Alerts(this.c, this.onSms);

  final RiderController c;
  final VoidCallback onSms;

  @override
  State<_Alerts> createState() => _AlertsState();
}

class _AlertsState extends State<_Alerts> {
  late RiderAlert _choice = widget.c.alert ?? RiderAlert.leave;
  late int _walk = widget.c.walk ?? kWalkOptions[1];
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
    widget.c.walk = _walk;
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
        AnimatedSize(
          duration: anim(context, 220),
          alignment: Alignment.topCenter,
          child: _choice != RiderAlert.leave
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Text('قديش مشيك للمحطة؟', style: ts(13, weight: FontWeight.w700, color: C.muted)),
                    const SizedBox(height: 6),
                    Segmented<int>(
                      options: [for (final m in kWalkOptions) (m, '$m د', null)],
                      value: _walk,
                      onChanged: (v) => setState(() => _walk = v),
                    ),
                  ]),
                ),
        ),
        const SizedBox(height: 6),
        Btn(_busy ? 'لحظة...' : 'احفظ', onTap: _busy ? null : _save),
        Center(child: LinkText('بدي SMS، بيوصل بدون نت', onTap: widget.onSms)),
      ]);
}
