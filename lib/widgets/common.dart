import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/arabic.dart';
import '../theme.dart';

class BigButton extends StatelessWidget {
  const BigButton(this.label, {super.key, this.onTap, this.icon, this.color = C.bus, this.textColor = C.navy, this.height = 56});

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final Color color;
  final Color textColor;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: height,
        child: FilledButton(
          onPressed: onTap,
          style: FilledButton.styleFrom(
            backgroundColor: color,
            foregroundColor: textColor,
            disabledBackgroundColor: color.withValues(alpha: 0.5),
            disabledForegroundColor: textColor.withValues(alpha: 0.7),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[Icon(icon, size: 22), const SizedBox(width: 10)],
            Text(label, style: ts(18, weight: FontWeight.w700, height: 1.3)),
          ]),
        ),
      );
}

class TextLink extends StatelessWidget {
  const TextLink(this.label, {super.key, required this.onTap, this.color = C.muted});

  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(foregroundColor: color, minimumSize: const Size(48, 44)),
        child: Text(label, style: ts(14, weight: FontWeight.w500)),
      );
}

/// الكود بخانات كبيرة، دايماً من اليسار لليمين.
class CodeTiles extends StatelessWidget {
  const CodeTiles(this.code, {super.key});

  final String code;

  @override
  Widget build(BuildContext context) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(textDirection: TextDirection.ltr, mainAxisSize: MainAxisSize.min, children: [
          for (final d in code.split(''))
            Container(
              width: 50,
              height: 64,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(14)),
              child: Text(d, style: ts(32, weight: FontWeight.w700, color: C.bus, height: 1.2)),
            ),
        ]),
      );
}

/// خانة أرقام: بتقبل الأرقام العربية كمان.
class DigitsField extends StatelessWidget {
  const DigitsField({super.key, required this.controller, this.hint, this.obscure = false, this.maxLength, this.onSubmitted});

  final TextEditingController controller;
  final String? hint;
  final bool obscure;
  final int? maxLength;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        obscureText: obscure,
        keyboardType: TextInputType.number,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.right,
        onSubmitted: onSubmitted,
        style: ts(18, weight: FontWeight.w500, color: C.navy),
        inputFormatters: [
          TextInputFormatter.withFunction((_, v) => v.copyWith(text: westernDigits(v.text))),
          FilteringTextInputFormatter.digitsOnly,
          if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
        ],
        decoration: InputDecoration(hintText: hint, hintTextDirection: TextDirection.rtl),
      );
}

class Labeled extends StatelessWidget {
  const Labeled(this.label, this.child, {super.key});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(label, style: ts(13, weight: FontWeight.w700, color: C.muted)),
        const SizedBox(height: 6),
        child,
      ]);
}

/// جسم شاشة بيعبي الطول، وبيصير يتمرر على الموبايلات الصغيرة.
class FillScroll extends StatelessWidget {
  const FillScroll({super.key, required this.children, this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 14)});

  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: box.maxHeight),
            child: IntrinsicHeight(
              child: Padding(
                padding: padding,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
              ),
            ),
          ),
        ),
      );
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
