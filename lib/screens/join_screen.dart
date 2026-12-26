import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../theme.dart';
import '../widgets/common.dart';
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
      setState(() => _error = 'الكود $kEmployeeCodeLength أرقام');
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
            child: Container(
              height: 64,
              constraints: const BoxConstraints(maxWidth: 70),
              margin: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: i < text.length ? C.white : C.bg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: i <= text.length ? C.navy : C.line, width: 2),
              ),
              child: Text(i < text.length ? text[i] : '', style: ts(30, weight: FontWeight.w700, color: C.navy, height: 1.2)),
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
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    final height = MediaQuery.sizeOf(context).height;
    return Scaffold(
      backgroundColor: C.navy,
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          if (!keyboard)
            Container(
              height: height < 700 ? 200 : 300,
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Image.asset('assets/logo/basak-logo-onnavy.png', height: 42),
                Expanded(child: CustomPaint(size: Size.infinite, painter: _RoadPainter())),
                Text('وين الباص؟', style: ts(34, weight: FontWeight.w700, color: C.white)),
                Text('اعرف وينه قبل ما تطلع من الدار', style: ts(15, color: C.mutedDark)),
              ]),
            ),
          Expanded(
            child: BottomSheetPanel(
              child: FillScroll(children: [
                Text('كود السواق', style: ts(18, weight: FontWeight.w700, color: C.navy)),
                Text('$kEmployeeCodeLength أرقام، بتدخلهم مرة وحدة وبضلوا محفوظين', style: ts(13, color: C.muted)),
                const SizedBox(height: 16),
                _boxes(),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w700, color: C.coralDark)),
                ],
                if (widget.state.demo) ...[
                  const SizedBox(height: 10),
                  Text('وضع التجربة: جرّب الكود 482715', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
                ],
                const Spacer(),
                const SizedBox(height: 16),
                BigButton(_busy ? 'لحظة...' : 'تابع الباص', onTap: _busy ? null : _join),
                Center(
                  child: TextLink('أنا سواق أو مسؤول', onTap: () {
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StaffLoginScreen(state: widget.state)));
                  }),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _RoadPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size s) {
    final path = Path()
      ..moveTo(s.width + 24, s.height * .3)
      ..cubicTo(s.width * .75, s.height * .2, s.width * .7, s.height * .8, s.width * .5, s.height * .65)
      ..cubicTo(s.width * .3, s.height * .5, s.width * .25, s.height * .2, -24, s.height * .6);
    Paint p(Color c, double w) => Paint()
      ..color = c
      ..strokeWidth = w
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, p(C.navy3, 24));
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 22) {
        canvas.drawPath(m.extractPath(d, d + 10), p(C.bus, 4));
      }
      final at = m.getTangentForOffset(m.length * .45)!.position;
      canvas.drawCircle(at, 36, Paint()..color = C.bus.withValues(alpha: .2));
      canvas.drawCircle(at, 24, Paint()..color = C.bus);
      final icon = Icons.directions_bus_rounded;
      final t = TextPainter(
        text: TextSpan(text: String.fromCharCode(icon.codePoint), style: TextStyle(fontFamily: icon.fontFamily, fontSize: 30, color: C.navy)),
        textDirection: TextDirection.ltr,
      )..layout();
      t.paint(canvas, at - Offset(t.width / 2, t.height / 2));
    }
  }

  @override
  bool shouldRepaint(_RoadPainter old) => false;
}
