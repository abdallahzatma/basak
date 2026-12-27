import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/arabic.dart';
import '../theme.dart';

/// الحركة بتوقف إذا الموبايل طالب «بدون حركة».
bool motionOn(BuildContext context) => !MediaQuery.disableAnimationsOf(context);

Duration anim(BuildContext context, [int ms = 250]) => motionOn(context) ? Duration(milliseconds: ms) : Duration.zero;

// ---------- اللوجو: «الباء طريق» ----------

/// حرف الباء صار خط الباص: محطتين، والأخضر الجزء المقطوع، والنقطة هي الباص.
class BrandMarkPainter extends CustomPainter {
  const BrandMarkPainter([this.t = 1]);

  /// تقدم الرسم (0 - 1) بشاشة البداية.
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(0, 0, 100, 100), const Radius.circular(24)),
        Paint()..color = const Color(0xFF2A2870));
    double part(double from, double to) => ((t - from) / (to - from)).clamp(0.0, 1.0);
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round;
    void trace(Path path, Color color, double p) {
      if (p <= 0) return;
      for (final m in path.computeMetrics()) {
        canvas.drawPath(m.extractPath(0, m.length * p), stroke(color, 9));
      }
    }

    trace(Path()..moveTo(78, 37)..cubicTo(80, 55, 68, 61, 50, 61), C.leaf, part(.1, .42));
    trace(Path()..moveTo(50, 61)..cubicTo(32, 61, 20, 55, 22, 37), C.white, part(.42, .72));
    void stop(Offset c, Color ring, double p) {
      if (p <= 0) return;
      final k = Curves.easeOutBack.transform(p);
      canvas.drawCircle(c, 7 * k, Paint()..color = const Color(0xFF232160));
      canvas.drawCircle(c, 7 * k, stroke(ring, 4.5 * k));
    }

    stop(const Offset(78, 33), C.leaf, part(0, .2));
    stop(const Offset(22, 33), C.white, part(.62, .82));
    final dot = part(.72, 1);
    if (dot > 0) {
      canvas.drawCircle(const Offset(50, 79), 9.5 * Curves.easeOutBack.transform(dot), Paint()..color = C.must);
    }
  }

  @override
  bool shouldRepaint(BrandMarkPainter old) => old.t != t;
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 36, this.t = 1});

  final double size;
  final double t;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'باصك',
        child: CustomPaint(size: Size.square(size), painter: BrandMarkPainter(t)),
      );
}

/// اللوجو بإطار أبيض، عشان يبين على أي لون.
class LogoBox extends StatelessWidget {
  const LogoBox({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(2),
        decoration: BoxDecoration(color: C.white, borderRadius: BorderRadius.circular(size * .27)),
        child: BrandMark(size: size),
      );
}

/// اللوجو وتحته الاسم.
class BrandLock extends StatelessWidget {
  const BrandLock({super.key, this.size = 96, this.word = 34});

  final double size;
  final double word;

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        BrandMark(size: size),
        const SizedBox(height: 6),
        Text('باصك', style: ts(word, weight: FontWeight.w800, color: C.navy, height: 1.35)),
      ]);
}

// ---------- الأزرار ----------

enum Kind { primary, brand, ghost, soft, danger, dangerLine, white, leaf, outline }

(Color, Color, Color) _colors(Kind k) => switch (k) {
      Kind.primary => (C.navy, C.white, C.navy),
      Kind.brand => (C.must, C.ink, C.must),
      Kind.ghost => (C.white, C.ink, C.line),
      Kind.soft => (C.bg, C.ink, C.bg),
      Kind.danger => (C.red, C.white, C.red),
      Kind.dangerLine => (C.white, C.red, const Color(0xFFE9B9B0)),
      Kind.white => (C.white, C.red, C.white),
      Kind.leaf => (C.green, C.white, C.green),
      Kind.outline => (C.white, C.navy, C.navy),
    };

/// أي اشي بينكبس: بيصغر شوي تحت الإصبع.
class Press extends StatefulWidget {
  const Press({super.key, required this.child, this.onTap, this.onLongPress, this.radius = 16, this.color, this.side});

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;
  final Color? color;
  final BorderSide? side;

  @override
  State<Press> createState() => _PressState();
}

class _PressState extends State<Press> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => AnimatedScale(
        scale: _down ? .97 : 1,
        duration: anim(context, 110),
        child: Material(
          color: widget.color ?? Colors.transparent,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(widget.radius), side: widget.side ?? BorderSide.none),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onHighlightChanged: (v) => setState(() => _down = v),
            child: widget.child,
          ),
        ),
      );
}

class Btn extends StatelessWidget {
  const Btn(this.label,
      {super.key, this.onTap, this.kind = Kind.primary, this.icon, this.height = 52, this.size = 16, this.radius = 16});

  final String label;
  final VoidCallback? onTap;
  final Kind kind;
  final IconData? icon;
  final double height;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = _colors(kind);
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Opacity(
        opacity: onTap == null ? .5 : 1,
        child: Press(
          onTap: onTap,
          radius: radius,
          color: bg,
          side: BorderSide(color: border, width: 2),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height, minWidth: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (icon != null) ...[Icon(icon, size: 20, color: fg), const SizedBox(width: 8)],
                  Flexible(
                    // سطرين عشان ما ينقص اسم الزر على الشاشة الصغيرة أو الخط الكبير.
                    child: Text(label,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: ts(size, weight: FontWeight.w800, color: fg, height: 1.3)),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// رابط تحته خط.
class LinkText extends StatelessWidget {
  const LinkText(this.label, {super.key, required this.onTap, this.color = C.ink});

  final String label;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(foregroundColor: color, minimumSize: const Size(48, 48)),
        child: Text(label,
            textAlign: TextAlign.center,
            style: ts(13, weight: FontWeight.w700, color: color)
                .copyWith(decoration: TextDecoration.underline, decorationColor: color)),
      );
}

/// زر صغير مربع بإطار (رجوع، إعدادات...).
class SquareButton extends StatelessWidget {
  const SquareButton(this.icon, {super.key, required this.tooltip, required this.onTap, this.color = C.ink});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Press(
          onTap: onTap,
          color: C.white,
          side: const BorderSide(color: C.line),
          child: SizedBox(width: 48, height: 48, child: Icon(icon, size: 24, color: color, semanticLabel: tooltip)),
        ),
      );
}

/// شارة مدورة.
class Pill extends StatelessWidget {
  const Pill(this.label,
      {super.key, this.background = C.bg, this.foreground = C.ink, this.size = 13, this.height = 28, this.onTap, this.icon});

  final IconData? icon;

  final String label;
  final Color background;
  final Color foreground;
  final double size;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Center(
        widthFactor: 1,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: size + 3, color: foreground), const SizedBox(width: 6)],
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ts(size, weight: FontWeight.w800, color: foreground, height: 1.3)),
          ),
        ]),
      ),
    );
    return SizedBox(
      height: onTap == null ? height : math.max(height, 48),
      child: onTap == null
          ? DecoratedBox(decoration: ShapeDecoration(color: background, shape: const StadiumBorder()), child: text)
          : Press(onTap: onTap, radius: 30, color: background, child: text),
    );
  }
}

// ---------- الصفحات ----------

class AppHeader extends StatelessWidget {
  const AppHeader(this.title, {super.key, this.onBack, this.trailing, this.subtitle, this.logo = false});

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final Widget? trailing;
  final bool logo;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        child: Row(children: [
          if (onBack != null) ...[
            SquareButton(Icons.arrow_back_rounded, tooltip: 'رجوع', onTap: onBack!),
            const SizedBox(width: 12),
          ] else if (logo) ...[
            const LogoBox(size: 40),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ts(22, weight: FontWeight.w800, color: C.ink)),
              if (subtitle != null) Text(subtitle!, style: ts(13, color: C.muted)),
            ]),
          ),
          ?trailing,
        ]),
      );
}

/// صفحة: رأس، ومحتوى بيتمرر، وأزرار ثابتة تحت. خط تحت الرأس لما المحتوى يمرق تحته.
class AppPage extends StatefulWidget {
  const AppPage(
      {super.key,
      this.header,
      required this.children,
      this.bottom,
      this.background = C.bg,
      this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 16)});

  final Widget? header;
  final List<Widget> children;
  final Widget? bottom;
  final Color background;
  final EdgeInsets padding;

  @override
  State<AppPage> createState() => _AppPageState();
}

class _AppPageState extends State<AppPage> {
  bool _under = false;

  bool _scrolled(ScrollNotification n) {
    final under = n.depth == 0 && n.metrics.pixels > 0;
    if (n.depth == 0 && under != _under) setState(() => _under = under);
    return false;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: widget.background,
        body: SafeArea(
          child: Column(children: [
            ?widget.header,
            if (widget.header != null) Divider(height: 1, color: _under ? C.line : C.line.withValues(alpha: 0)),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) => NotificationListener<ScrollNotification>(
                  onNotification: _scrolled,
                  child: SingleChildScrollView(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: box.maxHeight),
                      child: Padding(
                        padding: widget.padding,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (widget.bottom != null)
              Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: SizedBox(width: double.infinity, child: widget.bottom)),
          ]),
        ),
      );
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.color = C.white, this.padding = const EdgeInsets.all(16), this.radius = 16, this.border = C.line, this.borderWidth = 1});

  final Widget child;
  final Color color;
  final EdgeInsets padding;
  final double radius;
  final Color? border;
  final double borderWidth;

  @override
  Widget build(BuildContext context) => Material(
        color: color,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: border == null ? BorderSide.none : BorderSide(color: border!, width: borderWidth),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      );
}

/// شريط ملاحظة: أصفر للنت، أخضر للتمام، أحمر للمشاكل.
class Notice extends StatelessWidget {
  const Notice(this.text, {super.key, this.background = C.mustSoft, this.foreground = C.amber, this.icon});

  final String text;
  final Color background;
  final Color foreground;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(16)),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[Icon(icon, size: 20, color: foreground), const SizedBox(width: 10)],
          Flexible(
            child: Text(text,
                textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: foreground, height: 1.5)),
          ),
        ]),
      );
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.icon, this.title, this.text, {super.key, this.action});

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 96,
            height: 96,
            decoration: const BoxDecoration(color: C.greenSoft, shape: BoxShape.circle),
            child: Icon(icon, size: 42, color: C.green),
          ),
          const SizedBox(height: 18),
          Text(title, textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.ink)),
          const SizedBox(height: 4),
          Text(text, textAlign: TextAlign.center, style: ts(13, color: C.muted)),
          if (action != null) ...[const SizedBox(height: 18), action!],
        ]),
      );
}

/// مستطيل رمادي بينبض شوي وقت التحميل.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.width, this.height = 14, this.color = C.skeleton});

  final double? width;
  final double height;
  final Color color;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    motionOn(context) ? _c.repeat(reverse: true) : _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: .45, end: 1.0).animate(_c),
        child: Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(color: widget.color, borderRadius: BorderRadius.circular(widget.height / 2)),
        ),
      );
}

/// اختيار واحد من كم خيار جنب بعض.
class Segmented<T> extends StatelessWidget {
  const Segmented(
      {super.key,
      required this.options,
      required this.value,
      required this.onChanged,
      this.selected = C.navy,
      this.selectedText = C.white,
      this.outlined = false});

  /// علبة بيضا بإطار، والمختار إطاره كحلي (بدون تعبئة).
  final bool outlined;

  final List<(T, String, String?)> options;
  final T value;
  final ValueChanged<T> onChanged;
  final Color selected;
  final Color selectedText;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
            color: outlined ? C.white : C.bg,
            borderRadius: BorderRadius.circular(16),
            border: outlined ? Border.all(color: C.line) : null),
        child: Row(children: [
          for (final (v, label, sub) in options)
            Expanded(
              child: Semantics(
                selected: v == value,
                button: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(v),
                  child: AnimatedContainer(
                    duration: anim(context, 180),
                    constraints: const BoxConstraints(minHeight: 40),
                    padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                    decoration: BoxDecoration(
                        color: v == value ? (outlined ? C.white : selected) : selected.withValues(alpha: 0),
                        border: outlined ? Border.all(color: v == value ? C.navy : C.white.withValues(alpha: 0), width: 2) : null,
                        borderRadius: BorderRadius.circular(16)),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
                      Text(label,
                          maxLines: 1,
                          style: ts(16,
                              weight: v == value || !outlined ? FontWeight.w800 : FontWeight.w500,
                              color: v == value ? (outlined ? C.navy : selectedText) : (outlined ? C.muted : C.ink),
                              height: 1.3)),
                      if (sub != null)
                        Text(sub, style: ts(13, color: v == value ? selectedText.withValues(alpha: .8) : C.muted)),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      );
}

// ---------- نوافذ ----------

/// سؤال تأكيد بزرين.
Future<bool> askDialog(BuildContext context,
        {required String title, required String body, required String ok, String cancel = 'لا', Kind kind = Kind.danger}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(title: title, children: [
        Text(body, style: ts(16, color: C.muted, height: 1.6)),
      ], actions: [
        Btn(ok, kind: kind, height: 48, onTap: () => Navigator.pop(context, true)),
        Btn(cancel, kind: Kind.soft, height: 48, onTap: () => Navigator.pop(context, false)),
      ]),
    ) ??
    false;

class AppDialog extends StatelessWidget {
  const AppDialog({super.key, required this.title, required this.children, required this.actions});

  final String title;
  final List<Widget> children;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(title, style: ts(22, weight: FontWeight.w800, color: C.ink)),
            const SizedBox(height: 10),
            ...children,
            const SizedBox(height: 20),
            Row(children: [
              for (final (i, a) in actions.indexed) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: a)],
            ]),
          ]),
        ),
      );
}

/// ورقة من تحت بعنوان.
Future<T?> showAppSheet<T>(BuildContext context, {String? title, required WidgetBuilder builder}) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .85),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 14 + MediaQuery.viewInsetsOf(context).bottom),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (title != null) ...[
                Text(title, style: ts(22, weight: FontWeight.w800, color: C.ink)),
                const SizedBox(height: 8),
              ],
              builder(context),
            ]),
          ),
        ),
      ),
    );

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message, textAlign: TextAlign.center)));
}

// ---------- خانات ----------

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

/// خانة أرقام: بتقبل الأرقام العربية كمان.
class DigitsField extends StatelessWidget {
  const DigitsField(
      {super.key,
      required this.controller,
      this.hint,
      this.obscure = false,
      this.maxLength,
      this.onSubmitted,
      this.onChanged});
  final ValueChanged<String>? onChanged;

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
        onChanged: onChanged,
        style: ts(16, weight: FontWeight.w700, color: C.ink),
        inputFormatters: [
          TextInputFormatter.withFunction((_, v) => v.copyWith(text: westernDigits(v.text))),
          FilteringTextInputFormatter.digitsOnly,
          if (maxLength != null) LengthLimitingTextInputFormatter(maxLength),
        ],
        decoration: InputDecoration(hintText: hint, hintTextDirection: TextDirection.rtl),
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
              height: 62,
              margin: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: C.ink, borderRadius: BorderRadius.circular(16)),
              child: Text(d, style: ts(22, weight: FontWeight.w800, color: C.must, height: 1.2)),
            ),
        ]),
      );
}

// ---------- سطور بتفتح ----------

/// عنوان صغير فوق مجموعة سطور.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(text, style: ts(13, weight: FontWeight.w800, color: C.muted)),
      );
}

/// سطر واحد بيفتح إشي: عنوان، وتحته ملخص، أو قيمة بآخره.
class SettingRow extends StatelessWidget {
  const SettingRow(this.title,
      {super.key,
      this.subtitle,
      this.value,
      this.subColor = C.muted,
      this.icon,
      this.titleColor = C.ink,
      this.big = false,
      this.trailing,
      this.onTap});

  /// زر صغير مكان السهم.
  final Widget? trailing;

  final String title;
  final String? subtitle;
  final String? value;
  final Color subColor;
  final IconData? icon;
  final Color titleColor;

  /// القيمة كبيرة (الكود).
  final bool big;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(children: [
              if (icon != null) ...[Icon(icon, size: 24, color: C.ink), const SizedBox(width: 12)],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(title, style: ts(16, weight: FontWeight.w700, color: titleColor)),
                  if (subtitle != null)
                    Text(subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: ts(13, color: subColor)),
                ]),
              ),
              if (value != null) ...[
                const SizedBox(width: 8),
                Flexible(
                  child: Text(value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: ts(big ? 22 : 16, weight: big ? FontWeight.w800 : FontWeight.w700, color: big ? C.ink : C.muted)),
                ),
              ],
              if (trailing != null)
                trailing!
              else if (onTap != null) ...[
                const SizedBox(width: 4),
                const Icon(Icons.chevron_left_rounded, size: 22, color: C.muted),
              ],
            ]),
          ),
        ),
      );
}

/// سطور جوا كرت واحد، بينهم خط.
class RowCard extends StatelessWidget {
  const RowCard(this.rows, {super.key});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Panel(
        padding: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16, color: C.line),
            row,
          ],
        ]),
      );
}
