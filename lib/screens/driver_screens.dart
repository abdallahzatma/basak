import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../art/scenes.dart';
import '../backend/demo_backend.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../core/report.dart';
import '../core/shift.dart';
import '../driver/device_guard.dart';
import '../driver/trip_controller.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/kit.dart';
import '../widgets/now_line.dart';
import '../widgets/route_timeline.dart';
import 'rider_screen.dart';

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
    if (state == AppLifecycleState.resumed) unawaited(_c.checkDevice());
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
          backgroundColor: C.white,
          body: _c.blocker != null
              ? _LocationGate(state: widget.state, controller: _c)
              : _c.running
              ? _TripView(state: widget.state, controller: _c)
              : _StartView(state: widget.state, controller: _c),
        ),
      );
}

void _shareCode(String code) =>
    unawaited(SharePlus.instance.share(ShareParams(text: 'هاد كود الباص بتطبيق باصك: $code')));

/// الموقع لازم يكون شغال وحقيقي طول ما السواق فاتح التطبيق.
class _LocationGate extends StatelessWidget {
  const _LocationGate({required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final issue = controller.blocker!;
    final (title, text, button) = switch (issue) {
      LocationIssue.off => ('الـGPS مطفي', 'شغّل الموقع عشان تكمّل.', 'شغّل الموقع'),
      LocationIssue.denied => (
          'التطبيق محتاج موقعك',
          'بدونه الموظفين ما بشوفوا وين الباص. لما يسألك، اختار «أثناء استخدام التطبيق».',
          'اسمح بالموقع'
        ),
      LocationIssue.coarse => (
          'شغّل الموقع الدقيق',
          'من «الأذونات» بعدين «الموقع»، شغّل «استخدام الموقع الدقيق».',
          'افتح إعدادات التطبيق'
        ),
      LocationIssue.mock => (
          'في موقع وهمي شغال',
          'اطفي تطبيق الموقع الوهمي من «خيارات المطوّر»، وبنرجع لحالنا.',
          null
        ),
    };
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.location_off_rounded, size: 84, color: C.coralDark),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: ts(28, weight: FontWeight.w800, color: C.navy)),
            const SizedBox(height: 8),
            Text(text, textAlign: TextAlign.center, style: ts(16, color: C.muted)),
            if (button != null) ...[
              const SizedBox(height: 20),
              BigButton(button,
                  color: C.navy, textColor: C.white, onTap: () async {
                await controller.guard.fixLocation(issue);
                await controller.checkDevice();
              }),
            ],
            const SizedBox(height: 16),
            // العطل ما بده موقع، فبضل متاح.
            if (controller.brokenAt != null)
              _BrokenNote(controller: controller)
            else
              Center(child: TextLink('الباص خربان', color: C.coralDark, onTap: () => _confirmBreakdown(context, controller))),
            if (controller.running)
              Center(child: TextLink('إنهاء الرحلة', color: C.navy, onTap: controller.end))
            else
              Center(child: TextLink('تسجيل الخروج', color: C.muted, onTap: state.logout)),
          ]),
        ),
      ),
    );
  }
}

/// كبسة بالغلط بتكلف السواق رسائل، فبنتأكد إذا في رسائل رح تنبعت.
Future<void> _start(BuildContext context, TripController controller) async {
  final count = controller.startSmsCount;
  if (count > 0) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('تبدأ الرحلة؟', style: ts(20, weight: FontWeight.w800, color: C.navy)),
        content: Text('رح تنبعت رسالة من رقمك لـ${employeesCount(count)}.', style: ts(15)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لأ')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: C.navy),
            onPressed: () => Navigator.pop(context, true),
            child: Text('ابدأ', style: ts(15, weight: FontWeight.w800, color: C.white)),
          ),
        ],
      ),
    );
    if (ok != true) return;
  }
  await controller.start();
}

/// الدوام والمواعيد اللي حطها المسؤول.
class _DutyCard extends StatelessWidget {
  const _DutyCard({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final home = controller.home;
    if (home == null || home.stations.isEmpty) return const SizedBox.shrink();
    final report = home.reportMin;
    final leave = home.stations.first.depart;
    final timed = home.stations.any((s) => s.arrive != null || s.depart != null);
    final text = [
      if (report != null) 'لازم تكون موجود الساعة ${clockMinutes(report)}',
      if (leave != null) 'الانطلاق ${clockMinutes(leave)}',
    ].join('، ');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (text.isNotEmpty) Text(text, textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w800, color: C.navy)),
      if (timed || text.isNotEmpty)
        Center(child: TextLink('مواعيد المحطات', color: C.navy, onTap: () => _showSchedule(context, home.stations))),
    ]);
  }

  void _showSchedule(BuildContext context, List<Station> stations) => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: C.white,
        builder: (context) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.all(20), children: [
              Text('مواعيد المحطات', style: ts(19, weight: FontWeight.w800, color: C.navy)),
              const SizedBox(height: 12),
              RouteTimeline(stations: stations, lastReached: -1, timeAt: (_) => null, status: false),
            ]),
          ),
        ),
      );
}

/// سطر المنبّه على الشاشة الرئيسية.
class _ShiftLine extends StatelessWidget {
  const _ShiftLine({required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final next = controller.shift.next(DateTime.now());
    return Center(
      child: TextLink(
        next == null ? 'شغّل منبّه الدوام' : 'المنبّه الجاي: ${dayName(next)}، ${clock(next)}',
        color: C.navy,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => DriverSettingsScreen(state: state, controller: controller))),
      ),
    );
  }
}

class _ShiftSettings extends StatelessWidget {
  const _ShiftSettings({required this.controller});

  final TripController controller;

  static const _days = [(6, 'السبت'), (7, 'الأحد'), (1, 'الإثنين'), (2, 'التلاتا'), (3, 'الأربعا'), (4, 'الخميس'), (5, 'الجمعة')];

  Future<void> _set(BuildContext context, ShiftPlan plan) async {
    if (!await controller.setShift(plan) && context.mounted) {
      toast(context, 'اسمح للتطبيق بالإشعارات عشان المنبّه يرن');
    }
  }

  Future<int?> _pick(BuildContext context, int minutes) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
    return t == null ? null : t.hour * 60 + t.minute;
  }

  ShiftPlan _toggle(ShiftPlan plan, int day) =>
      plan.copyWith(days: plan.days.contains(day) ? ([...plan.days]..remove(day)) : [...plan.days, day]);

  Widget _chip(String label, bool on, VoidCallback onTap) =>
      Tag(label, size: 13, background: on ? C.navy : C.bg, foreground: on ? C.white : C.navy, onTap: onTap);

  Widget _chips(List<Widget> chips) => Row(children: [
        for (final (i, chip) in chips.indexed) ...[if (i > 0) const SizedBox(width: 6), Expanded(child: chip)],
      ]);

  String _time(int minutes) => clockMinutes(minutes);

  Widget _row(String label, String value, VoidCallback onTap, {VoidCallback? onClear}) => Row(children: [
        Expanded(child: Text(label, style: ts(15, weight: FontWeight.w700, color: C.navy))),
        if (onClear != null)
          IconButton(
              tooltip: 'شيل $label',
              onPressed: onClear,
              icon: const Icon(Icons.close_rounded, size: 18, color: C.muted)),
        Tag(value, size: 15, background: C.bg, onTap: onTap),
      ]);

  @override
  Widget build(BuildContext context) {
    final plan = controller.shift;
    final next = plan.next(DateTime.now());
    final evening = plan.evening;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _SwitchRow(
        title: Text('منبّه الدوام', style: ts(16, weight: FontWeight.w800, color: C.navy)),
        subtitle: Text('بيرن قبل الدوام، حتى والتطبيق مسكر', style: ts(13, color: C.muted)),
        value: plan.on,
        onChanged: (v) => _set(context, plan.copyWith(on: v)),
      ),
      if (plan.on) ...[
        if (controller.home?.reportMin != null)
          _row('الحضور (من المسؤول)', _time(plan.morning), () => toast(context, 'هالوقت المسؤول بغيّره'))
        else
          _row('دوام الصبح', _time(plan.morning), () async {
            final t = await _pick(context, plan.morning);
            if (t != null && context.mounted) await _set(context, plan.copyWith(morning: t));
          }),
        const SizedBox(height: 8),
        _row('دوام المسا', evening == null ? 'ضيف' : _time(evening), () async {
          final t = await _pick(context, evening ?? 15 * 60);
          if (t != null && context.mounted) await _set(context, plan.copyWith(evening: () => t));
        }, onClear: evening == null ? null : () => _set(context, plan.copyWith(evening: () => null))),
        const SizedBox(height: 12),
        Text('أيام الدوام', style: ts(13, weight: FontWeight.w700, color: C.muted)),
        const SizedBox(height: 6),
        _chips([
          for (final (day, name) in _days.take(4))
            _chip(name, plan.days.contains(day), () => _set(context, _toggle(plan, day))),
        ]),
        const SizedBox(height: 6),
        _chips([
          for (final (day, name) in _days.skip(4))
            _chip(name, plan.days.contains(day), () => _set(context, _toggle(plan, day))),
        ]),
        const SizedBox(height: 12),
        Text('يرن قبل الدوام بـ', style: ts(13, weight: FontWeight.w700, color: C.muted)),
        const SizedBox(height: 6),
        _chips([
          for (final lead in const [15, 30, 60])
            _chip(lead == 60 ? 'ساعة' : '$lead دقيقة', plan.lead == lead, () => _set(context, plan.copyWith(lead: lead))),
        ]),
        const SizedBox(height: 8),
        Text(next == null ? 'اختار يوم واحد على الأقل' : 'المنبّه الجاي: ${dayName(next)}، ${clock(next)}',
            textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.teal)),
      ],
    ]);
  }
}

/// قبل الرحلة: زر واحد كبير.
class _StartView extends StatelessWidget {
  const _StartView({required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final home = controller.home;
    final media = MediaQuery.of(context);
    final hour = DateTime.now().hour;
    final button = (media.size.height * .25).clamp(150.0, 230.0);
    return Column(children: [
      Expanded(
        child: ClipRect(
          child: Stack(children: [
            SceneView(depotScene),
            Positioned(
              top: media.padding.top + 8,
              left: 12,
              child: IconButton.filled(
                tooltip: 'الإعدادات',
                style: IconButton.styleFrom(backgroundColor: C.white, foregroundColor: C.navy),
                onPressed: () {
                  if (controller.smsOn) unawaited(controller.refreshSms());
                  Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => DriverSettingsScreen(state: state, controller: controller)));
                },
                icon: const Icon(Icons.settings_rounded),
              ),
            ),
            Positioned(right: 14, top: media.padding.top + 8, child: const LogoBadge()),
            Positioned(
              left: 16,
              right: 16,
              top: media.padding.top + 56,
              // خلفية خفيفة عشان الكتابة تنقرأ فوق الرسمة.
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: C.white.withValues(alpha: .78), borderRadius: BorderRadius.circular(18)),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      // على الشاشة القصيرة التاريخ أهم من التحية.
                      if (media.size.height >= 700)
                        Text(hour < 12 ? 'صباح الخير' : 'مسا الخير',
                            style: ts(32, weight: FontWeight.w800, color: C.navy, height: 1.3)),
                      const NowLine(),
                      Text(home == null ? 'عم نجيب خطك ومحطاتك' : '${home.lineName}، ${stationsCount(home.stations.length)}',
                          textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w800, color: C.navy)),
                    ]),
                  ),
                ),
              ),
            ),
          ]),
        ),
      ),
      ArtSheet(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: media.size.height * .6),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (controller.gpsOff || controller.dataOff) ...[
                _DeviceAlert(controller: controller),
                const SizedBox(height: 12),
              ],
              if (controller.error != null) ...[
                Text(controller.error!, textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w800, color: C.coralDark)),
                const SizedBox(height: 10),
              ],
              _DutyCard(controller: controller),
              const SizedBox(height: 8),
              Center(
                child: Semantics(
                  button: true,
                  child: Material(
                    color: C.bus,
                    shape: const CircleBorder(),
                    child: InkWell(
                      key: const Key('start-trip'),
                      customBorder: const CircleBorder(),
                      onTap: () => _start(context, controller),
                      child: SizedBox(
                        width: button,
                        height: button,
                        child: Center(child: Text('ابدأ الرحلة', style: ts(button / 8.5, weight: FontWeight.w800, color: C.navy))),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (!controller.online)
                const StatusLine('ما في نت. ابدأ عادي، وكل شي بينبعت لما يرجع', dot: C.bus)
              else if (!controller.gpsOff && !controller.dataOff)
                StatusLine(state.simulate ? 'محاكاة (تجربة)، النت شغال' : 'النت شغال'),
              if (controller.queue.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('في رحلة محفوظة على موبايلك، لسا ما انبعتت',
                    textAlign: TextAlign.center, style: ts(13, color: C.muted)),
              ],
              const SizedBox(height: 4),
              Text('كبسة وحدة وبس، وما تمسك الموبايل وإنت سايق',
                  textAlign: TextAlign.center, style: ts(13, color: C.muted)),
              const SizedBox(height: 8),
              _ShiftLine(state: state, controller: controller),
              if (controller.brokenAt != null)
                _BrokenNote(controller: controller)
              else if (controller.fixPending)
                Text('خبر التصليح بيوصل للموظفين لما يرجع النت',
                    textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.teal))
              else
                Center(child: TextLink('الباص خربان', color: C.coralDark, onTap: () => _confirmBreakdown(context, controller))),
            ]),
          ),
        ),
      ),
    ]);
  }
}

Future<void> _confirmFixed(BuildContext context, TripController controller) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('الباص تصلّح؟', style: ts(20, weight: FontWeight.w800, color: C.navy)),
      content: Text(
          'بتنشال «ما في مواصلات اليوم» من تطبيق الموظفين، وبيوصلهم إشعار.'
          '${controller.smsOn ? '\nوللي وصلتهم رسالة العطل بتوصلهم رسالة إنه تصلّح.' : ''}',
          style: ts(15)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لأ')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: C.teal),
          onPressed: () => Navigator.pop(context, true),
          child: Text('أيوا، تصلّح', style: ts(15, weight: FontWeight.w800, color: C.white)),
        ),
      ],
    ),
  );
  if (ok == true) await controller.fixBreakdown();
}

/// خطوة تأكيد: الرسائل ما بترجع بعد ما تنبعت.
Future<void> _confirmBreakdown(BuildContext context, TripController controller) async {
  final count = controller.smsOn ? controller.smsSubs.length : 0;
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('الباص خربان؟', style: ts(20, weight: FontWeight.w800, color: C.navy)),
      content: Text(
          '${controller.running ? 'الرحلة رح تنتهي، و' : ''}الموظفين رح يشوفوا «ما في مواصلات اليوم».\n'
          '${!controller.smsOn ? 'رسائل SMS مطفية، فما رح توصلهم رسالة.' : count == 0 ? 'ولا موظف سجّل رقمه، فما رح تنبعت رسائل.' : 'ورح توصل رسالة من رقمك لـ${employeesCount(count)}.'}',
          style: ts(15)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لأ')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: C.coral),
          onPressed: () => Navigator.pop(context, true),
          child: Text('بلّغ الموظفين', style: ts(15, weight: FontWeight.w800, color: C.white)),
        ),
      ],
    ),
  );
  if (ok == true) await controller.reportBreakdown();
}

class _BrokenNote extends StatelessWidget {
  const _BrokenNote({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: C.rose, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            [
              'بلّغت إنو الباص خربان، الساعة ${clock(controller.brokenAt!)}.',
              if (controller.brokenPending) 'التبليغ بيوصل لتطبيق الموظفين لما يرجع النت.',
              if (controller.smsOn)
                'رسائل SMS اللي انبعتت: ${controller.sms.sentCount}${controller.sms.waiting > 0 ? '، والباقي ${controller.sms.waiting}' : ''}.',
            ].join(' '),
            textAlign: TextAlign.center,
            style: ts(14, weight: FontWeight.w800, color: C.coralDark),
          ),
          const SizedBox(height: 8),
          BigButton('الباص تصلّح',
              color: C.teal, textColor: C.white, height: 46, onTap: () => _confirmFixed(context, controller)),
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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: C.coralDark, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(gps ? 'الـGPS مطفي!' : 'بيانات الموبايل مطفية!',
            textAlign: TextAlign.center, style: ts(26, weight: FontWeight.w800, color: C.white)),
        Text(gps ? 'الموظفين مش شايفين وين الباص' : 'الموظفين مش عم يوصلهم مكانك',
            textAlign: TextAlign.center, style: ts(15, color: C.white)),
        const SizedBox(height: 10),
        BigButton(gps ? 'شغّل الـGPS' : 'شغّل البيانات',
            color: C.white,
            textColor: C.coralDark,
            onTap: gps ? controller.guard.openGpsSettings : controller.guard.openDataSettings),
      ]),
    );
  }
}

/// أثناء الرحلة: المحطة الجاية بخط كبير.
class _TripView extends StatelessWidget {
  const _TripView({required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final trip = controller.trip!;
    final stations = trip.stations;
    final last = trip.lastReached;
    final demo = state.backend is DemoBackend ? state.backend as DemoBackend : null;
    final next = last + 1 < stations.length ? stations[last + 1] : null;
    final pending = controller.pendingStations;
    final media = MediaQuery.of(context);
    final artHeight = (media.size.width * 330 / 390).clamp(0.0, media.size.height * .32);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        height: artHeight,
        child: ClipRect(
          child: Stack(children: [
            SceneView((h) => tripScene(offline: !controller.online, height: h)),
            Positioned(
              top: media.padding.top + 8,
              left: 0,
              right: 0,
              child: Center(
                child: controller.online
                    ? const Tag('الرحلة شغالة', dot: C.teal, size: 14)
                    : const Tag('ما في نت', dot: C.coral, size: 14, background: C.amberBg),
              ),
            ),
          ]),
        ),
      ),
      Expanded(
        child: ArtSheet(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: ListView(padding: const EdgeInsets.fromLTRB(20, 12, 20, 8), children: [
                if (controller.gpsOff || controller.dataOff) ...[
                  _DeviceAlert(controller: controller),
                  const SizedBox(height: 12),
                ],
                if (controller.error != null) ...[
                  Text(controller.error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.coralDark)),
                  const SizedBox(height: 8),
                ],
                const NowLine(size: 13, color: C.muted),
                const SizedBox(height: 4),
                Text(next == null ? 'وصلت' : 'المحطة الجاية',
                    textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.muted)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(next?.name ?? 'آخر محطة', style: ts(40, weight: FontWeight.w800, color: C.navy, height: 1.3)),
                ),
                Text('مرّيت على ${stationsCount(last + 1)} من ${stations.length}',
                    textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.muted)),
                const SizedBox(height: 14),
                _Dots(total: stations.length, done: last + 1),
                const SizedBox(height: 16),
                _message(pending),
                if (controller.smsOn && controller.smsSubs.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                      controller.sms.waiting > 0
                          ? 'رسائل SMS اللي انبعتت: ${controller.sms.sentCount}، والباقي ${controller.sms.waiting}'
                          : 'رسائل SMS اللي انبعتت: ${controller.sms.sentCount}',
                      textAlign: TextAlign.center,
                      style: ts(13, weight: FontWeight.w700, color: C.muted)),
                ],
                if (_smsWarning(controller) case final warning?) ...[
                  const SizedBox(height: 4),
                  Text(warning, textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.coralDark)),
                ],
                const SizedBox(height: 4),
                Center(child: TextLink('كل المحطات', color: C.navy, onTap: () => _showTimeline(context))),
                Center(child: TextLink('الباص خربان', color: C.coralDark, onTap: () => _confirmBreakdown(context, controller))),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
              child: Column(children: [
                _HoldToEnd(onEnd: controller.end),
                if (demo != null)
                  Wrap(alignment: WrapAlignment.center, children: [
                    TextLink(demo.offline ? 'للتجربة: رجّع النت' : 'للتجربة: اقطع النت', onTap: () {
                      demo.offline = !demo.offline;
                      unawaited(controller.flush());
                    }),
                    TextLink('شوف شو بشوف الموظف', color: C.navy, onTap: () async {
                      final navigator = Navigator.of(context);
                      final wasOffline = demo.offline;
                      demo.offline = false; // الموظف على موبايل تاني وإله نته.
                      final link = await demo.riderJoin(controller.home!.employeeCode);
                      demo.offline = wasOffline;
                      await navigator.push(MaterialPageRoute<void>(
                          builder: (_) => RiderScreen(state: state, link: link, preview: true)));
                    }),
                  ]),
              ]),
            ),
          ]),
        ),
      ),
    ]);
  }

  Widget _message(int pending) {
    final offline = !controller.online;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(color: offline ? C.amberBg : C.bg, borderRadius: BorderRadius.circular(14)),
      child: Text(
        !offline
            ? 'النت شغال، والمحطات بتتسجّل لحالها'
            : pending == 0
                ? 'ما في نت، كمّل عادي. المحطات بتنحفظ على موبايلك وبتنبعت لما يرجع النت'
                : 'ما في نت. في ${stationsCount(pending)} محفوظة على موبايلك، وبتنبعت لما يرجع',
        textAlign: TextAlign.center,
        style: ts(15, weight: FontWeight.w800, color: C.navy),
      ),
    );
  }

  void _showTimeline(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.white,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
          child: ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final trip = controller.trip;
              if (trip == null) return const SizedBox(height: 80);
              final stations = trip.stations;
              final last = trip.lastReached;
              return ListView(shrinkWrap: true, padding: const EdgeInsets.all(20), children: [
                Text('بدأت الرحلة ${clock(trip.startedAt)}', style: ts(15, weight: FontWeight.w800, color: C.navy)),
                const SizedBox(height: 12),
                RouteTimeline(
                  stations: stations,
                  lastReached: last,
                  timeAt: trip.timeAt,
                  busAfter: last < 0 || last + 1 >= stations.length ? null : last,
                  note: (i) => trip.events.any((e) => e.stationId == stations[i].id && !e.sent) && !controller.online
                      ? 'محفوظة على الموبايل'
                      : null,
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }
}

/// تقدم الرحلة كنقاط على خط، من اليمين لليسار.
class _Dots extends StatelessWidget {
  const _Dots({required this.total, required this.done});

  final int total;
  final int done;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'مرّيت على $done من $total',
        child: Row(children: [
          for (var i = 0; i < total; i++) ...[
            if (i > 0) Expanded(child: Container(height: 6, color: i < done ? C.olive : C.line)),
            Container(
              width: total > 12 ? 10 : 18,
              height: total > 12 ? 10 : 18,
              decoration: BoxDecoration(
                color: i < done ? C.olive : C.white,
                shape: BoxShape.circle,
                border: Border.all(color: i < done ? C.olive : C.line, width: 3),
              ),
            ),
          ],
        ]),
      );
}

/// ضغطة مطوّلة عشان ما تنتهي الرحلة بالغلط.
class _HoldToEnd extends StatelessWidget {
  const _HoldToEnd({required this.onEnd});

  final Future<void> Function() onEnd;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: 54,
        child: Material(
          color: C.coral,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: const Key('end-trip'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => toast(context, 'كبسة وحدة ما بتكفي، ضل كابس'),
            onLongPress: () {
              unawaited(HapticFeedback.mediumImpact());
              unawaited(onEnd());
            },
            child: Center(child: Text('ضل كابس عشان تنهي الرحلة', style: ts(17, weight: FontWeight.w800, color: C.white))),
          ),
        ),
      );
}

/// الإعدادات: كود الموظفين، وكل قديش ينبعت الموقع.
class DriverSettingsScreen extends StatelessWidget {
  const DriverSettingsScreen({super.key, required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([controller, state]),
        builder: (context, _) {
          final home = controller.home;
          const labels = ['أدق', 'وسط', 'أوفر'];
          Widget heading(String s) =>
              Text(s, textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.navy));
          return ArtPage(
            header: PageHeader('الإعدادات', onBack: () => Navigator.of(context).pop()),
            driver: true,
            children: [
              Text('${home?.driverName ?? state.staff?.name ?? ''}${home == null ? '' : '، ${home.lineName}'}',
                  textAlign: TextAlign.center, style: ts(14, color: C.muted)),
              const SizedBox(height: 12),
              if (home != null) ...[
                heading('كود الموظفين'),
                Text('أعطيه بس للي بيركبوا معك بالباص', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
                const SizedBox(height: 10),
                CodeTiles(home.employeeCode),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: BigButton('انسخ', color: C.bg, height: 48, onTap: () {
                      unawaited(Clipboard.setData(ClipboardData(text: home.employeeCode)));
                      toast(context, 'نسخنا الكود');
                    }),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: BigButton('ابعته', height: 48, onTap: () => _shareCode(home.employeeCode))),
                ]),
                const SizedBox(height: 22),
              ],
              heading('كل قديش ينبعت موقعك؟'),
              const SizedBox(height: 10),
              Row(children: [
                for (final (i, seconds) in kSendIntervals.indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(
                    child: Material(
                      color: controller.interval == seconds ? C.navy : C.bg,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => controller.interval = seconds,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(children: [
                            Text('$seconds ث',
                                style: ts(16, weight: FontWeight.w800, color: controller.interval == seconds ? C.white : C.navy)),
                            Text(labels[i],
                                style: ts(13, color: controller.interval == seconds ? C.white : C.muted)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ],
              ]),
              const SizedBox(height: 6),
              Text('كل ما كانت المدة أطول، بتصرف حزمة أقل', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
              const SizedBox(height: 22),
              _ShiftSettings(controller: controller),
              const SizedBox(height: 18),
              _SmsSettings(controller: controller),
              if (state.demo) ...[
                const SizedBox(height: 10),
                _SwitchRow(
                  title: Text('محاكاة الحركة (تجربة)', style: ts(15, weight: FontWeight.w700, color: C.navy)),
                  subtitle: Text('باص وهمي بمشي على المحطات. طفيها عشان تجرّب GPS الموبايل', style: ts(13, color: C.muted)),
                  value: state.simulate,
                  onChanged: (v) => state.simulate = v,
                ),
              ],
              const Spacer(),
              Center(
                child: TextLink('تسجيل الخروج', color: C.coralDark, onTap: () {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                  state.logout();
                }),
              ),
            ],
          );
        },
      );
}

/// رسائل SMS من شريحة السواق للموظفين اللي طلبوها.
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
      return Center(
          child: TextLink('اختار الشريحة اللي بتنبعت منها', color: C.navy, onTap: () => controller.refreshSims(ask: true)));
    }
    Widget option(String label, int? id) {
      final on = controller.sim == id;
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Tag(label,
            size: 14,
            background: on ? C.navy : C.bg,
            foreground: on ? C.white : C.navy,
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
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('الموبايل مانع التطبيق يبعت رسائل', style: ts(18, weight: FontWeight.w800)),
        content: Text(
            'افتح صفحة التطبيق، واكبس التلات نقاط اللي فوق، واختار «السماح بالإعدادات المحظورة». '
            'بعدين ادخل على «الأذونات» واسمح بالرسائل.',
            style: ts(15)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('بعدين')),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              controller.guard.openAppSettings();
            },
            child: const Text('افتح'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final subs = controller.smsOn ? controller.smsSubs : const <SmsSub>[];
    final names = {for (final s in controller.home?.stations ?? const <Station>[]) s.id: s.name};
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _SwitchRow(
        title: Text('رسائل SMS للموظفين', style: ts(16, weight: FontWeight.w800, color: C.navy)),
        subtitle: Text('لما تبدأ الرحلة، موبايلك ببعتلهم رسالة من رقمك. بتنحسب من رصيدك، وبتشتغل حتى بدون نت.', style: ts(13, color: C.muted)),
        value: controller.smsOn,
        onChanged: (v) => _toggle(context, v),
      ),
      if (controller.smsOn) ...[
        _SimPicker(controller: controller),
        if (_smsWarning(controller) case final warning?)
          Text(warning, style: ts(13, weight: FontWeight.w800, color: C.coralDark)),
        Text(subs.isEmpty ? 'لسا ولا موظف سجّل رقمه عشان توصله رسالة' : 'اللي بدهم توصلهم رسالة: ${subs.length}',
            style: ts(14, weight: FontWeight.w700, color: C.navy)),
        for (final s in subs)
          Row(children: [
            Expanded(
              child: Text(names[s.stationId] == null ? s.phone : '${s.phone}، محطته ${names[s.stationId]}',
                  style: ts(14, color: C.muted)),
            ),
            IconButton(
              tooltip: 'شيل الرقم ${s.phone}',
              icon: const Icon(Icons.close_rounded, size: 18, color: C.muted),
              onPressed: () async {
                try {
                  await controller.removeSmsSub(s.phone);
                } on Exception {
                  if (context.mounted) toast(context, 'ما في نت. جرّب لما يرجع النت');
                }
              },
            ),
          ]),
      ],
    ]);
  }
}

/// مفتاح مع عنوان وشرح. (SwitchListTile بيحسب طوله غلط إذا الشرح طويل.)
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.title, required this.subtitle, required this.value, required this.onChanged});

  final Widget title;
  final Widget subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, subtitle])),
              const SizedBox(width: 12),
              Switch(value: value, onChanged: onChanged),
            ]),
          ),
        ),
      );
}
