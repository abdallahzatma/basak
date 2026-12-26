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
      'bad_phone' => 'رقم الموبايل غلط',
      'sms_full' => 'وصل عدد المشتركين بالرسائل للحد. احكي مع السواق',
      _ => 'صار خطأ، جرّب مرة تانية',
    };

abstract class Backend {
  Future<StaffSession> staffLogin(String phone, String code);
  Future<void> staffLogout(String token);

  Future<RiderLink> riderJoin(String employeeCode);
  Future<RiderSnapshot> riderSnapshot(String riderToken, int? knownVersion);

  /// الموظف بطلب رسائل SMS على رقمه (أو بغيّر محطته)، أو بوقفها.
  Future<void> riderSmsSet(String riderToken, String phone, String stationId);
  Future<void> riderSmsOff(String riderToken);

  /// موبايل الموظف ومحطته للإشعارات.
  Future<void> riderPushSet(String riderToken, String pushToken, String stationId);

  /// بعد ما توصل محطة جديدة للسيرفر: ابعت الإشعارات للموظفين.
  Future<void> driverNotify(String token);

  /// أرقام المشتركين، للسواق تبعهم بس.
  Future<List<SmsSub>> driverSmsList(String token);
  Future<void> driverSmsRemove(String token, String phone);

  Future<DriverHome> driverHome(String token);
  Future<void> driverSync(String token, SyncBatch batch);

  /// الباص خربان: ما في مواصلات اليوم. [ago] قديش مر من لما كبس السواق.
  Future<void> driverBreakdown(String token, Duration ago);

  Future<AdminOverview> adminOverview(String token);
  /// رحلات من يوم ليوم (بما فيهم)، وأيام العطل.
  Future<AdminReport> adminReport(String token, DateTime from, DateTime to);
  Future<void> adminSetSms(String token, String start, String broken);
  Future<void> adminAddLine(String token, String name);
  Future<NewDriverCodes> adminAddDriver(String token, String name, String phone, String lineId);
  Future<void> adminDeleteDriver(String token, String driverId);
  Future<void> adminAddStation(String token, String lineId, String name, double lat, double lng);
  /// مكان المحطة واسمها. ترتيبها بالخط بضل.
  Future<void> adminUpdateStation(String token, String stationId, String name, double lat, double lng);
  Future<void> adminMoveStation(String token, String stationId, int delta);
  Future<void> adminDeleteStation(String token, String stationId);
}
