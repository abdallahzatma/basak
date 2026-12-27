import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backend/backend.dart';
import 'config.dart';
import 'core/arabic.dart';
import 'core/geo.dart';
import 'core/direction.dart';
import 'core/shift.dart';
import 'core/smart.dart';
import 'driver/device_guard.dart';
import 'models.dart';
import 'push.dart';

enum RiderPhase { loading, waiting, notStarted, off, live, stale, finished, broken }

/// وين الباص بالنسبة للمحطات.
class BusView {
  const BusView({
    required this.lastReached,
    required this.fraction,
    required this.atStation,
    required this.title,
    required this.passed,
  });

  /// ترتيب آخر محطة وصلها، -1 إذا ولا وحدة.
  final int lastReached;

  /// قديش قطع من الطريق للمحطة الجاية (0 - 1).
  final double fraction;
  final bool atStation;
  final String title;
  final String passed;
}

BusView describeBus(List<Station> stations, TripInfo trip) {
  var last = -1;
  for (var i = 0; i < stations.length; i++) {
    if (trip.reached.containsKey(stations[i].id)) last = i;
  }
  var fraction = 0.0;
  var atStation = false;
  if (last >= 0 && trip.lat != null) {
    final a = stations[last];
    final fromLast = distanceMeters(trip.lat!, trip.lng!, a.lat, a.lng);
    atStation = fromLast <= kStationRadiusMeters;
    if (!atStation && last + 1 < stations.length) {
      final b = stations[last + 1];
      final toNext = distanceMeters(trip.lat!, trip.lng!, b.lat, b.lng);
      fraction = (fromLast / (fromLast + toNext)).clamp(0.15, 0.85);
    }
  }
  final String title;
  if (stations.isEmpty) {
    title = 'الباص بالطريق';
  } else if (last < 0) {
    title = 'لسا ما وصل ${stations.first.name}';
  } else if (last == stations.length - 1) {
    title = 'وصل ${stations.last.name}';
  } else if (atStation) {
    title = 'الباص عند ${stations[last].name}';
  } else {
    title = 'الباص بين ${stations[last].name} و ${stations[last + 1].name}';
  }
  return BusView(
    lastReached: last,
    fraction: fraction,
    atStation: atStation,
    title: title,
    passed: 'مرّ على ${stationsCount(last + 1)} من ${stations.length}',
  );
}

/// شاشة الموظف: بيسأل كل 15 ثانية والشاشة مفتوحة، وبيحفظ آخر معلومة.
class RiderController extends ChangeNotifier {
  RiderController(
      {required this.backend,
      required this.prefs,
      required this.link,
      DateTime Function()? now,
      this.pushToken,
      DeviceGuard? guard})
      : _now = now ?? DateTime.now,
        guard = guard ?? AlwaysOnGuard() {
    final cached = prefs.getString(_cacheKey);
    if (cached != null) {
      final j = (jsonDecode(cached) as Map).cast<String, dynamic>();
      _apply(RiderSnapshot.fromJson((j['snapshot'] as Map).cast()), DateTime.parse(j['fetched_at'] as String));
    }
  }

  final Backend backend;
  final SharedPreferences prefs;
  final RiderLink link;

  /// منبّه الموبايل وإذن الإشعارات.
  final DeviceGuard guard;
  final DateTime Function() _now;

  /// للإشعارات المجانية. null يعني مطفية.
  final PushToken? pushToken;

  bool _pushing = false;
  bool _pushChecked = false;

  /// بيسجّل موبايل الموظف ومحطته عند السيرفر مرة، وبعيدها بس إذا تغيرت المحطة.
  Future<void> _registerPush() async {
    final id = myStation;
    final key = 'push:${link.token}';
    if (pushToken == null || id == null || _pushing) return;
    // مرة بكل فتحة بنتأكد إنه عنوان الموبايل للإشعارات ما تغير.
    if (_pushChecked && (prefs.getString(key)?.startsWith('$id|') ?? false)) return;
    _pushing = true;
    try {
      final token = await pushToken!();
      if (token == null) return;
      if (prefs.getString(key) != '$id|$token') await backend.riderPushSet(link.token, token, id);
      await prefs.setString(key, '$id|$token');
      _pushChecked = true;
    } on Exception catch (e) {
      debugPrint('push set: $e'); // بالمرة الجاية.
    } finally {
      _pushing = false;
    }
  }

  String get _cacheKey => 'rider_cache:${link.token}';

  /// بترتيب الخط (رحلة الصبح).
  List<Station> _all = const [];
  int? _version;

  /// بترتيب الرحلة الحالية أو الجاية، ومواعيدها.
  List<Station> get stations => routeFor(_all, dir);

  /// صبح أو رجعة: حسب الرحلة الشغالة، وإلا حسب الساعة.
  TripDir get dir {
    final s = snapshot;
    if (s == null) return TripDir.go;
    final t = s.trip;
    if (t != null) {
      final since = _now().difference(_fetchedAt!);
      final ended = t.endedAt;
      final current = ended == null
          ? s.serverNow.difference(t.positionAt ?? t.startedAt) + since <= const Duration(hours: 6)
          : s.serverNow.difference(ended) + since <= const Duration(minutes: 30);
      if (current) return t.dir;
    }
    return dirOfTime(_all, serverTime!.toLocal());
  }
  RiderSnapshot? snapshot;
  DateTime? _fetchedAt;
  bool offline = false;
  bool expired = false;
  bool busy = false;

  Timer? _tick;
  DateTime? _lastAttempt;
  bool _disposed = false;

  void _apply(RiderSnapshot s, DateTime fetchedAt) {
    if (s.stations != null) _all = s.stations!;
    _version = s.version;
    snapshot = s;
    _fetchedAt = fetchedAt;
  }

  TripInfo? get trip => snapshot?.trip;

  List<int?> get typical => (dir == TripDir.back ? snapshot?.typicalBack : snapshot?.typical) ?? const [];

  String get _stationKey => 'my_station:${link.token}';

  /// محطة الموظف، محفوظة على موبايله بس.
  String? get myStation => prefs.getString(_stationKey);

  set myStation(String? id) {
    if (id == null) {
      prefs.remove(_stationKey);
    } else {
      prefs.setString(_stationKey, id);
      // البيت على الخريطة: المشي بيتحسب للمحطة الجديدة.
      _walkFromHome();
      unawaited(applyBusAlarm(force: false));
      unawaited(_registerPush());
    }
    _notify();
  }

  String get _walkKey => 'walk:${link.token}';

  /// قديش المشي من البيت للمحطة بالدقايق، أو null إذا ما اختار.
  int? get walk => prefs.getInt(_walkKey);

  set walk(int? minutes) {
    if (minutes == null) return;
    prefs.setInt(_walkKey, minutes);
    if (alert == RiderAlert.leave) unawaited(_saveAlert());
    _notify();
  }

  // ---------- منبّه الباص ----------

  String get _alarmKey => 'alarm:${link.token}';

  /// موعد الباص على محطتي الصبح، حسب الجدول.
  int? get alarmGoTime {
    final s = _all.where((x) => x.id == myStation).firstOrNull;
    return s?.arrive ?? s?.depart;
  }

  /// متى بيطلع باص الرجعة من الشغل، حسب الجدول.
  int? get alarmBackTime => _all.isEmpty ? null : _all.last.backDepart ?? _all.last.backArrive;

  /// مواعيد الجدول بتغلب المكتوبة.
  ShiftPlan get busAlarm {
    final s = prefs.getString(_alarmKey);
    final plan = s == null ? const ShiftPlan() : ShiftPlan.fromJson((jsonDecode(s) as Map).cast());
    final back = alarmBackTime;
    return plan.copyWith(morning: alarmGoTime, evening: back == null ? null : () => back);
  }

  /// false إذا الإشعارات مرفوضة.
  Future<bool> setBusAlarm(ShiftPlan plan) async {
    if (plan.on && !busAlarm.on && !await guard.askNotifications()) return false;
    await prefs.setString(_alarmKey, jsonEncode(plan.toJson()));
    await applyBusAlarm();
    _notify();
    return true;
  }

  String? _alarmApplied;

  /// بيثبّت المنبّه بالموبايل، وبيعيده إذا تغيرت المواعيد.
  Future<void> applyBusAlarm({bool force = true}) async {
    // ما شغّله هون: ما بنلمس منبّه مش إلنا.
    if (prefs.getString(_alarmKey) == null) return;
    final p = busAlarm;
    final mark = '${p.on}|${p.times}|${p.days}|${p.lead}';
    if (!force && mark == _alarmApplied) return;
    _alarmApplied = mark;
    await guard.setShiftAlarm(p.on ? p.times : const [], p.days, p.lead, kind: 'rider');
  }

  // ---------- البيت على الخريطة ----------
  // مكان البيت بضل على موبايل الموظف. السيرفر بياخد دقايق المشي بس.

  String get _homeKey => 'home:${link.token}';

  ({double lat, double lng})? get home {
    final p = prefs.getStringList(_homeKey);
    if (p == null || p.length != 2) return null;
    final lat = double.tryParse(p[0]), lng = double.tryParse(p[1]);
    return lat == null || lng == null ? null : (lat: lat, lng: lng);
  }

  /// دقايق المشي محسوبة من البيت، مش مكتوبة.
  bool get walkFromHome => home != null && (prefs.getBool('$_homeKey:on') ?? false);

  /// من البيت لمحطتي، خط مستقيم بالمتر.
  double? get homeMeters {
    final h = home;
    final s = _all.where((x) => x.id == myStation).firstOrNull;
    return h == null || s == null ? null : distanceMeters(h.lat, h.lng, s.lat, s.lng);
  }

  Future<void> setHome(double lat, double lng) async {
    await prefs.setStringList(_homeKey, ['$lat', '$lng']);
    await prefs.setBool('$_homeKey:on', true);
    _walkFromHome();
    _notify();
  }

  /// الموظف كتب الدقايق بإيده.
  Future<void> typeWalk(int minutes) async {
    await prefs.setBool('$_homeKey:on', false);
    walk = minutes;
  }

  void _walkFromHome() {
    if (!walkFromHome) return;
    final m = homeMeters;
    if (m != null) walk = walkMinutesFor(m);
  }

  String get _alertKey => 'alert:${link.token}';

  /// متى بده إشعار. null = لسا ما اختار (بيوصله «طلع» و«محطتك الجاية»).
  RiderAlert? get alert => RiderAlert.values.asNameMap()[prefs.getString(_alertKey)];

  /// اختيار لسا ما وصل السيرفر.
  bool get _alertPending => prefs.getBool('$_alertKey:pending') ?? false;

  /// بيحفظ الاختيار على الموبايل وبيبعته. false إذا ما في نت (بنبعته بعدين).
  Future<bool> setAlert(RiderAlert value) async {
    await prefs.setString(_alertKey, value.name);
    final sent = await _saveAlert();
    unawaited(_registerPush());
    _notify();
    return sent;
  }

  Future<bool> _saveAlert() async {
    final choice = alert;
    if (choice == null) return true;
    await prefs.setBool('$_alertKey:pending', true);
    try {
      await backend.riderAlertSet(link.token, choice.name, walk ?? kDefaultWalk);
      await prefs.setBool('$_alertKey:pending', false);
      return true;
    } on Exception catch (e) {
      debugPrint('alert set: $e'); // بالمرة الجاية.
      return false;
    }
  }

  /// ما منقدر نأكد إنه الرحلة ما بدأت: ما في نت، أو آخر معلومة قديمة.
  bool get unsure => offline || _fetchedAt == null || _now().difference(_fetchedAt!) > const Duration(minutes: 2);

  int get myIndex => stations.indexWhere((s) => s.id == myStation);

  /// ساعة السيرفر التقديرية هلأ، وبتكمل تمشي والنت قاطع.
  DateTime? get serverTime => snapshot?.serverNow.add(_now().difference(_fetchedAt!));

  /// قديش عمر آخر موقع وصل. بنحسبه من ساعة السيرفر، مش ساعة الموبايل.
  Duration? get age {
    final s = snapshot;
    final t = s?.trip;
    if (s == null || t == null) return null;
    return s.serverNow.difference(t.positionAt ?? t.startedAt) + _now().difference(_fetchedAt!);
  }

  RiderPhase get phase {
    final s = snapshot;
    if (s == null) return RiderPhase.loading;
    final t = s.trip;
    // العطل بضل ظاهر لآخر اليوم.
    final broken = s.brokenAt?.toLocal();
    final now = serverTime!.toLocal();
    if (broken != null && broken.year == now.year && broken.month == now.month && broken.day == now.day) {
      return RiderPhase.broken;
    }
    if (t == null) return _idle(now);
    if (t.endedAt != null) {
      final since = s.serverNow.difference(t.endedAt!) + _now().difference(_fetchedAt!);
      return since > const Duration(minutes: 30) ? _idle(now) : RiderPhase.finished;
    }
    // رحلة نسي السواق ينهيها.
    if (age! > const Duration(hours: 6)) return _idle(now);
    return age! > kStaleAfter ? RiderPhase.stale : RiderPhase.live;
  }

  /// موعد انطلاق الرحلة الجاية (أو محطتي إذا أول الخط ما إله موعد).
  int? get startMinute {
    final route = stations;
    if (route.isEmpty) return null;
    final mine = route.where((x) => x.id == myStation).firstOrNull;
    return route.first.depart ?? route.first.arrive ?? mine?.arrive ?? mine?.depart;
  }

  /// ما في رحلة شغالة: خلصت، عطلة، ما بدأت بموعدها، أو لسا.
  RiderPhase _idle(DateTime now) {
    bool sameDay(DateTime d) => dayKey(d.toLocal()) == dayKey(now);
    final t = snapshot!.trip;
    if (t != null && sameDay(t.startedAt) && t.dir == dir) {
      return t.endedAt != null ? RiderPhase.finished : RiderPhase.waiting;
    }
    // معلومة محفوظة من مبارح ما بتقرر عن اليوم.
    if (snapshot!.off != null && sameDay(snapshot!.serverNow)) return RiderPhase.off;
    final start = startMinute;
    // ٥ دقايق مهلة. ونت ضعيف: ما بنقول «ما بدأ» من معلومة قديمة.
    if (!unsure && start != null && now.hour * 60 + now.minute > start + 5) return RiderPhase.notStarted;
    return RiderPhase.waiting;
  }

  Future<void> refresh() async {
    if (busy || _disposed) return;
    busy = true;
    final sent = _now();
    _lastAttempt = sent;
    _notify();
    try {
      final s = await backend.riderSnapshot(link.token, _all.isEmpty ? null : _version);
      // من لحظة الإرسال: على نت بطيء المعلومة بتبين أقدم شوي، مش أجدد.
      _apply(s, sent);
      offline = false;
      unawaited(_registerPush());
      if (_alertPending) unawaited(_saveAlert());
      unawaited(applyBusAlarm(force: false));
      await prefs.setString(
        _cacheKey,
        jsonEncode({
          'fetched_at': _fetchedAt!.toIso8601String(),
          'snapshot': {...s.toJson(), 'stations': [for (final x in _all) x.toJson()]},
        }),
      );
    } on NetworkException {
      offline = true;
    } on AuthException {
      expired = true;
    } on BackendException {
      offline = true;
    } finally {
      busy = false;
      _notify();
    }
  }

  /// أقل أسئلة لما ما في رحلة، عشان الحزمة.
  Duration get pollEvery =>
      phase == RiderPhase.live || phase == RiderPhase.stale || phase == RiderPhase.loading ? kPollLive : kPollIdle;

  void resume() {
    pause();
    unawaited(refresh());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_lastAttempt == null || _now().difference(_lastAttempt!) >= pollEvery) {
        unawaited(refresh());
      } else {
        _notify();
      }
    });
  }

  void pause() => _tick?.cancel();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    pause();
    super.dispose();
  }
}
