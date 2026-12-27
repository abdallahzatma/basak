import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config.dart';
import '../core/phone.dart';
import '../core/direction.dart';
import '../core/sms_text.dart';
import '../models.dart';
import 'backend.dart';

/// وضع التجربة: كل البيانات على نفس الموبايل، بدون سيرفر.
class DemoBackend implements Backend {
  DemoBackend(this.prefs, {DateTime Function()? now}) : _now = now ?? DateTime.now {
    final saved = prefs.getString(_key);
    // النسخة من JSON بتضمن إنه الأنواع نفسها أول مرة وبعدين.
    _db = (jsonDecode(saved ?? jsonEncode(_seed())) as Map).cast<String, dynamic>();
  }

  static const _key = 'demo_db';
  static const adminPhone = '0500000000';
  static const adminCode = '000000';
  static const driverPhone = '0500000001';
  static const driverCode = '111111';

  final SharedPreferences prefs;
  final DateTime Function() _now;
  late Map<String, dynamic> _db;

  /// زر «للتجربة: اقطع النت».
  bool offline = false;

  static Map<String, dynamic> _seed() {
    Map<String, dynamic> st(String id, String name, double lat, double lng) =>
        {'id': id, 'name': name, 'lat': lat, 'lng': lng};
    return {
      'lines': [
        {
          'id': 'line-morning',
          'name': 'خط الصبح',
          'version': 1,
          'stations': [
            st('s1', 'نقطة الانطلاق', 31.9000, 35.2000),
            st('s2', 'محطة 1', 31.9045, 35.2060),
            st('s3', 'محطة 2', 31.9095, 35.2095),
            st('s4', 'محطة 3', 31.9120, 35.2170),
            st('s5', 'مكان الشغل', 31.9170, 35.2220),
          ],
        },
        {
          'id': 'line-evening',
          'name': 'خط المسا',
          'version': 1,
          'stations': [
            st('e1', 'مكان الشغل', 31.9170, 35.2220),
            st('e2', 'محطة 3', 31.9120, 35.2170),
            st('e3', 'محطة 1', 31.9045, 35.2060),
            st('e4', 'نقطة الانطلاق', 31.9000, 35.2000),
          ],
        },
      ],
      'drivers': [
        {
          'id': 'd1',
          'name': 'السواق 1',
          'phone': driverPhone,
          'login_code': driverCode,
          'employee_code': '482715',
          'line_id': 'line-morning',
        },
        {
          'id': 'd2',
          'name': 'السواق 2',
          'phone': '0500000002',
          'login_code': '222222',
          'employee_code': '615324',
          'line_id': 'line-evening',
        },
      ],
      'trips': <String, dynamic>{},
    };
  }


  Future<void> _save() => prefs.setString(_key, jsonEncode(_db));

  void _net() {
    if (offline) throw NetworkException();
  }

  List<Map<String, dynamic>> _list(String key) => (_db[key] as List).cast<Map<String, dynamic>>();

  Map<String, dynamic> get _trips => _db['trips'] as Map<String, dynamic>;

  Map<String, dynamic>? _find(String key, bool Function(Map<String, dynamic>) test) =>
      _list(key).where(test).firstOrNull;

  Map<String, dynamic> _driver(String token) {
    _net();
    final d = _find('drivers', (d) => 'driver:${d['id']}' == token);
    if (d == null) throw AuthException();
    return d;
  }

  void _admin(String token) {
    _net();
    if (token != 'admin') throw AuthException();
  }

  Map<String, dynamic> _line(String id) => _find('lines', (l) => l['id'] == id)!;

  List<Map<String, dynamic>> _stations(Map<String, dynamic> line) =>
      (line['stations'] as List).cast<Map<String, dynamic>>();

  /// سواقين اليوم البدلا: {يوم: {صاحب الخط: البديل}}.
  Map<String, dynamic> get _subs => (_db['subs'] ??= <String, dynamic>{}) as Map<String, dynamic>;

  Map<String, dynamic> _subsOn(DateTime day) => (_subs[dayKey(day)] ??= <String, dynamic>{}) as Map<String, dynamic>;

  /// على مين بيشتغل هالسواق بهاليوم: حاله، أو اللي ساق بداله.
  Map<String, dynamic> _actingOn(Map<String, dynamic> me, DateTime day) {
    final owner = _subsOn(day).entries.where((e) => e.value == me['id']).firstOrNull?.key;
    return owner == null ? me : _find('drivers', (d) => d['id'] == owner) ?? me;
  }

  Map<String, dynamic> _acting(String token) => _actingOn(_driver(token), _now());

  /// بوضع التجربة كل الأيام دوام لحد ما المسؤول يغيّرها.
  List<int> _workDays(Map<String, dynamic> line) =>
      [for (final d in (line['work_days'] as List? ?? const [1, 2, 3, 4, 5, 6, 7])) d as int];

  String? _off(Map<String, dynamic> line) => line['holiday_on'] == dayKey(_now())
      ? 'holiday'
      : _workDays(line).contains(_now().weekday)
          ? null
          : 'weekly';

  /// رمز الموظف بيتغير معناه لما ينعمل كود جديد.
  static String _riderToken(Map<String, dynamic> d) =>
      'rider:${d['id']}${d['code_gen'] == null ? '' : '#${d['code_gen']}'}';

  @override
  Future<StaffSession> staffLogin(String phone, String code) async {
    _net();
    if (phone == adminPhone && code == adminCode) {
      return const StaffSession(token: 'admin', role: Role.admin, name: 'المسؤول');
    }
    final d = _find('drivers', (d) => d['phone'] == phone && d['login_code'] == code);
    if (d == null) throw BackendException(backendMessage('bad_login'));
    return StaffSession(token: 'driver:${d['id']}', role: Role.driver, name: d['name'] as String);
  }

  @override
  Future<void> staffLogout(String token) async {}

  Map<String, dynamic> get _sms => (_db['sms_numbers'] ??= <String, dynamic>{}) as Map<String, dynamic>;

  String _text(String key) =>
      (_db[key] as String?) ?? (key == 'sms_start' ? kSmsStartDefault : kSmsBrokenDefault);

  @override
  Future<AdminReport> adminReport(String token, DateTime from, DateTime to) async {
    _admin(token);
    final end = DateTime(to.year, to.month, to.day + 1);
    bool inside(String iso) {
      final t = DateTime.parse(iso).toLocal();
      return !t.isBefore(from) && t.isBefore(end);
    }

    String name(Map<String, dynamic> line, String id) =>
        _stations(line).where((s) => s['id'] == id).firstOrNull?['name'] as String? ?? '';
    final trips = [
      for (final t in _trips.values.cast<Map<String, dynamic>>())
        if (inside(t['started_at'] as String) && _find('drivers', (d) => d['id'] == t['driver_id']) != null) t
    ]..sort((a, b) => (a['started_at'] as String).compareTo(b['started_at'] as String));
    return AdminReport.fromJson({
      'trips': [
        for (final t in trips)
          () {
            final d = _find('drivers', (d) => d['id'] == t['driver_id'])!;
            final line = _line(d['line_id'] as String);
            final events = (t['events'] as List).cast<Map>().toList()
              ..sort((a, b) => (a['at'] as String).compareTo(b['at'] as String));
            return {
              'driver': d['name'],
              'by': t['by_id'] == null || t['by_id'] == t['driver_id']
                  ? null
                  : _find('drivers', (x) => x['id'] == t['by_id'])?['name'],
              'line': line['name'],
              'dir': t['dir'],
              'started_at': t['started_at'],
              'stops': [
                for (final e in events)
                  {'name': name(line, e['station_id'] as String), 'at': e['at'], 'left_at': e['left_at']}
              ],
              'present_at': _presentToday(d),
            };
          }()
      ],
      'breakdowns': [
        for (final b in (_db['breakdowns'] as List? ?? const []).cast<Map>())
          if (inside(b['at'] as String)) {'driver': b['driver'], 'at': b['at'], 'fixed_at': b['fixed_at']}
      ],
    });
  }

  @override
  Future<void> adminSetSms(String token, String start, String broken) async {
    _admin(token);
    for (final (key, value) in [('sms_start', start.trim()), ('sms_broken', broken.trim())]) {
      if (value.isEmpty) {
        _db.remove(key);
      } else {
        _db[key] = value;
      }
    }
    await _save();
  }

  @override
  Future<void> driverBreakdown(String token, Duration ago) async {
    final d = _acting(token);
    final at = _now().subtract(ago);
    d['broken_at'] = at.toUtc().toIso8601String();
    final log = (_db['breakdowns'] ??= <dynamic>[]) as List;
    final day = at.toIso8601String().substring(0, 10);
    final existing = log.cast<Map>().where((b) => b['driver_id'] == d['id'] && b['day'] == day).firstOrNull;
    if (existing == null) {
      log.add({'driver_id': d['id'], 'driver': d['name'], 'day': day, 'at': at.toUtc().toIso8601String()});
    } else {
      existing.remove('fixed_at');
    }
    await _save();
  }

  @override
  Future<void> driverBreakdownClear(String token) async {
    final d = _acting(token);
    d.remove('broken_at');
    for (final b in (_db['breakdowns'] as List? ?? const []).cast<Map>()) {
      if (b['driver_id'] == d['id']) b['fixed_at'] ??= _now().toUtc().toIso8601String();
    }
    await _save();
  }

  /// للاختبارات: كم مرة انطلب إرسال إشعارات.
  int notified = 0;
  final Map<String, (String, String)> pushTokens = {};

  @override
  Future<void> riderPushSet(String riderToken, String pushToken, String stationId) async {
    _net();
    pushTokens[riderToken] = (pushToken, stationId);
  }

  @override
  Future<void> driverNotify(String token) async {
    _net();
    notified++;
  }

  @override
  Future<void> riderPushOff(String riderToken) async {
    _net();
    pushTokens.remove(riderToken);
  }

  /// للاختبارات: آخر اختيار إشعار لكل موظف.
  final Map<String, (String, int)> alerts = {};

  @override
  Future<void> riderAlertSet(String riderToken, String alert, int walkMinutes) async {
    _net();
    alerts[riderToken] = (alert, walkMinutes);
  }

  @override
  Future<void> driverPresent(String token, Duration ago) async {
    _driver(token)['present_at'] = _now().subtract(ago).toUtc().toIso8601String();
    await _save();
  }

  @override
  Future<void> adminSetContact(String token, String phone) async {
    _admin(token);
    if (phone.isEmpty) {
      _db.remove('contact_phone');
    } else {
      _db['contact_phone'] = phone;
    }
    await _save();
  }

  String? _presentToday(Map<String, dynamic> driver) {
    final at = DateTime.tryParse(driver['present_at'] as String? ?? '')?.toLocal();
    final now = _now();
    return at != null && at.year == now.year && at.month == now.month && at.day == now.day
        ? driver['present_at'] as String
        : null;
  }

  @override
  Future<void> driverSmsState(String token, bool on) async {
    _acting(token)['sms_on'] = on;
    await _save();
  }

  @override
  Future<String> adminResetCode(String token, String driverId) async {
    _admin(token);
    final d = _find('drivers', (d) => d['id'] == driverId);
    if (d == null) throw BackendException(backendMessage('bad_input'));
    final code = _digits(6);
    d['login_code'] = code;
    await _save();
    return code;
  }

  @override
  Future<void> adminSetStationTimes(String token, String stationId, int? arrive, int? depart) async {
    _admin(token);
    final line = _lineOfStation(stationId);
    _stations(line).firstWhere((s) => s['id'] == stationId).addAll({'arrive': arrive, 'depart': depart});
    await _changed(line);
  }

  @override
  Future<void> adminSetStationBackTimes(String token, String stationId, int? arrive, int? depart) async {
    _admin(token);
    final line = _lineOfStation(stationId);
    _stations(line).firstWhere((s) => s['id'] == stationId).addAll({'back_arrive': arrive, 'back_depart': depart});
    await _changed(line);
  }

  @override
  Future<void> adminSetLineReportBack(String token, String lineId, int? report) async {
    _admin(token);
    _line(lineId)['report_back_min'] = report;
    await _save();
  }

  @override
  Future<void> adminSetLineReport(String token, String lineId, int? report) async {
    _admin(token);
    _line(lineId)['report_min'] = report;
    await _save();
  }

  @override
  Future<List<SmsSub>> driverSmsList(String token) async {
    final d = _acting(token);
    return [
      for (final v in _sms.values)
        if ((v as Map)['driver_id'] == d['id']) SmsSub.fromJson(v.cast<String, dynamic>())
    ];
  }

  @override
  Future<List<SmsSub>> adminSmsList(String token) async {
    _admin(token);
    return [for (final v in _sms.values) SmsSub.fromJson((v as Map).cast<String, dynamic>())];
  }

  @override
  Future<void> adminSmsAdd(String token, String driverId, String name, String phone, String stationId) async {
    _admin(token);
    if (normalizeMobile(phone) != phone) throw BackendException(backendMessage('bad_phone'));
    if (_sms.values.any((v) => (v as Map)['driver_id'] == driverId && v['phone'] == phone)) {
      throw BackendException(backendMessage('sms_dup'));
    }
    final id = const Uuid().v4();
    _sms[id] = {'id': id, 'driver_id': driverId, 'name': name.trim(), 'phone': phone, 'station_id': stationId};
    await _save();
  }

  @override
  Future<void> adminSmsRemove(String token, String id) async {
    _admin(token);
    _sms.remove(id);
    await _save();
  }

  @override
  Future<RiderLink> riderJoin(String employeeCode) async {
    _net();
    final d = _find('drivers', (d) => d['employee_code'] == employeeCode);
    if (d == null) throw BackendException(backendMessage('bad_code'));
    d['riders'] = (d['riders'] as int? ?? 0) + 1;
    await _save();
    return RiderLink(
      token: _riderToken(d),
      driverName: d['name'] as String,
      lineName: _line(d['line_id'] as String)['name'] as String,
    );
  }

  Map<String, dynamic>? _latestTrip(String driverId) {
    final mine = _trips.values.cast<Map<String, dynamic>>().where((t) => t['driver_id'] == driverId).toList()
      ..sort((a, b) => (a['started_at'] as String).compareTo(b['started_at'] as String));
    return mine.lastOrNull;
  }

  /// الوسيط لكل مقطع من آخر 10 رحلات على الخط (مثل schema.sql).
  List<int?> _typical(Map<String, dynamic> line, [TripDir dir = TripDir.go]) {
    final stations = dir == TripDir.go ? _stations(line) : _stations(line).reversed.toList();
    final drivers = {for (final d in _list('drivers')) if (d['line_id'] == line['id']) d['id']};
    final trips = _trips.values
        .cast<Map<String, dynamic>>()
        .where((t) => drivers.contains(t['driver_id']) && tripDir(t['dir']) == dir)
        .toList()
      ..sort((a, b) => (b['started_at'] as String).compareTo(a['started_at'] as String));
    final times = [
      for (final t in trips.take(10))
        {for (final e in t['events'] as List) (e as Map)['station_id']: DateTime.parse(e['at'] as String)}
    ];
    return [
      for (var i = 0; i + 1 < stations.length; i++)
        _median([
          for (final t in times)
            if (t[stations[i]['id']] != null && t[stations[i + 1]['id']] != null)
              t[stations[i + 1]['id']]!.difference(t[stations[i]['id']]!).inSeconds
        ]..removeWhere((s) => s < 10 || s > 7200))
    ];
  }

  static int? _median(List<int> values) {
    if (values.isEmpty) return null;
    values.sort();
    final m = values.length ~/ 2;
    return values.length.isOdd ? values[m] : (values[m - 1] + values[m]) ~/ 2;
  }

  @override
  Future<RiderSnapshot> riderSnapshot(String riderToken, int? knownVersion) async {
    _net();
    final d = _find('drivers', (d) => _riderToken(d) == riderToken);
    if (d == null) throw AuthException();
    final line = _line(d['line_id'] as String);
    final trip = _latestTrip(d['id'] as String);
    final version = line['version'] as int;
    final broken = _brokenToday(d, trip);
    return RiderSnapshot(
      contactPhone: _db['contact_phone'] as String?,
      smsOn: d['sms_on'] as bool?,
      brokenAt: broken,
      brokenText: broken == null ? null : _text('sms_broken'),
      serverNow: _now(),
      lineName: line['name'] as String,
      version: version,
      stations: knownVersion == version ? null : stationsFromJson(line['stations']),
      trip: trip == null ? null : TripInfo.fromJson(trip),
      typical: _typical(line),
      typicalBack: _typical(line, TripDir.back),
      off: _off(line),
      driver: (_find('drivers', (x) => x['id'] == _subsOn(_now())[d['id']]) ?? d)['name'] as String,
    );
  }

  @override
  Future<DriverHome> driverHome(String token) async {
    final me = _driver(token);
    final d = _actingOn(me, _now());
    final line = _line(d['line_id'] as String);
    final subBy = _subsOn(_now())[me['id']] as String?;
    return DriverHome(
      day: dayKey(_now()),
      subFor: d == me ? null : d['name'] as String,
      subBy: subBy == null ? null : _find('drivers', (d) => d['id'] == subBy)?['name'] as String?,
      off: _off(line),
      driverName: me['name'] as String,
      lineName: line['name'] as String,
      employeeCode: d['employee_code'] as String,
      stations: stationsFromJson(line['stations']),
      smsStart: _text('sms_start'),
      smsBroken: _text('sms_broken'),
      reportMin: line['report_min'] as int?,
      reportBackMin: line['report_back_min'] as int?,
      presentAt: DateTime.tryParse(_presentToday(me) ?? ''),
    );
  }

  DateTime? _brokenToday(Map<String, dynamic> driver, Map<String, dynamic>? trip) {
    final at = DateTime.tryParse(driver['broken_at'] as String? ?? '')?.toLocal();
    final now = _now();
    if (at == null || at.year != now.year || at.month != now.month || at.day != now.day) return null;
    if (trip != null && DateTime.parse(trip['started_at'] as String).isAfter(at)) return null;
    return at;
  }

  @override
  Future<void> driverSync(String token, SyncBatch batch) async {
    final me = _driver(token);
    final now = _now();
    String iso(Duration before) => now.subtract(before).toUtc().toIso8601String();
    final trip = _trips.putIfAbsent(
      batch.tripId,
      () => <String, dynamic>{
        'driver_id': _actingOn(me, now.subtract(batch.startedAgo))['id'],
        'by_id': me['id'],
        'dir': batch.dir.name,
        'started_at': iso(batch.startedAgo),
        'ended_at': null,
        'events': <dynamic>[],
        'lat': null,
        'lng': null,
        'pos_at': null,
      },
    ) as Map<String, dynamic>;
    if (batch.endedAgo != null) trip['ended_at'] ??= iso(batch.endedAgo!);
    trip['gps_off'] = batch.gpsOff;
    final events = trip['events'] as List;
    for (final e in batch.events) {
      if (events.any((x) => (x as Map)['station_id'] == e.stationId)) continue;
      events.add({'station_id': e.stationId, 'at': iso(e.ago)});
    }
    for (final departure in batch.departures) {
      for (final x in events.cast<Map>()) {
        if (x['station_id'] == departure.stationId) x['left_at'] ??= iso(departure.ago);
      }
    }
    final p = batch.position;
    if (p != null) {
      final at = iso(p.ago);
      if (trip['pos_at'] == null || at.compareTo(trip['pos_at'] as String) > 0) {
        trip.addAll({'lat': p.lat, 'lng': p.lng, 'pos_at': at});
      }
    }
    await _save();
  }

  @override
  Future<AdminOverview> adminOverview(String token) async {
    _admin(token);
    return AdminOverview.fromJson({
      'sms_start': _text('sms_start'),
      'sms_broken': _text('sms_broken'),
      'lines': [
        for (final l in _list('lines'))
          {...l, 'work_days': _workDays(l), 'holiday': l['holiday_on'] == dayKey(_now())}
      ],
      'contact_phone': _db['contact_phone'],
      'drivers': [
        for (final d in _list('drivers'))
          {
            ...d,
            'line_name': _line(d['line_id'] as String)['name'],
            'on_road': _latestTrip(d['id'] as String) != null && _latestTrip(d['id'] as String)!['ended_at'] == null,
            'present_at': _presentToday(d),
            'sub_id': _subsOn(_now())[d['id']],
            'sub_name': _find('drivers', (x) => x['id'] == _subsOn(_now())[d['id']])?['name'],
            'last_start': _latestTrip(d['id'] as String)?['started_at'],
            'last_dir': _latestTrip(d['id'] as String)?['dir'],
            'last_station_id': (_latestTrip(d['id'] as String)?['events'] as List?)?.lastOrNull?['station_id'],
            'last_at': (_latestTrip(d['id'] as String)?['events'] as List?)?.lastOrNull?['at'],
          }
      ],
    });
  }

  @override
  Future<void> driverSetHoliday(String token, bool on) async {
    final d = _acting(token);
    final shared = _list('drivers').any((x) => x['id'] != d['id'] && x['line_id'] == d['line_id'] && (x['riders'] as int? ?? 0) > 0);
    if (shared) throw BackendException(backendMessage('line_shared'));
    _line(d['line_id'] as String)['holiday_on'] = on ? dayKey(_now()) : null;
    await _save();
  }

  @override
  Future<String> driverNewEmployeeCode(String token) async {
    final me = _driver(token);
    if (_actingOn(me, _now()) != me) throw BackendException(backendMessage('sub_no_code'));
    return adminNewEmployeeCode('admin', me['id'] as String);
  }

  @override
  Future<void> adminSetSub(String token, String driverId, String? subId) async {
    _admin(token);
    final today = _subsOn(_now());
    if (subId == null || subId == driverId) {
      today.remove(driverId);
    } else {
      if (today.entries.any((e) => e.value == subId && e.key != driverId)) {
        throw BackendException(backendMessage('sub_busy'));
      }
      today[driverId] = subId;
    }
    await _save();
  }

  @override
  Future<String> adminNewEmployeeCode(String token, String driverId) async {
    _admin(token);
    final d = _find('drivers', (d) => d['id'] == driverId);
    if (d == null) throw BackendException(backendMessage('bad_input'));
    final old = d['employee_code'];
    var code = _digits(kEmployeeCodeLength);
    while (code == old || _find('drivers', (d) => d['employee_code'] == code) != null) {
      code = _digits(kEmployeeCodeLength);
    }
    pushTokens.remove(_riderToken(d));
    d
      ..['employee_code'] = code
      ..['code_gen'] = (d['code_gen'] as int? ?? 0) + 1
      ..['riders'] = 0;
    await _save();
    return code;
  }

  @override
  Future<void> adminSetWorkDays(String token, String lineId, List<int> days) async {
    _admin(token);
    if (days.isEmpty) throw BackendException(backendMessage('bad_input'));
    _line(lineId)['work_days'] = days;
    await _save();
  }

  @override
  Future<void> adminSetHoliday(String token, String lineId, bool on) async {
    _admin(token);
    _line(lineId)['holiday_on'] = on ? dayKey(_now()) : null;
    await _save();
  }

  @override
  Future<void> adminPushSet(String token, String pushToken) async => _admin(token);

  /// للاختبارات: كم مرة انطلبت تنبيهات الخط.
  int lineNotified = 0;

  @override
  Future<void> lineNotify() async {
    _net();
    lineNotified++;
  }

  @override
  Future<void> adminAddLine(String token, String name) async {
    _admin(token);
    if (name.trim().isEmpty) throw BackendException(backendMessage('bad_input'));
    (_db['lines'] as List)
        .add(<String, dynamic>{'id': const Uuid().v4(), 'name': name.trim(), 'version': 1, 'stations': <dynamic>[]});
    await _save();
  }

  String _digits(int n) {
    final r = Random.secure();
    return List.generate(n, (_) => r.nextInt(10)).join();
  }

  @override
  Future<NewDriverCodes> adminAddDriver(String token, String name, String phone, String lineId) async {
    _admin(token);
    if (name.trim().isEmpty || phone.length < 9) throw BackendException(backendMessage('bad_input'));
    if (phone == adminPhone || _find('drivers', (d) => d['phone'] == phone) != null) {
      throw BackendException(backendMessage('phone_taken'));
    }
    final login = _digits(kStaffCodeLength);
    var employee = _digits(kEmployeeCodeLength);
    while (_find('drivers', (d) => d['employee_code'] == employee) != null) {
      employee = _digits(kEmployeeCodeLength);
    }
    (_db['drivers'] as List).add(<String, dynamic>{
      'id': const Uuid().v4(),
      'name': name.trim(),
      'phone': phone,
      'login_code': login,
      'employee_code': employee,
      'line_id': lineId,
    });
    await _save();
    return NewDriverCodes(loginCode: login, employeeCode: employee);
  }

  @override
  Future<void> adminDeleteDriver(String token, String driverId) async {
    _admin(token);
    (_db['drivers'] as List).removeWhere((d) => (d as Map)['id'] == driverId);
    _trips.removeWhere((_, t) => (t as Map)['driver_id'] == driverId);
    await _save();
  }

  Map<String, dynamic> _lineOfStation(String stationId) =>
      _list('lines').firstWhere((l) => _stations(l).any((s) => s['id'] == stationId));

  Future<void> _changed(Map<String, dynamic> line) {
    line['version'] = (line['version'] as int) + 1;
    return _save();
  }

  @override
  Future<void> adminRenameLine(String token, String lineId, String name) async {
    _admin(token);
    if (name.trim().isEmpty) throw BackendException(backendMessage('bad_input'));
    final line = _line(lineId)..['name'] = name.trim();
    await _changed(line);
  }

  @override
  Future<void> adminDeleteLine(String token, String lineId, {String? moveTo}) async {
    _admin(token);
    final line = _find('lines', (l) => l['id'] == lineId);
    if (line == null) return;
    if (_stations(line).isNotEmpty) throw BackendException(backendMessage('line_has_stations'));
    final drivers = [for (final d in _list('drivers')) if (d['line_id'] == lineId) d];
    if (drivers.isNotEmpty) {
      final to = _find('lines', (l) => l['id'] == moveTo && l['id'] != lineId);
      if (to == null) throw BackendException(backendMessage('line_has_drivers'));
      for (final d in drivers) {
        d['line_id'] = moveTo;
      }
      final a = to['version'] as int? ?? 1, b = line['version'] as int? ?? 1;
      to['version'] = a > b ? a : b;
      await _changed(to);
    }
    (_db['lines'] as List).removeWhere((l) => (l as Map)['id'] == lineId);
    await _save();
  }

  @override
  Future<void> adminAddStation(String token, String lineId, String name, double lat, double lng) async {
    _admin(token);
    if (name.trim().isEmpty) throw BackendException(backendMessage('bad_input'));
    final line = _line(lineId);
    (line['stations'] as List)
        .add(<String, dynamic>{'id': const Uuid().v4(), 'name': name.trim(), 'lat': lat, 'lng': lng});
    await _changed(line);
  }

  @override
  Future<void> adminUpdateStation(String token, String stationId, String name, double lat, double lng) async {
    _admin(token);
    if (name.trim().isEmpty) throw BackendException(backendMessage('bad_input'));
    final line = _lineOfStation(stationId);
    final s = _stations(line).firstWhere((s) => s['id'] == stationId);
    s.addAll({'name': name.trim(), 'lat': lat, 'lng': lng});
    await _changed(line);
  }

  @override
  Future<void> adminMoveStation(String token, String stationId, int delta) async {
    _admin(token);
    final line = _lineOfStation(stationId);
    final list = line['stations'] as List;
    final i = list.indexWhere((s) => (s as Map)['id'] == stationId);
    final j = i + delta;
    if (j < 0 || j >= list.length) return;
    final item = list.removeAt(i);
    list.insert(j, item);
    await _changed(line);
  }

  @override
  Future<void> adminDeleteStation(String token, String stationId) async {
    _admin(token);
    final line = _lineOfStation(stationId);
    (line['stations'] as List).removeWhere((s) => (s as Map)['id'] == stationId);
    await _changed(line);
  }

  @override
  Future<int> adminCopyStations(String token, List<String> stationIds, String lineId, {required bool move}) async {
    _admin(token);
    final ids = stationIds.toSet();
    final from = ids.isEmpty ? null : _lineOfStation(ids.first);
    final to = _line(lineId);
    final picked = from == null ? const <Map<String, dynamic>>[] : [for (final s in _stations(from)) if (ids.contains(s['id'])) s];
    if (from == null || from['id'] == to['id'] || picked.length != ids.length) {
      throw BackendException(backendMessage('bad_input'));
    }
    final added = [
      for (final s in picked) move ? s : <String, dynamic>{...s, 'id': const Uuid().v4()}
    ];
    var unassigned = 0;
    if (move) {
      (from['stations'] as List).removeWhere((s) => ids.contains((s as Map)['id']));
      for (final n in _sms.values.cast<Map>().toList()) {
        final d = _find('drivers', (x) => x['id'] == n['driver_id']);
        if (ids.contains(n['station_id']) && d?['line_id'] == from['id']) {
          _sms[n['id'] as String] = <String, dynamic>{...n.cast<String, dynamic>(), 'station_id': null};
          unassigned++;
        }
      }
      await _changed(from);
    }
    final list = to['stations'] as List;
    list.insertAll(list.length >= 2 ? list.length - 1 : list.length, added);
    await _changed(to);
    return unassigned;
  }
}
