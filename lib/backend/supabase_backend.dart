import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../models.dart';
import 'backend.dart';

/// بيكلم دوال قاعدة البيانات (supabase/schema.sql) بطلبات HTTP صغيرة.
class SupabaseBackend implements Backend {
  SupabaseBackend(this.url, this.anonKey, {http.Client? client, this.timeout = const Duration(seconds: 20), this.maxTimeout = const Duration(seconds: 90)})
      : _client = client ?? defaultClient(),
        _patience = timeout;

  /// بنخلي الاتصال مفتوح بين الطلبات: فتح اتصال HTTPS جديد بكلف حوالي 5 كيلو
  /// من الحزمة، أكتر من الطلب نفسه. الافتراضي 15 ثانية وما بكفي لمدد 30 و60.
  static http.Client defaultClient() => IOClient(HttpClient()
    ..idleTimeout = const Duration(seconds: 120)
    ..connectionTimeout = const Duration(seconds: 90));

  /// على نت ميت تقريباً، فتح الاتصال لحاله بياخد أكتر من 20 ثانية. بعد كل
  /// انتهاء مهلة بنصبر أكتر، وأول ما ينجح طلب بنرجع للمهلة العادية.
  final Duration timeout;
  final Duration maxTimeout;
  Duration _patience;

  final String url;
  final String anonKey;
  final http.Client _client;

  Future<Object?> _rpc(String fn, Map<String, dynamic> args) async {
    final http.Response res;
    // إذا النت علّق بنلغي الطلب نفسه، مش بس بنبطل نستناه.
    final abort = Completer<void>();
    final timer = Timer(_patience, () {
      final longer = _patience * 2;
      _patience = longer > maxTimeout ? maxTimeout : longer;
      abort.complete();
    });
    try {
      final request = http.AbortableRequest('POST', Uri.parse('$url/rest/v1/rpc/$fn'), abortTrigger: abort.future)
        ..followRedirects = false
        ..headers.addAll({
          'apikey': anonKey,
          // مفاتيح sb_publishable_ مش JWT، فبتنبعت بـ apikey بس.
          if (anonKey.startsWith('eyJ')) 'Authorization': 'Bearer $anonKey',
          'Content-Type': 'application/json',
        })
        ..body = jsonEncode(args);
      res = await http.Response.fromStream(await _client.send(request));
      _patience = timeout;
    } catch (_) {
      throw NetworkException();
    } finally {
      timer.cancel();
    }
    final status = res.statusCode;
    // تحويل (3xx) يعني غالباً صفحة شركة الاتصالات لما تخلص الحزمة. لو حسبناه
    // نجاح بنمسح محطات ما وصلت للسيرفر.
    if (status < 200 || (status >= 300 && status < 400) || status == 408 || status == 429 || status >= 500) {
      throw NetworkException();
    }
    final Object? body;
    try {
      body = res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      throw NetworkException(); // صفحة من شبكة واي فاي مثلاً
    }
    if (res.statusCode >= 400) {
      final message = body is Map ? '${body['message']}' : '';
      if (message == 'unauthorized') throw AuthException();
      throw BackendException(backendMessage(message));
    }
    if (body is Map && body['error'] != null) throw BackendException(backendMessage('${body['error']}'));
    return body;
  }

  Future<Map<String, dynamic>> _map(String fn, Map<String, dynamic> args) async =>
      ((await _rpc(fn, args)) as Map).cast<String, dynamic>();

  @override
  Future<StaffSession> staffLogin(String phone, String code) async =>
      StaffSession.fromJson(await _map('staff_login', {'p_phone': phone, 'p_code': code}));

  @override
  Future<void> staffLogout(String token) => _rpc('staff_logout', {'p_token': token});

  @override
  Future<RiderLink> riderJoin(String employeeCode) async =>
      RiderLink.fromJson(await _map('rider_join', {'p_code': employeeCode}));

  @override
  Future<RiderSnapshot> riderSnapshot(String riderToken, int? knownVersion) async => RiderSnapshot.fromJson(
      await _map('rider_snapshot', {'p_token': riderToken, 'p_known_version': knownVersion}));

  @override
  Future<void> riderPushSet(String riderToken, String pushToken, String stationId) =>
      _rpc('rider_push_set', {'p_token': riderToken, 'p_fcm_token': pushToken, 'p_station_id': stationId});

  @override
  Future<void> riderPushOff(String riderToken) => _rpc('rider_push_off', {'p_token': riderToken});

  @override
  Future<void> riderAlertSet(String riderToken, String alert, int walkMinutes) =>
      _rpc('rider_alert_set', {'p_token': riderToken, 'p_alert': alert, 'p_walk': walkMinutes});

  @override
  Future<void> driverPresent(String token, Duration ago) =>
      _rpc('driver_present', {'p_token': token, 'p_ago_ms': ago.inMilliseconds});

  @override
  Future<void> adminSetContact(String token, String phone) =>
      _rpc('admin_set_contact', {'p_token': token, 'p_phone': phone});

  @override
  Future<void> driverSmsState(String token, bool on) => _rpc('driver_sms_state', {'p_token': token, 'p_on': on});

  @override
  Future<String> adminResetCode(String token, String driverId) async =>
      (await _map('admin_reset_code', {'p_token': token, 'p_driver_id': driverId}))['login_code'] as String;

  @override
  Future<void> adminSetStationBackTimes(String token, String stationId, int? arrive, int? depart) => _rpc(
      'admin_set_station_back_times', {'p_token': token, 'p_station_id': stationId, 'p_arrive': arrive, 'p_depart': depart});

  @override
  Future<void> adminSetLineReportBack(String token, String lineId, int? report) =>
      _rpc('admin_set_line_report_back', {'p_token': token, 'p_line_id': lineId, 'p_report': report});

  @override
  Future<void> adminSetStationTimes(String token, String stationId, int? arrive, int? depart) => _rpc(
      'admin_set_station_times', {'p_token': token, 'p_station_id': stationId, 'p_arrive': arrive, 'p_depart': depart});

  @override
  Future<void> adminSetLineReport(String token, String lineId, int? report) =>
      _rpc('admin_set_line_report', {'p_token': token, 'p_line_id': lineId, 'p_report': report});

  @override
  Future<void> driverNotify(String token) => _notify({'token': token});

  @override
  Future<void> lineNotify() => _notify({'cron': true});

  Future<void> _notify(Map<String, Object> body) async {
    try {
      await _client
          .post(Uri.parse('$url/functions/v1/notify'),
              headers: {'apikey': anonKey, 'Content-Type': 'application/json'}, body: jsonEncode(body))
          .timeout(maxTimeout);
    } catch (_) {
      throw NetworkException();
    }
  }

  @override
  Future<void> driverSetHoliday(String token, bool on) async {
    final res = await _rpc('driver_set_holiday', {'p_token': token, 'p_on': on});
    if (res is Map && res['error'] != null) throw BackendException(backendMessage('${res['error']}'));
  }

  @override
  Future<String> driverNewEmployeeCode(String token) async {
    final res = await _rpc('driver_new_employee_code', {'p_token': token});
    if (res is Map && res['error'] != null) throw BackendException(backendMessage('${res['error']}'));
    return (res as Map)['employee_code'] as String;
  }

  @override
  Future<void> adminSetSub(String token, String driverId, String? subId) async {
    final res = await _rpc('admin_set_sub', {'p_token': token, 'p_driver_id': driverId, 'p_sub_id': subId});
    if (res is Map && res['error'] != null) throw BackendException(backendMessage('${res['error']}'));
  }

  @override
  Future<String> adminNewEmployeeCode(String token, String driverId) async {
    final res = await _rpc('admin_new_employee_code', {'p_token': token, 'p_driver_id': driverId});
    return (res as Map)['employee_code'] as String;
  }

  @override
  Future<void> adminSetWorkDays(String token, String lineId, List<int> days) =>
      _rpc('admin_set_work_days', {'p_token': token, 'p_line_id': lineId, 'p_days': days});

  @override
  Future<void> adminSetHoliday(String token, String lineId, bool on) =>
      _rpc('admin_set_holiday', {'p_token': token, 'p_line_id': lineId, 'p_on': on});

  @override
  Future<void> adminPushSet(String token, String pushToken) =>
      _rpc('admin_push_set', {'p_token': token, 'p_fcm_token': pushToken});

  @override
  Future<List<SmsSub>> driverSmsList(String token) async => [
        for (final s in await _rpc('driver_sms_list', {'p_token': token}) as List)
          SmsSub.fromJson((s as Map).cast<String, dynamic>())
      ];

  @override
  Future<DriverHome> driverHome(String token) async =>
      DriverHome.fromJson(await _map('driver_home', {'p_token': token}));

  @override
  Future<void> driverSync(String token, SyncBatch batch) =>
      _rpc('driver_sync', {'p_token': token, 'p_batch': batch.toJson()});

  @override
  Future<void> driverBreakdown(String token, Duration ago) =>
      _rpc('driver_breakdown', {'p_token': token, 'p_ago_ms': ago.inMilliseconds});

  @override
  Future<void> driverBreakdownClear(String token) => _rpc('driver_breakdown_clear', {'p_token': token});

  @override
  Future<AdminOverview> adminOverview(String token) async =>
      AdminOverview.fromJson(await _map('admin_overview', {'p_token': token}));

  @override
  Future<AdminReport> adminReport(String token, DateTime from, DateTime to) async {
    String day(DateTime d) => d.toIso8601String().substring(0, 10);
    return AdminReport.fromJson(await _map('admin_report', {'p_token': token, 'p_from': day(from), 'p_to': day(to)}));
  }

  @override
  Future<List<SmsSub>> adminSmsList(String token) async => [
        for (final s in await _rpc('admin_sms_list', {'p_token': token}) as List)
          SmsSub.fromJson((s as Map).cast<String, dynamic>())
      ];

  @override
  Future<void> adminSmsAdd(String token, String driverId, String name, String phone, String stationId) =>
      _rpc('admin_sms_add',
          {'p_token': token, 'p_driver_id': driverId, 'p_name': name, 'p_phone': phone, 'p_station_id': stationId});

  @override
  Future<void> adminSmsRemove(String token, String id) => _rpc('admin_sms_remove', {'p_token': token, 'p_id': id});

  @override
  Future<void> adminSetSms(String token, String start, String broken) =>
      _rpc('admin_set_sms', {'p_token': token, 'p_start': start, 'p_broken': broken});

  @override
  Future<void> adminAddLine(String token, String name) => _rpc('admin_add_line', {'p_token': token, 'p_name': name});

  @override
  Future<void> adminRenameLine(String token, String lineId, String name) =>
      _rpc('admin_rename_line', {'p_token': token, 'p_line_id': lineId, 'p_name': name});

  @override
  Future<void> adminDeleteLine(String token, String lineId, {String? moveTo}) async {
    final res = await _rpc('admin_delete_line', {'p_token': token, 'p_line_id': lineId, 'p_move_to': moveTo});
    if (res is Map && res['error'] != null) throw BackendException(backendMessage('${res['error']}'));
  }

  @override
  Future<NewDriverCodes> adminAddDriver(String token, String name, String phone, String lineId) async {
    final r = await _map(
        'admin_add_driver', {'p_token': token, 'p_name': name, 'p_phone': phone, 'p_line_id': lineId});
    return NewDriverCodes(loginCode: r['login_code'] as String, employeeCode: r['employee_code'] as String);
  }

  @override
  Future<void> adminDeleteDriver(String token, String driverId) =>
      _rpc('admin_delete_driver', {'p_token': token, 'p_driver_id': driverId});

  @override
  Future<void> adminAddStation(String token, String lineId, String name, double lat, double lng) => _rpc(
      'admin_add_station', {'p_token': token, 'p_line_id': lineId, 'p_name': name, 'p_lat': lat, 'p_lng': lng});

  @override
  Future<void> adminUpdateStation(String token, String stationId, String name, double lat, double lng) => _rpc(
      'admin_update_station', {'p_token': token, 'p_station_id': stationId, 'p_name': name, 'p_lat': lat, 'p_lng': lng});

  @override
  Future<void> adminMoveStation(String token, String stationId, int delta) =>
      _rpc('admin_move_station', {'p_token': token, 'p_station_id': stationId, 'p_delta': delta});

  @override
  Future<void> adminDeleteStation(String token, String stationId) =>
      _rpc('admin_delete_station', {'p_token': token, 'p_station_id': stationId});

  @override
  Future<int> adminCopyStations(String token, List<String> stationIds, String lineId, {required bool move}) async {
    final res = await _rpc('admin_copy_stations', {'p_token': token, 'p_ids': stationIds, 'p_line_id': lineId, 'p_move': move});
    return ((res as Map)['unassigned_numbers'] as num).toInt();
  }
}
