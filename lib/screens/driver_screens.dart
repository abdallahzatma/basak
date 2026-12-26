import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../backend/demo_backend.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../driver/trip_controller.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/route_timeline.dart';
import 'rider_screen.dart';

class DriverShell extends StatefulWidget {
  const DriverShell({super.key, required this.state});

  final AppState state;

  @override
  State<DriverShell> createState() => _DriverShellState();
}

class _DriverShellState extends State<DriverShell> {
  int _tab = 0;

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
        builder: (context, _) {
          final running = _c.running;
          return Scaffold(
            backgroundColor: C.navy,
            body: SafeArea(
              bottom: false,
              child: running
                  ? _TripView(state: widget.state, controller: _c)
                  : _tab == 0
                      ? _StartView(state: widget.state, controller: _c, openSettings: () => setState(() => _tab = 1))
                      : _SettingsView(state: widget.state, controller: _c),
            ),
            bottomNavigationBar: running
                ? null
                : AppTabs(
                    dark: true,
                    index: _tab,
                    onTap: (i) => setState(() => _tab = i),
                    items: const [('الرحلة', Icons.route_rounded), ('الإعدادات', Icons.settings_rounded)],
                  ),
          );
        },
      );
}

/// التبويبات اللي تحت، للسواق وللمسؤول.
class AppTabs extends StatelessWidget {
  const AppTabs({super.key, required this.index, required this.onTap, required this.items, this.dark = false});

  final int index;
  final ValueChanged<int> onTap;
  final List<(String, IconData)> items;
  final bool dark;

  @override
  Widget build(BuildContext context) => Material(
        color: dark ? C.navy2 : C.white,
        child: SafeArea(
          top: false,
          child: Container(
            height: 64,
            decoration: BoxDecoration(border: Border(top: BorderSide(color: dark ? C.navy3 : C.line))),
            child: Row(children: [
              for (final (i, item) in items.indexed)
                Expanded(
                  child: InkWell(
                    onTap: () => onTap(i),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(item.$2, size: 22, color: _color(i == index)),
                      Text(item.$1, style: ts(12, weight: i == index ? FontWeight.w700 : FontWeight.w500, color: _color(i == index))),
                    ]),
                  ),
                ),
            ]),
          ),
        ),
      );

  Color _color(bool on) => on ? (dark ? C.bus : C.navy) : (dark ? C.mutedDark : C.muted);
}

void _shareCode(String code) =>
    unawaited(SharePlus.instance.share(ShareParams(text: 'كود الباص بتطبيق باصك: $code')));

class _StartView extends StatelessWidget {
  const _StartView({required this.state, required this.controller, required this.openSettings});

  final AppState state;
  final TripController controller;
  final VoidCallback openSettings;

  Widget _status(IconData icon, String label, bool ok) => Expanded(
        child: Panel(
          dark: true,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            Icon(icon, size: 20, color: ok ? C.okOnDark : C.bus),
            const SizedBox(width: 8),
            Expanded(child: Text(label, style: ts(14, weight: FontWeight.w700, color: C.white))),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final home = controller.home;
    final hour = DateTime.now().hour;
    return FillScroll(children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Image.asset('assets/logo/basak-logo-onnavy.png', height: 42),
        const Pill('جاهز', background: Color(0xFF163B36), foreground: C.okOnDark, dot: Color(0xFF34D399)),
      ]),
      const SizedBox(height: 14),
      Text(hour < 12 ? 'صباح الخير' : 'مسا الخير', style: ts(26, weight: FontWeight.w700, color: C.white)),
      Text(home == null ? 'عم نجيب بيانات خطك' : '${home.lineName}، ${stationsCount(home.stations.length)}',
          style: ts(14, color: C.mutedDark)),
      const SizedBox(height: 14),
      if (home != null)
        Panel(
          dark: true,
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('كود الموظفين', style: ts(14, weight: FontWeight.w700, color: C.mutedDark)),
              TextLink('ابعته', color: C.bus, onTap: () => _shareCode(home.employeeCode)),
            ]),
            CodeTiles(home.employeeCode),
          ]),
        ),
      const SizedBox(height: 10),
      Row(children: [
        _status(Icons.gps_fixed_rounded, state.simulate ? 'محاكاة (تجربة)' : 'الموقع من GPS', true),
        const SizedBox(width: 10),
        _status(controller.online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
            controller.online ? 'النت شغال' : 'النت قاطع', controller.online),
      ]),
      if (controller.queue.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text('في رحلة محفوظة على الموبايل لسا ما انبعتت', textAlign: TextAlign.center, style: ts(13, color: C.bus)),
      ],
      if (controller.error != null) ...[
        const SizedBox(height: 10),
        Text(controller.error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w700, color: const Color(0xFFFFB4B6))),
      ],
      if (controller.gpsOff || controller.dataOff) ...[
        const SizedBox(height: 10),
        _DeviceAlert(controller: controller),
      ],
      const Spacer(),
      const SizedBox(height: 18),
      Center(
        child: Semantics(
          button: true,
          child: Material(
            color: C.bus,
            shape: const CircleBorder(side: BorderSide(color: Color(0xFF4A4220), width: 12)),
            child: InkWell(
              key: const Key('start-trip'),
              customBorder: const CircleBorder(),
              onTap: controller.start,
              child: SizedBox(
                width: 188,
                height: 188,
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.play_arrow_rounded, size: 52, color: C.navy),
                  Text('ابدأ الرحلة', style: ts(22, weight: FontWeight.w700, color: C.navy)),
                ]),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text('كبسة وحدة، وبعدها ما تلمس الموبايل وإنت سايق', textAlign: TextAlign.center, style: ts(13, color: C.mutedDark)),
      const Spacer(),
    ]);
  }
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
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('الرحلة شغالة', style: ts(22, weight: FontWeight.w700, color: C.white)),
              Text('بلشت ${clock(trip.startedAt)}', style: ts(13, color: C.mutedDark)),
            ]),
          ),
          controller.online
              ? const Pill('الموقع بنبعت', background: Color(0xFF163B36), foreground: C.okOnDark, dot: Color(0xFF34D399))
              : const Pill('النت قاطع', background: Color(0xFF47350A), foreground: Color(0xFFFFD666), icon: Icons.wifi_off_rounded),
        ]),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 8), children: [
          Row(children: [
            for (var i = 0; i < stations.length; i++)
              Expanded(
                child: Container(
                  height: 6,
                  margin: const EdgeInsets.symmetric(horizontal: 2.5),
                  decoration: BoxDecoration(color: i <= last ? C.bus : C.navy3, borderRadius: BorderRadius.circular(3)),
                ),
              ),
          ]),
          const SizedBox(height: 12),
          if (controller.error != null) ...[
            Text(controller.error!, style: ts(14, weight: FontWeight.w700, color: const Color(0xFFFFB4B6))),
            const SizedBox(height: 8),
          ],
          if (controller.gpsOff || controller.dataOff) ...[
            _DeviceAlert(controller: controller),
            const SizedBox(height: 12),
          ],
          if (!controller.online) _offlineCard(pending) else _nextCard(next, last, stations.length),
          const SizedBox(height: 16),
          RouteTimeline(
            stations: stations,
            lastReached: last,
            timeAt: trip.timeAt,
            busAfter: last < 0 || next == null ? null : last,
            dark: true,
            note: (i) => trip.events.any((e) => e.stationId == stations[i].id && !e.sent) && !controller.online
                ? 'محفوظة على الموبايل'
                : null,
          ),
        ]),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Column(children: [
            _HoldToEnd(onEnd: controller.end),
            if (demo != null)
              Wrap(alignment: WrapAlignment.center, children: [
                TextLink(demo.offline ? 'للتجربة: رجّع النت' : 'للتجربة: اقطع النت', color: C.mutedDark, onTap: () {
                  demo.offline = !demo.offline;
                  unawaited(controller.flush());
                }),
                TextLink('شوف شاشة الموظف', color: C.bus, onTap: () async {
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
      ),
    ]);
  }

  Widget _nextCard(Station? next, int last, int total) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(color: C.bus, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(next == null ? 'وصلت' : 'المحطة الجاية', style: ts(13, weight: FontWeight.w700, color: C.navy)),
              Text(next?.name ?? 'آخر محطة', style: ts(38, weight: FontWeight.w800, color: C.navy, height: 1.25)),
              Text('قطعت ${stationsCount(last + 1)} من $total', style: ts(13, weight: FontWeight.w700, color: C.navy)),
            ]),
          ),
          Container(
            width: 58,
            height: 58,
            decoration: const BoxDecoration(color: C.navy, shape: BoxShape.circle),
            child: const Icon(Icons.place_rounded, size: 30, color: C.bus),
          ),
        ]),
      );

  Widget _offlineCard(int pending) => Panel(
        dark: true,
        color: const Color(0xFF2E2710),
        border: const Color(0xFF6B5514),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: C.bus, borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.wifi_off_rounded, color: C.navy),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('كمّل عادي، ولا يهمك', style: ts(16, weight: FontWeight.w700, color: const Color(0xFFFFD666))),
              Text(
                  pending == 0
                      ? 'المحطات بتنحفظ على موبايلك وبتنبعت لحالها'
                      : '${stationsCount(pending)} على موبايلك وبتنبعت لحالها',
                  style: ts(13, color: C.white)),
            ]),
          ),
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
        height: 56,
        child: Material(
          color: const Color(0xFF3A1D2A),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18), side: const BorderSide(color: C.coral, width: 1.5)),
          child: InkWell(
            key: const Key('end-trip'),
            borderRadius: BorderRadius.circular(18),
            onTap: () => toast(context, 'خلّي إصبعك على الزر عشان تنهي'),
            onLongPress: () {
              unawaited(HapticFeedback.mediumImpact());
              unawaited(onEnd());
            },
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.stop_rounded, color: Color(0xFFFFB4B6)),
              const SizedBox(width: 10),
              Text('اضغط مطوّل لإنهاء الرحلة', style: ts(16, weight: FontWeight.w700, color: const Color(0xFFFFB4B6))),
            ]),
          ),
        ),
      );
}

class _SettingsView extends StatelessWidget {
  const _SettingsView({required this.state, required this.controller});

  final AppState state;
  final TripController controller;

  Widget _title(String title, String sub) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: ts(15, weight: FontWeight.w700, color: C.white)),
          Text(sub, style: ts(13, color: C.mutedDark)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final home = controller.home;
    const labels = ['أدق', 'وسط', 'أوفر'];
    return ListView(padding: const EdgeInsets.fromLTRB(20, 18, 20, 16), children: [
      Text('الإعدادات', style: ts(22, weight: FontWeight.w700, color: C.white)),
      Text('حساب السواق', style: ts(13, color: C.mutedDark)),
      const SizedBox(height: 14),
      Panel(
        dark: true,
        child: Row(children: [
          const CircleAvatar(radius: 25, backgroundColor: C.navy3, child: Icon(Icons.person_rounded, color: C.bus)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(home?.driverName ?? state.staff!.name, style: ts(17, weight: FontWeight.w700, color: C.white)),
              Text(home?.lineName ?? '', style: ts(13, color: C.mutedDark)),
            ]),
          ),
        ]),
      ),
      const SizedBox(height: 12),
      if (home != null)
        Panel(
          dark: true,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _title('كود الموظفين', 'أعطيه بس للي بيركبوا معك'),
            CodeTiles(home.employeeCode),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: SoftButton('انسخ', icon: Icons.copy_rounded, dark: true, onTap: () {
                  unawaited(Clipboard.setData(ClipboardData(text: home.employeeCode)));
                  toast(context, 'انتسخ الكود');
                }),
              ),
              const SizedBox(width: 10),
              Expanded(child: SoftButton('ابعته', icon: Icons.share_rounded, dark: true, onTap: () => _shareCode(home.employeeCode))),
            ]),
          ]),
        ),
      const SizedBox(height: 12),
      Panel(
        dark: true,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _title('كل قديش ينبعت موقعك', 'كل ما طوّلت المدة، صرفت حزمة أقل'),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(18)),
            child: Row(children: [
              for (final (i, seconds) in kSendIntervals.indexed)
                Expanded(
                  child: Material(
                    color: controller.interval == seconds ? C.bus : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => controller.interval = seconds,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(children: [
                          Text('$seconds ث', style: ts(16, weight: FontWeight.w700, color: controller.interval == seconds ? C.navy : C.white)),
                          Text(labels[i], style: ts(12, color: controller.interval == seconds ? C.navy : C.white)),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ]),
      ),
      if (state.demo) ...[
        const SizedBox(height: 12),
        Panel(
          dark: true,
          child: Row(children: [
            Expanded(child: _title('محاكاة الحركة (تجربة)', 'باص وهمي بمشي على المحطات. طفيها عشان تجرّب GPS الموبايل')),
            Switch(value: state.simulate, activeTrackColor: C.bus, onChanged: (v) => state.simulate = v),
          ]),
        ),
      ],
      const SizedBox(height: 12),
      Center(child: TextLink('تسجيل الخروج', color: const Color(0xFFFFB4B6), onTap: state.logout)),
    ]);
  }
}
