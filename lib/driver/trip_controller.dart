import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../backend/backend.dart';
import '../config.dart';
import '../core/station_detector.dart';
import '../models.dart';
import 'device_guard.dart';
import 'location_source.dart';

class TripEvent {
  TripEvent(this.id, this.stationId, this.at, {this.sent = false});

  final String id;
  final String stationId;
  final DateTime at;
  bool sent;

  Map<String, dynamic> toJson() => {'id': id, 'station_id': stationId, 'at': at.toIso8601String(), 'sent': sent};

  factory TripEvent.fromJson(Map<String, dynamic> j) =>
      TripEvent(j['id'] as String, j['station_id'] as String, DateTime.parse(j['at'] as String),
          sent: j['sent'] as bool);
}

class LocalTrip {
  LocalTrip({required this.id, required this.startedAt, required this.stations});

  final String id;
  final DateTime startedAt;

  /// المحطات وقت بدء الرحلة، عشان نكمل حتى بدون نت.
  final List<Station> stations;
  final List<TripEvent> events = [];
  DateTime? endedAt;
  Fix? lastFix;
  int lastReached = -1;

  DateTime? timeAt(int index) => events.where((e) => e.stationId == stations[index].id).firstOrNull?.at;

  Map<String, dynamic> toJson() => {
        'id': id,
        'started_at': startedAt.toIso8601String(),
        'ended_at': endedAt?.toIso8601String(),
        'stations': [for (final s in stations) s.toJson()],
        'events': [for (final e in events) e.toJson()],
        'last_reached': lastReached,
        'fix': lastFix == null
            ? null
            : [lastFix!.lat, lastFix!.lng, lastFix!.accuracy, lastFix!.at.toIso8601String()],
      };

  factory LocalTrip.fromJson(Map<String, dynamic> j) {
    final t = LocalTrip(
        id: j['id'] as String,
        startedAt: DateTime.parse(j['started_at'] as String),
        stations: stationsFromJson(j['stations']))
      ..endedAt = j['ended_at'] == null ? null : DateTime.parse(j['ended_at'] as String)
      ..lastReached = j['last_reached'] as int;
    t.events.addAll([for (final e in j['events'] as List) TripEvent.fromJson((e as Map).cast())]);
    final f = j['fix'] as List?;
    if (f != null) {
      t.lastFix = Fix((f[0] as num).toDouble(), (f[1] as num).toDouble(), (f[2] as num).toDouble(),
          DateTime.parse(f[3] as String));
    }
    return t;
  }
}

/// رحلة السواق: بيسجل المحطات على الموبايل أولاً، وبيبعت لما يقدر.
class TripController extends ChangeNotifier {
  TripController({
    required this.backend,
    required this.prefs,
    required this.token,
    String? owner,
    required this.sourceFor,
    DeviceGuard Function()? guard,
    DateTime Function()? now,
  })  : owner = owner ?? token,
        _guard = guard ?? AlwaysOnGuard.new,
        _now = now ?? DateTime.now;

  final Backend backend;
  final SharedPreferences prefs;
  final String token;

  /// صاحب الرحلات المحفوظة (رقم موبايله)، عشان ما تضيع إذا طلع ودخل من جديد.
  final String owner;
  final LocationSource Function(List<Station>) sourceFor;
  final DateTime Function() _now;
  final DeviceGuard Function() _guard;

  DeviceGuard get guard => _guard();

  /// أثناء الرحلة (أو عند محاولة البدء): في شي مطفي.
  bool gpsOff = false;
  bool dataOff = false;
  Timer? _watch;
  bool _checking = false;

  String get _tripKey => 'trip:$owner';
  String get _queueKey => 'trip_queue:$owner';
  String get _homeKey => 'driver_home:$owner';

  DriverHome? home;
  LocalTrip? trip;

  /// رحلات خلصت ولسا ما انبعتت.
  final List<LocalTrip> queue = [];

  /// false بعد محاولة إرسال فاشلة.
  bool online = true;

  /// آخر مرة انبعت فيها شي.
  DateTime? lastSentAt;
  String? error;

  /// الحساب انحذف أو الجلسة خلصت.
  bool expired = false;

  StreamSubscription<Fix>? _sub;
  Timer? _timer;
  Future<void>? _flushing;
  bool _again = false;
  DateTime? _lastAttempt;
  bool _starting = false;
  bool _disposed = false;

  int get interval => prefs.getInt('send_interval') ?? kSendIntervals.first;

  set interval(int seconds) {
    prefs.setInt('send_interval', seconds);
    if (trip != null) _startTimer();
    _notify();
  }

  bool get running => trip != null;

  /// محطات محفوظة على الموبايل ولسا ما وصلت للسيرفر.
  int get pendingStations => [...queue, ?trip].expand((t) => t.events).where((e) => !e.sent).length;

  Future<void> load() async {
    final h = prefs.getString(_homeKey);
    if (h != null) home = DriverHome.fromJson((jsonDecode(h) as Map).cast());
    final q = prefs.getString(_queueKey);
    if (q != null) {
      queue.addAll([for (final t in jsonDecode(q) as List) LocalTrip.fromJson((t as Map).cast())]);
    }
    final t = prefs.getString(_tripKey);
    if (t != null) {
      trip = LocalTrip.fromJson((jsonDecode(t) as Map).cast());
      // التطبيق تسكر والرحلة شغالة: بنكمل.
      final source = sourceFor(trip!.stations);
      error = await _prepare(source);
      if (error == null && trip != null) _listen(source);
      _startTimer();
      _startWatch();
      // التطبيق انفتح من جديد: التنبيه القديم ما عاد إله لزوم.
      unawaited(guard.clearAlert());
      unawaited(guard.tripRunning(true));
      unawaited(checkDevice());
    }
    _notify();
    await refreshHome();
    if (trip != null || queue.isNotEmpty) await flush();
    if (trip == null && queue.isNotEmpty) _startTimer();
  }

  Future<void> refreshHome() async {
    try {
      home = await backend.driverHome(token);
      await prefs.setString(_homeKey, jsonEncode(home!.toJson()));
      online = true;
    } on NetworkException {
      online = false;
    } on AuthException {
      expired = true;
    } on BackendException catch (e) {
      error = e.message;
    }
    _notify();
  }

  Future<void> start() async {
    if (trip != null || _starting) return;
    _starting = true;
    try {
      // إذا المسؤول غيّر المحطات بنجيبها، بدون ما نعلّق السواق إذا النت ضعيف.
      await refreshHome().timeout(const Duration(seconds: 4), onTimeout: () {});
      if (trip != null || _disposed) return;
      final h = home;
      if (h == null || h.stations.isEmpty) {
        error = h == null ? 'بدنا نت أول مرة عشان نجيب المحطات' : 'خطك ما إله محطات لسا. احكي مع المسؤول';
        return;
      }
      await checkDevice();
      if (gpsOff || dataOff) {
        error = gpsOff ? 'شغّل الـGPS عشان تبدأ الرحلة' : 'شغّل بيانات الموبايل عشان تبدأ الرحلة';
        return;
      }
      final source = sourceFor(h.stations);
      error = await _prepare(source);
      if (error != null) return;
      trip = LocalTrip(id: const Uuid().v4(), startedAt: _now(), stations: List.of(h.stations));
      await _save();
      _listen(source);
      _startTimer();
      _startWatch();
      unawaited(guard.tripRunning(true));
      unawaited(flush());
    } finally {
      _starting = false;
      _notify();
    }
  }

  Future<String?> _prepare(LocationSource source) async {
    try {
      return await source.prepare();
    } on Exception {
      return 'ما قدرنا نشغّل الموقع. تأكد من إذن الموقع وجرّب مرة تانية';
    }
  }

  void _startWatch() {
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(seconds: 4), (_) => checkDevice());
  }

  /// بيتأكد إنه الـGPS والبيانات مشغلين، وبنبّه السواق إذا انطفوا أثناء الرحلة.
  Future<void> checkDevice() async {
    if (_checking || _disposed) return;
    _checking = true;
    try {
      final g = guard;
      final noGps = !await g.gpsOn();
      final noData = !await g.dataOn();
      if (noGps == gpsOff && noData == dataOff) return;
      final gpsWasOff = gpsOff;
      gpsOff = noGps;
      dataOff = noData;
      if (trip != null) {
        if (noGps || noData) {
          await g.alert(noGps ? 'الـGPS مطفي' : 'بيانات الموبايل مطفية',
              noGps ? 'شغّله هلأ، الموظفين مش شايفين وين الباص' : 'شغّلها عشان يوصل مكانك للموظفين');
        } else {
          await g.clearAlert();
          error = null;
        }
        // بعد ما يرجع الـGPS بنعيد تشغيل القراءة.
        if (gpsWasOff && !noGps) {
          final source = sourceFor(trip!.stations);
          if (await _prepare(source) == null && trip != null) _listen(source);
        }
        if (gpsWasOff != noGps) unawaited(flush());
      }
      _notify();
    } finally {
      _checking = false;
    }
  }

  void _listen(LocationSource source) {
    _sub?.cancel();
    _sub = source.fixes().listen(onFix, onError: (Object _) {
      error = 'انقطع الموقع. تأكد إنه GPS شغال، وأنهِ الرحلة وابدأها من جديد';
      _notify();
    });
  }

  @visibleForTesting
  Future<void> onFix(Fix fix) async {
    final t = trip;
    if (t == null) return;
    t.lastFix = fix;
    error = null;
    final i = detectStation(
        stations: t.stations, lastReached: t.lastReached, lat: fix.lat, lng: fix.lng, accuracy: fix.accuracy);
    if (i != null) {
      t.lastReached = i;
      t.events.add(TripEvent(const Uuid().v4(), t.stations[i].id, fix.at));
    }
    await _save();
    _notify();
    // المحطة بتنبعت فوراً، والموقع حسب المدة اللي اختارها السواق.
    final wait = online || interval < kRetrySeconds ? interval : kRetrySeconds;
    final due = _lastAttempt == null || _now().difference(_lastAttempt!).inSeconds >= wait;
    if (i != null || due) await flush();
  }

  Future<void> end() async {
    final t = trip;
    if (t == null) return;
    t.endedAt = _now();
    trip = null;
    queue.add(t);
    _watch?.cancel();
    gpsOff = false;
    dataOff = false;
    unawaited(guard.clearAlert());
    unawaited(guard.tripRunning(false));
    await _sub?.cancel();
    _sub = null;
    await _save();
    _notify();
    await flush();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(Duration(seconds: interval), (_) => flush());
  }

  SyncBatch _batch(LocalTrip t) {
    final now = _now();
    final fix = t.lastFix;
    return SyncBatch(
      tripId: t.id,
      gpsOff: identical(t, trip) && gpsOff,
      startedAgo: now.difference(t.startedAt),
      endedAgo: t.endedAt == null ? null : now.difference(t.endedAt!),
      events: [
        for (final e in t.events.where((e) => !e.sent)) (id: e.id, stationId: e.stationId, ago: now.difference(e.at))
      ],
      position: fix == null ? null : (lat: fix.lat, lng: fix.lng, ago: now.difference(fix.at)),
    );
  }

  Future<void> flush() {
    if (_flushing != null) {
      _again = true;
      return _flushing!;
    }
    return _flushing = _flushLoop().whenComplete(() => _flushing = null);
  }

  Future<void> _flushLoop() async {
    do {
      _again = false;
      _lastAttempt = _now();
      try {
        for (final t in [...queue, ?trip]) {
          final ended = t.endedAt != null;
          final batch = _batch(t);
          try {
            await backend.driverSync(token, batch);
          } on BackendException catch (e) {
            // رحلة قديمة السيرفر رافضها ما لازم توقف الرحلة الحالية.
            error = e.message;
            continue;
          }
          final ids = {for (final e in batch.events) e.id};
          for (final e in t.events) {
            if (ids.contains(e.id)) e.sent = true;
          }
          // إذا انتهت الرحلة أثناء الإرسال، بتنبعت النهاية بالدورة الجاية.
          if (ended) queue.remove(t);
          online = true;
          lastSentAt = _now();
        }
      } on NetworkException {
        online = false;
        _again = false;
      } on AuthException {
        expired = true;
        _again = false;
      }
      await _save();
      _notify();
    } while (_again);
    if (trip == null && queue.isEmpty) _timer?.cancel();
  }

  Future<void> _save() async {
    if (trip == null) {
      await prefs.remove(_tripKey);
    } else {
      await prefs.setString(_tripKey, jsonEncode(trip!.toJson()));
    }
    await prefs.setString(_queueKey, jsonEncode([for (final t in queue) t.toJson()]));
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _watch?.cancel();
    _sub?.cancel();
    super.dispose();
  }
}
