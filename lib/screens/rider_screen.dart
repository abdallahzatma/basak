import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../core/eta.dart';
import '../core/smart.dart';
import '../core/direction.dart';
import '../core/report.dart';
import '../driver/device_guard.dart';
import '../core/sms_text.dart';
import '../dial.dart';
import '../models.dart';
import '../push.dart';
import '../rider_controller.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import '../widgets/now_line.dart';
import '../widgets/road.dart';
import '../widgets/sound_check.dart';
import 'alerts_sheet.dart';
import 'pick_stop.dart';
import 'walk_picker.dart';
import 'bus_alarm_sheet.dart';

/// شاشة الموظف: فوق الجواب، وتحته شو تعمل هلأ، وبعدها محطات الخط.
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
  late final RiderController _c = RiderController(
      backend: widget.state.backend,
      prefs: widget.state.prefs,
      link: widget.link,
      pushToken: kPushConfigured && !widget.preview ? firebasePushToken : null,
      guard: widget.preview
          ? null
          : widget.state.deviceGuard ?? (widget.state.simulate ? AlwaysOnGuard() : AndroidGuard()));
  bool _skippedPick = false;
  bool _picking = false;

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
    if (_c.expired && !widget.preview) widget.state.forgetRider(kicked: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.dispose();
    super.dispose();
  }

  void _back() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          // أول مرة: اختيار المحطة بيضل ظاهر لحد «تمام»، عشان يختار المشي كمان.
          if (!_skippedPick && _c.stations.isNotEmpty && (_c.myIndex < 0 || _picking)) {
            _picking = true;
            return PickStopView(
              stations: _c.stations,
              selected: _c.myStation,
              walkPicker: WalkPicker(_c, tiles: !widget.preview),
              onPick: (id) => _c.myStation = id,
              onDone: () {
                _c.walk = _c.walk ?? kDefaultWalk;
                setState(() => _skippedPick = true);
              },
              onSkip: () => setState(() => _skippedPick = true),
              onBack: widget.preview ? _back : null,
              onChangeCode: widget.preview ? null : () => widget.state.forgetRider(),
            );
          }
          return Scaffold(backgroundColor: C.bg, body: _body(context));
        },
      );

  Future<void> _changeStop() async {
    final navigator = Navigator.of(context);
    await navigator.push(MaterialPageRoute<void>(
      builder: (context) => ListenableBuilder(
        listenable: _c,
        builder: (context, _) => PickStopView(
          stations: _c.stations,
          selected: _c.myStation,
          walkPicker: WalkPicker(_c, tiles: !widget.preview),
          onPick: (id) => _c.myStation = id,
          onDone: () {
            _c.walk = _c.walk ?? kDefaultWalk;
            navigator.pop();
          },
          onSkip: navigator.pop,
          skipLabel: 'رجوع',
          onBack: navigator.pop,
          onChangeCode: widget.preview
              ? null
              : () {
                  navigator.pop();
                  widget.state.forgetRider();
                },
        ),
      ),
    ));
  }

  Widget _body(BuildContext context) {
    final v = _view();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: v.onHero == C.white ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Column(children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _c.refresh,
            child: ListView(padding: EdgeInsets.zero, physics: const AlwaysScrollableScrollPhysics(), children: [
              _hero(v),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _below(v)),
              ),
            ]),
          ),
        ),
        _actions(v),
      ]),
    );
  }

  // ---------- شو بنعرض ----------

  _View _view() {
    final phase = _c.phase;
    final trip = _c.trip;
    final stations = _c.stations;
    final m = _c.myIndex;
    final mine = m >= 0 ? stations[m] : null;
    final noTrip = phase == RiderPhase.waiting || phase == RiderPhase.notStarted || phase == RiderPhase.off;
    final active = trip != null && !noTrip && phase != RiderPhase.loading && phase != RiderPhase.broken;
    final bus = active ? describeBus(stations, trip) : null;
    Eta? eta;
    if (active && phase != RiderPhase.finished && m >= 0 && m > bus!.lastReached && _c.age! <= kNoEstimateAfter) {
      eta = estimateArrival(stations: stations, typical: _c.typical, trip: trip, target: m);
    }
    // مكان قديم: ما في نت، أو الـGPS مطفي، أو ما وصل تحديث.
    final gpsOff = active && phase != RiderPhase.finished && trip.gpsOff;
    final old = active && phase != RiderPhase.finished && (phase == RiderPhase.stale || _c.offline || gpsOff);
    final now = _c.serverTime;
    final left = eta == null ? null : eta.arrival.difference(now!);
    final here = bus != null && m >= 0 && bus.lastReached == m && bus.atStation && trip!.left[mine!.id] == null;
    final passed = bus != null && m >= 0 && m <= bus.lastReached && !here;

    var color = C.navy;
    var onHero = C.white;
    if (phase == RiderPhase.broken) {
      color = C.red;
    } else if (old) {
      color = C.mustSoft;
      onHero = C.ink;
    } else if (phase == RiderPhase.waiting) {
      color = _c.unsure ? C.mustSoft : C.white;
      onHero = C.ink;
    } else if (phase == RiderPhase.notStarted) {
      color = C.mustSoft;
      onHero = C.ink;
    } else if (phase == RiderPhase.finished || phase == RiderPhase.off) {
      color = C.greenSoft;
      onHero = C.ink;
    } else if (here) {
      color = C.green;
    } else if (passed) {
      color = C.white;
      onHero = C.ink;
    } else if (left != null && left <= const Duration(seconds: 90)) {
      color = C.must;
      onHero = C.ink;
    }

    // قديش قطع من أول الخط لمحطتي (للشريط).
    double? progress;
    if (bus != null && m >= 0 && stations.length > 1) {
      final at = bus.lastReached < 0 ? 0.0 : bus.lastReached + bus.fraction;
      progress = here || passed ? 1 : (m == 0 ? (eta == null ? 0 : .5) : (at / m).clamp(0.0, .95));
    }

    final late = () {
      if (mine == null) return null;
      if (eta != null) return lateMinutes(mine, eta.arrival);
      final at = active ? trip.reached[mine.id] : null;
      return at == null ? null : lateMinutes(mine, at);
    }();

    return _View(
      phase: phase,
      trip: trip,
      bus: bus,
      mine: mine,
      eta: eta,
      left: left,
      late: late,
      old: old,
      gpsOff: gpsOff,
      here: here,
      passed: passed,
      color: color,
      onHero: onHero,
      progress: progress,
    );
  }

  // ---------- الجواب فوق ----------

  Widget _hero(_View v) {
    final fg = v.onHero;
    final dark = fg == C.white;
    final mine = v.mine;
    return AnimatedContainer(
      duration: anim(context, 450),
      curve: Curves.easeInOut,
      decoration: BoxDecoration(color: v.color, borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28))),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: SafeArea(
        bottom: false,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const LogoBox(size: 34),
            const SizedBox(width: 6),
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  style: TextButton.styleFrom(foregroundColor: fg, minimumSize: const Size(48, 44), padding: const EdgeInsets.symmetric(horizontal: 6)),
                  onPressed: widget.preview && mine == null
                      ? _back
                      : _c.stations.isEmpty
                          ? () => widget.state.forgetRider()
                          : _changeStop,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(
                          mine != null
                              ? 'محطتي: ${mine.name}'
                              : widget.preview
                                  ? 'رجوع لشاشة السواق'
                                  : _c.stations.isEmpty
                                      ? 'غيّر كود السواق'
                                      : 'اختار محطتك',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: ts(16, weight: FontWeight.w800, color: fg)),
                    ),
                    if (_c.stations.isNotEmpty) Icon(Icons.arrow_drop_down_rounded, color: fg),
                  ]),
                ),
              ),
            ),
            Pill(
              _c.busy ? 'عم نحدّث' : 'حدّث',
              icon: Icons.refresh_rounded,
              background: dark ? C.white.withValues(alpha: .16) : C.ink.withValues(alpha: .09),
              foreground: fg,
              size: 15,
              height: 38,
              onTap: _c.busy ? () {} : _c.refresh,
            ),
          ]),
          const SizedBox(height: 2),
          Opacity(opacity: .82, child: NowLine(size: 14, color: fg, period: false, weight: FontWeight.w700)),
          const SizedBox(height: 6),
          AnimatedSwitcher(
            duration: anim(context, 350),
            child: KeyedSubtree(key: ValueKey('${v.phase}-${v.old}-${v.here}-${v.passed}'), child: _headline(v)),
          ),
        ]),
      ),
    );
  }

  Widget _headline(_View v) {
    final fg = v.onHero;
    final dark = fg == C.white;
    // بالرجعة الموظف على الباص أو بالشغل: السؤال متى بينزل بمحطته.
    final back = _c.dir == TripDir.back;
    final arrives = back ? 'بتوصل محطتك بعد' : 'بيوصلك بعد';
    Widget over(String s) => Text(s, textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w700, color: fg));
    Widget big(String s, [double size = 44]) => FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(s, style: ts(size, weight: FontWeight.w800, color: fg, height: 1.35)),
        );
    Widget number(Duration left) {
      final mins = (left.inSeconds / 60).ceil();
      if (mins <= 2) return big(minutesText(left), 52);
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: AnimatedSwitcher(
          duration: anim(context, 400),
          transitionBuilder: (child, a) => FadeTransition(
              opacity: a, child: SlideTransition(position: Tween(begin: const Offset(0, .25), end: Offset.zero).animate(a), child: child)),
          child: Row(
            key: ValueKey(mins),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text('$mins', style: ts(96, weight: FontWeight.w800, color: fg, height: 1.05)),
              const SizedBox(width: 10),
              Text(mins <= 10 ? 'دقايق' : 'دقيقة', style: ts(30, weight: FontWeight.w800, color: fg)),
            ],
          ),
        ),
      );
    }

    Widget strip({required Color fill, Color? track, bool stale = false}) => v.progress == null
        ? const SizedBox(height: 4)
        : Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ProgressStrip(v.progress!,
                track: track ?? (dark ? C.white.withValues(alpha: .28) : C.ink.withValues(alpha: .16)), fill: fill, stale: stale),
          );
    Widget label(String s) => Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text(s, textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w800, color: fg)),
        );
    Widget live(String s, {Color? dot, bool pulse = true}) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: LiveLine(s, color: fg, iconColor: dot, pulse: pulse),
        );

    final stations = _c.stations;
    final dot = dark ? const Color(0xFF4ADE9B) : C.green;
    final children = <Widget>[];
    switch (v.phase) {
      case RiderPhase.loading:
        children.addAll([
          const SizedBox(height: 10),
          big('عم نجيب مكان الباص', 30),
          over('على النت الضعيف ممكن تاخد شوي'),
          const SizedBox(height: 22),
          Center(child: Skeleton(width: 140, color: fg.withValues(alpha: .3))),
          const SizedBox(height: 28),
          Skeleton(height: 8, color: fg.withValues(alpha: .3)),
          const SizedBox(height: 18),
        ]);
      case RiderPhase.waiting:
        children.addAll([
          over(back ? 'باص الرجعة' : 'متى بيوصلك؟'),
          const SizedBox(height: 6),
          big(_c.unsure ? 'ما قدرنا نتأكد' : 'الباص لسا ما طلع', 36),
          const SizedBox(height: 6),
          _c.unsure
              ? const LiveLine('النت ضعيف، يمكن يكون طلع', color: C.amber, icon: Icons.wifi_off_rounded)
              : LiveLine('بنفحص لحالنا', color: C.muted, iconColor: C.green, pulse: true),
        ]);
      case RiderPhase.notStarted:
        final start = _c.startMinute;
        children.addAll([
          over(back ? 'باص الرجعة' : 'متى بيوصلك؟'),
          const SizedBox(height: 6),
          big('الباص ما بدأ لسا', 36),
          const SizedBox(height: 4),
          Text(
              start == null
                  ? 'ما وصلنا إشي من السواق'
                  : 'موعده ${clockMinutes(start).split(' ').first}، وما وصلنا إشي من السواق',
              textAlign: TextAlign.center,
              style: ts(16, weight: FontWeight.w700, color: fg)),
          // مع رقم التواصل في زر تحت.
          if (_c.snapshot?.contactPhone == null) ...[
            const SizedBox(height: 6),
            Text('اتصل بالمسؤول', textAlign: TextAlign.center, style: ts(18, weight: FontWeight.w800, color: C.red)),
          ],
          const SizedBox(height: 8),
        ]);
      case RiderPhase.off:
        final holiday = _c.snapshot?.off == 'holiday';
        children.addAll([
          over('باص اليوم'),
          const SizedBox(height: 6),
          big(holiday ? 'اليوم عطلة' : 'اليوم ما في دوام', 40),
          const SizedBox(height: 10),
          Text('ما في باص اليوم', textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.green)),
          const SizedBox(height: 8),
        ]);
      case RiderPhase.broken:
        final custom = (_c.snapshot!.brokenText ?? kSmsBrokenDefault).replaceFirst('باصك: ', '');
        children.addAll([
          const SizedBox(height: 6),
          big('ما في مواصلات اليوم', 34),
          const SizedBox(height: 4),
          Text(_c.snapshot!.brokenText == null || _c.snapshot!.brokenText == kSmsBrokenDefault ? 'عطل بالباص' : custom,
              textAlign: TextAlign.center, style: ts(20, weight: FontWeight.w800, color: fg)),
          const SizedBox(height: 6),
          Text('السواق بلّغ الساعة ${clock(_c.snapshot!.brokenAt!, period: false)}',
              textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w700, color: fg)),
          const SizedBox(height: 10),
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 10),
              decoration: const ShapeDecoration(color: C.white, shape: StadiumBorder()),
              child: Text('دبّر مواصلة هلأ', style: ts(16, weight: FontWeight.w800, color: C.red)),
            ),
          ),
          const SizedBox(height: 8),
        ]);
      case RiderPhase.finished:
        children.addAll([
          over('رحلة اليوم'),
          const SizedBox(height: 6),
          big('خلصت الرحلة', 40),
          const SizedBox(height: 10),
          Text('يعطيك العافية', textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.green)),
          const SizedBox(height: 8),
        ]);
      case RiderPhase.live || RiderPhase.stale:
        final bus = v.bus!;
        final last = bus.lastReached;
        final m = _c.myIndex;
        final updated = v.trip!.positionAt ?? v.trip!.startedAt;
        final where = last < 0 ? 'لسا ما وصل ${stations.firstOrNull?.name ?? ''}' : 'بعد ${stations[last].name}';
        if (v.old) {
          final why = _c.offline
              ? 'ما في نت على موبايلك'
              : v.gpsOff
                  ? 'الـGPS مطفي عند السواق'
                  : 'ما وصل تحديث من ${ago(_c.age!).replaceFirst('قبل ', '')}';
          if (v.eta != null && v.left! > const Duration(seconds: 90)) {
            children.addAll([over('تقدير: $arrives حوالي'), number(v.left!)]);
          } else if (v.eta != null) {
            children.addAll([over('تقدير'), const SizedBox(height: 8), big('على الأغلب قرّب من محطتك', 30)]);
          } else {
            children.addAll([over('آخر مكان للباص'), const SizedBox(height: 8), big(where, 34)]);
          }
          children.addAll([
            const SizedBox(height: 6),
            LiveLine(why, color: C.amber, icon: Icons.wifi_off_rounded),
            strip(fill: const Color(0xFFB98A1E), stale: true),
            label(_c.offline
                ? 'هاي آخر معلومة، وصلت ${ago(_c.age!)}'
                : v.eta == null && m > last
                    ? 'ما بقدر أقدّر هلأ متى بيوصلك'
                    : 'آخر مكان: $where، ${clock(updated, period: false)}'),
          ]);
        } else if (m < 0) {
          children.addAll([
            over('الباص بالطريق'),
            const SizedBox(height: 6),
            big(last < 0 ? 'لسا ما وصل ${stations.firstOrNull?.name ?? ''}' : 'قطع ${stations[last].name}', 34),
            live('مباشر، ${ago(_c.age!)}', dot: dot),
          ]);
        } else if (v.here) {
          children.addAll([
            over('الباص'),
            const SizedBox(height: 8),
            big('عند محطتك', 46),
            const SizedBox(height: 14),
            live('مباشر، ${ago(_c.age!)}', dot: fg),
            strip(fill: C.must),
            label(back ? 'هون بتنزل' : 'اركب هلأ'),
          ]);
        } else if (v.passed) {
          final at = v.trip!.reached[v.mine!.id];
          final next = last + 1 < stations.length ? stations[last + 1].name : null;
          children.addAll([
            over(back ? 'الباص وصل محطتك' : 'الباص مرّ من محطتك'),
            if (at != null) big(clock(at, period: false), 60),
            live('مباشر، ${ago(_c.age!)}', dot: dot),
            strip(fill: const Color(0xFF8B91A1)),
            label(next == null ? 'وصل آخر الخط' : 'كمّل على $next'),
          ]);
        } else if (v.eta == null) {
          children.addAll([
            over('متى بيوصلك؟'),
            const SizedBox(height: 8),
            big('مش قادرين نحسب هلأ', 30),
            live('مباشر، ${ago(_c.age!)}', dot: dot),
            strip(fill: C.must),
          ]);
        } else {
          final left = v.left!;
          final away = m - last;
          if (left <= Duration.zero) {
            children.addAll([over('الباص'), const SizedBox(height: 8), big('المفروض يوصلك هلأ', 34)]);
          } else if (left <= const Duration(seconds: 90)) {
            children.addAll([over(arrives), const SizedBox(height: 8), big('دقيقة أو أقل', 44)]);
          } else {
            children.addAll([over('$arrives حوالي'), number(left)]);
          }
          children.addAll([
            live('مباشر، ${ago(_c.age!)}', dot: dot),
            strip(fill: dark ? C.must : C.ink),
            label(away <= 1
                ? 'محطتك الجاية'
                : 'باقيله ${stationsCount(away)}، حوالي ${clock(v.eta!.arrival, period: false)}'),
          ]);
        }
    }
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children);
  }

  // ---------- شو تعمل هلأ ----------

  Widget? _tip(_View v) {
    final mine = v.mine;
    final stations = _c.stations;
    final late = v.late != null && v.late! >= kLateMinutes ? lateShort(v.late!) : null;
    final scheduled = mine?.arrive ?? mine?.depart;
    final walk = _c.walk;
    final now = DateTime.now();
    String at(int minutes) => clockMinutes(minutes).split(' ').first;
    if (_c.dir == TripDir.back) return _backTip(v, at);
    switch (v.phase) {
      case RiderPhase.loading || RiderPhase.broken || RiderPhase.notStarted || RiderPhase.off:
        return null;
      case RiderPhase.waiting:
        if (scheduled == null || v.mine == null) return null;
        final today = DateTime(now.year, now.month, now.day, scheduled ~/ 60, scheduled % 60);
        final clockNow = _c.serverTime!.toLocal();
        // ما بنقول «اطلع من البيت» لموعد فات.
        if (clockNow.hour * 60 + clockNow.minute > scheduled) {
          return _Tip(
            'موعده المعتاد ${at(scheduled)}، وفات',
            _c.unsure ? 'ما قدرنا نتأكد وين هو' : 'لسا ما طلع',
            tone: _Tone.bad,
            icon: Icons.warning_amber_rounded,
          );
        }
        if (walk != null && leaveAt(today, walk).isBefore(clockNow)) {
          return _Tip('اطلع من البيت هلأ', 'الباص عادة على محطتك ${at(scheduled)}', tag: 'المعتاد', tone: _Tone.ok);
        }
        return _Tip(
          walk == null ? 'الباص عادة على محطتك ${at(scheduled)}' : 'اطلع من البيت ${clock(leaveAt(today, walk), period: false)}',
          walk == null ? 'اختار قديش مشيك، وبنقلك متى تطلع' : 'الباص عادة على محطتك ${at(scheduled)}',
          tag: 'المعتاد',
          tone: _Tone.ok,
          onTap: walk == null ? _changeStop : null,
        );
      case RiderPhase.finished:
        if (scheduled == null) return null;
        return _Tip(
          'بكرا عادة ${at(scheduled)} على محطتك',
          _c.alert == RiderAlert.leave ? 'وبنذكرك متى تطلع من البيت' : 'تابع هون أول ما يطلع',
          tone: _Tone.ok,
        );
      case RiderPhase.live || RiderPhase.stale:
        if (mine == null) return null;
        final last = v.bus!.lastReached;
        final m = _c.myIndex;
        if (v.old) {
          if (m <= last) return null;
          if (v.eta != null) {
            return _Tip(
              'اطلع هلأ على الاحتياط',
              _c.offline
                  ? 'ما بنعرف مكانه الجديد'
                  : v.gpsOff
                      ? 'رح يتحدث لما يشغّل الـGPS'
                      : 'التقدير من آخر موقع',
              tag: 'تقدير',
              icon: Icons.warning_amber_rounded,
            );
          }
          final missed = scheduled != null && now.hour * 60 + now.minute > scheduled;
          return _Tip(
            'دبّر مواصلة على الاحتياط',
            missed ? 'موعده المعتاد ${at(scheduled)}، وفات' : 'ما وصلنا خبر جديد عنه',
            tone: _Tone.bad,
            icon: Icons.warning_amber_rounded,
          );
        }
        if (v.here) {
          final end = stations.length - 1;
          final arrive = m < end ? estimateArrival(stations: stations, typical: _c.typical, trip: v.trip!, target: end) : null;
          return _Tip(
            'اركب هلأ',
            arrive == null ? 'الباص بمحطتك' : 'بتوصل ${stations[end].name} حوالي ${clock(arrive.arrival, period: false)}',
            tag: late,
            icon: Icons.place_outlined,
          );
        }
        if (v.passed) {
          final n = last + 1;
          if (n >= stations.length) return null;
          final next = estimateArrival(stations: stations, typical: _c.typical, trip: v.trip!, target: n);
          return _Tip(
            next == null ? 'محطة ${stations[n].name} بعد محطتك' : '${stations[n].name} حوالي ${clock(next.arrival, period: false)}',
            'إذا ما بتلحقها، دبّر مواصلة',
            icon: Icons.place_outlined,
          );
        }
        if (v.eta == null) return null;
        final left = v.left!;
        final passedName = last < 0 ? null : stations[last].name;
        if (left <= const Duration(seconds: 90)) {
          return _Tip('اوقف على المحطة هلأ', passedName == null ? 'الباص قرّب' : 'الباص قطع $passedName',
              tag: late, icon: Icons.place_outlined);
        }
        if (walk == null) {
          return _Tip('قديش مشيك للمحطة؟', 'اختاره، وبنقلك متى تطلع من البيت', tag: late, onTap: _changeStop, tone: _Tone.ok);
        }
        final leave = leaveAt(v.eta!.arrival, walk);
        final until = leave.difference(_c.serverTime!);
        return _Tip(
          until <= const Duration(seconds: 45) ? 'اطلع من البيت هلأ' : 'اطلع من البيت ${clock(leave, period: false)}',
          until <= const Duration(seconds: 45)
              ? 'مشيك ${minutesText(Duration(minutes: walk))}'
              : 'بعد ${minutesText(until)}، ومشيك ${minutesText(Duration(minutes: walk))}',
          tag: late ?? (v.late != null ? 'بوقته' : null),
          tone: late != null ? _Tone.late : _Tone.ok,
        );
    }
  }

  /// الرجعة: الباص بيطلع من الشغل، والموظف بده يعرف متى بينزل بمحطته.
  Widget? _backTip(_View v, String Function(int) at) {
    final stations = _c.stations;
    if (stations.isEmpty || v.phase == RiderPhase.loading || v.phase == RiderPhase.broken) return null;
    if (v.phase == RiderPhase.notStarted || v.phase == RiderPhase.off) return null;
    final leave = stations.first.depart ?? stations.first.arrive;
    final mine = v.mine?.arrive ?? v.mine?.depart;
    switch (v.phase) {
      case RiderPhase.waiting:
        if (leave == null) return null;
        return _Tip(
          'باص الرجعة بيطلع ${at(leave)} من ${stations.first.name}',
          mine == null ? 'اختار محطتك لتعرف متى بتوصلها' : 'بتوصل محطتك عادة ${at(mine)}',
          tag: 'المعتاد',
          tone: _Tone.ok,
          onTap: v.mine == null ? _changeStop : null,
        );
      case RiderPhase.finished:
        return mine == null ? null : _Tip('بكرا بتوصل محطتك عادة ${at(mine)}', 'بالرجعة من الشغل', tone: _Tone.ok);
      default:
        if (v.eta == null || v.passed) return null;
        return _Tip('بتوصل محطتك حوالي ${clock(v.eta!.arrival, period: false)}', 'رحلة الرجعة من الشغل',
            tone: _Tone.ok, icon: Icons.place_outlined);
    }
  }

  // ---------- المحطات ----------

  List<Widget> _below(_View v) {
    final stations = _c.stations;
    final tip = _tip(v);
    final children = <Widget>[];
    if (tip != null) children.addAll([tip, const SizedBox(height: 12)]);
    if (v.phase == RiderPhase.broken || v.phase == RiderPhase.notStarted) {
      final contact = _c.snapshot?.contactPhone;
      if (contact != null) {
        children.addAll([
          Btn('اتصل بالمسؤول', icon: Icons.call_rounded, onTap: () async {
            if (!await dialPhone(contact) && mounted) toast(context, contact);
          }),
          const SizedBox(height: 12),
        ]);
      }
      if (stations.isNotEmpty) {
        children.add(Btn('كل المحطات وأوقاتها', kind: Kind.ghost, onTap: _showStations));
      }
    } else if (v.phase == RiderPhase.loading && stations.isEmpty) {
      children.add(Panel(
        child: Column(children: [
          for (var i = 0; i < 5; i++)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Row(children: [Skeleton(width: 18, height: 18), SizedBox(width: 14), Skeleton(width: 140), Spacer(), Skeleton(width: 48)]),
            ),
        ]),
      ));
    } else if (stations.isNotEmpty) {
      final line = _c.snapshot?.lineName ?? widget.link.lineName;
      children.addAll([
        RoadList.header('محطات $line${_c.dir == TripDir.back ? '، رجعة' : ''}'),
        const SizedBox(height: 6),
        Panel(padding: const EdgeInsets.symmetric(vertical: 6), child: _road(v)),
      ]);
      if (v.phase == RiderPhase.waiting) {
        children.addAll([
          const SizedBox(height: 12),
          Text('أول ما يطلع، بيبين هون بعد قديش بيوصلك',
              textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w700, color: C.muted)),
        ]);
      } else if (v.phase == RiderPhase.live && _c.myIndex < 0) {
        children.addAll([
          const SizedBox(height: 12),
          Text('اختار محطتك لتعرف متى بيوصلك', textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.ink)),
        ]);
      }
    }
    if (!widget.preview && _c.stations.isNotEmpty && v.phase != RiderPhase.loading) {
      final next = _c.busAlarm.next(DateTime.now());
      children.add(Center(
        child: LinkText(next == null ? 'شغّل منبّه يذكرك بالباص' : 'المنبّه الجاي: ${dayName(next)}، ${clock(next)}',
            color: C.navy, onTap: () => showBusAlarmSheet(context, _c)),
      ));
    }
    if (widget.preview) children.add(Center(child: LinkText('رجوع لشاشة السواق', onTap: _back)));
    return children;
  }

  RoadList _road(_View v) {
    final stations = _c.stations;
    final trip = switch (v.phase) {
      RiderPhase.waiting || RiderPhase.broken || RiderPhase.notStarted || RiderPhase.off => null,
      _ => v.trip,
    };
    final bus = trip == null ? null : v.bus;
    final last = bus?.lastReached ?? -1;
    TimeCell? clockCell(DateTime? t) => t == null ? null : TimeCell(clock(t, period: false));
    TimeCell? planned(int? minutes) => minutes == null ? null : TimeCell(clockMinutes(minutes).split(' ').first, planned: true);
    final rows = <RoadStop>[];
    for (var i = 0; i < stations.length; i++) {
      final s = stations[i];
      final lastRow = i == stations.length - 1;
      TimeCell? arrive, depart;
      if (trip == null) {
        arrive = planned(s.arrive);
        depart = lastRow ? null : planned(s.depart);
      } else if (i <= last) {
        arrive = clockCell(trip.reached[s.id]);
        depart = lastRow ? null : clockCell(trip.left[s.id]);
      } else if (v.phase != RiderPhase.finished && _c.age! <= kNoEstimateAfter) {
        final eta = estimateArrival(stations: stations, typical: _c.typical, trip: trip, target: i);
        if (eta != null) {
          arrive = TimeCell(clock(eta.arrival, period: false), estimate: true);
          if (!lastRow) {
            // وقفة المحطة حسب الجدول، أو دقيقة.
            final wait = s.arrive != null && s.depart != null && s.depart! > s.arrive! ? s.depart! - s.arrive! : 1;
            depart = TimeCell(clock(eta.arrival.add(Duration(minutes: wait)), period: false), estimate: true);
          }
        }
      }
      rows.add(RoadStop(
        s.name,
        note: i == _c.myIndex
            ? 'محطتك'
            : (_c.dir == TripDir.go ? lastRow : i == 0) && stations.length > 1 && !s.name.contains('العمل')
                ? 'مقر العمل'
                : null,
        mine: i == _c.myIndex,
        done: i <= last,
        arrive: arrive,
        depart: depart,
        onTap: null,
      ));
    }
    double? at;
    if (bus != null && v.phase != RiderPhase.finished) {
      at = last < 0 ? 0 : bus.lastReached + (bus.atStation ? 0 : bus.fraction);
    }
    return RoadList(stops: rows, bus: at, stale: v.old, columns: true);
  }

  void _showStations() => showAppSheet<void>(
        context,
        title: _c.snapshot?.lineName ?? widget.link.lineName,
        builder: (context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          RoadList.header('المحطة'),
          const SizedBox(height: 6),
          _road(_view()),
          const SizedBox(height: 12),
          Btn('إغلاق', kind: Kind.soft, height: 48, onTap: () => Navigator.pop(context)),
        ]),
      );

  // ---------- الأزرار تحت ----------

  Widget _actions(_View v) {
    final stale = v.old || v.phase == RiderPhase.stale || (_c.offline && v.phase != RiderPhase.loading);
    final String label;
    final IconData icon;
    final VoidCallback? tap;
    if (v.phase == RiderPhase.broken) {
      (label, icon, tap) = ('حدّث', Icons.refresh_rounded, _c.busy ? null : _c.refresh);
    } else if (stale) {
      (label, icon, tap) = (_c.busy ? 'عم نحدّث...' : 'حاول مرة ثانية', Icons.refresh_rounded, _c.busy ? null : _c.refresh);
    } else if (_c.stations.isNotEmpty && _c.myIndex < 0) {
      (label, icon, tap) = ('اختار محطتك', Icons.place_outlined, _changeStop);
    } else if (widget.preview || _c.stations.isEmpty) {
      (label, icon, tap) = (_c.busy ? 'عم نحدّث...' : 'حدّث', Icons.refresh_rounded, _c.busy ? null : _c.refresh);
    } else {
      (label, icon, tap) = ('نبّهني لما يقرّب', Icons.notifications_none_rounded, () => showAlertsSheet(context, _c));
    }
    return Container(
      decoration: const BoxDecoration(color: C.white, border: Border(top: BorderSide(color: C.line))),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Btn(label, icon: icon, onTap: tap),
          const SizedBox(height: 6),
          Text(_c.offline ? 'النت ضعيف. بتحدّث لحالي أول ما يرجع' : 'بيشتغل حتى لو نتك ضعيف',
              textAlign: TextAlign.center, style: ts(14, color: C.muted)),
          // اختار إشعار، بس موبايله رح يكتمه: منحكيله.
          if (!widget.preview && _c.alert != null && _c.pushToken != null) const SoundCheck(driver: false, warnOnly: true),
        ]),
      ),
    );
  }
}

class _View {
  const _View({
    required this.phase,
    required this.trip,
    required this.bus,
    required this.mine,
    required this.eta,
    required this.left,
    required this.late,
    required this.old,
    required this.gpsOff,
    required this.here,
    required this.passed,
    required this.color,
    required this.onHero,
    required this.progress,
  });

  final RiderPhase phase;
  final TripInfo? trip;
  final BusView? bus;
  final Station? mine;
  final Eta? eta;
  final Duration? left;
  final int? late;

  /// المكان اللي معنا مش مباشر.
  final bool old;
  final bool gpsOff;
  final bool here;
  final bool passed;
  final Color color;
  final Color onHero;
  final double? progress;
}

enum _Tone { ok, late, bad }

/// بطاقة «شو تعمل هلأ».
class _Tip extends StatelessWidget {
  const _Tip(this.title, this.detail, {this.tag, this.tone = _Tone.late, this.icon = Icons.schedule_rounded, this.onTap});

  final String title;
  final String detail;
  final String? tag;
  final _Tone tone;
  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (color, soft) = switch (tone) {
      _Tone.ok => (C.green, C.greenSoft),
      _Tone.late => (C.amber, C.mustSoft),
      _Tone.bad => (C.red, C.redSoft),
    };
    return Press(
      onTap: onTap,
      radius: 16,
      color: C.white,
      side: BorderSide(color: color, width: 2),
      child: Padding(
        padding: const EdgeInsets.all(11),
        child: Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, size: 22, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: ts(16, weight: FontWeight.w800, color: C.ink)),
              Text(detail, style: ts(14, color: C.muted)),
            ]),
          ),
          if (tag != null) ...[
            const SizedBox(width: 8),
            Pill(tag!, background: soft, foreground: color, size: 13),
          ],
        ]),
      ),
    );
  }
}
