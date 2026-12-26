import 'package:flutter/material.dart';

import '../core/arabic.dart';
import '../core/phone.dart';
import '../rider_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// الموظف بطلب رسالة SMS من موبايل السواق.
Future<void> showSmsSheet(BuildContext context, RiderController c) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.white,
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
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 12 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text('بدك رسالة لما يطلع الباص؟', style: ts(20, weight: FontWeight.w800, color: C.navy)),
          const SizedBox(height: 6),
          Text(
              'كل ما يطلع الباص، بتوصلك رسالة SMS من رقم السواق، حتى لو ما عندك نت. '
              'وما حدا بشوف رقمك غير سواقك.',
              style: ts(14, color: C.muted)),
          if (widget.c.smsOffAtDriver) ...[
            const SizedBox(height: 8),
            Text('السواق مطفي الرسائل هلأ، فما رح توصلك لحد ما يشغّلها.',
                style: ts(14, weight: FontWeight.w800, color: C.coralDark)),
          ],
          const SizedBox(height: 14),
          Labeled('رقم موبايلك',
              DigitsField(key: const Key('sms-phone'), controller: _phone, hint: '059 XXX XXXX', maxLength: 15, onSubmitted: (_) => _save())),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.coralDark)),
          ],
          const SizedBox(height: 14),
          BigButton(_busy ? 'لحظة...' : on ? 'احفظ' : 'ابعتولي رسالة', color: C.navy, textColor: C.white, onTap: _busy ? null : _save),
          if (on) Center(child: TextLink('وقّف الرسائل', color: C.coralDark, onTap: () => _run(widget.c.stopSms))),
        ]),
      ),
    );
  }
}
