import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../backend/backend.dart';
import '../config.dart';
import '../core/geo.dart';
import '../core/phone.dart';
import '../core/shift.dart';
import '../core/direction.dart';
import '../core/sms_text.dart';
import '../core/station_detector.dart';
import '../models.dart';
import 'device_guard.dart';
import 'location_source.dart';
import 'sms_outbox.dart';

class TripEvent {
  TripEvent(this.id, this.stationId, this.at, {this.sent = false, this.leftAt, this.leftSent = false});

  /// متى غادر الباص المحطة.
  DateTime? leftAt;
  bool leftSent;

  final String id;
  final String stationId;
  final DateTime at;
  bool sent;

  Map<String, dynamic> toJson() => {
        'id': id,
        'station_id': stationId,
        'at': at.toIso8601String(),
        'sent': sent,
        'left_at': leftAt?.toIso8601String(),
        'left_sent': leftSent,
      };

  factory TripEvent.fromJson(Map<String, dynamic> j) =>
      TripEvent(j['id'] as String, j['station_id'] as String, DateTime.parse(j['at'] as String),
          sent: j['sent'] as bool,
          leftAt: DateTime.tryParse(j['left_at'] as String? ?? ''),
          leftSent: j['left_sent'] as bool? ?? false);
}

class LocalTrip {
  LocalTrip({required this.id, required this.startedAt, required this.stations, this.dir = TripDir.go});

  /// صبح أو رجعة. [stations] بترتيب هالاتجاه ومواعيده.
  final TripDir dir;

  final String id;
  final DateTime startedAt;

  /// المحطات وقت بدء الرحلة، عشان نكمل حتى بدون نت.
  final List<Station> stations;
  final List<TripEvent> events = [];
  DateTime? endedAt;
  Fix? lastFix;
  int lastReached = -1;

  DateTime? timeAt(int index) => events.where((e) => e.stationId == stations[index].id).firstOrNull?.at;

  DateTime? leftAt(int index) => events.where((e) => e.stationId == stations[index].id).firstOrNull?.leftAt;

  Map<String, dynamic> toJson() => {
        'id': id,
        'dir': dir.name,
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
        stations: stationsFromJson(j['stations']),
        dir: tripDir(j['dir']))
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

/// لمين بتنبعت الرسائل: الكل، أو اللي اختارهم السواق، أو كل محطة للي بعدها.
enum SmsMode { all, picked, stations }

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
    this.smsGap = kSmsGap,
    this.smsRetry = kSmsRetry,
    this.push = false,
  })  : owner = owner ?? token,
        _guard = guard ?? AlwaysOnGuard.new,
        _now = now ?? DateTime.now;

  /// الإشعارات المجانية مجهزة (Firebase).
  final bool push;

  /// آخر شي انطلب إله إشعار: رقم الرحلة وعدد محطاتها.
  String? _notified;

  Future<void> _notifyRiders(LocalTrip t) async {
    final mark = '${t.id}:${t.events.where((e) => e.sent).length}';
    if (!push || mark == _notified) return;
    _notified = mark;
    try {
      await backend.driverNotify(token);
    } on NetworkException {
      _notified = null; // بالمحاولة الجاية.
    }
  }

  /// الفاصل بين رسالة والتانية.
  final Duration smsGap;
  final Duration smsRetry;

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
  LocationIssue? locationIssue;
  bool mocked = false;

  /// شو مانع السواق يستعمل التطبيق، أو null.
  LocationIssue? get blocker => mocked ? LocationIssue.mock : locationIssue;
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

  // ---------- رسائل SMS من موبايل السواق ----------

  late final SmsOutbox sms = SmsOutbox(prefs, owner, () => guard,
      now: _now, gap: smsGap, retry: smsRetry, sim: () => simMissing ? null : sim)
    ..onChange = _notify;

  String get _smsListKey => 'sms_list:$owner';

  bool get smsOn => prefs.getBool('sms_on:$owner') ?? false;

  SmsMode get smsMode => SmsMode.values.asNameMap()[prefs.getString('sms_mode:$owner')] ?? SmsMode.all;

  Future<void> setSmsMode(SmsMode mode) async {
    await prefs.setString('sms_mode:$owner', mode.name);
    _notify();
  }

  /// الأرقام اللي علّم عليها السواق، لوضع «لناس بتختارهم».
  Set<String> get smsPicked => {...?prefs.getStringList('sms_pick:$owner')};

  Future<void> setSmsPicked(String phone, bool on) async {
    final picked = smsPicked;
    on ? picked.add(phone) : picked.remove(phone);
    await prefs.setStringList('sms_pick:$owner', picked.toList());
    _notify();
  }

  /// كل اللي ممكن توصلهم رسالة، حسب اختيار السواق.
  List<SmsSub> get smsTargets {
    if (smsMode != SmsMode.picked) return smsSubs;
    final picked = smsPicked;
    return [for (final s in smsSubs) if (picked.contains(s.phone)) s];
  }

  /// مين بتوصله رسالة أول ما تبدأ الرحلة.
  List<SmsSub> _startTargets(List<Station> stations) {
    if (smsMode != SmsMode.stations) return smsTargets;
    // «محطة محطة»: هلأ بس اللي ما في محطة قبلهم (أول الخط، أو محطتهم انحذفت).
    final later = {for (final s in stations.skip(1)) s.id};
    return [for (final s in smsSubs) if (!later.contains(s.stationId)) s];
  }

  /// الأرقام المحفوظة، عشان الرسائل تنبعت حتى بدون نت.
  List<SmsSub> get smsSubs => [
        for (final s in jsonDecode(prefs.getString(_smsListKey) ?? '[]') as List)
          SmsSub.fromJson((s as Map).cast<String, dynamic>())
      ];

  /// بيفعّل أو بيوقف. false إذا السواق رفض الإذن.
  Future<bool> setSmsOn(bool value) async {
    if (value && !await guard.askSms()) return false;
    await prefs.setBool('sms_on:$owner', value);
    if (!value) sms.clear();
    _notify();
    await _sendSmsState();
    if (value) {
      await refreshSms();
      await refreshSims();
    }
    return true;
  }

  /// الرسائل مفعّلة بس أندرويد سحب الإذن.
  bool smsNoPermission = false;

  /// ليش ما بنقدر نبدأ والبيانات مطفية، أو null إذا الرسائل بتوصل لحدا.
  String? get dataOffBlock {
    if (!smsOn) return 'شغّل بيانات الموبايل، أو فعّل رسائل SMS من الإعدادات';
    if (smsNoPermission) return 'الموبايل ساحب إذن الرسائل. اسمح فيها، أو شغّل البيانات';
    final reach = smsMode == SmsMode.stations ? smsSubs.any((s) => s.stationId != null) : smsTargets.isNotEmpty;
    return reach ? null : 'ما في أرقام رح توصلها رسالة. شغّل البيانات، أو حدّد أرقام من الإعدادات';
  }

  /// بنخبر السيرفر، عشان الموظف ما يستنى رسالة ما رح تيجي.
  Future<void> _sendSmsState() async {
    smsNoPermission = smsOn && !await guard.smsAllowed();
    try {
      await backend.driverSmsState(token, smsOn && !smsNoPermission);
    } on NetworkException {
      // بنعيدها لما ينفتح التطبيق أو تبدأ رحلة.
    } on AuthException {
      expired = true;
    } on BackendException catch (e) {
      debugPrint('sms state: ${e.message}');
    }
    _notify();
  }

  // ---------- الشريحة ----------

  List<SimInfo> sims = const [];

  int? get sim => prefs.getInt('sms_sim:$owner');

  /// الشريحة المختارة مش موجودة بالموبايل.
  bool get simMissing => sim != null && sims.isNotEmpty && !sims.any((s) => s.id == sim);

  Future<void> setSim(int? id) async {
    if (id == null) {
      await prefs.remove('sms_sim:$owner');
    } else {
      await prefs.setInt('sms_sim:$owner', id);
    }
    _notify();
  }

  Future<void> refreshSims({bool ask = false}) async {
    sims = await guard.sims(ask: ask);
    _notify();
  }

  // ---------- جولة رسائل الانطلاق ----------

  String get _roundKey => 'sms_round:$owner';

  /// آخر جولة رسائل انطلاق، إذا لسا قريبة: إعادة بدء الرحلة ما بتبعت مرة تانية.
  String? get _recentRound {
    final saved = prefs.getString(_roundKey)?.split('|');
    // الرجعة جولة غير الصبح.
    if (saved == null || saved.length != 3 || saved[2] != nextDir.name) return null;
    final at = DateTime.tryParse(saved[1]);
    return at != null && _now().difference(at) < kSmsRepeatGuard ? saved[0] : null;
  }

  /// كبسة «ابدأ» رح تبعت رسائل لهالعدد من الموظفين.
  int get startSmsCount => smsOn && _recentRound == null ? _startTargets(route).length : 0;

  // ---------- صبح ولا رجعة ----------

  TripDir? _pickedDir;

  /// الرحلة الجاية: اللي اختارها السواق، وإلا حسب الساعة.
  TripDir get nextDir => _pickedDir ?? dirOfTime(home?.stations ?? const [], _now());

  void pickDir(TripDir dir) {
    _pickedDir = dir;
    _notify();
  }

  /// معلومة اليوم بس: البديل والعطلة المحفوظين من مبارح ما بينحسبوا.
  DriverHome? get _today => home != null && home!.isFor(_now()) ? home : null;
  String? get subFor => _today?.subFor;
  String? get subBy => _today?.subBy;
  String? get offReason => _today?.off;

  /// «اليوم عطلة» من السواق: بيوصل الموظفين إشعار. بيرمي إذا ما في نت.
  Future<void> setHoliday(bool on) async {
    await backend.driverSetHoliday(token, on);
    try {
      await backend.lineNotify();
    } on NetworkException {
      // السيرفر بيبعتها لحاله خلال 5 دقايق.
    }
    await refreshHome();
  }

  Future<String> newEmployeeCode() async {
    final code = await backend.driverNewEmployeeCode(token);
    await refreshHome();
    return code;
  }

  /// محطات الرحلة الجاية بترتيبها ومواعيدها.
  List<Station> get route => routeFor(home?.stations ?? const [], nextDir);

  Future<void> refreshSms() async {
    try {
      final list = await backend.driverSmsList(token);
      await prefs.setString(_smsListKey, jsonEncode([for (final s in list) s.toJson()]));
    } on NetworkException {
      // بنستعمل القائمة المحفوظة.
    } on AuthException {
      expired = true;
    } on BackendException catch (e) {
      debugPrint('sms list: ${e.message}');
    }
    _notify();
  }

  // ---------- الباص خربان ----------

  String get _brokenKey => 'broken_at:$owner';
  String get _brokenPendingKey => 'broken_pending:$owner';

  /// متى بلّغ السواق اليوم إنه الباص خربان، أو null.
  DateTime? get brokenAt {
    final at = DateTime.tryParse(prefs.getString(_brokenKey) ?? '');
    final now = _now();
    return at != null && at.year == now.year && at.month == now.month && at.day == now.day ? at : null;
  }

  /// ما وصل السيرفر لسا.
  bool get brokenPending => prefs.getBool(_brokenPendingKey) ?? false;

  String get _fixPendingKey => 'fix_pending:$owner';

  /// «الباص تصلّح» لسا ما وصل السيرفر.
  bool get fixPending => prefs.getBool(_fixPendingKey) ?? false;

  Timer? _brokenRetry;
  Timer? _fixRetry;

  /// الباص خربان: بتنتهي الرحلة، وكل مشترك بتوصله رسالة، وبيبين بالتطبيق.
  Future<void> reportBreakdown() async {
    final at = brokenAt ?? _now();
    await prefs.setString(_brokenKey, at.toIso8601String());
    await prefs.setBool(_brokenPendingKey, true);
    _fixRetry?.cancel();
    await prefs.setBool(_fixPendingKey, false);
    await prefs.remove(_roundKey);
    _notify();
    await end();
    // بنجيب آخر قائمة ونص إذا النت بيسمح، وإلا المحفوظين.
    await Future.wait([refreshHome(), if (smsOn) refreshSms()])
        .timeout(const Duration(seconds: 4), onTimeout: () => const []);
    if (smsOn) {
      sms.newTrip('broken:${at.toIso8601String()}');
      sms.send(smsTargets, home?.smsBroken ?? kSmsBrokenDefault, life: const Duration(hours: 3));
    }
    await _sendBreakdown();
    _notify();
  }

  Future<void> _sendBreakdown() async {
    _brokenRetry?.cancel();
    final at = brokenAt;
    if (at == null || !brokenPending) return;
    try {
      await backend.driverBreakdown(token, _now().difference(at));
      // الإشعار جزء من التبليغ: إذا انقطع النت قبله بنعيد الاثنين.
      if (push) await backend.driverNotify(token);
      // ممكن يكون السواق كبس «تصلّح» بهالوقت.
      if (brokenAt == null) return;
      await prefs.setBool(_brokenPendingKey, false);
      online = true;
    } on NetworkException {
      online = false;
      if (!_disposed) _brokenRetry = Timer(const Duration(seconds: kRetrySeconds), _sendBreakdown);
    } on AuthException {
      expired = true;
    } on BackendException catch (e) {
      error = e.message;
    }
    _notify();
  }

  /// الباص تصلّح: بينشال العطل من عندك ومن عند الموظفين.
  ///
  /// [tell]: ابعت رسالة «تصلّح» للي وصلتهم رسالة العطل. لما تبدأ رحلة ما بلزم،
  /// لأنه رسالة الانطلاق بتحكيلهم.
  Future<void> fixBreakdown({bool tell = true}) async {
    _brokenRetry?.cancel();
    // رسائل «الباص خربان» اللي لسا ما انبعتت ما عاد إلها لزوم.
    if (trip == null && (sms.trip?.startsWith('broken:') ?? false)) {
      final told = sms.reached;
      sms.newTrip('fixed:${_now().toIso8601String()}');
      if (tell && smsOn) {
        sms.send([for (final s in smsSubs) if (told.contains(normalizeMobile(s.phone))) s], kSmsFixed,
            life: const Duration(hours: 1));
      }
    }
    await prefs.remove(_brokenKey);
    await prefs.remove(_brokenPendingKey);
    await prefs.setBool(_fixPendingKey, true);
    _notify();
    await _sendFix();
  }

  Future<void> _sendFix() async {
    _fixRetry?.cancel();
    if (!fixPending) return;
    try {
      await backend.driverBreakdownClear(token);
      if (push) await backend.driverNotify(token);
      await prefs.setBool(_fixPendingKey, false);
      online = true;
    } on NetworkException {
      online = false;
      if (!_disposed) _fixRetry = Timer(const Duration(seconds: kRetrySeconds), _sendFix);
    } on AuthException {
      expired = true;
    } on BackendException catch (e) {
      error = e.message;
    }
    _notify();
  }

  int get interval => prefs.getInt('send_interval') ?? kSendIntervals.first;

  set interval(int seconds) {
    prefs.setInt('send_interval', seconds);
    if (trip != null) _startTimer();
    _notify();
  }

  bool get running => trip != null;

  /// محطات محفوظة على الموبايل ولسا ما وصلت للسيرفر.
  int get pendingStations => [...queue, ?trip].expand((t) => t.events).where((e) => !e.sent).length;

  // ---------- الحضور ----------

  String get _presentKey => 'present_at:$owner';
  String get _presentPendingKey => 'present_pending:$owner';

  /// متى سجّل السواق حضوره لدوام الرحلة الجاية اليوم، أو null.
  DateTime? get presentAt {
    final now = _now();
    for (final at in [DateTime.tryParse(prefs.getString(_presentKey) ?? ''), home?.presentAt]) {
      final t = at?.toLocal();
      if (t != null &&
          t.year == now.year &&
          t.month == now.month &&
          t.day == now.day &&
          dirOfTime(home?.stations ?? const [], t) == nextDir) {
        return t;
      }
    }
    return null;
  }

  Timer? _presentRetry;

  /// «سجّل حضوري»: بينحفظ على الموبايل فوراً، وبينبعت لما يقدر.
  Future<void> markPresent() async {
    if (presentAt != null) return;
    await prefs.setString(_presentKey, _now().toIso8601String());
    await prefs.setBool(_presentPendingKey, true);
    _notify();
    await _sendPresent();
  }

  Future<void> _sendPresent() async {
    _presentRetry?.cancel();
    final at = presentAt;
    if (at == null || !(prefs.getBool(_presentPendingKey) ?? false)) return;
    try {
      await backend.driverPresent(token, _now().difference(at));
      await prefs.setBool(_presentPendingKey, false);
      online = true;
    } on NetworkException {
      online = false;
      if (!_disposed) _presentRetry = Timer(const Duration(seconds: kRetrySeconds), _sendPresent);
    } on AuthException {
      expired = true;
    } on BackendException catch (e) {
      debugPrint('present: ${e.message}');
    }
    _notify();
  }

  // ---------- منبّه الدوام ----------

  String get _shiftKey => 'shift:$owner';

  ShiftPlan get shift {
    final s = prefs.getString(_shiftKey);
    final plan = s == null ? const ShiftPlan() : ShiftPlan.fromJson((jsonDecode(s) as Map).cast());
    // أوقات الحضور اللي حطها المسؤول بتمشي على المنبّه.
    final report = home?.reportMin;
    final back = home?.reportBackMin;
    return plan.copyWith(morning: report, evening: back == null ? null : () => back);
  }

  /// بيرجّع false إذا الإشعارات مرفوضة (المنبّه ما رح يبين).
  Future<bool> setShift(ShiftPlan plan) async {
    final turningOn = plan.on && !shift.on;
    if (turningOn && !await guard.askNotifications()) return false;
    await prefs.setString(_shiftKey, jsonEncode(plan.toJson()));
    await _applyShift();
    _notify();
    return true;
  }

  Future<void> _applyShift() {
    final p = shift;
    return guard.setShiftAlarm(p.on ? p.times : const [], p.days, p.lead);
  }

  Future<void> load() async {
    unawaited(_applyShift());
    _startWatch();
    unawaited(checkDevice());
    var h = prefs.getString(_homeKey);
    if (h != null) home = DriverHome.fromJson((jsonDecode(h) as Map).cast());
    // محفوظ من يوم سقت فيه بدال حدا: بنرجع لخطي، وما بنبعت لموظفينه رسائل.
    if (home?.subFor != null && !home!.isFor(_now())) {
      await prefs.remove(_smsListKey);
      h = prefs.getString('$_homeKey:own');
      if (h != null) home = DriverHome.fromJson((jsonDecode(h) as Map).cast());
    }
    final q = prefs.getString(_queueKey);
    if (q != null) {
      queue.addAll([for (final t in jsonDecode(q) as List) LocalTrip.fromJson((t as Map).cast())]);
    }
    final t = prefs.getString(_tripKey);
    if (t != null) {
      trip = LocalTrip.fromJson((jsonDecode(t) as Map).cast());
    }
    if (trip != null && _isOld(trip!)) {
      // رحلة قديمة ما خلصت (مثلاً من مبارح): بنسكرها بدل ما نكملها.
      final old = trip!..endedAt = trip!.lastFix?.at ?? trip!.startedAt;
      trip = null;
      queue.add(old);
      sms.clear();
      await _save();
      unawaited(guard.tripRunning(false));
      unawaited(guard.clearAlert());
    }
    if (trip != null) {
      // التطبيق تسكر والرحلة شغالة: بنكمل.
      // مهلة جديدة قبل ما نعتبر الباص واقف.
      final fix = trip!.lastFix;
      if (fix != null) _moved = (lat: fix.lat, lng: fix.lng, at: _now());
      final source = sourceFor(trip!.stations);
      error = await _prepare(source);
      if (error == null && trip != null) _listen(source);
      _startTimer();
      _startWatch();
      unawaited(sms.pump());
      // التطبيق انفتح من جديد: التنبيه القديم ما عاد إله لزوم.
      unawaited(guard.clearAlert());
      unawaited(guard.tripRunning(true));
      unawaited(checkDevice());
    }
    _notify();
    await refreshHome();
    if (trip != null || queue.isNotEmpty) await flush();
    if (trip == null && queue.isNotEmpty) _startTimer();
    // رسائل ما خلصت، أو بلاغ عطل ما وصل.
    unawaited(sms.pump());
    if (smsOn) await refreshSims();
    await _sendSmsState();
    await _sendBreakdown();
    await _sendFix();
    await _sendPresent();
  }

  // ---------- الرحلة المنسية ----------

  bool _isOld(LocalTrip t) =>
      _now().difference(t.lastFix?.at ?? t.startedAt) > kResumeLimit || _now().difference(t.startedAt) > kTripMax;

  /// آخر مرة تحرك فيها الباص أكتر من 150 متر، ومن وين.
  ({double lat, double lng, DateTime at})? _moved;

  /// السواق نسي ينهي: بننهيها عشان ما يضل موقعه ينبعت.
  Future<void> endIfForgotten() async {
    final t = trip;
    if (t == null) return;
    final now = _now();
    final atWork = t.stations.length > 1 && t.lastReached == t.stations.length - 1 ? t.timeAt(t.lastReached) : null;
    final still = _moved?.at ?? t.startedAt;
    final String reason;
    if (atWork != null && now.difference(atWork) >= kEndAtWork) {
      reason = t.dir == TripDir.go ? 'وصلت مقر العمل' : 'وصلت آخر محطة';
    } else if (now.difference(still) >= kTripIdle) {
      reason = 'الباص ما تحرك من ${kTripIdle.inMinutes} دقيقة';
    } else if (now.difference(t.startedAt) >= kTripMax) {
      reason = 'صارلها أكتر من ${kTripMax.inHours} ساعات';
    } else {
      return;
    }
    // الإشعار قبل الإرسال، عشان ما يتأخر على نت ضعيف.
    unawaited(guard.notice('انتهت الرحلة لحالها', '$reason، ووقفنا إرسال موقعك'));
    await end();
  }

  Future<void> refreshHome() async {
    try {
      final before = (home?.reportMin, home?.reportBackMin);
      final code = home?.employeeCode;
      home = await backend.driverHome(token);
      if ((home!.reportMin, home!.reportBackMin) != before && shift.on) unawaited(_applyShift());
      final saved = jsonEncode(home!.toJson());
      await prefs.setString(_homeKey, saved);
      if (home!.subFor == null) await prefs.setString('$_homeKey:own', saved);
      online = true;
      // تغيّر الخط (بديل) أو كود الموظفين: الأرقام المحفوظة ما عادت إلهم.
      if (code != null && code != home!.employeeCode) {
        await prefs.remove(_smsListKey);
        if (smsOn) await refreshSms();
      }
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
      if (smsOn) await refreshSims();
      await Future.wait([refreshHome(), if (smsOn) refreshSms()])
          .timeout(const Duration(seconds: 4), onTimeout: () => const []);
      if (trip != null || _disposed) return;
      final h = home;
      if (h == null || h.stations.isEmpty) {
        error = h == null ? 'أول مرة بدها نت، عشان نجيب محطات خطك' : 'لسا ما انضافت محطات لخطك. احكي مع المسؤول';
        return;
      }
      if (smsOn) smsNoPermission = !await guard.smsAllowed();
      await checkDevice();
      if (locationIssue != null && !gpsOff) return; // شاشة المنع بتشرح.
      if (gpsOff) {
        error = 'شغّل الـGPS عشان تبدأ الرحلة';
        return;
      }
      // بدون بيانات بنبدأ بس إذا الرسائل بتوصل الموظفين.
      if (dataOff && dataOffBlock != null) {
        error = dataOffBlock;
        return;
      }
      error = null;
      final dir = nextDir;
      final stations = routeFor(h.stations, dir);
      final source = sourceFor(stations);
      error = await _prepare(source);
      if (error != null) return;
      trip = LocalTrip(id: const Uuid().v4(), startedAt: _now(), stations: List.of(stations), dir: dir);
      await _save();
      // طالما بدأت رحلة، معناه الباص ماشي.
      if (brokenAt != null) unawaited(fixBreakdown(tell: false));
      final round = _recentRound ?? trip!.id;
      sms.newTrip(round);
      if (smsOn) {
        if (_recentRound == null && smsSubs.isNotEmpty) {
          await prefs.setString(_roundKey, '$round|${_now().toIso8601String()}|${trip!.dir.name}');
        }
        sms.send(_startTargets(trip!.stations), smsStartText(h.smsStart, trip!.startedAt));
        unawaited(_sendSmsState());
      }
      _moved = null;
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
      return 'ما قدرنا نشغّل الموقع. اسمح للتطبيق يستعمل موقعك وجرّب كمان مرة';
    }
  }

  void _startWatch() {
    _watch?.cancel();
    _watch = Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(checkDevice());
      unawaited(endIfForgotten());
    });
  }

  /// بيتأكد إنه الـGPS والبيانات مشغلين، وبنبّه السواق إذا انطفوا أثناء الرحلة.
  Future<void> checkDevice() async {
    if (_checking || _disposed) return;
    _checking = true;
    try {
      final g = guard;
      final issue = await g.locationIssue();
      final noGps = issue == LocationIssue.off;
      final noData = !await g.dataOn();
      if (issue == locationIssue && noData == dataOff) return;
      locationIssue = issue;
      final gpsWasOff = gpsOff;
      gpsOff = noGps;
      dataOff = noData;
      if (trip != null) {
        if (noGps || noData) {
          await g.alert(noGps ? 'الـGPS مطفي' : 'بيانات الموبايل مطفية',
              noGps ? 'الموظفين مش شايفين وين الباص. شغّله هلأ' : 'شغّلها عشان يوصل مكانك للموظفين');
        } else if (issue == null) {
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
      error = 'وقف تحديد مكانك. تأكد إنو الـGPS شغال، وبعدين أنهي الرحلة وابدأها من جديد';
      _notify();
    });
  }

  @visibleForTesting
  Future<void> onFix(Fix fix) async {
    final t = trip;
    if (t == null) return;
    if (fix.mock) {
      if (mocked) return;
      mocked = true;
      await guard.alert('موقع وهمي!', 'اطفي تطبيق الموقع الوهمي، الموظفين مش شايفين وين الباص');
      _notify();
      return;
    }
    if (mocked) {
      mocked = false;
      await guard.clearAlert();
    }
    t.lastFix = fix;
    final from = _moved;
    if (from == null || distanceMeters(from.lat, from.lng, fix.lat, fix.lng) > 150) {
      _moved = (lat: fix.lat, lng: fix.lng, at: _now());
    }
    error = null;
    // غادر آخر محطة: بعد عنها أكتر من دائرتها بشوي.
    if (t.lastReached >= 0 && fix.accuracy <= kMaxAccuracyMeters) {
      final s = t.stations[t.lastReached];
      final event = t.events.where((e) => e.stationId == s.id).firstOrNull;
      if (event != null &&
          event.leftAt == null &&
          distanceMeters(s.lat, s.lng, fix.lat, fix.lng) > kStationRadiusMeters + 40) {
        event.leftAt = fix.at;
        _textNextStation(t, t.lastReached);
      }
    }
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

  /// «محطة محطة»: الباص طلع من [from]، فبنخبر موظفين المحطة اللي بعدها.
  void _textNextStation(LocalTrip t, int from) {
    if (!smsOn || smsMode != SmsMode.stations || from + 1 >= t.stations.length) return;
    final next = t.stations[from + 1].id;
    final subs = [for (final s in smsSubs) if (s.stationId == next) s];
    if (subs.isNotEmpty) sms.send(subs, smsNextText(t.stations[from].name));
  }

  Future<void> end() async {
    final t = trip;
    if (t == null) return;
    t.endedAt = _now();
    trip = null;
    _pickedDir = null;
    queue.add(t);
    mocked = false;
    sms.clear();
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
      dir: t.dir,
      gpsOff: identical(t, trip) && gpsOff,
      startedAgo: now.difference(t.startedAt),
      endedAgo: t.endedAt == null ? null : now.difference(t.endedAt!),
      events: [
        for (final e in t.events.where((e) => !e.sent)) (id: e.id, stationId: e.stationId, ago: now.difference(e.at))
      ],
      departures: [
        for (final e in t.events)
          if (e.leftAt != null && !e.leftSent) (stationId: e.stationId, ago: now.difference(e.leftAt!))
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
          final departed = {for (final d in batch.departures) d.stationId};
          for (final e in t.events) {
            if (ids.contains(e.id)) e.sent = true;
            if (departed.contains(e.stationId)) e.leftSent = true;
          }
          // إذا انتهت الرحلة أثناء الإرسال، بتنبعت النهاية بالدورة الجاية.
          if (ended) queue.remove(t);
          online = true;
          lastSentAt = _now();
          if (!ended) unawaited(_notifyRiders(t));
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
    sms.stop();
    _brokenRetry?.cancel();
    _fixRetry?.cancel();
    _presentRetry?.cancel();
    super.dispose();
  }
}
