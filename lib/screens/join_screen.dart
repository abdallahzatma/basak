import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../art/scenes.dart';
import '../backend/backend.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../theme.dart';
import '../widgets/common.dart';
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
      if (mounted) setState(() => _error = 'ما في نت. جرّب لما يرجع النت');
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
            child: Container(
              height: 62,
              constraints: const BoxConstraints(maxWidth: 58),
              margin: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: C.bg,
                borderRadius: BorderRadius.circular(14),
                border: Border(bottom: BorderSide(color: i <= text.length ? C.navy : C.line, width: 3)),
              ),
              child: Text(i < text.length ? text[i] : '', style: ts(28, weight: FontWeight.w800, color: C.navy, height: 1.2)),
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
    final keyboard = media.viewInsets.bottom > 0;
    return Scaffold(
      backgroundColor: C.white,
      body: Column(children: [
        if (!keyboard)
          Expanded(
            child: ClipRect(
              child: Stack(children: [
                SceneView(heroScene),
                Positioned(right: 14, top: media.padding.top + 8, child: const LogoBadge()),
              ]),
            ),
          )
        else
          SizedBox(height: media.padding.top),
        Flexible(
          flex: keyboard ? 1 : 0,
          child: ArtSheet(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: media.size.height * .66),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('وين الباص؟ ومتى بيوصلك؟',
                      textAlign: TextAlign.center, style: ts(22, weight: FontWeight.w800, color: C.navy)),
                  Text('شغّال حتى على النت الضعيف',
                      textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.teal)),
                  const SizedBox(height: 12),
                  Text('اكتب كود السواق، $kEmployeeCodeLength أرقام، مرة وحدة وبس',
                      textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.muted)),
                  const SizedBox(height: 10),
                  _boxes(),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(_error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.coralDark)),
                  ],
                  if (widget.state.demo) ...[
                    const SizedBox(height: 8),
                    Text('وضع التجربة: جرّب الكود 482715', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
                  ],
                  const SizedBox(height: 16),
                  BigButton(_busy ? 'لحظة...' : 'دخول', color: C.navy, textColor: C.white, onTap: _busy ? null : _join),
                  Center(
                    child: TextLink('أنا سواق أو مسؤول', onTap: () {
                      Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => StaffLoginScreen(state: widget.state)));
                    }),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}
