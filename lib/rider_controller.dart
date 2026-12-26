import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backend/backend.dart';
import 'config.dart';
import 'core/arabic.dart';
import 'core/geo.dart';
import 'core/smart.dart';
import 'models.dart';
import 'push.dart';

enum RiderPhase { loading, waiting, live, stale, finished, broken }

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
      {required this.backend, required this.prefs, required this.link, DateTime Function()? now, this.pushToken})
      : _now = now ?? DateTime.now {
    final cached = prefs.getString(_cacheKey);
    if (cached != null) {
      final j = (jsonDecode(cached) as Map).cast<String, dynamic>();
      _apply(RiderSnapshot.fromJson((j['snapshot'] as Map).cast()), DateTime.parse(j['fetched_at'] as String));
    }
  }

  final Backend backend;
  final SharedPreferences prefs;
  final RiderLink link;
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

  List<Station> stations = const [];
  int? _version;
  RiderSnapshot? snapshot;
  DateTime? _fetchedAt;
  bool offline = false;
  bool expired = false;
  bool busy = false;

  Timer? _tick;
  DateTime? _lastAttempt;
  bool _disposed = false;

  void _apply(RiderSnapshot s, DateTime fetchedAt) {
    if (s.stations != null) stations = s.stations!;
    _version = s.version;
    snapshot = s;
    _fetchedAt = fetchedAt;
  }

  TripInfo? get trip => snapshot?.trip;

  List<int?> get typical => snapshot?.typical ?? const [];

  String get _stationKey => 'my_station:${link.token}';

  /// محطة الموظف، محفوظة على موبايله بس.
  String? get myStation => prefs.getString(_stationKey);

  set myStation(String? id) {
    if (id == null) {
      prefs.remove(_stationKey);
    } else {
      prefs.setString(_stationKey, id);
      // المشترك بالرسائل: بنبلغ السواق بالمحطة الجديدة.
      final phone = smsPhone;
      if (phone != null) unawaited(setSms(phone, station: id));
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
      await backend.riderAlertSet(link.token, choice.name, walk ?? kWalkOptions[1]);
      await prefs.setBool('$_alertKey:pending', false);
      return true;
    } on Exception catch (e) {
      debugPrint('alert set: $e'); // بالمرة الجاية.
      return false;
    }
  }

  String get _smsKey => 'sms:${link.token}';

  /// رقم الموظف إذا طالب رسائل SMS.
  String? get smsPhone => prefs.getString(_smsKey);

  /// رسائل السواق مطفية، فما رح توصل رسالة.
  bool get smsOffAtDriver => snapshot?.smsOn == false;

  DateTime? _smsSetAt;

  /// السواق شال رقم الموظف: بنمسحه من هون كمان، وبنخبره.
  bool smsRemoved = false;

  /// محطة وصلت للسيرفر مع الرقم.
  String? get _smsStation => prefs.getString('$_smsKey:station');

  /// المحطة تغيرت بدون نت: لسا السواق عنده القديمة.
  bool get smsPending => smsPhone != null && myStation != null && _smsStation != myStation;

  /// بيرجّع رسالة الخطأ، أو null إذا نجح.
  Future<String?> setSms(String phone, {String? station}) async {
    final id = station ?? myStation;
    if (id == null) return 'اختار محطتك بالأول';
    try {
      await backend.riderSmsSet(link.token, phone, id);
      _smsSetAt = _now();
      smsRemoved = false;
      await prefs.setString(_smsKey, phone);
      await prefs.setString('$_smsKey:station', id);
      _notify();
      return null;
    } on NetworkException {
      return 'ما في نت. جرّب لما يرجع النت';
    } on BackendException catch (e) {
      return e.message;
    } on AuthException {
      expired = true;
      _notify();
      return 'دخّل كود السواق كمان مرة';
    }
  }

  Future<String?> stopSms() async {
    try {
      await backend.riderSmsOff(link.token);
      await prefs.remove(_smsKey);
      await prefs.remove('$_smsKey:station');
      _notify();
      return null;
    } on Exception {
      return 'ما في نت. جرّب لما يرجع النت';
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
    if (t == null) return RiderPhase.waiting;
    if (t.endedAt != null) {
      final since = s.serverNow.difference(t.endedAt!) + _now().difference(_fetchedAt!);
      return since > const Duration(minutes: 30) ? RiderPhase.waiting : RiderPhase.finished;
    }
    // رحلة نسي السواق ينهيها.
    if (age! > const Duration(hours: 6)) return RiderPhase.waiting;
    return age! > kStaleAfter ? RiderPhase.stale : RiderPhase.live;
  }

  Future<void> refresh() async {
    if (busy || _disposed) return;
    busy = true;
    final sent = _now();
    _lastAttempt = sent;
    _notify();
    try {
      final s = await backend.riderSnapshot(link.token, stations.isEmpty ? null : _version);
      // من لحظة الإرسال: على نت بطيء المعلومة بتبين أقدم شوي، مش أجدد.
      _apply(s, sent);
      offline = false;
      if (smsPhone != null && s.smsListed == false && (_smsSetAt == null || sent.isAfter(_smsSetAt!))) {
        await prefs.remove(_smsKey);
        await prefs.remove('$_smsKey:station');
        smsRemoved = true;
      }
      if (smsPending) unawaited(setSms(smsPhone!));
      unawaited(_registerPush());
      if (_alertPending) unawaited(_saveAlert());
      await prefs.setString(
        _cacheKey,
        jsonEncode({
          'fetched_at': _fetchedAt!.toIso8601String(),
          'snapshot': {...s.toJson(), 'stations': [for (final x in stations) x.toJson()]},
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
