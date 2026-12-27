import 'package:flutter/material.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../backend/demo_backend.dart';
import '../config.dart';
import '../theme.dart';
import '../widgets/kit.dart';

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
      if (mounted) setState(() => _error = 'ما في نت. جرّب لما يرجع النت');
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.viewInsetsOf(context).bottom > 0 || MediaQuery.sizeOf(context).height < 700;
    return AppPage(
      header: AppHeader('دخول الطاقم', onBack: () => Navigator.of(context).pop()),
      children: [
        const SizedBox(height: 8),
        Labeled('رقم الموبايل', DigitsField(key: const Key('phone'), controller: _phone, hint: '05X XXX XXXX', maxLength: 15)),
        const SizedBox(height: 16),
        Labeled('رمز الدخول',
            DigitsField(key: const Key('pin'), controller: _code, obscure: true, maxLength: kStaffCodeLength, onSubmitted: (_) => _login())),
        const SizedBox(height: 14),
        if (_error != null)
          Text(_error!, textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.red))
        else
          Text('حسابك بعمله المسؤول، وهو بعطيك الرمز', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
        const SizedBox(height: 24),
        Btn(_busy ? 'لحظة...' : 'دخول', onTap: _busy ? null : _login),
        if (widget.state.demo) ...[
          Center(child: LinkText('للتجربة: ادخل كسواق', onTap: () => _login(DemoBackend.driverPhone, DemoBackend.driverCode))),
          Center(child: LinkText('للتجربة: ادخل كمسؤول', onTap: () => _login(DemoBackend.adminPhone, DemoBackend.adminCode))),
        ],
        if (!compact) ...[
          const SizedBox(height: 80),
          const Center(child: BrandLock(size: 80, word: 28)),
        ],
      ],
    );
  }
}
