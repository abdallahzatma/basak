import 'package:flutter/material.dart';

import '../core/arabic.dart';
import '../core/phone.dart';
import '../rider_controller.dart';
import '../theme.dart';
import '../widgets/kit.dart';

/// الموظف بطلب رسالة SMS من موبايل السواق.
Future<void> showSmsSheet(BuildContext context, RiderController c) => showAppSheet<void>(
      context,
      title: 'رسالة SMS لما ينطلق الباص',
      builder: (context) => _SmsSheet(c),
    );

class _SmsSheet extends StatefulWidget {
  const _SmsSheet(this.c);

  final RiderController c;

  @override
  State<_SmsSheet> createState() => _SmsSheetState();
}

class _SmsSheetState extends State<_SmsSheet> {
  late final _phone = TextEditingController(text: widget.c.smsPhone);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await action();
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _busy = false;
        _error = error;
      });
    }
  }

  void _save() {
    final phone = normalizeMobile(westernDigits(_phone.text));
    if (phone == null) {
      setState(() => _error = kBadPhone);
      return;
    }
    _run(() => widget.c.setSms(phone));
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.c.smsPhone != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text(
          'بتوصلك رسالة وحدة بكل رحلة لما ينطلق الباص، من رقم السواق، حتى لو ما عندك نت. رقمك بشوفه سواقك بس.',
          style: ts(15, color: C.muted, height: 1.6)),
      if (widget.c.smsOffAtDriver) ...[
        const SizedBox(height: 8),
        const Notice('السواق مطفي الرسائل هلأ، فما رح توصلك لحد ما يشغّلها.',
            background: C.redSoft, foreground: C.red),
      ],
      const SizedBox(height: 14),
      Labeled('رقم موبايلك',
          DigitsField(key: const Key('sms-phone'), controller: _phone, hint: '05X XXX XXXX', maxLength: 15, onSubmitted: (_) => _save())),
      if (_error != null) ...[
        const SizedBox(height: 8),
        Text(_error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.red)),
      ],
      const SizedBox(height: 18),
      Btn(_busy ? 'لحظة...' : on ? 'احفظ' : 'فعّل الرسائل', onTap: _busy ? null : _save),
      if (on) Center(child: LinkText('وقّف الرسائل', color: C.red, onTap: () => _run(widget.c.stopSms))),
    ]);
  }
}
