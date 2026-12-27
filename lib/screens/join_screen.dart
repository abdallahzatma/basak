import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../core/report.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import 'staff_login_screen.dart';

/// الموظف: بدخل كود السواق مرة وحدة.
class JoinScreen extends StatefulWidget {
  const JoinScreen({super.key, required this.state});

  final AppState state;

  @override
  State<JoinScreen> createState() => _JoinScreenState();
}

class _JoinScreenState extends State<JoinScreen> {
  final _code = TextEditingController();
  final _focus = FocusNode();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.state.kicked) {
      widget.state.kicked = false;
      _error = 'الكود تغيّر. اطلب الكود الجديد من المسؤول';
    }
  }

  @override
  void dispose() {
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (_code.text.length != kEmployeeCodeLength) {
      setState(() => _error = 'الكود لازم يكون $kEmployeeCodeLength أرقام');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.state.join(_code.text);
    } on NetworkException {
      if (mounted) setState(() => _error = 'ما في نت. جرّب لما يرجع');
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _boxes() {
    final text = _code.text;
    return Stack(children: [
      Row(textDirection: TextDirection.ltr, mainAxisAlignment: MainAxisAlignment.center, children: [
        for (var i = 0; i < kEmployeeCodeLength; i++)
          Flexible(
            child: AnimatedContainer(
              duration: anim(context, 180),
              height: 60,
              constraints: const BoxConstraints(maxWidth: 48),
              margin: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: C.bg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: _error != null ? C.red : i <= text.length ? C.ink : C.line, width: 2),
              ),
              child: AnimatedSwitcher(
                duration: anim(context, 150),
                transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                child: Text(i < text.length ? text[i] : '',
                    key: ValueKey(i < text.length), style: ts(24, weight: FontWeight.w800, color: C.ink, height: 1.2)),
              ),
            ),
          ),
      ]),
      // خانة مخفية فوق المربعات بتاخد الكتابة.
      Positioned.fill(
        child: Opacity(
          opacity: 0,
          child: TextField(
            key: const Key('employee-code'),
            controller: _code,
            focusNode: _focus,
            keyboardType: TextInputType.number,
            showCursor: false,
            enableInteractiveSelection: false,
            inputFormatters: [
              TextInputFormatter.withFunction((_, v) => v.copyWith(text: westernDigits(v.text))),
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(kEmployeeCodeLength),
            ],
            onChanged: (_) => setState(() => _error = null),
            onSubmitted: (_) => _join(),
            decoration: const InputDecoration(labelText: 'كود السواق'),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final compact = media.viewInsets.bottom > 0 || media.size.height < 640;
    return AppPage(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      children: [
        if (!compact) const SizedBox(height: 24),
        Center(child: BrandLock(size: compact ? 64 : 100, word: compact ? 28 : 36)),
        const SizedBox(height: 4),
        Text('نقل الموظفين، ${dayName(DateTime.now())}',
            textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w700, color: C.muted)),
        SizedBox(height: compact ? 18 : 56),
        Text('وين الباص؟ ومتى بيوصلك؟', textAlign: TextAlign.center, style: ts(22, weight: FontWeight.w800, color: C.ink)),
        Text('شغّال حتى على النت الضعيف',
            textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.green)),
        const SizedBox(height: 24),
        Text('دخّل كود السواق ($kEmployeeCodeLength أرقام، مرة وحدة)',
            textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w700, color: C.muted)),
        const SizedBox(height: 10),
        _boxes(),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.red)),
        ],
        if (widget.state.demo) ...[
          const SizedBox(height: 8),
          Text('وضع التجربة: جرّب الكود 482715', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
        ],
        const SizedBox(height: 40),
        Btn(_busy ? 'لحظة...' : 'دخول', onTap: _busy ? null : _join),
        const SizedBox(height: 6),
        Center(
          child: LinkText('أنا سواق أو مسؤول', onTap: () {
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StaffLoginScreen(state: widget.state)));
          }),
        ),
      ],
    );
  }
}
