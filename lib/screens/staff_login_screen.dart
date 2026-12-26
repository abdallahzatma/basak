import 'package:flutter/material.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../backend/demo_backend.dart';
import '../config.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// دخول السواق والمسؤول.
class StaffLoginScreen extends StatefulWidget {
  const StaffLoginScreen({super.key, required this.state});

  final AppState state;

  @override
  State<StaffLoginScreen> createState() => _StaffLoginScreenState();
}

class _StaffLoginScreenState extends State<StaffLoginScreen> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _login([String? phone, String? code]) async {
    final p = phone ?? _phone.text;
    final c = code ?? _code.text;
    if (p.isEmpty || c.isEmpty) {
      setState(() => _error = 'اكتب رقم الموبايل ورمز الدخول');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      await widget.state.login(p, c);
      navigator.popUntil((r) => r.isFirst);
    } on NetworkException {
      if (mounted) setState(() => _error = 'ما في نت. جرّب لما يرجع');
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.navy,
        body: SafeArea(
          bottom: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Image.asset('assets/logo/basak-logo-onnavy.png', height: 42),
                const SizedBox(height: 18),
                Text('دخول الطاقم', style: ts(28, weight: FontWeight.w700, color: C.white)),
                Text('للسواق والمسؤول', style: ts(14, color: C.mutedDark)),
              ]),
            ),
            Expanded(
              child: BottomSheetPanel(
                child: FillScroll(children: [
                  Labeled('رقم الموبايل', DigitsField(key: const Key('phone'), controller: _phone, hint: '05X XXX XXXX', maxLength: 15)),
                  const SizedBox(height: 14),
                  Labeled('رمز الدخول',
                      DigitsField(key: const Key('pin'), controller: _code, obscure: true, maxLength: kStaffCodeLength, onSubmitted: (_) => _login())),
                  const SizedBox(height: 14),
                  if (_error != null)
                    Text(_error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w700, color: C.coralDark))
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(16)),
                      child: Row(children: [
                        const Icon(Icons.person_outline_rounded, color: C.muted, size: 20),
                        const SizedBox(width: 10),
                        Expanded(child: Text('حسابك بعمله المسؤول، وهو بعطيك الرمز', style: ts(13, color: C.muted))),
                      ]),
                    ),
                  const Spacer(),
                  const SizedBox(height: 14),
                  BigButton(_busy ? 'لحظة...' : 'دخول', onTap: _busy ? null : _login),
                  if (widget.state.demo) ...[
                    Center(child: TextLink('للتجربة: ادخل كسواق', onTap: () => _login(DemoBackend.driverPhone, DemoBackend.driverCode))),
                    Center(child: TextLink('للتجربة: ادخل كمسؤول', onTap: () => _login(DemoBackend.adminPhone, DemoBackend.adminCode))),
                  ],
                  Center(child: TextLink('أنا موظف', onTap: () => Navigator.of(context).pop())),
                ]),
              ),
            ),
          ]),
        ),
      );
}
