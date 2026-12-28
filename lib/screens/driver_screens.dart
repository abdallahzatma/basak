import 'dart:async';

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../core/direction.dart';
import 'permissions_screen.dart';
import '../backend/backend.dart';
import '../backend/demo_backend.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../core/shift.dart';
import '../core/smart.dart';
import '../driver/device_guard.dart';
import '../driver/trip_controller.dart';
import '../models.dart';
import '../sound.dart';
import '../theme.dart';
import '../widgets/alarm_settings.dart';
import '../widgets/kit.dart';
import '../widgets/now_line.dart';
import '../widgets/road.dart';
import '../widgets/sound_check.dart';
import '../widgets/switch_row.dart';
import 'rider_screen.dart';
import 'confirm_leave.dart';

class DriverShell extends StatefulWidget {
  const DriverShell({super.key, required this.state});

  final AppState state;

  @override
  State<DriverShell> createState() => _DriverShellState();
}

class _DriverShellState extends State<DriverShell> with WidgetsBindingObserver {
  TripController get _c => widget.state.trips!;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onChange);
    WidgetsBinding.instance.addObserver(this);
  }

  /// رجع من الإعدادات: بنفحص فوراً.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_c.checkDevice());
    // يمكن المسؤول حط بديل أو عطلة.
    if (_c.trip == null) unawaited(_c.refreshHome());
  }

  void _onChange() {
    if (_c.expired) widget.state.logout();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.state.trips?.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_c, widget.state]),
        builder: (context, _) => Scaffold(
          backgroundColor: C.bg,
          body: AnimatedSwitcher(
            duration: anim(context, 300),
            child: _c.blocker != null
                ? _LocationGate(key: const ValueKey('gate'), state: widget.state, controller: _c)
                : _c.running
                    ? _TripView(key: const ValueKey('trip'), state: widget.state, controller: _c)
                    : _StartView(key: const ValueKey('start'), state: widget.state, controller: _c),
          ),
        ),
      );
}

void _shareCode(String code) =>
    unawaited(SharePlus.instance.share(ShareParams(text: 'هاد كود الباص بتطبيق باصك: $code')));

String _sentLine(TripController c) => c.sms.waiting > 0
    ? 'رسائل SMS: انبعت ${c.sms.sentCount}، وباقي ${c.sms.waiting}'
    : 'رسائل SMS: انبعت ${c.sms.sentCount}';

/// الموقع لازم يكون شغال وحقيقي طول ما السواق فاتح التطبيق.
class _LocationGate extends StatelessWidget {
  const _LocationGate({super.key, required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final issue = controller.blocker;
    // الشاشة القديمة بتضل لحظة أثناء الانتقال.
    if (issue == null) return const SizedBox.shrink();
    final (title, text, button) = switch (issue) {
      LocationIssue.off => ('الـGPS مطفي!', 'شغّل الموقع عشان تكمّل', 'شغّل الموقع'),
      LocationIssue.denied => (
          'التطبيق محتاج موقعك',
          'بدونه الموظفين ما بشوفوا وين الباص. لما يسألك، اختار «أثناء استخدام التطبيق»',
          'اسمح بالموقع'
        ),
      LocationIssue.coarse => (
          'شغّل الموقع الدقيق',
          'من «الأذونات» بعدين «الموقع»، شغّل «استخدام الموقع الدقيق»',
          'افتح إعدادات التطبيق'
        ),
      LocationIssue.mock => (
          'في موقع وهمي شغال',
          'اطفي تطبيق الموقع الوهمي من «خيارات المطوّر»، وبنرجع لحالنا',
          null
        ),
    };
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: C.red, borderRadius: BorderRadius.circular(16)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.location_off_rounded, size: 72, color: C.white),
                const SizedBox(height: 12),
                Text(title, textAlign: TextAlign.center, style: ts(22, weight: FontWeight.w800, color: C.white)),
                const SizedBox(height: 8),
                Text(text, textAlign: TextAlign.center, style: ts(16, color: C.white, height: 1.6)),
                if (button != null) ...[
                  const SizedBox(height: 18),
                  Btn(button, kind: Kind.white, onTap: () async {
                    await controller.guard.fixLocation(issue);
                    await controller.checkDevice();
                  }),
                ],
              ]),
            ),
            const SizedBox(height: 16),
            // العطل ما بده موقع، فبضل متاح.
            if (controller.brokenAt != null)
              _BrokenNote(controller: controller)
            else
              Center(child: LinkText('الباص خربان', color: C.red, onTap: () => _confirmBreakdown(context, controller))),
            if (controller.running)
              Center(child: LinkText('إنهاء الرحلة', onTap: controller.end))
            else
              Center(
                  child: LinkText('تسجيل الخروج', color: C.muted, onTap: () async {
                if (await confirmDriverLogout(context)) await state.logout();
              })),
          ]),
        ),
      ),
    );
  }
}

/// كبسة بالغلط بتكلف السواق رسائل، فبنتأكد إذا في رسائل رح تنبعت.
Future<void> _start(BuildContext context, TripController controller) async {
  unawaited(HapticFeedback.mediumImpact());
  final sub = controller.subBy;
  if (sub != null &&
      !await askDialog(context,
          title: 'تبدأ الرحلة؟',
          body: 'المسؤول حاط $sub سايق بدالك اليوم. إذا رجعت، خليه يلغي البديل.',
          ok: 'ابدأ',
          kind: Kind.primary)) {
    return;
  }
  if (!context.mounted) return;
  await controller.checkDevice();
  if (!context.mounted) return;
  final count = controller.startSmsCount;
  final noData = controller.dataOff && controller.dataOffBlock == null;
  if ((count > 0 || noData) &&
      !await askDialog(context,
          title: noData ? 'تبدأ بدون بيانات؟' : 'تبدأ الرحلة؟',
          body: [
            if (count > 0) 'رح تنبعت رسالة من رقمك لـ${employeesCount(count)}.',
            if (noData) 'الموظفين ما رح يشوفوا الباص على الخريطة لحد ما ترجع البيانات.',
          ].join(' '),
          ok: 'ابدأ',
          kind: Kind.primary)) {
    return;
  }
  await controller.start();
}

// ---------- قبل الرحلة ----------

class _StartView extends StatelessWidget {
  const _StartView({super.key, required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final home = controller.home;
    final height = MediaQuery.sizeOf(context).height;
    final broken = controller.brokenAt != null;
    // البيانات المطفية مش مشكلة كبيرة إذا الرسائل بتوصل.
    final alert = controller.gpsOff || (controller.dataOff && controller.dataOffBlock != null);
    final offline = !controller.online && !controller.dataOff && !alert;
    final off = controller.offReason;
    final hour = DateTime.now().hour;
    final name = home?.driverName ?? state.staff?.name ?? '';
    // على الموبايل الصغير، ومع ملاحظة البيانات، زر البدء بيضل باين.
    final tight = height < 700 && controller.dataOff;
    final button = tight ? 128.0 : (height * .24).clamp(136.0, 200.0);
    const gap = SizedBox(height: 16);
    return SafeArea(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Row(children: [
            const LogoBox(size: 40),
            const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${hour < 12 ? 'صباح الخير' : 'مسا الخير'}، $name',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(22, weight: FontWeight.w800, color: C.ink)),
                const NowLine(period: true, weight: FontWeight.w500),
              ]),
            ),
            SquareButton(Icons.settings_outlined, tooltip: 'الإعدادات', onTap: () => _openSettings(context, state, controller)),
          ]),
        ),
        Expanded(
          child: CustomScrollView(slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (alert)
                    ...[_DeviceAlert(controller: controller), gap]
                  else if (controller.dataOff)
                    ...[_DataOffNote(controller: controller), gap],
                  if (controller.error != null) ...[
                    Notice(controller.error!, background: C.redSoft, foreground: C.red),
                    gap,
                  ],
                  if (offline) ...[
                    const Notice('النت قاطع. ابدأ عادي، وكل شي بينبعت لما يرجع', icon: Icons.wifi_off_rounded),
                    gap,
                  ],
                  if (off != null) ...[
                    Notice(off == 'holiday' ? 'اليوم عطلة على خطك' : 'اليوم مش يوم دوام على خطك',
                        background: C.greenSoft, foreground: C.green),
                    gap,
                  ],
                  if (broken) ...[
                    _BrokenNote(controller: controller),
                    gap,
                  ] else ...[
                    if (controller.fixPending) ...[
                      const Notice('خبر التصليح بيوصل للموظفين لما يرجع النت', background: C.greenSoft, foreground: C.green),
                      gap,
                    ],
                    Segmented<TripDir>(
                      options: const [(TripDir.go, 'الصبح: للشغل', null), (TripDir.back, 'المسا: رجعة', null)],
                      value: controller.nextDir,
                      outlined: true,
                      onChanged: controller.pickDir,
                    ),
                    gap,
                    Panel(
                      padding: EdgeInsets.zero,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        _NextTrip(controller: controller),
                        const Divider(height: 1, indent: 16, endIndent: 16, color: C.line),
                        _DutyRow(controller: controller),
                      ]),
                    ),
                    if (!tight) ...[gap, RowCard([_ShiftRow(controller: controller)])],
                  ],
                  if (controller.queue.isNotEmpty && !controller.dataOff) ...[
                    gap,
                    const Notice('في رحلة محفوظة على الموبايل لسا ما انبعتت', icon: Icons.wifi_off_rounded),
                  ],
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        _StartButton(size: button, onTap: () => _start(context, controller)),
                        if (state.simulate) ...[
                          const SizedBox(height: 8),
                          Text('محاكاة (تجربة)', style: ts(13, color: C.muted)),
                        ],
                      ]),
                    ),
                  ),
                ]),
              ),
            ),
          ]),
        ),
        if (!broken)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(children: [
              if (off != 'weekly') ...[
                Expanded(
                  child: _BottomButton(off == 'holiday' ? 'لغّي العطلة' : 'اليوم عطلة',
                      color: C.ink, border: C.line, onTap: () => _confirmHoliday(context, controller, off != 'holiday')),
                ),
                const SizedBox(width: 16),
              ],
              Expanded(
                child: _BottomButton('الباص خربان',
                    color: C.red, border: const Color(0xFFE9B9B0), onTap: () => _confirmBreakdown(context, controller)),
              ),
            ]),
          ),
      ]),
    );
  }
}

void _openSettings(BuildContext context, AppState state, TripController controller) {
  if (controller.smsOn) unawaited(controller.refreshSms());
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DriverSettingsScreen(state: state, controller: controller)));
}

class _BottomButton extends StatelessWidget {
  const _BottomButton(this.label, {required this.color, required this.border, required this.onTap});

  final String label;
  final Color color;
  final Color border;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Press(
        color: C.white,
        side: BorderSide(color: border, width: 2),
        onTap: onTap,
        child: SizedBox(
          height: 56,
          child: Center(child: Text(label, style: ts(16, weight: FontWeight.w800, color: color))),
        ),
      );
}

/// «اليوم عطلة»: بتوقّف تنبيه الموظفين، فبنتأكد قبلها.
Future<void> _confirmHoliday(BuildContext context, TripController controller, bool on) async {
  final ok = await askDialog(context,
      title: on ? 'اليوم عطلة؟' : 'تلغي العطلة؟',
      body: on
          ? 'موظفين خطك بيوصلهم إشعار إنه ما في باص اليوم.${controller.smsOn ? ' ما بتنبعت رسائل SMS.' : ''}'
          : 'بيوصل للموظفين إشعار إنه العطلة انلغت.',
      ok: on ? 'أيوا، عطلة' : 'لغّي العطلة',
      kind: Kind.primary);
  if (!ok) return;
  try {
    await controller.setHoliday(on);
  } on NetworkException {
    if (context.mounted) toast(context, 'بدها نت. جرّب كمان شوي');
  } on BackendException catch (e) {
    if (context.mounted) toast(context, e.message);
  }
}

/// رحلة السواق الجاية: متى، ومن وين لوين. بتفتح مواعيد المحطات.
class _NextTrip extends StatefulWidget {
  const _NextTrip({required this.controller});

  final TripController controller;

  @override
  State<_NextTrip> createState() => _NextTripState();
}

class _NextTripState extends State<_NextTrip> {
  /// «باقي 12 دقيقة» لازم تتحدث لحالها.
  late final Timer _tick = Timer.periodic(const Duration(seconds: 15), (_) => setState(() {}));

  TripController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final home = controller.home;
    if (home == null || home.stations.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(home == null ? 'عم نجيب خطك ومحطاتك' : 'لسا ما انضافت محطات لخطك. احكي مع المسؤول',
            textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.ink)),
      );
    }
    final route = controller.route;
    final leave = route.first.depart ?? route.first.arrive;
    final now = DateTime.now();
    final until = leave == null ? null : leave - (now.hour * 60 + now.minute);
    final late = until != null && until <= -kLateMinutes && until > -120;
    final soon = until == null
        ? null
        : late
            ? lateText(-until)
            : until > 0 && until <= 90
                ? 'باقي ${minutesText(Duration(minutes: until))}'
                : null;
    // مين سايق: أنا، أو بدال حدا، أو حدا بدالي.
    final (badge, badgeColor, badgeBg) = controller.subBy != null
        ? ('${controller.subBy} سايق بدالك', C.red, C.redSoft)
        : controller.subFor != null
            ? ('إنت بدال ${controller.subFor}', C.green, C.greenSoft)
            : ('إنت سواق اليوم', C.green, C.greenSoft);
    return InkWell(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      onTap: () => _showSchedule(context, route),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('رحلتك الجاية، ${home.lineName}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(13, color: C.muted)),
                Text(leave == null ? stationsCount(home.stations.length) : clockMinutes(leave),
                    style: ts(22, weight: FontWeight.w800, color: C.ink)),
                if (soon != null) Text(soon, style: ts(13, weight: FontWeight.w800, color: late ? C.amber : C.green)),
              ]),
            ),
            const SizedBox(width: 8),
            Flexible(child: Pill(badge, background: badgeBg, foreground: badgeColor, size: 13)),
          ]),
          Row(children: [
            Expanded(
              child: Text('من ${route.first.name} لـ ${route.last.name}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(13, color: C.muted)),
            ),
            const Icon(Icons.chevron_left_rounded, size: 22, color: C.muted),
          ]),
        ]),
      ),
    );
  }
}

void _showSchedule(BuildContext context, List<Station> stations) => showAppSheet<void>(
      context,
      title: 'مواعيد المحطات',
      builder: (context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RoadList.header('المحطة'),
        const SizedBox(height: 6),
        RoadList(columns: true, row: 52, stops: [
          for (final (i, s) in stations.indexed)
            RoadStop(s.name,
                arrive: s.arrive == null ? null : TimeCell(clockMinutes(s.arrive!).split(' ').first),
                depart: s.depart == null || i == stations.length - 1 ? null : TimeCell(clockMinutes(s.depart!).split(' ').first),
                note: i == stations.length - 1 && stations.length > 1 ? 'مقر العمل' : null),
        ]),
        const SizedBox(height: 12),
        Btn('إغلاق', kind: Kind.soft, height: 48, onTap: () => Navigator.pop(context)),
      ]),
    );

/// الدوام اللي حطه المسؤول، وزر «سجّل حضوري».
class _DutyRow extends StatelessWidget {
  const _DutyRow({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final back = controller.nextDir == TripDir.back;
    final report = back ? controller.home?.reportBackMin : controller.home?.reportMin;
    final present = controller.presentAt;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(back ? 'دوام المسا' : 'دوام الصبح', style: ts(13, color: C.muted)),
            Text(report == null ? 'سجّل لما توصل' : 'الحضور ${clockMinutes(report)}',
                style: ts(16, weight: FontWeight.w800, color: C.ink)),
          ]),
        ),
        const SizedBox(width: 8),
        AnimatedSwitcher(
          duration: anim(context, 300),
          child: present == null
              ? Btn('سجّل حضوري', key: const Key('present'), kind: Kind.outline, height: 48, onTap: () {
                  unawaited(HapticFeedback.lightImpact());
                  unawaited(controller.markPresent());
                })
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.check_rounded, color: C.green, size: 22),
                  const SizedBox(width: 6),
                  Text('حضرت ${clock(present, period: false)}', style: ts(16, weight: FontWeight.w800, color: C.green)),
                ]),
        ),
      ]),
    );
  }
}

/// سطر المنبّه على الشاشة الرئيسية.
class _ShiftRow extends StatelessWidget {
  const _ShiftRow({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final next = controller.shift.next(now);
    final value = next == null
        ? 'مطفي'
        : DateUtils.isSameDay(next, now)
            ? clock(next)
            : '${kWeekDays.firstWhere((d) => d.$1 == next.weekday).$2} ${clock(next)}';
    return SettingRow('منبّه الدوام',
        icon: Icons.notifications_none_rounded, value: value, onTap: () => _openShiftAlarm(context, controller));
  }
}

void _openShiftAlarm(BuildContext context, TripController controller) => Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (context) => ListenableBuilder(
          listenable: controller,
          builder: (context, _) => AppPage(
            background: C.bg,
            header: AppHeader('منبّه الدوام', onBack: () => Navigator.of(context).pop()),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              AlarmSettings(
                title: 'منبّه الدوام',
                subtitle: 'بيرن قبل الدوام، حتى والتطبيق مسكر',
                plan: controller.shift,
                onSet: controller.setShift,
                goLabel: 'دوام الصبح',
                goLocked: controller.home?.reportMin == null ? null : 'حضور الصبح (من المسؤول)',
                backLabel: 'دوام المسا',
                backLocked: controller.home?.reportBackMin == null ? null : 'حضور المسا (من المسؤول)',
                lockedNote: 'هالوقت المسؤول بغيّره',
              ),
            ],
          ),
        )));

/// الزر الكبير.
class _StartButton extends StatefulWidget {
  const _StartButton({required this.size, required this.onTap});

  final double size;
  final VoidCallback onTap;

  @override
  State<_StartButton> createState() => _StartButtonState();
}

class _StartButtonState extends State<_StartButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Semantics(
      button: true,
      label: 'ابدأ الرحلة',
      child: AnimatedScale(
        scale: _down ? .95 : 1,
        duration: anim(context, 120),
        child: Material(
          color: C.navy,
          shape: const CircleBorder(),
          child: InkWell(
            key: const Key('start-trip'),
            customBorder: const CircleBorder(),
            onTap: widget.onTap,
            onHighlightChanged: (v) => setState(() => _down = v),
            child: SizedBox(
              width: s,
              height: s,
              child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Container(
                  width: s * .2,
                  height: s * .2,
                  decoration: const BoxDecoration(color: C.must, shape: BoxShape.circle),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Icon(Icons.play_arrow_rounded, color: C.navy, size: s * .15),
                  ),
                ),
                SizedBox(height: s * .08),
                ExcludeSemantics(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('ابدأ الرحلة', style: ts(22, weight: FontWeight.w800, color: C.white)),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _confirmFixed(BuildContext context, TripController controller) async {
  final ok = await askDialog(context,
      title: 'الباص تصلّح؟',
      body: 'بتنشال «ما في مواصلات اليوم» من تطبيق الموظفين، وبيوصلهم إشعار.'
          '${controller.smsOn ? '\nوللي وصلتهم رسالة العطل بتوصلهم رسالة إنه تصلّح.' : ''}',
      ok: 'أيوا، تصلّح',
      kind: Kind.leaf);
  if (ok) await controller.fixBreakdown();
}

/// خطوة تأكيد: الرسائل ما بترجع بعد ما تنبعت.
Future<void> _confirmBreakdown(BuildContext context, TripController controller) async {
  final count = controller.smsOn ? controller.smsTargets.length : 0;
  final ok = await askDialog(context,
      title: 'الباص خربان؟',
      body: '${controller.running ? 'الرحلة رح تنتهي، و' : ''}الموظفين رح يشوفوا «ما في مواصلات اليوم».\n'
          '${!controller.smsOn ? 'رسائل SMS مطفية، فما رح توصلهم رسالة.' : count == 0 ? 'ما في أرقام مختارة، فما رح تنبعت رسائل.' : 'رح تنبعت رسالة من شريحتك لـ${employeesCount(count)}.'}',
      ok: 'بلّغ الموظفين');
  if (ok) await controller.reportBreakdown();
}

class _BrokenNote extends StatelessWidget {
  const _BrokenNote({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: C.redSoft, borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.warning_amber_rounded, color: C.red, size: 26),
          const SizedBox(height: 8),
          Text('بلّغت إنه الباص خربان الساعة ${clock(controller.brokenAt!, period: false)}.',
              textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.red)),
          if (controller.brokenPending)
            Text('التبليغ بيوصل لتطبيق الموظفين لما يرجع النت.',
                textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.red)),
          if (controller.smsOn) ...[
            const SizedBox(height: 4),
            Text(_sentLine(controller), textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.red)),
          ],
          const SizedBox(height: 12),
          Btn('الباص تصلّح', kind: Kind.leaf, height: 48, onTap: () => _confirmFixed(context, controller)),
        ]),
      );
}

/// تنبيه أحمر كبير: الـGPS أو البيانات مطفيين.
class _DeviceAlert extends StatelessWidget {
  const _DeviceAlert({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final gps = controller.gpsOff;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      decoration: BoxDecoration(color: C.red, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(gps ? 'الـGPS مطفي!' : 'بيانات الموبايل مطفية!',
            textAlign: TextAlign.center, style: ts(22, weight: FontWeight.w800, color: C.white)),
        Text(gps ? 'الموظفين مش شايفين وين الباص' : controller.dataOffBlock ?? 'الموظفين مش عم يوصلهم مكانك',
            textAlign: TextAlign.center, style: ts(13, color: C.white)),
        const SizedBox(height: 12),
        Btn(gps ? 'شغّل الـGPS' : 'شغّل البيانات',
            kind: Kind.white, height: 50, onTap: gps ? controller.guard.openGpsSettings : controller.guard.openDataSettings),
      ]),
    );
  }
}

/// البيانات مطفية: الرسائل بتنبعت، بس الخريطة ما بتتحدث. قصيرة عشان زر البدء يضل باين.
class _DataOffNote extends StatelessWidget {
  const _DataOffNote({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) => Panel(
        color: C.mustSoft,
        border: null,
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8).resolve(TextDirection.rtl),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('البيانات مطفية', style: ts(16, weight: FontWeight.w800, color: C.amber)),
              Text(controller.smsOn ? 'الرسائل بتنبعت، بس الخريطة ما بتتحدث' : 'الخريطة عند الموظفين ما بتتحدث',
                  style: ts(13, color: C.ink)),
            ]),
          ),
          LinkText('شغّلها', color: C.navy, onTap: controller.guard.openDataSettings),
        ]),
      );
}

// ---------- أثناء الرحلة ----------

class _TripView extends StatelessWidget {
  const _TripView({super.key, required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final trip = controller.trip;
    // الشاشة القديمة بتضل لحظة أثناء الانتقال، بعد ما تخلص الرحلة.
    if (trip == null) return const SizedBox.shrink();
    final stations = trip.stations;
    final last = trip.lastReached;
    final demo = state.backend is DemoBackend ? state.backend as DemoBackend : null;
    final next = last + 1 < stations.length ? stations[last + 1] : null;
    final offline = !controller.online;
    final (color, status, dot) = controller.gpsOff
        ? (C.red, 'الـGPS مطفي', C.white)
        : offline
            ? (C.amber, 'النت قاطع', C.white)
            : (C.navy, 'الرحلة شغالة', const Color(0xFF4ADE9B));
    final reachedAt = last >= 0 ? trip.timeAt(last) : null;
    final late = reachedAt == null ? null : lateMinutes(stations[last], reachedAt);
    final passed = 'قطعت ${last + 1} من ${stations.length} محطات';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AnimatedContainer(
        duration: anim(context, 400),
        color: color,
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
        child: SafeArea(
          bottom: false,
          child: Column(children: [
            NowLine(color: C.white.withValues(alpha: .85), period: false),
            const SizedBox(height: 6),
            Row(children: [
              _PulseDot(color: dot, pulse: !offline && !controller.gpsOff),
              const SizedBox(width: 8),
              Expanded(child: Text(status, style: ts(16, weight: FontWeight.w800, color: C.white))),
              Text('بلشت ${clock(trip.startedAt, period: false)}', style: ts(13, weight: FontWeight.w700, color: C.white)),
            ]),
          ]),
        ),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), children: [
          if (controller.gpsOff)
            ...[_DeviceAlert(controller: controller), const SizedBox(height: 16)]
          else if (controller.dataOff)
            ...[_DataOffNote(controller: controller), const SizedBox(height: 16)],
          if (controller.error != null) ...[
            Notice(controller.error!, background: C.redSoft, foreground: C.red),
            const SizedBox(height: 12),
          ],
          Panel(
            radius: 16,
            child: Column(children: [
              Text(next == null ? 'وصلت' : 'المحطة الجاية', style: ts(13, weight: FontWeight.w800, color: C.muted)),
              AnimatedSwitcher(
                duration: anim(context, 400),
                transitionBuilder: (child, a) => FadeTransition(
                    opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, .3), end: Offset.zero).animate(a), child: child)),
                child: FittedBox(
                  key: ValueKey(last),
                  fit: BoxFit.scaleDown,
                  child: Text(next?.name ?? 'آخر محطة', style: ts(56, weight: FontWeight.w800, color: C.ink, height: 1.35)),
                ),
              ),
              Text.rich(
                TextSpan(text: passed, children: [
                  if (late != null)
                    TextSpan(children: [
                      const TextSpan(text: '، '),
                      TextSpan(
                          text: late >= kLateMinutes ? lateText(late) : late <= -3 ? lateText(late) : 'بوقتك',
                          style: TextStyle(color: late >= kLateMinutes ? C.amber : C.green)),
                    ]),
                ]),
                textAlign: TextAlign.center,
                style: ts(13, weight: FontWeight.w800, color: C.muted),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          RowCard([SettingRow('كل المحطات وأوقاتها', onTap: () => _showAll(context))]),
          if (offline && !controller.gpsOff && !controller.dataOff) ...[
            const SizedBox(height: 16),
            Notice(
                controller.pendingStations == 0
                    ? 'المحطات بتنحفظ على موبايلك، وبتنبعت لما يرجع'
                    : 'في ${stationsCount(controller.pendingStations)} محفوظة على موبايلك، وبتنبعت لما يرجع',
                icon: Icons.wifi_off_rounded),
          ],
          if (controller.smsOn && controller.smsSubs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(_sentLine(controller), textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.muted)),
          ],
          if (_smsWarning(controller) case final warning?) ...[
            const SizedBox(height: 4),
            Text(warning, textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.red)),
          ],
          if (demo != null)
            Wrap(alignment: WrapAlignment.center, children: [
              LinkText(demo.offline ? 'للتجربة: رجّع النت' : 'للتجربة: اقطع النت', color: C.muted, onTap: () {
                demo.offline = !demo.offline;
                unawaited(controller.flush());
              }),
              LinkText('شوف شو بشوف الموظف', color: C.muted, onTap: () async {
                final navigator = Navigator.of(context);
                final wasOffline = demo.offline;
                demo.offline = false; // الموظف على موبايل تاني وإله نته.
                final link = await demo.riderJoin(controller.home!.employeeCode);
                demo.offline = wasOffline;
                await navigator
                    .push(MaterialPageRoute<void>(builder: (_) => RiderScreen(state: state, link: link, preview: true)));
              }),
            ]),
        ]),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (stations.length > 1)
              Text('لما توصل ${stations.last.name} بتنتهي الرحلة لحالها',
                  textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: ts(13, weight: FontWeight.w800, color: C.green)),
            const SizedBox(height: 8),
            _HoldToEnd(onEnd: controller.end),
            Center(child: LinkText('الباص خربان', color: C.red, onTap: () => _confirmBreakdown(context, controller))),
          ]),
        ),
      ),
    ]);
  }

  void _showAll(BuildContext context) => showAppSheet<void>(
        context,
        builder: (context) => ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final trip = controller.trip;
            if (trip == null) return const SizedBox(height: 80);
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('محطات الرحلة', style: ts(22, weight: FontWeight.w800, color: C.ink)),
              Text('قطعت ${trip.lastReached + 1} من ${trip.stations.length}، بلشت ${clock(trip.startedAt, period: false)}',
                  style: ts(13, color: C.muted)),
              const SizedBox(height: 8),
              if (_offSchedule(trip)) ...[
                const Notice('الأوقات حسب الجدول، والرحلة بلشت برّا موعدها'),
                const SizedBox(height: 8),
              ],
              _TripStops(controller: controller),
              const SizedBox(height: 16),
              Btn('إغلاق', kind: Kind.soft, height: 48, onTap: () => Navigator.pop(context)),
            ]);
          },
        ),
      );
}

/// الرحلة بلشت بعيد أكتر من نص ساعة عن موعد أول محطة، فأوقات الجدول ما بتنطبق عليها.
bool _offSchedule(LocalTrip trip) {
  if (trip.stations.isEmpty) return false;
  final planned = trip.stations.first.depart ?? trip.stations.first.arrive;
  if (planned == null) return false;
  final at = trip.startedAt.toLocal();
  final gap = (at.hour * 60 + at.minute - planned).abs();
  return (gap > 720 ? 1440 - gap : gap) > 30;
}

/// كل محطات الرحلة: المقطوعة بوقتها الفعلي، والجاية ظاهرة، والباقي بموعد الجدول.
class _TripStops extends StatelessWidget {
  const _TripStops({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final trip = controller.trip;
    if (trip == null) return const SizedBox.shrink();
    final stations = trip.stations;
    final last = trip.lastReached;
    // مقر العمل آخر محطة بالروحة، وأول محطة بالرجعة.
    final work = trip.dir == TripDir.go ? stations.length - 1 : 0;
    String time(int minutes) => clockMinutes(minutes).split(' ').first;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, s) in stations.indexed)
        () {
          final done = i <= last;
          final end = i == stations.length - 1;
          final at = trip.timeAt(i);
          final left = trip.leftAt(i);
          final planned = [
            if (s.arrive != null) 'وصول ${time(s.arrive!)}',
            if (s.depart != null && !end && !done) 'مغادرة ${time(s.depart!)}',
          ];
          final actual = [
            if (at != null) 'وصلت ${clock(at, period: false)}',
            if (left != null && !end) 'غادرت ${clock(left, period: false)}',
          ];
          return _StopRow(
            s.name,
            done: done,
            next: i == last + 1,
            first: i == 0,
            end: end,
            work: i == work,
            time: actual.isNotEmpty ? actual.join('، ') : (planned.isEmpty ? null : planned.join('، ')),
            actual: actual.isNotEmpty,
            pending: !controller.online && trip.events.any((e) => e.stationId == s.id && !e.sent),
          );
        }(),
    ]);
  }
}

class _StopRow extends StatelessWidget {
  const _StopRow(this.name,
      {required this.done,
      required this.next,
      required this.first,
      required this.end,
      required this.work,
      required this.time,
      required this.actual,
      required this.pending});

  final String name;
  final bool done;
  final bool next;
  final bool first;
  final bool end;
  final bool work;
  final String? time;
  final bool actual;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final Widget mark = next
        ? const ExcludeSemantics(child: BusGlyph(size: 32))
        : Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
                color: done ? C.green : C.white,
                shape: BoxShape.circle,
                border: done ? null : Border.all(color: C.road, width: 3)),
            child: done ? const Icon(Icons.check_rounded, size: 16, color: C.white, semanticLabel: 'مقطوعة') : null,
          );
    // الخط بين الدواير: أخضر للي انقطع.
    Widget line(bool show, bool passed) =>
        Expanded(child: Container(width: 3, color: show ? (passed ? C.green : C.line) : null));
    return Container(
      decoration: next ? BoxDecoration(color: C.mustSoft, borderRadius: BorderRadius.circular(16)) : null,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            width: 32,
            child: Column(children: [line(!first, done || next), mark, line(!end, done)]),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(name,
                    style: ts(next ? 22 : 16,
                        weight: next ? FontWeight.w800 : FontWeight.w700, color: done ? C.muted : C.ink, height: 1.35)),
                if (time != null)
                  Text(time!,
                      style: ts(16, color: actual ? C.green : (next ? C.ink : C.muted), height: 1.35)),
                if (pending)
                  Text('محفوظة على الموبايل', style: ts(13, weight: FontWeight.w700, color: C.amber, height: 1.35)),
                if (work) Text('مقر العمل', style: ts(13, weight: FontWeight.w800, color: C.green)),
              ]),
            ),
          ),
          if (next) Center(child: Pill('الجاية', background: C.must, foreground: C.ink)),
        ]),
      ),
    );
  }
}
class _PulseDot extends StatefulWidget {
  const _PulseDot({required this.color, required this.pulse});

  final Color color;
  final bool pulse;

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900), value: 1);

  void _sync() => widget.pulse && motionOn(context) ? (_c.isAnimating ? null : _c.repeat(reverse: true)) : _c.value = 1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_PulseDot old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween(begin: .3, end: 1.0).animate(_c),
        child: Container(width: 12, height: 12, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
      );
}

/// ضغطة مطوّلة عشان ما تنتهي الرحلة بالغلط، والزر بيتعبى وإنت كابس.
class _HoldToEnd extends StatefulWidget {
  const _HoldToEnd({required this.onEnd});

  final Future<void> Function() onEnd;

  @override
  State<_HoldToEnd> createState() => _HoldToEndState();
}

class _HoldToEndState extends State<_HoldToEnd> with SingleTickerProviderStateMixin {
  late final _fill = AnimationController(vsync: this, duration: kLongPressTimeout);

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  void _press(bool down) {
    if (!mounted) return;
    if (!down) {
      _fill.reverse();
    } else if (motionOn(context)) {
      _fill.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        child: Material(
          color: C.red,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const Key('end-trip'),
            onHighlightChanged: _press,
            onTap: () => toast(context, 'خلّي إصبعك على الزر عشان تنهي'),
            onLongPress: () {
              unawaited(HapticFeedback.heavyImpact());
              unawaited(widget.onEnd());
            },
            child: SizedBox(
              height: 66,
              child: Stack(children: [
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _fill,
                    builder: (context, _) => FractionallySizedBox(
                      alignment: AlignmentDirectional.centerStart,
                      widthFactor: _fill.value,
                      child: const ColoredBox(color: Color(0x40000000)),
                    ),
                  ),
                ),
                Row(children: [
                  Container(
                    width: 54,
                    height: 54,
                    margin: const EdgeInsetsDirectional.only(start: 6),
                    decoration: const BoxDecoration(color: C.white, shape: BoxShape.circle),
                    child: const Icon(Icons.stop_rounded, color: C.red, size: 30),
                  ),
                  Expanded(
                    child: Text('اضغط مطوّل لإنهاء الرحلة',
                        textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.white)),
                  ),
                  const SizedBox(width: 20),
                ]),
              ]),
            ),
          ),
        ),
      );
}

// ---------- الإعدادات ----------

class DriverSettingsScreen extends StatefulWidget {
  const DriverSettingsScreen({super.key, required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  State<DriverSettingsScreen> createState() => _DriverSettingsScreenState();
}

class _DriverSettingsScreenState extends State<DriverSettingsScreen> {
  SoundState? _sound;
  late final AppLifecycleListener _resume = AppLifecycleListener(onResume: _checkSound);

  AppState get state => widget.state;
  TripController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _resume;
    unawaited(_checkSound());
  }

  @override
  void dispose() {
    _resume.dispose();
    super.dispose();
  }

  Future<void> _checkSound() async {
    final s = await soundState(driver: true);
    if (mounted) setState(() => _sound = s);
  }

  void _push(Widget Function(BuildContext) builder) => Navigator.of(context).push(MaterialPageRoute<void>(builder: builder));

  Future<void> _interval() => showAppSheet<void>(
        context,
        title: 'كل قديش ينبعت موقعك؟',
        builder: (context) => ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            const labels = ['أدق', 'وسط', 'أوفر'];
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Segmented<int>(
                options: [for (final (i, s) in kSendIntervals.indexed) (s, '$s ث', labels[i])],
                value: controller.interval,
                onChanged: (v) => controller.interval = v,
              ),
              const SizedBox(height: 8),
              Text('كل ما طوّلت المدة، صرفت حزمة أقل', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
              const SizedBox(height: 16),
              Btn('تمام', kind: Kind.soft, height: 48, onTap: () => Navigator.pop(context)),
            ]);
          },
        ),
      );

  Future<void> _sounds() async {
    await showAppSheet<void>(context, title: 'صوت التنبيهات', builder: (context) => const SoundCheck(driver: true));
    await _checkSound();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([controller, state]),
        builder: (context, _) {
          final home = controller.home;
          final (sms, smsColor) = _smsStatus(controller);
          final shift = controller.shift;
          final soundIssue = soundProblem(_sound, driver: true);
          return AppPage(
            background: C.bg,
            header: AppHeader('الإعدادات', onBack: () => Navigator.of(context).pop()),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            bottom: Center(
              child: LinkText('تسجيل الخروج', color: C.red, onTap: () async {
                final navigator = Navigator.of(context);
                if (!await confirmDriverLogout(context, running: controller.running)) return;
                navigator.popUntil((r) => r.isFirst);
                await state.logout();
              }),
            ),
            children: [
              if (home != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 24,
                      backgroundColor: C.must,
                      child: Text(home.driverName.isEmpty ? '' : home.driverName.characters.first,
                          style: ts(22, weight: FontWeight.w800, color: C.navy)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(home.driverName, style: ts(16, weight: FontWeight.w800, color: C.ink)),
                        Text('${home.lineName}، ${stationsCount(home.stations.length)}', style: ts(13, color: C.muted)),
                      ]),
                    ),
                  ]),
                ),
                const SizedBox(height: 16),
                RowCard([
                  SettingRow('كود الموظفين',
                      subtitle: 'ابعته، انسخه، أو غيّره',
                      value: home.employeeCode,
                      big: true,
                      onTap: () => _showCode(context, controller)),
                ]),
              ],
              const SectionLabel('الرحلة'),
              RowCard([
                SettingRow('إرسال موقعك', subtitle: 'كل ${controller.interval} ثانية', onTap: _interval),
                SettingRow('رسائل للموظفين',
                    subtitle: sms,
                    subColor: smsColor,
                    onTap: () {
                      if (controller.smsOn) unawaited(controller.refreshSms());
                      _push((context) => _SmsPage(controller: controller));
                    }),
              ]),
              const SectionLabel('المنبّه والأصوات'),
              RowCard([
                SettingRow('منبّه الدوام',
                    subtitle: shift.on ? '${AlarmSettings.leadText(shift.lead)} قبل، ${daysText(shift.days)}' : 'مطفي',
                    onTap: () => _openShiftAlarm(context, controller)),
                SettingRow('صوت التنبيهات',
                    subtitle: soundIssue ?? 'تجربة وإعدادات الصوت',
                    subColor: soundIssue == null ? C.muted : C.red,
                    onTap: _sounds),
              ]),
              const SectionLabel('التطبيق'),
              RowCard([
                SettingRow('أذونات التطبيق', subtitle: 'الموقع والإشعارات والرسائل', onTap: () {
                  final navigator = Navigator.of(context);
                  _push((_) => PermissionsScreen(role: Role.driver, onDone: navigator.pop));
                }),
              ]),
              if (state.demo) ...[
                const SizedBox(height: 16),
                Panel(
                  child: SwitchRow(
                    title: 'محاكاة الحركة (تجربة)',
                    subtitle: 'باص وهمي بمشي على المحطات. طفيها عشان تجرّب GPS الموبايل',
                    value: state.simulate,
                    onChanged: (v) => state.simulate = v,
                  ),
                ),
              ],
            ],
          );
        },
      );
}

/// سطر رسائل SMS بالإعدادات، وبالأصفر إذا ما رح توصل لحدا.
(String, Color) _smsStatus(TripController c) {
  if (!c.smsOn) return ('مطفية', C.muted);
  if (_smsWarning(c) case final warning?) return (warning, C.red);
  if (c.smsSubs.isEmpty) return ('شغّالة، ولسا ما في أرقام', C.amber);
  return switch (c.smsMode) {
    SmsMode.all => ('للكل: ${employeesCount(c.smsTargets.length)}', C.muted),
    SmsMode.picked => c.smsTargets.isEmpty
        ? ('لناس بتختارهم: ما حدا محدد', C.amber)
        : ('لناس بتختارهم: ${employeesCount(c.smsTargets.length)}', C.muted),
    SmsMode.stations => ('محطة محطة', C.muted),
  };
}

class _SmsPage extends StatelessWidget {
  const _SmsPage({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => AppPage(
          background: C.bg,
          header: AppHeader('رسائل للموظفين', onBack: () => Navigator.of(context).pop()),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [Panel(child: _SmsSettings(controller: controller))],
        ),
      );
}

/// كود الموظفين: كبير، وابعته وانسخه وغيّره.
Future<void> _showCode(BuildContext context, TripController controller) => showAppSheet<void>(
      context,
      title: 'كود الموظفين',
      builder: (sheet) => ListenableBuilder(
        listenable: controller,
        builder: (sheet, _) {
          final code = controller.home?.employeeCode ?? '';
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('للي بيركبوا معك بس', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
            const SizedBox(height: 16),
            CodeTiles(code),
            const SizedBox(height: 16),
            Btn('ابعته', icon: Icons.share_rounded, onTap: () => _shareCode(code)),
            const SizedBox(height: 8),
            Btn('انسخه', kind: Kind.outline, icon: Icons.copy_rounded, onTap: () {
              unawaited(Clipboard.setData(ClipboardData(text: code)));
              Navigator.pop(sheet);
              toast(context, 'نسخنا الكود');
            }),
            // البديل ما بغيّر كود خط غيره.
            if (controller.subFor == null)
              Center(child: LinkText('غيّره', color: C.red, onTap: () => _changeCode(sheet, controller))),
          ]);
        },
      ),
    );

Future<void> _changeCode(BuildContext context, TripController controller) async {
  if (!await askDialog(context,
      title: 'كود موظفين جديد؟',
      body: 'كل اللي داخلين بالكود القديم بيطلعوا، ولازم تبعتلهم الكود الجديد. استعملها إذا حدا ترك.',
      ok: 'غيّر الكود')) {
    return;
  }
  try {
    await controller.newEmployeeCode();
    if (context.mounted) toast(context, 'هاد الكود الجديد، ابعته للموظفين');
  } on NetworkException {
    if (context.mounted) toast(context, 'بدها نت. جرّب كمان شوي');
  } on BackendException catch (e) {
    if (context.mounted) toast(context, e.message);
  }
}

/// ليش ممكن رسالة ما توصل.
String? _smsWarning(TripController c) {
  if (!c.smsOn) return null;
  if (c.smsNoPermission) return 'الموبايل ساحب إذن الرسائل، فما عم تنبعت. طفّي الرسائل وشغّلها من جديد';
  if (c.sms.retrying) return 'في رسالة ما طلعت (إشارة أو رصيد). عم نعيدها';
  if (c.sms.failedCount > 0) return 'رسائل ما انبعتت: ${c.sms.failedCount}. تأكد من الإشارة والرصيد';
  if (c.simMissing) return 'الشريحة المختارة مش موجودة، بنبعت من شريحة الموبايل الافتراضية';
  return null;
}

class _SimPicker extends StatelessWidget {
  const _SimPicker({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final sims = controller.sims;
    if (sims.isEmpty) {
      return Center(child: LinkText('اختار الشريحة اللي بتنبعت منها', onTap: () => controller.refreshSims(ask: true)));
    }
    Widget option(String label, int? id) {
      final on = controller.sim == id;
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Pill(label,
            size: 13,
            background: on ? C.navy : C.bg,
            foreground: on ? C.white : C.ink,
            onTap: () => controller.setSim(id)),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('من أي شريحة تنبعت الرسائل؟', style: ts(13, weight: FontWeight.w700, color: C.muted)),
      option('شريحة الموبايل الافتراضية', null),
      for (final s in sims) option(s.name, s.id),
      const SizedBox(height: 8),
    ]);
  }
}

class _SmsSettings extends StatelessWidget {
  const _SmsSettings({required this.controller});

  final TripController controller;

  Future<void> _toggle(BuildContext context, bool value) async {
    if (await controller.setSmsOn(value)) return;
    if (!context.mounted) return;
    final open = await askDialog(context,
        title: 'الموبايل ما سمح بالرسائل',
        body: 'افتح صفحة التطبيق، واكبس النقاط التلاتة فوق واختار «السماح بالإعدادات المحظورة»، وبعدها من «الأذونات» اسمح بالرسائل.',
        ok: 'افتح',
        cancel: 'بعدين',
        kind: Kind.primary);
    if (open) await controller.guard.openAppSettings();
  }

  @override
  Widget build(BuildContext context) {
    final subs = controller.smsOn ? controller.smsSubs : const <SmsSub>[];
    final names = {for (final s in controller.home?.stations ?? const <Station>[]) s.id: s.name};
    final mode = controller.smsMode;
    final picked = controller.smsPicked;
    Widget option(SmsMode value, String label, String detail) {
      final on = mode == value;
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Semantics(
          inMutuallyExclusiveGroup: true,
          checked: on,
          child: Press(
            radius: 14,
            color: on ? C.mustSoft : C.white,
            side: BorderSide(color: on ? C.ink : C.line, width: 2),
            onTap: () => controller.setSmsMode(value),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(label, style: ts(16, weight: FontWeight.w800, color: C.ink)),
                Text(detail, style: ts(13, color: C.muted)),
              ]),
            ),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SwitchRow(
        icon: Icons.sms_outlined,
        title: 'رسائل للموظفين',
        subtitle: 'من رصيد شريحتك، حتى بدون نت. الأرقام بيضيفها المسؤول',
        value: controller.smsOn,
        onChanged: (v) => _toggle(context, v),
      ),
      if (controller.smsOn) ...[
        const Divider(color: C.line),
        _SimPicker(controller: controller),
        if (_smsWarning(controller) case final warning?)
          Text(warning, style: ts(13, weight: FontWeight.w800, color: C.red)),
        Text('لمين تنبعت؟', style: ts(13, weight: FontWeight.w700, color: C.muted)),
        option(SmsMode.all, 'للكل', 'أول ما تبدأ الرحلة'),
        option(SmsMode.picked, 'لناس بتختارهم', 'أول ما تبدأ الرحلة، للي عليهم صح'),
        option(SmsMode.stations, 'محطة محطة', 'كل موظف بتوصله لما الباص يطلع من المحطة اللي قبله'),
        const SizedBox(height: 10),
        Text(subs.isEmpty ? 'لسا المسؤول ما ضاف أرقام' : 'الأرقام: ${subs.length}',
            style: ts(13, weight: FontWeight.w700, color: C.ink)),
        for (final s in subs) ...[
          const Divider(height: 1, color: C.line),
          InkWell(
            onTap: mode != SmsMode.picked ? null : () => controller.setSmsPicked(s.phone, !picked.contains(s.phone)),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                if (mode == SmsMode.picked) ...[
                  Icon(picked.contains(s.phone) ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      color: picked.contains(s.phone) ? C.navy : C.muted, size: 22),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(s.name.isEmpty ? s.phone : s.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(13, weight: FontWeight.w800, color: C.ink)),
                    Text(names[s.stationId] ?? 'بدون محطة',
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(13, color: C.muted)),
                  ]),
                ),
                if (s.name.isNotEmpty) Text(s.phone, textDirection: TextDirection.ltr, style: ts(13, color: C.muted)),
              ]),
            ),
          ),
        ],
        Center(child: LinkText('حدّث القائمة', onTap: () => unawaited(controller.refreshSms()))),
      ],
    ]);
  }
}

