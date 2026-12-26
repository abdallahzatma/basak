import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../art/scenes.dart';
import '../theme.dart';

/// رسمة بتعبي المكان. ما بتنقلب بالعربي.
class ArtView extends StatelessWidget {
  const ArtView(this.svg, {super.key, this.fit = BoxFit.cover, this.alignment = Alignment.bottomCenter});

  final String svg;
  final BoxFit fit;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => SizedBox.expand(
        child: ExcludeSemantics(child: SvgPicture.string(svg, fit: fit, alignment: alignment, clipBehavior: Clip.hardEdge)),
      );
}

/// رسمة بتنرسم على قد المكان: بتاخد الارتفاع بإحداثيات التصميم.
class SceneView extends StatelessWidget {
  const SceneView(this.scene, {super.key});

  final String Function(double height) scene;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => ArtView(scene(box.maxHeight * 390 / box.maxWidth)),
      );
}

/// شارة صغيرة مدورة فوق الرسمة.
class Tag extends StatelessWidget {
  const Tag(this.label,
      {super.key, this.background = C.white, this.foreground = C.navy, this.size = 13, this.dot, this.onTap});

  final String label;
  final Color background;
  final Color foreground;
  final double size;
  final Color? dot;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: background,
        borderRadius: BorderRadius.circular(30),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(30),
          child: Container(
            // إذا بتنكبس، لازم تكون كبيرة على الإصبع.
            constraints: BoxConstraints(minHeight: onTap == null ? 0 : 40),
            padding: EdgeInsets.symmetric(horizontal: size, vertical: size / 3.5),
            child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
              if (dot != null) ...[
                Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ts(size, weight: FontWeight.w800, color: foreground, height: 1.35)),
              ),
            ]),
          ),
        ),
      );
}

class LogoBadge extends StatelessWidget {
  const LogoBadge({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) => Image.asset('assets/logo/basak-icon.png', width: size, height: size, semanticLabel: 'باصك');
}

/// سطر حالة: نقطة ملونة ونص.
class StatusLine extends StatelessWidget {
  const StatusLine(this.label, {super.key, this.dot = C.teal, this.color = C.muted});

  final String label;
  final Color dot;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
        const SizedBox(width: 7),
        Flexible(child: Text(label, textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: color))),
      ]);
}

/// عنوان صفحة بيضا مع رجوع.
class PageHeader extends StatelessWidget {
  const PageHeader(this.title, {super.key, this.onBack, this.trailing});

  final String title;
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 10, 16, 6),
        child: Row(children: [
          if (onBack != null)
            IconButton(tooltip: 'رجوع', onPressed: onBack, icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20))
          else
            const SizedBox(width: 12),
          const SizedBox(width: 4),
          Expanded(
            child: Text(title,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(22, weight: FontWeight.w800, color: C.navy)),
          ),
          ?trailing,
        ]),
      );
}

/// شريط الرسمة اللي بأسفل الصفحات البيضا. بيختفي والكيبورد طالعة.
class ArtFooter extends StatelessWidget {
  const ArtFooter({super.key, this.driver = false});

  final bool driver;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (media.viewInsets.bottom > 0 || media.size.height < 620) return const SizedBox.shrink();
    return AspectRatio(aspectRatio: 390 / 176, child: ArtView(footerScene(driver: driver)));
  }
}

/// صفحة بيضا: محتوى بيتمرر، وزر تحت، ورسمة بالأسفل.
class ArtPage extends StatelessWidget {
  const ArtPage({super.key, required this.header, required this.children, this.footer = true, this.driver = false, this.padding = const EdgeInsets.fromLTRB(20, 8, 20, 12)});

  final Widget header;
  final List<Widget> children;
  final bool footer;
  final bool driver;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.white,
        body: Column(children: [
            Expanded(
              child: SafeArea(
                bottom: false,
                child: Column(children: [
                  header,
                  Expanded(
                    child: LayoutBuilder(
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
                    ),
                  ),
                ]),
              ),
            ),
            if (footer) ArtFooter(driver: driver) else const SafeArea(top: false, child: SizedBox.shrink()),
        ]),
      );
}

/// الورقة البيضا المدورة تحت الرسمة.
class ArtSheet extends StatelessWidget {
  const ArtSheet({super.key, required this.child, this.behind = const Color(0xFF5C7A57)});

  final Widget child;
  final Color behind;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: behind,
        child: Container(
          width: double.infinity,
          decoration: const BoxDecoration(color: C.white, borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
          child: SafeArea(top: false, child: child),
        ),
      );
}

/// نقطة بإحداثيات التصميم (عرض 390) فوق رسمة، موسّطة أفقياً.
Widget placed(double x, double y, double scale, Widget child, {double maxWidth = 130}) => Positioned(
      left: x.clamp(maxWidth / 2 / scale + 4, 390 - maxWidth / 2 / scale - 4) * scale - maxWidth / 2,
      top: y * scale,
      width: maxWidth,
      child: Center(child: child),
    );

