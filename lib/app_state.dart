import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backend/backend.dart';
import 'backend/demo_backend.dart';
import 'config.dart';
import 'driver/device_guard.dart';
import 'driver/location_source.dart';
import 'driver/trip_controller.dart';
import 'models.dart';

/// الدخول المحفوظ على الموبايل، ومتحكم رحلة السواق.
class AppState extends ChangeNotifier {
  AppState(this.backend, this.prefs, {this.locationSource, this.deviceGuard, this.askPermissions = false}) {
    final s = prefs.getString('staff');
    if (s != null) staff = StaffSession.fromJson((jsonDecode(s) as Map).cast());
    final r = prefs.getString('rider');
    if (r != null) rider = RiderLink.fromJson((jsonDecode(r) as Map).cast());
    if (staff?.role == Role.driver) _openDriver();
    unawaited(flushLeft());
  }

  final Backend backend;
  final SharedPreferences prefs;

  /// للاختبارات.
  final LocationSource Function(List<Station>)? locationSource;
  final DeviceGuard? deviceGuard;

  /// شاشة الأذونات أول مرة (بس على الموبايل الحقيقي).
  final bool askPermissions;

  bool needsPermissions(Role? role) => askPermissions && !(prefs.getBool('perms:${role?.name ?? 'rider'}') ?? false);

  Future<void> permissionsDone(Role? role) async {
    await prefs.setBool('perms:${role?.name ?? 'rider'}', true);
    notifyListeners();
  }
  StaffSession? staff;
  RiderLink? rider;
  TripController? trips;

  bool get demo => backend is DemoBackend;

  /// وضع التجربة: باص وهمي بدل GPS.
  bool get simulate => demo && (prefs.getBool('simulate') ?? true);

  set simulate(bool value) {
    prefs.setBool('simulate', value);
    notifyListeners();
  }

  void _openDriver() {
    trips = TripController(
      backend: backend,
      prefs: prefs,
      token: staff!.token,
      owner: staff!.phone,
      sourceFor: locationSource ??
          (stations) => simulate ? SimulatedLocationSource(stations) : GpsLocationSource(),
      guard: () => deviceGuard ?? (simulate ? AlwaysOnGuard() : AndroidGuard()),
      push: kPushConfigured,
    )..load();
  }

  Future<void> login(String phone, String code) async {
    final r = await backend.staffLogin(phone, code);
    final s = StaffSession(token: r.token, role: r.role, name: r.name, phone: phone);
    staff = s;
    await prefs.setString('staff', jsonEncode(s.toJson()));
    if (s.role == Role.driver) _openDriver();
    notifyListeners();
  }

  Future<void> logout() async {
    final s = staff;
    if (s == null) return;
    // بعد الخروج ما في منبّه.
    await trips?.guard.setShiftAlarm(const [], const [], 0);
    await trips?.end();
    if (trips?.queue.isNotEmpty ?? false) await trips!.flush();
    trips?.dispose();
    trips = null;
    staff = null;
    await prefs.remove('staff');
    notifyListeners();
    try {
      await backend.staffLogout(s.token);
    } on Exception {
      // بدون نت: الجلسة بتنتهي لحالها على السيرفر.
    }
  }

  Future<void> join(String employeeCode) async {
    final link = await backend.riderJoin(employeeCode);
    rider = link;
    await prefs.setString('rider', jsonEncode(link.toJson()));
    notifyListeners();
    unawaited(flushLeft());
  }

  /// انسحب دخول الموظف (كود جديد أو انحذف السواق): بنحكيله ليش.
  bool kicked = false;

  Future<void> forgetRider({bool kicked = false}) async {
    this.kicked = kicked;
    final r = rider;
    rider = null;
    await prefs.remove('rider');
    if (r != null) {
      await prefs.remove('rider_cache:${r.token}');
      await prefs.remove('walk:${r.token}');
      await prefs.remove('alert:${r.token}');
      if (prefs.getString('alarm:${r.token}') != null) {
        await (deviceGuard ?? AndroidGuard()).setShiftAlarm(const [], const [], 0, kind: 'rider');
        await prefs.remove('alarm:${r.token}');
      }
      await prefs.remove('home:${r.token}');
      await prefs.remove('home:${r.token}:on');
      await prefs.remove('alert:${r.token}:pending');
      // حتى لو النت قاطع: بنضل نحاول لحد ما السيرفر يوقّف رسائله وإشعاراته.
      await prefs.setStringList(_leftKey, {...?prefs.getStringList(_leftKey), r.token}.toList());
    }
    notifyListeners();
    await flushLeft();
  }

  static const _leftKey = 'left_riders';

  /// السواقين اللي تركهم الموظف ولسا السيرفر ما عرف.
  Future<void> flushLeft() async {
    for (final token in prefs.getStringList(_leftKey) ?? const <String>[]) {
      // رجع لنفس السواق (وضع التجربة بيستعمل نفس الرمز).
      if (token != rider?.token) {
        try {
          await backend.riderPushOff(token);
        } on NetworkException {
          return;
        } on Exception {
          // الحساب انحذف: ما في اشي نوقفه.
        }
      }
      await prefs.setStringList(_leftKey, [...?prefs.getStringList(_leftKey)]..remove(token));
    }
  }
}
