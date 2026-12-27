import 'dart:async';

import 'package:flutter/material.dart';

import '../perms.dart';
import '../theme.dart';
import '../widgets/kit.dart';

/// شرح متحرك: كيف تسمح بالرسائل لتطبيق متثبت من ملف APK، حسب نوع الموبايل.
class SmsGuideScreen extends StatefulWidget {
  const SmsGuideScreen({super.key, required this.permissions, required this.maker});

  final Permissions permissions;
  final String maker;

  @override
  State<SmsGuideScreen> createState() => _SmsGuideScreenState();
}

/// (شو بتعمل، عنوان شاشة الموبايل، السطور، السطر المطلوب)
typedef _Step = (String, String, List<String>, int);

List<_Step> smsSteps(String maker) {
  final samsung = maker.contains('samsung');
  return [
    ('اكبس «اسمح بالرسائل». إذا طلع «إعداد محظور»، اكبس «حسناً»', 'إعداد محظور', ['حسناً  OK'], 0),
    ('افتح إعدادات باصك، واكبس النقاط التلاتة فوق', samsung ? 'معلومات التطبيق' : 'باصك', ['⋮', 'الأذونات', 'التخزين'], 0),
    ('اختار «السماح بالإعدادات المحظورة»، وأكّد بقفل الموبايل', 'القائمة', ['السماح بالإعدادات المحظورة', 'Allow restricted settings'], 0),
    ('ارجع على «الأذونات»، بعدين «الرسائل»، واختار «سماح»', 'الأذونات', ['الموقع', 'الرسائل القصيرة SMS: سماح', 'الإشعارات'], 1),
  ];
}

String? makerNote(String maker) {
  if (maker.contains('samsung')) return 'بموبايلات سامسونج: الإعدادات، التطبيقات، باصك';
  if (['xiaomi', 'redmi', 'poco'].any(maker.contains)) {
    return 'بموبايلات شاومي: الإعدادات، التطبيقات، إدارة التطبيقات، باصك. وشغّل «التشغيل التلقائي»';
  }
  if (['oppo', 'realme', 'oneplus'].any(maker.contains)) {
    return 'بموبايلات أوبو وريلمي: الإعدادات، التطبيقات، إدارة التطبيقات، باصك';
  }
  if (['huawei', 'honor'].any(maker.contains)) {
    return 'بموبايلات هواوي: الإعدادات، التطبيقات، باصك، الأذونات. وبـ«تشغيل التطبيقات» خليه يدوي ومسموح';
  }
  return null;
}

class _SmsGuideScreenState extends State<SmsGuideScreen> with SingleTickerProviderStateMixin {
  static const _perStep = Duration(milliseconds: 2600);

  late final List<_Step> _steps = smsSteps(widget.maker);
  late final _c = AnimationController(vsync: this, duration: _perStep * _steps.length);
  int? _held;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    motionOn(context) && _held == null ? _c.repeat() : _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Future<void> _allow() async {
    final navigator = Navigator.of(context);
    if (await widget.permissions.request(AppPermission.sms)) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final note = makerNote(widget.maker);
    return AppPage(
      header: AppHeader('كيف تسمح بالرسائل', onBack: () => Navigator.pop(context)),
      bottom: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Btn('اسمح بالرسائل', onTap: () => unawaited(_allow())),
        const SizedBox(height: 8),
        Btn('افتح إعدادات باصك', kind: Kind.ghost, onTap: () => unawaited(widget.permissions.openSettings())),
      ]),
      children: [
        AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value * _steps.length;
            final i = _held ?? t.floor().clamp(0, _steps.length - 1);
            final pulse = motionOn(context) ? (t - t.floor()) : .5;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _PhoneMock(step: _steps[i], pulse: pulse),
              const SizedBox(height: 10),
              Text('${i + 1}. ${_steps[i].$1}',
                  textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.ink, height: 1.6)),
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var k = 0; k < _steps.length; k++)
                  InkResponse(
                    onTap: () => setState(() {
                      _held = k;
                      _c.stop();
                    }),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: CircleAvatar(
                        radius: 12,
                        backgroundColor: k == i ? C.navy : C.bg,
                        child: Text('${k + 1}', style: ts(13, weight: FontWeight.w800, color: k == i ? C.white : C.ink)),
                      ),
                    ),
                  ),
              ]),
            ]);
          },
        ),
        if (note != null) ...[const SizedBox(height: 8), Notice(note, background: C.mustSoft, foreground: C.ink)],
      ],
    );
  }
}

/// موبايل مرسوم، والإصبع على السطر المطلوب.
class _PhoneMock extends StatelessWidget {
  const _PhoneMock({required this.step, required this.pulse});

  final _Step step;
  final double pulse;

  @override
  Widget build(BuildContext context) {
    final (_, title, rows, target) = step;
    return Center(
      child: ExcludeSemantics(
        child: Container(
          width: 250,
          padding: const EdgeInsets.fromLTRB(10, 14, 10, 18),
          decoration: BoxDecoration(
              color: C.bg, borderRadius: BorderRadius.circular(34), border: Border.all(color: C.ink, width: 6)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Center(child: Container(width: 60, height: 6, decoration: ShapeDecoration(color: C.ink, shape: const StadiumBorder()))),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.navy)),
            const SizedBox(height: 10),
            for (var i = 0; i < rows.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Stack(clipBehavior: Clip.none, children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                        color: i == target ? C.mustSoft : C.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: i == target ? C.must : C.line, width: 2)),
                    // «⋮» أيقونة: الخط ما فيه هالرمز.
                    child: rows[i] == '⋮'
                        ? const Align(alignment: Alignment.centerLeft, child: Icon(Icons.more_vert_rounded, size: 22, color: C.ink))
                        : Text(rows[i], style: ts(13, weight: FontWeight.w800, color: C.ink)),
                  ),
                  if (i == target)
                    Positioned(
                      left: 18,
                      bottom: -14,
                      child: Transform.scale(
                        scale: 1 - .25 * (pulse < .5 ? pulse : 1 - pulse),
                        child: Stack(alignment: Alignment.center, children: [
                          Container(
                            width: 20 + 34 * pulse,
                            height: 20 + 34 * pulse,
                            decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: C.navy.withValues(alpha: 1 - pulse), width: 3)),
                          ),
                          const Icon(Icons.touch_app_rounded, size: 34, color: C.navy),
                        ]),
                      ),
                    ),
                ]),
              ),
            const SizedBox(height: 6),
          ]),
        ),
      ),
    );
  }
}
