import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../backend/demo_backend.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../core/report.dart';
import '../core/shift.dart';
import '../core/smart.dart';
import '../driver/device_guard.dart';
import '../driver/trip_controller.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import '../widgets/now_line.dart';
import '../widgets/road.dart';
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
              decoration: BoxDecoration(color: C.red, borderRadius: BorderRadius.circular(26)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.location_off_rounded, size: 72, color: C.white),
                const SizedBox(height: 12),
                Text(title, textAlign: TextAlign.center, style: ts(26, weight: FontWeight.w800, color: C.white)),
                const SizedBox(height: 8),
                Text(text, textAlign: TextAlign.center, style: ts(15, color: C.white, height: 1.6)),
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
              Center(child: LinkText('تسجيل الخروج', color: C.muted, onTap: state.logout)),
          ]),
        ),
      ),
    );
  }
}

/// كبسة بالغلط بتكلف السواق رسائل، فبنتأكد إذا في رسائل رح تنبعت.
Future<void> _start(BuildContext context, TripController controller) async {
  unawaited(HapticFeedback.mediumImpact());
  final count = controller.startSmsCount;
  if (count > 0 &&
      !await askDialog(context,
          title: 'تبدأ الرحلة؟',
          body: 'رح تنبعت رسالة من رقمك لـ${employeesCount(count)}.',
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

  void _settings(BuildContext context) {
    if (controller.smsOn) unawaited(controller.refreshSms());
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => DriverSettingsScreen(state: state, controller: controller)));
  }

  @override
  Widget build(BuildContext context) {
    final home = controller.home;
    final height = MediaQuery.sizeOf(context).height;
    final broken = controller.brokenAt != null;
    final alert = controller.gpsOff || controller.dataOff;
    final hour = DateTime.now().hour;
    final name = home?.driverName ?? state.staff?.name ?? '';
    final button = (height * .23).clamp(132.0, 184.0);
    return SafeArea(
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: Row(children: [
            const LogoBox(size: 40),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${hour < 12 ? 'صباح الخير' : 'مسا الخير'}، $name',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(19, weight: FontWeight.w800, color: C.ink)),
                const NowLine(period: false, weight: FontWeight.w500),
              ]),
            ),
            SquareButton(Icons.settings_outlined, tooltip: 'الإعدادات', onTap: () => _settings(context)),
          ]),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight - 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (alert) ...[_DeviceAlert(controller: controller), const SizedBox(height: 10)],
                  if (controller.error != null) ...[
                    Notice(controller.error!, background: C.redSoft, foreground: C.red),
                    const SizedBox(height: 10),
                  ],
                  if (broken) ...[
                    _BrokenNote(controller: controller),
                    const SizedBox(height: 10),
                  ] else ...[
                    if (controller.fixPending) ...[
                      const Notice('خبر التصليح بيوصل للموظفين لما يرجع النت', background: C.greenSoft, foreground: C.green),
                      const SizedBox(height: 10),
                    ],
                    if (!alert) ...[_NextTrip(controller: controller), const SizedBox(height: 10)],
                    _DutyCard(controller: controller),
                  ],
                  const SizedBox(height: 14),
                  Center(child: _StartButton(size: button, onTap: () => _start(context, controller))),
                  const SizedBox(height: 14),
                  Row(children: [
                    Expanded(child: _Check('الموقع', !controller.gpsOff, controller.gpsOff ? 'مطفي' : 'شغال')),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _Check(
                          'النت', controller.online && !controller.dataOff, !controller.online || controller.dataOff ? 'قاطع' : 'شغال'),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Text(
                      !controller.online
                          ? 'ابدأ عادي، وكل شي بينبعت لما يرجع النت'
                          : 'كبسة وحدة، وبعدها ما تلمس الموبايل وإنت سايق',
                      textAlign: TextAlign.center,
                      style: ts(14, color: C.muted)),
                  if (state.simulate)
                    Text('محاكاة (تجربة)', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
                  if (controller.queue.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Notice('في رحلة محفوظة على الموبايل لسا ما انبعتت', icon: Icons.wifi_off_rounded),
                  ],
                  _ShiftLine(state: state, controller: controller),
                ]),
              ),
            ),
          ),
        ),
        if (!broken)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Press(
              radius: 26,
              color: C.redSoft,
              onTap: () => _confirmBreakdown(context, controller),
              child: SizedBox(
                height: 52,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.warning_amber_rounded, color: C.red, size: 20),
                  const SizedBox(width: 8),
                  Text('الباص خربان', style: ts(15, weight: FontWeight.w800, color: C.red)),
                ]),
              ),
            ),
          ),
      ]),
    );
  }
}

/// رحلة السواق الجاية: متى، وباقي قديش، ومن وين لوين.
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
    const soft = Color(0xFFC9C8EE);
    if (home == null || home.stations.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(26)),
        child: Text(home == null ? 'عم نجيب خطك ومحطاتك' : 'لسا ما انضافت محطات لخطك. احكي مع المسؤول',
            textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.white)),
      );
    }
    final leave = home.stations.first.depart ?? home.stations.first.arrive;
    final now = DateTime.now();
    final until = leave == null ? null : leave - (now.hour * 60 + now.minute);
    final late = until != null && until <= -kLateMinutes && until > -120;
    final pill = until == null
        ? null
        : late
            ? lateText(-until)
            : until > 0 && until <= 90
                ? 'باقي ${minutesText(Duration(minutes: until))}'
                : null;
    Widget dot(Color c) => Container(width: 10, height: 10, decoration: BoxDecoration(color: c, shape: BoxShape.circle));
    Widget name(String s) => Flexible(
        flex: 4,
        child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(14, weight: FontWeight.w800, color: C.white)));
    return Press(
      radius: 26,
      color: C.navy,
      onTap: () => _showSchedule(context, home.stations),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('رحلتك الجاية، ${home.lineName}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(14, weight: FontWeight.w700, color: soft)),
                Text(leave == null ? stationsCount(home.stations.length) : clockMinutes(leave).split(' ').first,
                    style: ts(leave == null ? 24 : 40, weight: FontWeight.w800, color: C.must, height: 1.3)),
              ]),
            ),
            if (pill != null)
              Pill(pill,
                  background: late ? C.must : C.white.withValues(alpha: .14),
                  foreground: late ? C.navy : C.white,
                  size: 14,
                  height: 32),
          ]),
          Container(height: 1, color: C.white.withValues(alpha: .18), margin: const EdgeInsets.symmetric(vertical: 10)),
          Row(children: [
            dot(C.leaf),
            const SizedBox(width: 8),
            name(home.stations.first.name),
            const SizedBox(width: 10),
            Expanded(child: Container(height: 2, color: C.white.withValues(alpha: .35))),
            const SizedBox(width: 10),
            name(home.stations.last.name),
            const SizedBox(width: 8),
            dot(C.must),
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
class _DutyCard extends StatelessWidget {
  const _DutyCard({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) {
    final report = controller.home?.reportMin;
    final present = controller.presentAt;
    return Panel(
      radius: 22,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('دوامك اليوم', style: ts(14, weight: FontWeight.w700, color: C.muted)),
            Text(report == null ? 'سجّل لما توصل' : 'الحضور ${clockMinutes(report).split(' ').first}',
                style: ts(18, weight: FontWeight.w800, color: C.navy)),
          ]),
        ),
        const SizedBox(width: 8),
        AnimatedSwitcher(
          duration: anim(context, 300),
          transitionBuilder: (child, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: child),
          child: present == null
              ? Btn('سجّل حضوري', key: const Key('present'), height: 44, size: 15, onTap: () {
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

/// الزر الكبير: دايرة بتنبض شوي.
class _StartButton extends StatefulWidget {
  const _StartButton({required this.size, required this.onTap});

  final double size;
  final VoidCallback onTap;

  @override
  State<_StartButton> createState() => _StartButtonState();
}

class _StartButtonState extends State<_StartButton> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
  bool _down = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    motionOn(context) ? _c.repeat(reverse: true) : _c.value = 0;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return Semantics(
      button: true,
      label: 'ابدأ الرحلة',
      child: AnimatedScale(
        scale: _down ? .95 : 1,
        duration: anim(context, 120),
        child: SizedBox(
          width: s + 36,
          height: s + 36,
          child: Stack(alignment: Alignment.center, children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: AnimatedBuilder(animation: _c, builder: (_, _) => CustomPaint(painter: _StartPainter(s / 2, _c.value))),
              ),
            ),
            Material(
              color: Colors.transparent,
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
                      width: s * .23,
                      height: s * .23,
                      decoration: const BoxDecoration(color: C.must, shape: BoxShape.circle),
                      child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: Icon(Icons.play_arrow_rounded, color: const Color(0xFF201E57), size: s * .18),
                      ),
                    ),
                    SizedBox(height: s * .05),
                    ExcludeSemantics(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('ابدأ الرحلة', style: ts(math.max(20, s / 7.1), weight: FontWeight.w800, color: C.white)),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _StartPainter extends CustomPainter {
  const _StartPainter(this.r, this.pulse);

  final double r;
  final double pulse;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final k = Curves.easeInOut.transform(pulse);
    canvas.drawCircle(
        c,
        r + 14 + 4 * k,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = C.navy.withValues(alpha: .16 - .08 * k));
    canvas.drawCircle(c, r + 9 + 2 * k, Paint()..color = C.navy.withValues(alpha: .09));
    canvas.drawCircle(c + const Offset(0, 5), r, Paint()..color = const Color(0x38201E57));
    canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF4A47B5), Color(0xFF201E57)])
              .createShader(Rect.fromCircle(center: c, radius: r)));
    canvas.drawArc(
        Rect.fromCircle(center: c, radius: r - 8),
        -math.pi / 2,
        math.pi * 1.4,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..color = C.must);
  }

  @override
  bool shouldRepaint(_StartPainter old) => old.pulse != pulse || old.r != r;
}

class _Check extends StatelessWidget {
  const _Check(this.label, this.ok, this.word);

  final String label;
  final bool ok;
  final String word;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: anim(context, 300),
        height: 46,
        decoration: ShapeDecoration(color: ok ? C.greenSoft : C.redSoft, shape: const StadiumBorder()),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(ok ? Icons.check_rounded : Icons.close_rounded, color: ok ? C.green : C.red, size: 22),
          const SizedBox(width: 8),
          Flexible(
            child: Text('$label $word',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(15, weight: FontWeight.w800, color: ok ? C.green : C.red)),
          ),
        ]),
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
      child: LinkText(
        next == null ? 'شغّل منبّه الدوام' : 'المنبّه الجاي: ${dayName(next)}، ${clock(next)}',
        color: C.navy,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => DriverSettingsScreen(state: state, controller: controller))),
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
  final count = controller.smsOn ? controller.smsSubs.length : 0;
  final ok = await askDialog(context,
      title: 'الباص خربان؟',
      body: '${controller.running ? 'الرحلة رح تنتهي، و' : ''}الموظفين رح يشوفوا «ما في مواصلات اليوم».\n'
          '${!controller.smsOn ? 'رسائل SMS مطفية، فما رح توصلهم رسالة.' : count == 0 ? 'ولا موظف سجّل رقمه، فما رح تنبعت رسائل.' : 'رح تنبعت رسالة من شريحتك لـ${employeesCount(count)}.'}',
      ok: 'بلّغ الموظفين');
  if (ok) await controller.reportBreakdown();
}

class _BrokenNote extends StatelessWidget {
  const _BrokenNote({required this.controller});

  final TripController controller;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: C.redSoft, borderRadius: BorderRadius.circular(26)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.warning_amber_rounded, color: C.red, size: 26),
          const SizedBox(height: 8),
          Text('بلّغت إنه الباص خربان الساعة ${clock(controller.brokenAt!, period: false)}.',
              textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.red)),
          if (controller.brokenPending)
            Text('التبليغ بيوصل لتطبيق الموظفين لما يرجع النت.',
                textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w700, color: C.red)),
          if (controller.smsOn) ...[
            const SizedBox(height: 4),
            Text(_sentLine(controller), textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w700, color: C.red)),
          ],
          const SizedBox(height: 12),
          Btn('الباص تصلّح', kind: Kind.leaf, height: 46, onTap: () => _confirmFixed(context, controller)),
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
      decoration: BoxDecoration(color: C.red, borderRadius: BorderRadius.circular(26)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(gps ? 'الـGPS مطفي!' : 'بيانات الموبايل مطفية!',
            textAlign: TextAlign.center, style: ts(26, weight: FontWeight.w800, color: C.white)),
        Text(gps ? 'الموظفين مش شايفين وين الباص' : 'الموظفين مش عم يوصلهم مكانك',
            textAlign: TextAlign.center, style: ts(14, color: C.white)),
        const SizedBox(height: 12),
        Btn(gps ? 'شغّل الـGPS' : 'شغّل البيانات',
            kind: Kind.white, height: 50, onTap: gps ? controller.guard.openGpsSettings : controller.guard.openDataSettings),
      ]),
    );
  }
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
              Expanded(child: Text(status, style: ts(18, weight: FontWeight.w800, color: C.white))),
              Text('بلشت ${clock(trip.startedAt, period: false)}', style: ts(14, weight: FontWeight.w700, color: C.white)),
            ]),
          ]),
        ),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), children: [
          if (controller.gpsOff || controller.dataOff) ...[_DeviceAlert(controller: controller), const SizedBox(height: 12)],
          if (controller.error != null) ...[
            Notice(controller.error!, background: C.redSoft, foreground: C.red),
            const SizedBox(height: 12),
          ],
          Panel(
            radius: 22,
            child: Column(children: [
              Text(next == null ? 'وصلت' : 'المحطة الجاية', style: ts(14, weight: FontWeight.w800, color: C.muted)),
              AnimatedSwitcher(
                duration: anim(context, 400),
                transitionBuilder: (child, a) => FadeTransition(
                    opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, .3), end: Offset.zero).animate(a), child: child)),
                child: FittedBox(
                  key: ValueKey(last),
                  fit: BoxFit.scaleDown,
                  child: Text(next?.name ?? 'آخر محطة', style: ts(44, weight: FontWeight.w800, color: C.ink, height: 1.35)),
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
                style: ts(14, weight: FontWeight.w800, color: C.muted),
              ),
            ]),
          ),
          const SizedBox(height: 12),
          _TripStops(controller: controller),
          const SizedBox(height: 12),
          if (!controller.gpsOff)
            offline
                ? Notice(
                    controller.pendingStations == 0
                        ? 'المحطات بتنحفظ على موبايلك، وبتنبعت لما يرجع'
                        : 'في ${stationsCount(controller.pendingStations)} محفوظة على موبايلك، وبتنبعت لما يرجع',
                    icon: Icons.wifi_off_rounded)
                : const Notice('النت شغّال، والمحطات بتتسجل لحالها', background: C.greenSoft, foreground: C.green),
          if (controller.smsOn && controller.smsSubs.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(_sentLine(controller), textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.muted)),
          ],
          if (_smsWarning(controller) case final warning?) ...[
            const SizedBox(height: 4),
            Text(warning, textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.red)),
          ],
          Center(child: LinkText('كل المحطات', onTap: () => _showAll(context))),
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
                  style: ts(14, weight: FontWeight.w800, color: C.green)),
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
              Text('بلشت ${clock(trip.startedAt, period: false)}', style: ts(20, weight: FontWeight.w800, color: C.ink)),
              const SizedBox(height: 10),
              _TripStops(controller: controller, all: true),
              const SizedBox(height: 12),
              Btn('إغلاق', kind: Kind.soft, height: 48, onTap: () => Navigator.pop(context)),
            ]);
          },
        ),
      );
}

/// محطات الرحلة: آخر محطتين مرقوا والجاية (أو كلها).
class _TripStops extends StatelessWidget {
  const _TripStops({required this.controller, this.all = false});

  final TripController controller;
  final bool all;

  @override
  Widget build(BuildContext context) {
    final trip = controller.trip;
    if (trip == null) return const SizedBox.shrink();
    final stations = trip.stations;
    final last = trip.lastReached;
    final from = all ? 0 : math.max(0, last - 1);
    final to = all ? stations.length : math.min(stations.length, from + 3);
    final rows = <RoadStop>[
      for (var i = from; i < to; i++)
        () {
          final s = stations[i];
          final at = trip.timeAt(i);
          final left = trip.leftAt(i);
          final pending = !controller.online && trip.events.any((e) => e.stationId == s.id && !e.sent);
          return RoadStop(
            s.name,
            done: i <= last,
            note: pending ? 'محفوظة على الموبايل' : null,
            arrive: at != null
                ? TimeCell(clock(at, period: false))
                : s.arrive == null
                    ? null
                    : TimeCell(clockMinutes(s.arrive!).split(' ').first, planned: true),
            depart: i == stations.length - 1
                ? null
                : left != null
                    ? TimeCell(clock(left, period: false))
                    : i <= last || s.depart == null
                        ? null
                        : TimeCell(clockMinutes(s.depart!).split(' ').first, planned: true),
          );
        }()
    ];
    final next = last + 1 - from;
    final bus = last < 0 ? 0.0 : (next < rows.length ? next - .5 : rows.length - 1.0);
    return Column(children: [
      RoadList.header('المحطة'),
      const SizedBox(height: 6),
      Panel(padding: const EdgeInsets.symmetric(vertical: 6), child: RoadList(stops: rows, columns: true, bus: bus)),
    ]);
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
                        textAlign: TextAlign.center, style: ts(17, weight: FontWeight.w800, color: C.white)),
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
          Widget heading(String s) => Padding(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
                child: Text(s, style: ts(14, weight: FontWeight.w800, color: C.muted)),
              );
          return AppPage(
            background: C.bg,
            header: AppHeader('الإعدادات', onBack: () => Navigator.of(context).pop()),
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            children: [
              if (home != null) _ProfileCard(home: home),
              heading('كل قديش ينبعت موقعك؟'),
              Panel(
                radius: 22,
                padding: const EdgeInsets.all(10),
                child: Column(children: [
                  Segmented<int>(
                    options: [for (final (i, s) in kSendIntervals.indexed) (s, '$s ث', labels[i])],
                    value: controller.interval,
                    onChanged: (v) => controller.interval = v,
                  ),
                  const SizedBox(height: 6),
                  Text('كل ما طوّلت المدة، صرفت حزمة أقل', textAlign: TextAlign.center, style: ts(14, color: C.muted)),
                ]),
              ),
              heading('رسائل SMS'),
              Panel(radius: 22, child: _SmsSettings(controller: controller)),
              heading('منبّه الدوام'),
              Panel(radius: 22, child: _ShiftSettings(controller: controller)),
              if (state.demo) ...[
                const SizedBox(height: 10),
                Panel(
                  radius: 22,
                  child: _SwitchRow(
                    title: 'محاكاة الحركة (تجربة)',
                    subtitle: 'باص وهمي بمشي على المحطات. طفيها عشان تجرّب GPS الموبايل',
                    value: state.simulate,
                    onChanged: (v) => state.simulate = v,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Btn('تسجيل الخروج', kind: Kind.dangerLine, icon: Icons.logout_rounded, radius: 20, onTap: () {
                Navigator.of(context).popUntil((r) => r.isFirst);
                state.logout();
              }),
            ],
          );
        },
      );
}

class _ProfileCard extends StatelessWidget {
  const _ProfileCard({required this.home});

  final DriverHome home;

  @override
  Widget build(BuildContext context) {
    const soft = Color(0xFFC9C8EE);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(26)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          CircleAvatar(
            radius: 23,
            backgroundColor: C.must,
            child: Text(home.driverName.isEmpty ? '' : home.driverName.characters.first,
                style: ts(20, weight: FontWeight.w800, color: C.navy)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(home.driverName, style: ts(18, weight: FontWeight.w800, color: C.white)),
              Text('${home.lineName}، ${stationsCount(home.stations.length)}', style: ts(14, color: soft)),
            ]),
          ),
        ]),
        Container(height: 1, color: C.white.withValues(alpha: .18), margin: const EdgeInsets.symmetric(vertical: 12)),
        Text('كود الموظفين، للي بيركبوا معك بس', textAlign: TextAlign.center, style: ts(14, color: soft)),
        Text(home.employeeCode,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: ts(34, weight: FontWeight.w800, color: C.must).copyWith(letterSpacing: 6)),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Btn('ابعته', kind: Kind.brand, icon: Icons.share_rounded, height: 44, size: 15, radius: 22, onTap: () => _shareCode(home.employeeCode))),
          const SizedBox(width: 8),
          Expanded(
            child: Press(
              radius: 22,
              color: C.white.withValues(alpha: .14),
              onTap: () {
                unawaited(Clipboard.setData(ClipboardData(text: home.employeeCode)));
                toast(context, 'نسخنا الكود');
              },
              child: SizedBox(height: 48, child: Center(child: Text('انسخ', style: ts(15, weight: FontWeight.w800, color: C.white)))),
            ),
          ),
        ]),
      ]),
    );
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
            size: 14,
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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _SwitchRow(
        icon: Icons.sms_outlined,
        title: 'رسائل للموظفين',
        subtitle: 'لما تبدأ الرحلة، من رصيد شريحتك، حتى بدون نت',
        value: controller.smsOn,
        onChanged: (v) => _toggle(context, v),
      ),
      if (controller.smsOn) ...[
        const Divider(color: C.line),
        _SimPicker(controller: controller),
        if (_smsWarning(controller) case final warning?)
          Text(warning, style: ts(13, weight: FontWeight.w800, color: C.red)),
        Text(subs.isEmpty ? 'لسا ولا موظف سجّل رقمه عشان توصله رسالة' : 'اللي بدهم توصلهم رسالة: ${subs.length}',
            style: ts(14, weight: FontWeight.w700, color: C.ink)),
        for (final s in subs) ...[
          const Divider(height: 1, color: C.line),
          Row(children: [
            Text(s.phone, textDirection: TextDirection.ltr, style: ts(14, weight: FontWeight.w800, color: C.ink)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(names[s.stationId] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(14, color: C.muted)),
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
      ],
    ]);
  }
}

/// مفتاح مع عنوان وشرح.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({required this.title, required this.subtitle, required this.value, required this.onChanged, this.icon});

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              if (icon != null) ...[
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: C.greenSoft, borderRadius: BorderRadius.circular(14)),
                  child: Icon(icon, color: C.green, size: 22),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: ts(16, weight: FontWeight.w800, color: C.ink)),
                  Text(subtitle, style: ts(13, color: C.muted)),
                ]),
              ),
              const SizedBox(width: 8),
              Switch(value: value, onChanged: onChanged, activeTrackColor: C.green, activeThumbColor: C.white),
            ]),
          ),
        ),
      );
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
      Pill(label, size: 13, background: on ? C.navy : C.bg, foreground: on ? C.white : C.ink, onTap: onTap);

  Widget _chips(List<Widget> chips) => Row(children: [
        for (final (i, chip) in chips.indexed) ...[if (i > 0) const SizedBox(width: 6), Expanded(child: chip)],
      ]);

  Widget _row(String label, String value, VoidCallback onTap, {VoidCallback? onClear}) => Row(children: [
        Expanded(child: Text(label, style: ts(15, weight: FontWeight.w700, color: C.ink))),
        if (onClear != null)
          IconButton(
              tooltip: 'شيل $label',
              onPressed: onClear,
              icon: const Icon(Icons.close_rounded, size: 18, color: C.muted)),
        Pill(value, size: 15, onTap: onTap),
      ]);

  @override
  Widget build(BuildContext context) {
    final plan = controller.shift;
    final next = plan.next(DateTime.now());
    final evening = plan.evening;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _SwitchRow(
        icon: Icons.alarm_rounded,
        title: 'منبّه الدوام',
        subtitle: 'بيرن قبل الدوام، حتى والتطبيق مسكر',
        value: plan.on,
        onChanged: (v) => _set(context, plan.copyWith(on: v)),
      ),
      if (plan.on) ...[
        const Divider(color: C.line),
        if (controller.home?.reportMin != null)
          _row('الحضور (من المسؤول)', clockMinutes(plan.morning), () => toast(context, 'هالوقت المسؤول بغيّره'))
        else
          _row('دوام الصبح', clockMinutes(plan.morning), () async {
            final t = await _pick(context, plan.morning);
            if (t != null && context.mounted) await _set(context, plan.copyWith(morning: t));
          }),
        const SizedBox(height: 8),
        _row('دوام المسا', evening == null ? 'ضيف' : clockMinutes(evening), () async {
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
            textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.green)),
      ],
    ]);
  }
}
