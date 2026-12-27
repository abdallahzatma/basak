import '../core/phone.dart';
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
      'bad_code' => 'ما لقينا سواق بهالكود. تأكد منه',
      'too_many' => 'جرّبت كتير. استنى ربع ساعة وارجع جرّب',
      'phone_taken' => 'في حساب تاني على هالرقم',
      'bad_input' => 'في اشي ناقص أو غلط، راجع الخانات',
      'line_in_use' => 'هالخط إله سواق من قبل',
      'line_has_stations' => 'الخط فيه محطات. انقلها أو احذفها أول',
      'line_has_drivers' => 'على الخط سواق. انقله لخط تاني أول',
      'bad_phone' => kBadPhone,
      'sms_full' => 'وصلت لـ60 رقم لهالسواق، وما بنقدر نضيف كمان',
      'sms_dup' => 'هالرقم مضاف من قبل لهالسواق',
      'sub_busy' => 'هالسواق مسجّل اليوم بدل سواق تاني',
      'line_shared' => 'على خطك أكتر من سواق، فالعطلة بيحطها المسؤول',
      'sub_no_code' => 'إنت اليوم سايق بدال حدا، فالكود ما بتغيّر من عندك',
      'sms_admin' => 'أرقام الرسائل صار المسؤول يضيفها. احكي معه',
      _ => 'صار في غلط. جرّب كمان مرة',
    };

abstract class Backend {
  Future<StaffSession> staffLogin(String phone, String code);
  Future<void> staffLogout(String token);

  Future<RiderLink> riderJoin(String employeeCode);
  Future<RiderSnapshot> riderSnapshot(String riderToken, int? knownVersion);

  /// موبايل الموظف ومحطته للإشعارات.
  Future<void> riderPushSet(String riderToken, String pushToken, String stationId);

  /// الموظف ترك السواق: ما عاد يوصله إشعار.
  Future<void> riderPushOff(String riderToken);

  /// متى بده الموظف إشعار، وقديش مشيه للمحطة.
  Future<void> riderAlertSet(String riderToken, String alert, int walkMinutes);

  /// السواق سجّل حضوره قبل [ago].
  Future<void> driverPresent(String token, Duration ago);

  /// رقم التواصل اللي بيشوفه الموظفين وقت العطل. فاضي يعني بدون.
  Future<void> adminSetContact(String token, String phone);

  /// السواق فعّل أو وقّف رسائل SMS.
  Future<void> driverSmsState(String token, bool on);

  /// بعد ما توصل محطة جديدة للسيرفر: ابعت الإشعارات للموظفين.
  Future<void> driverNotify(String token);

  /// الأرقام اللي ضافها المسؤول لهالسواق.
  Future<List<SmsSub>> driverSmsList(String token);

  Future<DriverHome> driverHome(String token);
  Future<void> driverSync(String token, SyncBatch batch);

  /// الباص خربان: ما في مواصلات اليوم. [ago] قديش مر من لما كبس السواق.
  Future<void> driverBreakdown(String token, Duration ago);

  /// الباص تصلّح: بيلغي عطل اليوم. السجل بضل بالتقارير.
  Future<void> driverBreakdownClear(String token);

  Future<AdminOverview> adminOverview(String token);
  /// رحلات من يوم ليوم (بما فيهم)، وأيام العطل.
  Future<AdminReport> adminReport(String token, DateTime from, DateTime to);
  Future<void> adminSetSms(String token, String start, String broken);
  Future<List<SmsSub>> adminSmsList(String token);
  Future<void> adminSmsAdd(String token, String driverId, String name, String phone, String stationId);
  Future<void> adminSmsRemove(String token, String id);

  /// سواق اليوم بدل [driverId]. null بيلغي البديل.
  Future<void> adminSetSub(String token, String driverId, String? subId);

  /// كود موظفين جديد، وكل اللي دخلوا بالقديم بيطلعوا.
  Future<String> adminNewEmployeeCode(String token, String driverId);
  Future<void> adminSetWorkDays(String token, String lineId, List<int> days);
  Future<void> adminSetHoliday(String token, String lineId, bool on);

  /// موبايل المسؤول لإشعار «ما بدأ».
  Future<void> adminPushSet(String token, String pushToken);

  /// السواق حط اليوم عطلة على خطه، أو لغاها.
  Future<void> driverSetHoliday(String token, bool on);

  /// السواق غيّر كود موظفينه.
  Future<String> driverNewEmployeeCode(String token);

  /// ابعت هلأ تنبيهات العطلة (السيرفر بيفحص كل 5 دقايق كمان).
  Future<void> lineNotify();
  Future<void> adminAddLine(String token, String name);
  Future<void> adminRenameLine(String token, String lineId, String name);

  /// بس إذا ما فيه محطات. سواقينه بينتقلوا لـ [moveTo]، ورحلاتهم بتضل.
  Future<void> adminDeleteLine(String token, String lineId, {String? moveTo});
  Future<NewDriverCodes> adminAddDriver(String token, String name, String phone, String lineId);
  Future<void> adminDeleteDriver(String token, String driverId);
  Future<void> adminAddStation(String token, String lineId, String name, double lat, double lng);
  /// مكان المحطة واسمها. ترتيبها بالخط بضل.
  Future<void> adminUpdateStation(String token, String stationId, String name, double lat, double lng);
  Future<void> adminMoveStation(String token, String stationId, int delta);
  Future<void> adminDeleteStation(String token, String stationId);

  /// انسخ (أو انقل) محطات من خط واحد لخط تاني. بتنضاف قبل مقر العمل.
  /// بيرجع عدد أرقام الرسائل اللي صارت بدون محطة (بالنقل بس).
  Future<int> adminCopyStations(String token, List<String> stationIds, String lineId, {required bool move});

  /// رمز دخول جديد للسواق. القديم بيبطل.
  Future<String> adminResetCode(String token, String driverId);

  /// مواعيد المحطة بالجدول (دقايق من نص الليل، أو null).
  Future<void> adminSetStationTimes(String token, String stationId, int? arrive, int? depart);

  /// مواعيد رحلة الرجعة لنفس المحطة.
  Future<void> adminSetStationBackTimes(String token, String stationId, int? arrive, int? depart);
  Future<void> adminSetLineReportBack(String token, String lineId, int? report);

  /// متى لازم يكون سواق الخط موجود.
  Future<void> adminSetLineReport(String token, String lineId, int? report);
}
