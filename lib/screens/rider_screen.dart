import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/arabic.dart';
import '../models.dart';
import '../rider_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/route_timeline.dart';
import '../widgets/schematic_map.dart';

/// شاشة الموظف: قبل الرحلة، مباشر، معلومة قديمة، وخلصت.
class RiderScreen extends StatefulWidget {
  const RiderScreen({super.key, required this.state, required this.link, this.preview = false});

  final AppState state;
  final RiderLink link;

  /// معاينة من شاشة السواق بوضع التجربة.
  final bool preview;

  @override
  State<RiderScreen> createState() => _RiderScreenState();
}

class _RiderScreenState extends State<RiderScreen> with WidgetsBindingObserver {
  late final RiderController _c =
      RiderController(backend: widget.state.backend, prefs: widget.state.prefs, link: widget.link);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c.addListener(_onChange);
    _c.resume();
  }

  /// ما بنصرف حزمة والتطبيق مش قدام المستخدم.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      state == AppLifecycleState.resumed ? _c.resume() : _c.pause();

  void _onChange() {
    if (_c.expired && !widget.preview) widget.state.forgetRider();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.white,
        body: ListenableBuilder(listenable: _c, builder: (context, _) => _body(context)),
      );

  Widget _body(BuildContext context) {
    final phase = _c.phase;
    final trip = _c.trip;
    final names = [for (final s in _c.stations) s.name];
    final active = trip != null && phase != RiderPhase.waiting && phase != RiderPhase.loading;
    final bus = active ? describeBus(_c.stations, trip) : null;
    final stale = phase == RiderPhase.stale;
    final waiting = phase == RiderPhase.waiting || phase == RiderPhase.loading;
    final height = MediaQuery.sizeOf(context).height;
    final mapHeight = height * (waiting ? .46 : stale ? .30 : .36);
    final top = MediaQuery.paddingOf(context).top;

    final (pillText, pillColor, pillDot) = switch (phase) {
      RiderPhase.loading => ('عم نحمّل', C.muted, const Color(0xFF9AA7BD)),
      RiderPhase.waiting => ('ما بلشت', C.muted, const Color(0xFF9AA7BD)),
      RiderPhase.live => ('مباشر', C.tealDark, C.teal),
      RiderPhase.stale => ('معلومة قديمة', C.coralDark, C.coral),
      RiderPhase.finished => ('خلصت الرحلة', C.muted, C.teal),
    };

    return Stack(children: [
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: mapHeight + 28,
        child: Padding(
          padding: EdgeInsets.only(top: top),
          child: SchematicMap(
            names: names,
            lastReached: bus?.lastReached ?? -1,
            fraction: bus?.fraction ?? 0,
            showBus: active,
            stale: stale,
            dim: waiting,
          ),
        ),
      ),
      Positioned(
        top: top + 14,
        right: 16,
        child: Container(
          padding: const EdgeInsetsDirectional.fromSTEB(8, 7, 14, 7),
          decoration: BoxDecoration(
            color: C.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [BoxShadow(color: Color(0x240B1526), blurRadius: 14, offset: Offset(0, 4))],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: C.bus, borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.directions_bus_rounded, size: 19, color: C.navy),
            ),
            const SizedBox(width: 8),
            Text(_c.snapshot?.lineName ?? widget.link.lineName, style: ts(14, weight: FontWeight.w700, color: C.navy)),
          ]),
        ),
      ),
      Positioned(top: top + 20, left: 16, child: Pill(pillText, background: C.white, foreground: pillColor, dot: pillDot)),
      Positioned(
        top: mapHeight,
        left: 0,
        right: 0,
        bottom: 0,
        child: BottomSheetPanel(
          child: SafeArea(
            top: false,
            child: Column(children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                  child: waiting || bus == null ? _waiting(phase) : _trip(phase, trip!, bus),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: BigButton(
                  _c.busy ? 'عم نحدّث...' : stale || _c.offline ? 'حاول مرة ثانية' : 'حدّث',
                  icon: Icons.refresh_rounded,
                  color: C.navy,
                  textColor: C.white,
                  height: 52,
                  onTap: _c.busy ? null : _c.refresh,
                ),
              ),
              widget.preview
                  ? TextLink('رجوع لشاشة السواق', onTap: () => Navigator.of(context).pop())
                  : TextLink('غيّر كود السواق', onTap: widget.state.forgetRider),
            ]),
          ),
        ),
      ),
    ]);
  }

  Widget _offlineNote() => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text('ما في نت على موبايلك. هاي آخر معلومة وصلتك.',
            textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.coralDark)),
      );

  Widget _waiting(RiderPhase phase) => Column(children: [
        if (_c.offline) _offlineNote(),
        const SizedBox(height: 12),
        Container(
          width: 84,
          height: 84,
          decoration: const BoxDecoration(color: C.amberBg, shape: BoxShape.circle),
          child: const Icon(Icons.directions_bus_rounded, size: 44, color: C.navy),
        ),
        const SizedBox(height: 14),
        Text(phase == RiderPhase.loading ? 'عم نجيب مكان الباص' : 'الرحلة لسا ما بلشت',
            textAlign: TextAlign.center, style: ts(24, weight: FontWeight.w700, color: C.navy)),
        const SizedBox(height: 4),
        if (phase == RiderPhase.waiting)
          Text('أول ما السواق يكبس «ابدأ»، بتشوف الباص هون', textAlign: TextAlign.center, style: ts(14, color: C.muted)),
      ]);

  Widget _trip(RiderPhase phase, TripInfo trip, BusView bus) {
    final age = _c.age!;
    final stations = _c.stations;
    final last = bus.lastReached;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_c.offline) _offlineNote(),
      if (phase == RiderPhase.stale) ...[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: C.rose, borderRadius: BorderRadius.circular(18)),
          child: Row(children: [
            const Icon(Icons.wifi_off_rounded, color: C.coralDark),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('آخر تحديث ${ago(age)}', style: ts(15, weight: FontWeight.w700, color: C.coralDark)),
                Text('ممكن الباص صار أبعد من هيك', style: ts(13, color: C.navy)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 10),
        Text('آخر مكان معروف، الساعة ${clock(trip.positionAt ?? trip.startedAt)}',
            style: ts(13, weight: FontWeight.w700, color: C.muted)),
        Text(last < 0 ? bus.title : 'بعد ${stations[last].name}', style: ts(23, weight: FontWeight.w700, color: C.navy)),
      ] else ...[
        Row(children: [
          Expanded(child: Text(bus.passed, style: ts(13, weight: FontWeight.w700, color: C.muted))),
          if (phase == RiderPhase.live)
            Pill(ago(age), background: C.mint, foreground: C.tealDark, icon: Icons.wifi_rounded),
        ]),
        const SizedBox(height: 4),
        Text(phase == RiderPhase.finished ? 'خلصت الرحلة' : bus.title, style: ts(24, weight: FontWeight.w700, color: C.navy)),
      ],
      const Divider(color: C.line, height: 24),
      RouteTimeline(
        stations: stations,
        lastReached: last,
        timeAt: (i) => trip.reached[stations[i].id],
        busAfter: phase == RiderPhase.finished || last < 0 || bus.atStation ? null : last,
        stale: phase == RiderPhase.stale,
      ),
    ]);
  }
}
