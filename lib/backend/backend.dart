import '../models.dart';

/// ما في نت (أو السيرفر ما رد).
class NetworkException implements Exception {}

/// الجلسة خلصت أو انحذف الحساب.
class AuthException implements Exception {}

/// خطأ مفهوم بنعرضه للمستخدم.
class BackendException implements Exception {
  BackendException(this.message);

  final String message;

  @override
  String toString() => message;
}

String backendMessage(String code) => switch (code) {
      'bad_login' => 'رقم الموبايل أو رمز الدخول غلط',
      'bad_code' => 'ما في سواق بهالكود',
      'too_many' => 'محاولات كتير. استنى ربع ساعة وجرّب',
      'phone_taken' => 'رقم الموبايل مستعمل لحساب تاني',
      'bad_input' => 'في خانة ناقصة أو غلط',
      'line_in_use' => 'هالخط إله سواق',
      _ => 'صار خطأ، جرّب مرة تانية',
    };

abstract class Backend {
  Future<StaffSession> staffLogin(String phone, String code);
  Future<void> staffLogout(String token);

  Future<RiderLink> riderJoin(String employeeCode);
  Future<RiderSnapshot> riderSnapshot(String riderToken, int? knownVersion);

  Future<DriverHome> driverHome(String token);
  Future<void> driverSync(String token, SyncBatch batch);

  Future<AdminOverview> adminOverview(String token);
  Future<void> adminAddLine(String token, String name);
  Future<NewDriverCodes> adminAddDriver(String token, String name, String phone, String lineId);
  Future<void> adminDeleteDriver(String token, String driverId);
  Future<void> adminAddStation(String token, String lineId, String name, double lat, double lng);
  Future<void> adminMoveStation(String token, String stationId, int delta);
  Future<void> adminDeleteStation(String token, String stationId);
}
