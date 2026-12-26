import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../art/scenes.dart';
import '../backend/demo_backend.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../driver/trip_controller.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/kit.dart';
import '../widgets/route_timeline.dart';
import 'rider_screen.dart';

class DriverShell extends StatefulWidget {
  const DriverShell({super.key, required this.state});

  final AppState state;

  @override
  State<DriverShell> createState() => _DriverShellState();
}

class _DriverShellState extends State<DriverShell> {
  TripController get _c => widget.state.trips!;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onChange);
  }

  void _onChange() {
    if (_c.expired) widget.state.logout();
  }

  @override
  void dispose() {
    widget.state.trips?.removeListener(_onChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_c, widget.state]),
        builder: (context, _) => Scaffold(
          backgroundColor: C.white,
          body: _c.running
              ? _TripView(state: widget.state, controller: _c)
              : _StartView(state: widget.state, controller: _c),
        ),
      );
}

void _shareCode(String code) =>
    unawaited(SharePlus.instance.share(ShareParams(text: 'كود الباص بتطبيق باصك: $code')));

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
              child: Column(children: [
                Text(hour < 12 ? 'صباح الخير' : 'مسا الخير',
                    style: ts(32, weight: FontWeight.w800, color: C.navy, height: 1.3)),
                Text(home == null ? 'عم نجيب بيانات خطك' : '${home.lineName}، ${stationsCount(home.stations.length)}',
                    textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w800, color: C.navy)),
              ]),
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
              Center(
                child: Semantics(
                  button: true,
                  child: Material(
                    color: C.bus,
                    shape: const CircleBorder(),
                    child: InkWell(
                      key: const Key('start-trip'),
                      customBorder: const CircleBorder(),
                      onTap: controller.start,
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
                const StatusLine('النت قاطع. ابدأ عادي، وبتنبعت لما يرجع', dot: C.bus)
              else if (!controller.gpsOff && !controller.dataOff)
                StatusLine(state.simulate ? 'محاكاة (تجربة)، النت شغال' : 'النت شغال'),
              if (controller.queue.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text('في رحلة محفوظة على الموبايل لسا ما انبعتت',
                    textAlign: TextAlign.center, style: ts(13, color: C.muted)),
              ],
              const SizedBox(height: 4),
              Text('كبسة وحدة، وبعدها ما تلمس الموبايل وإنت سايق',
                  textAlign: TextAlign.center, style: ts(13, color: C.muted)),
              const SizedBox(height: 8),
              if (controller.brokenAt != null)
                _BrokenNote(controller: controller)
              else
                Center(child: TextLink('الباص خربان', color: C.coralDark, onTap: () => _confirmBreakdown(context, controller))),
            ]),
          ),
        ),
      ),
    ]);
  }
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
          '${controller.smsOn ? 'رح تنبعت رسالة من شريحتك لـ$count موظف.' : 'رسائل SMS مطفية، فما رح تنبعت رسائل.'}',
          style: ts(15)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لا')),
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
        child: Text(
          [
            'بلّغت إنه الباص خربان الساعة ${clock(controller.brokenAt!)}.',
            if (controller.brokenPending) 'بيوصل التطبيق لما يرجع النت.',
            if (controller.smsOn)
              'رسائل: انبعت ${controller.sms.sentCount}${controller.sms.waiting > 0 ? '، وباقي ${controller.sms.waiting}' : ''}.',
          ].join(' '),
          textAlign: TextAlign.center,
          style: ts(14, weight: FontWeight.w800, color: C.coralDark),
        ),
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
        Text(gps ? 'الموظفين مش شايفين وين الباص' : 'مكانك مش عم يوصل للموظفين',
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
                    : const Tag('النت قاطع', dot: C.coral, size: 14, background: C.amberBg),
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
                Text(next == null ? 'وصلت' : 'المحطة الجاية',
                    textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.muted)),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(next?.name ?? 'آخر محطة', style: ts(40, weight: FontWeight.w800, color: C.navy, height: 1.3)),
                ),
                Text('قطعت ${stationsCount(last + 1)} من ${stations.length}',
                    textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.muted)),
                const SizedBox(height: 14),
                _Dots(total: stations.length, done: last + 1),
                const SizedBox(height: 16),
                _message(pending),
                if (controller.smsOn && controller.smsSubs.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                      controller.sms.waiting > 0
                          ? 'رسائل SMS: انبعت ${controller.sms.sentCount}، وباقي ${controller.sms.waiting}'
                          : 'رسائل SMS: انبعت ${controller.sms.sentCount}',
                      textAlign: TextAlign.center,
                      style: ts(13, weight: FontWeight.w700, color: C.muted)),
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
                    TextLink('شوف شاشة الموظف', color: C.navy, onTap: () async {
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
            ? 'النت شغّال، والمحطات بتتسجل لحالها'
            : pending == 0
                ? 'النت قاطع. كمّل عادي: المحطات بتنحفظ على موبايلك وبتنبعت لما يرجع'
                : 'النت قاطع. ${stationsCount(pending)} محفوظة على موبايلك، وبتنبعت لما يرجع',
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
                Text('بلشت ${clock(trip.startedAt)}', style: ts(15, weight: FontWeight.w800, color: C.navy)),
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
        label: 'قطعت $done من $total',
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
            onTap: () => toast(context, 'خلّي إصبعك على الزر عشان تنهي'),
            onLongPress: () {
              unawaited(HapticFeedback.mediumImpact());
              unawaited(onEnd());
            },
            child: Center(child: Text('اضغط مطوّل لإنهاء الرحلة', style: ts(17, weight: FontWeight.w800, color: C.white))),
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
                Text('أعطيه بس للي بيركبوا معك', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
                const SizedBox(height: 10),
                CodeTiles(home.employeeCode),
                const SizedBox(height: 12),
                Row(children: [
                  Expanded(
                    child: BigButton('انسخ', color: C.bg, height: 48, onTap: () {
                      unawaited(Clipboard.setData(ClipboardData(text: home.employeeCode)));
                      toast(context, 'انتسخ الكود');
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
                                style: ts(12, color: controller.interval == seconds ? C.white : C.muted)),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ],
              ]),
              const SizedBox(height: 6),
              Text('كل ما طوّلت المدة، صرفت حزمة أقل', textAlign: TextAlign.center, style: ts(13, color: C.muted)),
              const SizedBox(height: 22),
              _SmsSettings(controller: controller),
              if (state.demo) ...[
                const SizedBox(height: 10),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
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
class _SmsSettings extends StatelessWidget {
  const _SmsSettings({required this.controller});

  final TripController controller;

  Future<void> _toggle(BuildContext context, bool value) async {
    if (await controller.setSmsOn(value)) return;
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('الموبايل ما سمح بالرسائل', style: ts(18, weight: FontWeight.w800)),
        content: Text(
            'افتح صفحة التطبيق، واكبس النقاط التلاتة فوق واختار «السماح بالإعدادات المحظورة»، '
            'وبعدها من «الأذونات» اسمح بالرسائل.',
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
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('رسائل SMS للموظفين', style: ts(16, weight: FontWeight.w800, color: C.navy)),
        subtitle: Text('من شريحتك، وبتنحسب من رصيدك. بتشتغل حتى والنت قاطع', style: ts(13, color: C.muted)),
        value: controller.smsOn,
        onChanged: (v) => _toggle(context, v),
      ),
      if (controller.smsOn) ...[
        Text(subs.isEmpty ? 'لسا ما في موظف طلب رسائل' : 'طالبين رسائل: ${subs.length}',
            style: ts(14, weight: FontWeight.w700, color: C.navy)),
        for (final s in subs)
          Row(children: [
            Expanded(
              child: Text('${s.phone}  ${names[s.stationId] ?? ''}', style: ts(14, color: C.muted)),
            ),
            IconButton(
              tooltip: 'شيل ${s.phone}',
              icon: const Icon(Icons.close_rounded, size: 18, color: C.muted),
              onPressed: () async {
                try {
                  await controller.removeSmsSub(s.phone);
                } on Exception {
                  if (context.mounted) toast(context, 'ما في نت. جرّب لما يرجع');
                }
              },
            ),
          ]),
      ],
    ]);
  }
}
