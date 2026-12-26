import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';
import 'backend.dart';

/// بيكلم دوال قاعدة البيانات (supabase/schema.sql) بطلبات HTTP صغيرة.
class SupabaseBackend implements Backend {
  SupabaseBackend(this.url, this.anonKey, {http.Client? client}) : _client = client ?? http.Client();

  final String url;
  final String anonKey;
  final http.Client _client;

  Future<Object?> _rpc(String fn, Map<String, dynamic> args) async {
    final http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse('$url/rest/v1/rpc/$fn'),
            headers: {
              'apikey': anonKey,
              // مفاتيح sb_publishable_ مش JWT، فبتنبعت بـ apikey بس.
              if (anonKey.startsWith('eyJ')) 'Authorization': 'Bearer $anonKey',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(args),
          )
          .timeout(const Duration(seconds: 25));
    } on TimeoutException {
      throw NetworkException();
    } on http.ClientException {
      throw NetworkException();
    } catch (_) {
      throw NetworkException();
    }
    if (res.statusCode >= 500) throw NetworkException();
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
  Future<DriverHome> driverHome(String token) async =>
      DriverHome.fromJson(await _map('driver_home', {'p_token': token}));

  @override
  Future<void> driverSync(String token, SyncBatch batch) =>
      _rpc('driver_sync', {'p_token': token, 'p_batch': batch.toJson()});

  @override
  Future<AdminOverview> adminOverview(String token) async =>
      AdminOverview.fromJson(await _map('admin_overview', {'p_token': token}));

  @override
  Future<void> adminAddLine(String token, String name) => _rpc('admin_add_line', {'p_token': token, 'p_name': name});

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
  Future<void> adminMoveStation(String token, String stationId, int delta) =>
      _rpc('admin_move_station', {'p_token': token, 'p_station_id': stationId, 'p_delta': delta});

  @override
  Future<void> adminDeleteStation(String token, String stationId) =>
      _rpc('admin_delete_station', {'p_token': token, 'p_station_id': stationId});
}
