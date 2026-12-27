import 'dart:async';

import 'package:flutter/material.dart';

import '../models.dart';
import '../perms.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import 'sms_guide.dart';

typedef _Item = (AppPermission, IconData, String, String, bool);

/// «قبل ما نبلّش»: كل إذن بيحتاجه هالمستخدم، وليش. [role] null يعني موظف.
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key, required this.role, required this.onDone, this.permissions});

  final Role? role;
  final VoidCallback onDone;
  final Permissions? permissions;

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> {
  late final Permissions _p = widget.permissions ?? AndroidPermissions();
  final Set<AppPermission> _granted = {};
  String _maker = '';
  late final AppLifecycleListener _resume = AppLifecycleListener(onResume: _refresh);

  /// (الإذن، أيقونة، العنوان، ليش، ضروري)
  List<_Item> get _items => switch (widget.role) {
        Role.driver => const [
            (AppPermission.location, Icons.location_on_rounded, 'الموقع', 'عشان الموظفين يشوفوا وين الباص', true),
            (AppPermission.notifications, Icons.notifications_rounded, 'الإشعارات', 'للمنبّه وتنبيهات الرحلة', true),
            (AppPermission.sms, Icons.sms_rounded, 'الرسائل', 'لتبعت للموظفين من شريحتك', false),
            (AppPermission.phone, Icons.sim_card_rounded, 'الشريحة', 'لتختار من أي شريحة تنبعت', false),
            (AppPermission.battery, Icons.battery_charging_full_rounded, 'البطارية', 'عشان المنبّه والرحلة ما يوقفوا بالخلفية', true),
          ],
        Role.admin => const [
            (AppPermission.location, Icons.location_on_rounded, 'الموقع', 'لتحط المحطة من مكانك', false),
          ],
        null => const [
            (AppPermission.notifications, Icons.notifications_rounded, 'الإشعارات', 'ليوصلك «الباص قرّب» بصوت', true),
            (AppPermission.battery, Icons.battery_charging_full_rounded, 'البطارية', 'عشان الإشعار ما يتأخر', true),
            (AppPermission.location, Icons.location_on_rounded, 'الموقع', 'بس لتحدد بيتك عالخريطة', false),
          ],
      };

  @override
  void initState() {
    super.initState();
    _resume;
    unawaited(_refresh());
    unawaited(_p.maker().then((m) {
      if (mounted) setState(() => _maker = m);
    }));
  }

  @override
  void dispose() {
    _resume.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final granted = <AppPermission>{};
    for (final (p, _, _, _, _) in _items) {
      if (await _p.granted(p)) granted.add(p);
    }
    if (mounted) {
      setState(() => _granted
        ..clear()
        ..addAll(granted));
    }
  }

  Future<void> _allow(AppPermission p) async {
    final ok = await _p.request(p);
    await _refresh();
    // الرسائل على تطبيق من ملف APK: أندرويد بيمنعها لحد ما تسمح بالإعدادات.
    if (!ok && p == AppPermission.sms && mounted) await _smsGuide();
  }

  Future<void> _smsGuide() async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => SmsGuideScreen(permissions: _p, maker: _maker)));
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    // شاومي وأوبو وهواوي وفيفو: «التشغيل التلقائي» ما بينطلب من التطبيق.
    final autostart = widget.role != Role.admin &&
        const ['xiaomi', 'redmi', 'poco', 'oppo', 'realme', 'oneplus', 'huawei', 'honor', 'vivo'].any(_maker.contains);
    final missing = _items.where((i) => i.$5 && !_granted.contains(i.$1)).isNotEmpty;
    // زر قوي واحد: أول إذن لازم لسا ما انعطى.
    final next = _items.where((i) => !_granted.contains(i.$1)).map((i) => i.$1).firstOrNull;
    return AppPage(
      header: const AppHeader('قبل ما نبلّش', logo: true, subtitle: 'مرة وحدة، وبعدها كل شي بيمشي لحاله'),
      bottom: Btn(missing ? 'كمّل هلأ، وبرجعلها بعدين' : 'يلا نبلّش',
          key: const Key('perms-done'), kind: missing ? Kind.ghost : Kind.primary, onTap: widget.onDone),
      children: [
        for (final (p, icon, title, why, required) in _items)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Panel(
              radius: 16,
              padding: const EdgeInsets.all(12),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                      color: _granted.contains(p) ? C.greenSoft : C.mustSoft, borderRadius: BorderRadius.circular(16)),
                  child: Icon(icon, color: _granted.contains(p) ? C.green : C.amber),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(required ? title : '$title (اختياري)', style: ts(16, weight: FontWeight.w800, color: C.ink)),
                    Text(why, style: ts(13, color: C.muted)),
                    if (p == AppPermission.sms && !_granted.contains(p))
                      InkWell(
                        onTap: _smsGuide,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text('ما بيسمح؟ شوف كيف',
                              style: ts(13, weight: FontWeight.w800, color: C.navy)
                                  .copyWith(decoration: TextDecoration.underline)),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(width: 8),
                AnimatedSwitcher(
                  duration: anim(context, 300),
                  transitionBuilder: (child, a) =>
                      ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: child),
                  child: _granted.contains(p)
                      ? Icon(Icons.check_circle_rounded, key: ValueKey('ok-$p'), color: C.green, size: 30)
                      : Btn('اسمح',
                          key: Key('allow-${p.name}'),
                          kind: p == next ? Kind.primary : Kind.outline,
                          height: 48,
                          onTap: () => _allow(p)),
                ),
              ]),
            ),
          ),
        if (autostart)
          Panel(
            radius: 16,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('وكمان: «التشغيل التلقائي»', style: ts(16, weight: FontWeight.w800, color: C.ink)),
              Text('موبايلك بيوقف التطبيقات لما تسكّرها. من إعدادات باصك شغّل «التشغيل التلقائي»، عشان المنبّه والإشعارات توصلك',
                  style: ts(13, color: C.muted)),
              const SizedBox(height: 8),
              Btn('افتح إعدادات باصك', kind: Kind.ghost, height: 48, onTap: () => unawaited(_p.openSettings())),
            ]),
          ),
      ],
    );
  }
}
