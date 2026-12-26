import 'package:flutter/material.dart';

import '../app_state.dart';
import '../art/art.dart';
import '../art/scenes.dart';
import '../config.dart';
import '../core/arabic.dart';
import '../core/eta.dart';
import '../core/sms_text.dart';
import '../models.dart';
import '../push.dart';
import '../rider_controller.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/kit.dart';
import '../widgets/now_line.dart';
import '../widgets/route_timeline.dart';
import 'pick_stop.dart';
import 'sms_sheet.dart';

/// شاشة الموظف: الطريق هو الخط، والباص عليه، وفوقه «بعد قديش بيوصلك».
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
      pushToken: kPushConfigured && !widget.preview ? firebasePushToken : null);
  bool _skippedPick = false;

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

  void _back() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          if (!_skippedPick && _c.stations.isNotEmpty && _c.myIndex < 0) {
            return PickStopView(
              stations: _c.stations,
              selected: _c.myStation,
              onPick: (id) => _c.myStation = id,
              onSkip: () => setState(() => _skippedPick = true),
              onBack: widget.preview ? _back : null,
              onChangeCode: widget.preview ? null : widget.state.forgetRider,
            );
          }
          return Scaffold(backgroundColor: C.white, body: _body(context));
        },
      );

  Future<void> _changeStop() async {
    final navigator = Navigator.of(context);
    await navigator.push(MaterialPageRoute<void>(
      builder: (context) => PickStopView(
        stations: _c.stations,
        selected: _c.myStation,
        onPick: (id) {
          _c.myStation = id;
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
    ));
  }

  Widget _body(BuildContext context) {
    final phase = _c.phase;
    final trip = _c.trip;
    final active = trip != null &&
        phase != RiderPhase.waiting &&
        phase != RiderPhase.loading &&
        phase != RiderPhase.broken;
    final bus = active ? describeBus(_c.stations, trip) : null;
    final eta = _eta(phase, trip, bus);
    final stale = phase == RiderPhase.stale;
    return Column(children: [
      Expanded(child: _art(phase, trip, bus, eta)),
      ArtSheet(
        behind: stale ? const Color(0xFFA9B5AA) : C.olive,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .42),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
              const NowLine(size: 13, color: C.muted),
              const SizedBox(height: 4),
              _sheet(phase, trip, bus, eta),
            ]),
          ),
        ),
      ),
    ]);
  }

  /// التقدير لمحطتي، إذا المعلومة لسا بتسمح.
  Eta? _eta(RiderPhase phase, TripInfo? trip, BusView? bus) {
    final m = _c.myIndex;
    if (trip == null || bus == null || phase == RiderPhase.finished || m < 0 || m <= bus.lastReached) return null;
    if (_c.age! > kNoEstimateAfter) return null;
    return estimateArrival(stations: _c.stations, typical: _c.typical, trip: trip, target: m);
  }

  Widget _art(RiderPhase phase, TripInfo? trip, BusView? bus, Eta? eta) => LayoutBuilder(
        builder: (context, box) {
          final scale = box.maxWidth / 390;
          final height = box.maxHeight / scale;
          final horizon = height < 560 ? 262.0 : 298.0;
          final stations = _c.stations;
          final n = stations.length;
          final mine = _c.myIndex;
          final stale = phase == RiderPhase.stale;
          final last = bus?.lastReached ?? -1;
          double? busAt;
          if (bus != null) {
            busAt = last < 0
                ? .055
                : bus.atStation || last >= n - 1
                    ? stopFraction(last, n)
                    : stopFraction(last, n) + (stopFraction(last + 1, n) - stopFraction(last, n)) * bus.fraction;
          } else if (phase == RiderPhase.waiting || phase == RiderPhase.broken) {
            busAt = stopFraction(0, n);
          }
          final scene = RouteScene(
            height: height,
            horizon: horizon,
            stations: n,
            lastReached: last,
            mine: mine,
            busAt: busAt,
            ghost: stale || phase == RiderPhase.broken,
            foggy: stale,
            colors: stale
                ? kFoggy
                : phase == RiderPhase.waiting || phase == RiderPhase.loading || phase == RiderPhase.broken
                    ? kDawn
                    : eta != null && eta.arrival.difference(_c.serverTime!) <= const Duration(minutes: 4)
                        ? kSoon
                        : kMorning,
            sunX: stale ? null : 316,
          );
          final labeled = <int>{
            if (n <= 5) ...List.generate(n, (i) => i) else ...[0, n - 1, if (last + 1 < n) last + 1],
            if (mine >= 0) mine,
          };
          final top = MediaQuery.paddingOf(context).top;
          return ClipRect(
            child: Stack(children: [
              ArtView(scene.svg()),
              for (final i in labeled)
                if (i < n)
                  () {
                    final at = scene.road.at(stopFraction(i, n));
                    final me = i == mine;
                    // الباص فوق المحطة: اسمها بينكتب تحتها.
                    final covered = busAt != null && (busAt - stopFraction(i, n)).abs() < .07;
                    return placed(
                      at.x,
                      me || covered ? at.y + 7 : at.y - 30,
                      scale,
                      IgnorePointer(
                        child: Tag(me ? 'محطتك' : stations[i].name,
                            size: 12, background: me ? C.coral : C.white, foreground: me ? C.white : C.navy),
                      ),
                      maxWidth: 96,
                    );
                  }(),
              Positioned(left: 0, right: 0, top: top + 46, child: _headline(phase, trip, bus, eta)),
              if (mine >= 0)
                Positioned(
                  left: 14,
                  top: top + 10,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * .62),
                    child: Tag('محطتي: ${stations[mine].name}', onTap: _changeStop),
                  ),
                )
              else if (widget.preview)
                Positioned(left: 14, top: top + 10, child: Tag('رجوع لشاشة السواق', onTap: _back)),
              Positioned(right: 14, top: top + 6, child: const LogoBadge()),
            ]),
          );
        },
      );

  Widget _headline(RiderPhase phase, TripInfo? trip, BusView? bus, Eta? eta) {
    Widget small(String s) => Text(s, textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.navy));
    Widget big(String s, [double size = 34]) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(s, style: ts(size, weight: FontWeight.w800, color: C.navy, height: 1.3)),
          ),
        );
    Widget chip(String s, {bool urgent = false, VoidCallback? onTap}) => Padding(
          padding: const EdgeInsets.only(top: 6, left: 24, right: 24),
          child: Tag(s, size: 14, background: urgent ? C.coral : C.white, foreground: urgent ? C.white : C.navy, onTap: onTap),
        );

    final m = _c.myIndex;
    final gps = trip != null && trip.gpsOff && phase != RiderPhase.finished && phase != RiderPhase.broken;
    final children = <Widget>[];
    switch (phase) {
      case RiderPhase.loading:
        children.addAll([big('عم نجيب مكان الباص', 28)]);
      case RiderPhase.waiting:
        children.addAll([
          small('متى بيوصلك؟'),
          big(_c.unsure ? 'ما قدرنا نتأكد' : 'الباص لسا ما طلع'),
          chip(_c.unsure ? 'النت ضعيف، يمكن يكون طلع' : 'لسا ما وصلنا خبر إنه طلع', urgent: _c.unsure),
        ]);
      case RiderPhase.finished:
        children.addAll([small('رحلة اليوم'), big('خلصت الرحلة')]);
      case RiderPhase.broken:
        children.addAll([small('اليوم'), big('ما في مواصلات'), chip('الباص خربان', urgent: true)]);
      case RiderPhase.stale:
        final last = bus!.lastReached;
        children.addAll([
          small('آخر مكان للباص'),
          big(last < 0 ? 'لسا ما وصل ${_c.stations.firstOrNull?.name ?? ''}' : 'بعد ${_c.stations[last].name}'),
          Text('الساعة ${clock(trip!.positionAt ?? trip.startedAt)}', style: ts(13, weight: FontWeight.w700, color: C.muted)),
          chip('ما وصلنا خبر جديد من ${_since(_c.age!)}', urgent: true),
        ]);
      case RiderPhase.live:
        if (m < 0) {
          children.addAll([small('الباص بالطريق'), big(bus!.passed, 28), chip('اختار محطتك لتعرف متى بيوصلك', urgent: true, onTap: _changeStop)]);
        } else if (m <= bus!.lastReached) {
          final here = m == bus.lastReached && bus.atStation;
          final at = trip!.reached[_c.stations[m].id];
          children.addAll([
            small(here ? 'الباص' : 'الباص مرّ'),
            big(here ? 'عند محطتك هلأ' : 'من محطتك'),
            if (here) chip('اركب هلأ', urgent: true) else if (at != null) chip('وصلها الساعة ${clock(at)}'),
          ]);
        } else if (eta == null) {
          children.addAll([small('متى بيوصلك؟'), big('مش قادرين نحسب هلأ', 30)]);
        } else {
          final left = eta.arrival.difference(_c.serverTime!);
          if (left <= Duration.zero) {
            children.addAll([small('الباص'), big('المفروض يوصلك هلأ'), chip('اطلع على المحطة هلأ', urgent: true)]);
          } else if (left <= const Duration(seconds: 90)) {
            children.addAll([small('بيوصلك بعد'), big('دقيقة أو أقل', 42), chip('اطلع على المحطة هلأ', urgent: true)]);
          } else {
            final mins = (left.inSeconds / 60).ceil();
            children.add(small('بيوصلك بعد حوالي'));
            children.add(mins <= 2
                ? big(minutesText(left), 48)
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        children: [
                          Text('$mins', style: ts(84, weight: FontWeight.w800, color: C.navy, height: 1)),
                          const SizedBox(width: 8),
                          Text(mins <= 10 ? 'دقايق' : 'دقيقة', style: ts(28, weight: FontWeight.w800, color: C.navy)),
                        ],
                      ),
                    ),
                  ));
            children.add(chip(
                mins <= 4
                    ? 'اطلع على المحطة هلأ'
                    : mins <= 8
                        ? 'جهّز حالك'
                        : 'لسا معك وقت تخلّص قهوتك',
                urgent: mins <= 4));
          }
        }
    }
    if (gps) children.add(chip('السواق مطفي الـGPS، فالمكان قديم', urgent: true));
    return Column(mainAxisSize: MainAxisSize.min, children: children);
  }

  /// «6 دقايق» أو «ساعتين».
  String _since(Duration d) => ago(d).replaceFirst('قبل ', '');

  Widget _sheet(RiderPhase phase, TripInfo? trip, BusView? bus, Eta? eta) {
    final stale = phase == RiderPhase.stale;
    Text title(String s) => Text(s, textAlign: TextAlign.center, style: ts(18, weight: FontWeight.w800, color: C.navy));
    Text note(String s, [Color color = C.muted]) =>
        Text(s, textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: color));

    final children = <Widget>[
      if (_c.offline) ...[note('ما في نت على موبايلك. هاي آخر معلومة وصلتك.', C.coralDark), const SizedBox(height: 6)],
    ];
    if (phase == RiderPhase.loading) {
      children.addAll([title('عم نحمّل'), note('إذا النت ضعيف ممكن تاخد شوي')]);
    } else if (phase == RiderPhase.broken) {
      children.addAll([
        // اسم التطبيق ببداية نص الرسالة ما إله لزوم جوا التطبيق.
        title((_c.snapshot!.brokenText ?? kSmsBrokenDefault).replaceFirst('باصك: ', '')),
        const SizedBox(height: 4),
        note('السواق بلّغ الساعة ${clock(_c.snapshot!.brokenAt!)}. دبّر مواصلة تانية.'),
      ]);
    } else if (phase == RiderPhase.waiting) {
      final sent = _c.snapshot;
      final mine = _c.myIndex >= 0 ? _c.stations[_c.myIndex] : null;
      final arrive = mine?.arrive ?? mine?.depart;
      children.addAll([
        title(arrive == null
            ? 'أول ما يطلع الباص، بتشوف هون قديش بدو ليوصلك'
            : 'موعد الباص بمحطتك ${clockMinutes(arrive)}'),
        const SizedBox(height: 4),
        if (sent != null && !_c.offline) const StatusLine('لسا ما بدأت الرحلة، ومنتأكد كل شوي لحالنا'),
      ]);
    } else if (stale) {
      if (eta != null) {
        final left = eta.arrival.difference(_c.serverTime!);
        children.add(title(left > const Duration(seconds: 90)
            ? 'تقدير: بيوصلك بعد حوالي ${minutesText(left)}'
            : 'تقدير: على الأغلب قرّب من محطتك'));
      } else if (_c.myIndex >= 0 && _c.myIndex > bus!.lastReached) {
        children.add(title('مش قادرين نحسب هلأ متى بيوصلك'));
      } else {
        children.add(title('ممكن يكون الباص صار أبعد من هيك'));
      }
      children.addAll([const SizedBox(height: 4), note('النت ضعيف. أول ما يتحسّن بنحدّث لحالنا')]);
    } else {
      children.add(title(phase == RiderPhase.finished ? 'خلصت الرحلة' : bus!.title));
      children.add(const SizedBox(height: 4));
      if (phase == RiderPhase.live) {
        // إذا الـGPS مطفي عند السواق، المكان مش مباشر.
        final gpsOff = trip?.gpsOff ?? false;
        children.add(StatusLine('${gpsOff ? '' : 'مباشر، '}آخر تحديث ${ago(_c.age!)}'));
        children.add(note(eta == null
            ? 'بيشتغل حتى لو نتك ضعيف'
            : eta.rough
                ? 'تقريباً الساعة ${clock(eta.arrival)}'
                : 'حسب الرحلات اللي قبل، تقريباً الساعة ${clock(eta.arrival)}'));
      }
    }
    children.addAll([
      const SizedBox(height: 10),
      BigButton(
        _c.busy ? 'عم نحدّث...' : stale || _c.offline ? 'جرّب كمان مرة' : 'حدّث',
        color: C.navy,
        textColor: C.white,
        height: 50,
        onTap: _c.busy ? null : _c.refresh,
      ),
      if (_c.smsRemoved) note('السواق شال رقمك من الرسائل. إذا بدك، سجّله من جديد.', C.coralDark),
      Wrap(alignment: WrapAlignment.center, children: [
        if (_c.stations.isNotEmpty) TextLink('كل المحطات وأوقاتها', onTap: _showTimeline, color: C.navy),
        if (_c.stations.isNotEmpty && _c.myIndex >= 0 && !widget.preview)
          TextLink(
              _c.smsPhone == null
                  ? 'ابعتولي رسالة لما يطلع'
                  : _c.smsOffAtDriver
                      ? 'رسائل SMS: مطفية عند السواق'
                      : 'رسائل SMS: شغّالة',
              onTap: () => showSmsSheet(context, _c),
              color: _c.smsPhone != null && _c.smsOffAtDriver ? C.coralDark : C.navy),
        if (_c.stations.isNotEmpty && _c.myIndex < 0) TextLink('اختار محطتك', onTap: _changeStop, color: C.navy),
        if (widget.preview)
          TextLink('رجوع لشاشة السواق', onTap: _back)
        else if (_c.stations.isEmpty)
          TextLink('غيّر كود السواق', onTap: widget.state.forgetRider),
      ]),
    ]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children);
  }

  void _showTimeline() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: C.white,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .75),
          child: ListenableBuilder(
            listenable: _c,
            builder: (context, _) {
              final trip = _c.phase == RiderPhase.waiting ? null : _c.trip;
              final bus = trip == null ? null : describeBus(_c.stations, trip);
              return ListView(shrinkWrap: true, padding: const EdgeInsets.all(20), children: [
                Text(_c.snapshot?.lineName ?? widget.link.lineName, style: ts(19, weight: FontWeight.w800, color: C.navy)),
                if (bus != null) Text(bus.passed, style: ts(13, color: C.muted)),
                const SizedBox(height: 12),
                RouteTimeline(
                  stations: _c.stations,
                  lastReached: bus?.lastReached ?? -1,
                  timeAt: (i) => trip?.reached[_c.stations[i].id],
                  busAfter: bus == null || _c.phase == RiderPhase.finished || bus.lastReached < 0 || bus.atStation
                      ? null
                      : bus.lastReached,
                  stale: _c.phase == RiderPhase.stale,
                  note: (i) => i == _c.myIndex ? 'محطتك' : null,
                  eta: trip == null || bus == null || _c.phase != RiderPhase.live
                      ? null
                      : (i) => i <= bus.lastReached
                          ? null
                          : estimateArrival(stations: _c.stations, typical: _c.typical, trip: trip, target: i)?.arrival,
                ),
              ]);
            },
          ),
        ),
      ),
    );
  }
}
