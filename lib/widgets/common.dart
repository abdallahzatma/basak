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

class SoftButton extends StatelessWidget {
  const SoftButton(this.label, {super.key, required this.icon, required this.onTap, this.dark = false});

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool dark;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 46,
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 18),
          label: Text(label, style: ts(15, weight: FontWeight.w700, height: 1.3)),
          style: OutlinedButton.styleFrom(
            backgroundColor: dark ? C.navy3 : C.bg,
            foregroundColor: dark ? C.white : C.navy,
            side: BorderSide(color: dark ? C.navy3 : C.line),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      );
}

class Pill extends StatelessWidget {
  const Pill(this.label, {super.key, required this.background, required this.foreground, this.dot, this.icon});

  final String label;
  final Color background;
  final Color foreground;
  final Color? dot;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(30)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dot != null) ...[
            Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            const SizedBox(width: 7),
          ],
          if (icon != null) ...[Icon(icon, size: 15, color: foreground), const SizedBox(width: 7)],
          Text(label, style: ts(13, weight: FontWeight.w700, color: foreground, height: 1.3)),
        ]),
      );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.dark = false, this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 14), this.color, this.border, this.onTap});

  final Widget child;
  final bool dark;
  final EdgeInsets padding;
  final Color? color;
  final Color? border;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: color ?? (dark ? C.navy2 : C.white),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: border ?? (dark ? C.navy3 : C.line)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: Padding(padding: padding, child: SizedBox(width: double.infinity, child: child))),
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
              width: 56,
              height: 66,
              margin: const EdgeInsets.symmetric(horizontal: 5),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: C.navy3, borderRadius: BorderRadius.circular(16)),
              child: Text(d, style: ts(34, weight: FontWeight.w700, color: C.bus, height: 1.2)),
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

/// الورقة البيضا المدورة اللي تحت.
class BottomSheetPanel extends StatelessWidget {
  const BottomSheetPanel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          color: C.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: [BoxShadow(color: Color(0x1A0B1526), blurRadius: 24, offset: Offset(0, -8))],
        ),
        child: Column(children: [
          const SizedBox(height: 10),
          Container(width: 44, height: 5, decoration: BoxDecoration(color: const Color(0xFFD3DAE6), borderRadius: BorderRadius.circular(3))),
          Expanded(child: child),
        ]),
      );
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
