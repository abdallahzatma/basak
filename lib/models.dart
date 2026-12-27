import 'core/direction.dart';
import 'core/sms_text.dart';

class Station {
  const Station(
      {required this.id,
      required this.name,
      required this.lat,
      required this.lng,
      this.arrive,
      this.depart,
      this.backArrive,
      this.backDepart});

  /// مواعيد رحلة الرجعة (المسا).
  final int? backArrive;
  final int? backDepart;

  /// نفس المحطة بمواعيد الرجعة.
  Station forBack() => Station(
      id: id, name: name, lat: lat, lng: lng, arrive: backArrive, depart: backDepart, backArrive: arrive, backDepart: depart);

  /// الموعد بالجدول (دقايق من نص الليل): متى بيوصل الباص ومتى بيطلع.
  final int? arrive;
  final int? depart;

  final String id;
  final String name;
  final double lat;
  final double lng;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'arrive': arrive,
        'depart': depart,
        'back_arrive': backArrive,
        'back_depart': backDepart,
      };

  factory Station.fromJson(Map<String, dynamic> j) => Station(
        id: j['id'] as String,
        name: j['name'] as String,
        lat: (j['lat'] as num).toDouble(),
        lng: (j['lng'] as num).toDouble(),
        arrive: (j['arrive'] as num?)?.toInt(),
        depart: (j['depart'] as num?)?.toInt(),
        backArrive: (j['back_arrive'] as num?)?.toInt(),
        backDepart: (j['back_depart'] as num?)?.toInt(),
      );
}

List<Station> stationsFromJson(Object? list) =>
    [for (final s in (list as List? ?? const [])) Station.fromJson((s as Map).cast<String, dynamic>())];

enum Role { driver, admin }

class StaffSession {
  const StaffSession({required this.token, required this.role, required this.name, this.phone = ''});

  final String token;
  final Role role;
  final String name;
  final String phone;

  Map<String, dynamic> toJson() => {'token': token, 'role': role.name, 'name': name, 'phone': phone};

  factory StaffSession.fromJson(Map<String, dynamic> j) => StaffSession(
        token: j['token'] as String,
        role: Role.values.byName(j['role'] as String),
        name: j['name'] as String,
        phone: j['phone'] as String? ?? '',
      );
}

class DriverHome {
  const DriverHome({
    required this.driverName,
    required this.lineName,
    required this.employeeCode,
    required this.stations,
    this.smsStart = kSmsStartDefault,
    this.smsBroken = kSmsBrokenDefault,
    this.reportMin,
    this.reportBackMin,
    this.presentAt,
    this.day,
    this.subFor,
    this.subBy,
    this.off,
  });

  /// يوم هالمعلومة حسب السيرفر (yyyy-mm-dd)، لأنه البديل والعطلة ليوم واحد.
  final String? day;

  /// أنا سايق بدال هالسواق اليوم (الخط والمحطات إله).
  final String? subFor;

  /// هالسواق سايق بدالي اليوم.
  final String? subBy;

  /// 'holiday' عطلة طارئة، 'weekly' مش يوم دوام.
  final String? off;

  bool isFor(DateTime now) => day == null || day == dayKey(now);

  /// وقت حضور دوام المسا.
  final int? reportBackMin;

  /// متى سجّل السواق حضوره اليوم (حسب السيرفر).
  final DateTime? presentAt;

  final String smsStart;
  final String smsBroken;

  /// متى لازم يكون السواق موجود (دقايق من نص الليل)، حسب المسؤول.
  final int? reportMin;

  final String driverName;
  final String lineName;
  final String employeeCode;
  final List<Station> stations;

  Map<String, dynamic> toJson() => {
        'driver_name': driverName,
        'line_name': lineName,
        'employee_code': employeeCode,
        'stations': [for (final s in stations) s.toJson()],
        'sms_start': smsStart,
        'sms_broken': smsBroken,
        'report_min': reportMin,
        'report_back_min': reportBackMin,
        'present_at': presentAt?.toUtc().toIso8601String(),
        'day': day,
        'sub_for': subFor,
        'sub_by': subBy,
        'off': off,
      };

  factory DriverHome.fromJson(Map<String, dynamic> j) => DriverHome(
        driverName: j['driver_name'] as String,
        lineName: j['line_name'] as String,
        employeeCode: j['employee_code'] as String,
        stations: stationsFromJson(j['stations']),
        smsStart: j['sms_start'] as String? ?? kSmsStartDefault,
        smsBroken: j['sms_broken'] as String? ?? kSmsBrokenDefault,
        reportMin: (j['report_min'] as num?)?.toInt(),
        reportBackMin: (j['report_back_min'] as num?)?.toInt(),
        presentAt: DateTime.tryParse(j['present_at'] as String? ?? ''),
        day: j['day'] as String?,
        subFor: j['sub_for'] as String?,
        subBy: j['sub_by'] as String?,
        off: j['off'] as String?,
      );
}

String dayKey(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// السبت للخميس بترقيم Dart (الإثنين 1).
const kDefaultWorkDays = [6, 7, 1, 2, 3, 4];

class RiderLink {
  const RiderLink({required this.token, required this.driverName, required this.lineName});

  final String token;
  final String driverName;
  final String lineName;

  Map<String, dynamic> toJson() => {'token': token, 'driver_name': driverName, 'line_name': lineName};

  factory RiderLink.fromJson(Map<String, dynamic> j) => RiderLink(
        token: j['token'] as String,
        driverName: j['driver_name'] as String,
        lineName: j['line_name'] as String,
      );
}

class TripInfo {
  const TripInfo({
    required this.startedAt,
    this.endedAt,
    required this.reached,
    this.lat,
    this.lng,
    this.positionAt,
    this.gpsOff = false,
    this.left = const {},
    this.dir = TripDir.go,
  });

  final TripDir dir;

  /// رقم المحطة -> وقت ما غادرها الباص.
  final Map<String, DateTime> left;

  /// الـGPS مطفي على موبايل السواق (حسب آخر إرسال).
  final bool gpsOff;
  final DateTime startedAt;
  final DateTime? endedAt;

  /// رقم المحطة (معرّفها) -> وقت الوصول.
  final Map<String, DateTime> reached;
  final double? lat;
  final double? lng;
  final DateTime? positionAt;

  Map<String, dynamic> toJson() => {
        'dir': dir.name,
        'started_at': startedAt.toUtc().toIso8601String(),
        'ended_at': endedAt?.toUtc().toIso8601String(),
        'events': [
          for (final e in reached.entries)
            {'station_id': e.key, 'at': e.value.toUtc().toIso8601String(), 'left_at': left[e.key]?.toUtc().toIso8601String()}
        ],
        'lat': lat,
        'lng': lng,
        'pos_at': positionAt?.toUtc().toIso8601String(),
        'gps_off': gpsOff,
      };

  factory TripInfo.fromJson(Map<String, dynamic> j) => TripInfo(
        dir: tripDir(j['dir']),
        startedAt: DateTime.parse(j['started_at'] as String),
        endedAt: j['ended_at'] == null ? null : DateTime.parse(j['ended_at'] as String),
        reached: {
          for (final e in (j['events'] as List? ?? const []))
            (e as Map)['station_id'] as String: DateTime.parse(e['at'] as String)
        },
        left: {
          for (final e in (j['events'] as List? ?? const []))
            if ((e as Map)['left_at'] != null) e['station_id'] as String: DateTime.parse(e['left_at'] as String)
        },
        lat: (j['lat'] as num?)?.toDouble(),
        lng: (j['lng'] as num?)?.toDouble(),
        positionAt: j['pos_at'] == null ? null : DateTime.parse(j['pos_at'] as String),
        gpsOff: j['gps_off'] as bool? ?? false,
      );
}

class RiderSnapshot {
  const RiderSnapshot({
    required this.serverNow,
    required this.lineName,
    required this.version,
    this.stations,
    this.trip,
    this.typical = const [],
    this.typicalBack = const [],
    this.brokenAt,
    this.brokenText,
    this.smsOn,
    this.smsListed,
    this.contactPhone,
    this.off,
    this.driver,
  });

  /// رقم التواصل اللي حطه المسؤول للموظفين.
  final String? contactPhone;

  /// 'holiday' أو 'weekly' إذا اليوم ما في باص.
  final String? off;

  /// مين سايق اليوم.
  final String? driver;

  /// رسائل السواق مفعّلة؟ null يعني ما بنعرف.
  final bool? smsOn;

  /// رقم هالموظف لسا بقائمة السواق؟
  final bool? smsListed;

  /// السواق بلّغ اليوم إنه الباص خربان.
  final DateTime? brokenAt;
  final String? brokenText;

  final DateTime serverNow;
  final String lineName;
  final int version;

  /// null يعني المحطات ما تغيرت عن النسخة المحفوظة على الموبايل.
  final List<Station>? stations;
  final TripInfo? trip;

  /// الثواني المعتادة بين كل محطة واللي بعدها من رحلات سابقة (null = ما بنعرف).
  final List<int?> typical;

  /// نفسه لرحلة الرجعة (المحطات بالعكس).
  final List<int?> typicalBack;

  Map<String, dynamic> toJson() => {
        'typical': typical,
        'typical_back': typicalBack,
        'broken_at': brokenAt?.toUtc().toIso8601String(),
        'broken_text': brokenText,
        'sms_on': smsOn,
        'sms_listed': smsListed,
        'contact_phone': contactPhone,
        'off': off,
        'driver': driver,
        'now': serverNow.toUtc().toIso8601String(),
        'line_name': lineName,
        'version': version,
        'stations': stations == null ? null : [for (final s in stations!) s.toJson()],
        'trip': trip?.toJson(),
      };

  factory RiderSnapshot.fromJson(Map<String, dynamic> j) => RiderSnapshot(
        serverNow: DateTime.parse(j['now'] as String),
        lineName: j['line_name'] as String,
        version: (j['version'] as num).toInt(),
        stations: j['stations'] == null ? null : stationsFromJson(j['stations']),
        trip: j['trip'] == null ? null : TripInfo.fromJson((j['trip'] as Map).cast<String, dynamic>()),
        typical: [for (final s in (j['typical'] as List? ?? const [])) (s as num?)?.toInt()],
        typicalBack: [for (final s in (j['typical_back'] as List? ?? const [])) (s as num?)?.toInt()],
        brokenAt: j['broken_at'] == null ? null : DateTime.parse(j['broken_at'] as String),
        brokenText: j['broken_text'] as String?,
        smsOn: j['sms_on'] as bool?,
        smsListed: j['sms_listed'] as bool?,
        contactPhone: j['contact_phone'] as String?,
        off: j['off'] as String?,
        driver: j['driver'] as String?,
      );
}

/// دفعة وحدة من موبايل السواق. الأوقات بتنبعت كـ «قبل قديش» عشان ساعة
/// الموبايل إذا غلط ما تأثر على الموظف.
class SyncBatch {
  const SyncBatch({
    required this.tripId,
    required this.startedAgo,
    this.endedAgo,
    required this.events,
    this.position,
    this.gpsOff = false,
    this.departures = const [],
    this.dir = TripDir.go,
  });

  final TripDir dir;

  final bool gpsOff;
  final List<({String stationId, Duration ago})> departures;

  final String tripId;
  final Duration startedAgo;
  final Duration? endedAgo;
  final List<({String id, String stationId, Duration ago})> events;
  final ({double lat, double lng, Duration ago})? position;

  Map<String, dynamic> toJson() => {
        'trip_id': tripId,
        'dir': dir.name,
        if (gpsOff) 'gps_off': true,
        'started_ago_ms': startedAgo.inMilliseconds,
        'ended_ago_ms': endedAgo?.inMilliseconds,
        'events': [
          for (final e in events) {'id': e.id, 'station_id': e.stationId, 'ago_ms': e.ago.inMilliseconds}
        ],
        if (departures.isNotEmpty)
          'departures': [for (final d in departures) {'station_id': d.stationId, 'ago_ms': d.ago.inMilliseconds}],
        'position': position == null
            ? null
            : {
                'lat': double.parse(position!.lat.toStringAsFixed(5)),
                'lng': double.parse(position!.lng.toStringAsFixed(5)),
                'ago_ms': position!.ago.inMilliseconds,
              },
      };
}

class AdminLine {
  const AdminLine(
      {required this.id,
      required this.name,
      required this.stations,
      this.reportMin,
      this.reportBackMin,
      this.workDays = kDefaultWorkDays,
      this.holiday = false});
  final int? reportBackMin;

  /// أيام دوام الخط بترقيم Dart.
  final List<int> workDays;

  /// المسؤول حط اليوم عطلة.
  final bool holiday;

  bool offOn(DateTime day) => holiday || !workDays.contains(day.weekday);

  final String id;
  final String name;
  final List<Station> stations;
  final int? reportMin;

  factory AdminLine.fromJson(Map<String, dynamic> j) => AdminLine(
      id: j['id'] as String,
      name: j['name'] as String,
      stations: stationsFromJson(j['stations']),
      reportMin: (j['report_min'] as num?)?.toInt(),
      reportBackMin: (j['report_back_min'] as num?)?.toInt(),
      workDays: [for (final d in (j['work_days'] as List? ?? kDefaultWorkDays)) (d as num).toInt()],
      holiday: j['holiday'] as bool? ?? false);
}

class AdminDriver {
  const AdminDriver({
    required this.id,
    required this.name,
    required this.phone,
    required this.lineId,
    required this.lineName,
    required this.employeeCode,
    required this.onRoad,
    this.presentAt,
    this.lastStart,
    this.lastStationId,
    this.lastAt,
    this.lastDir = TripDir.go,
    this.subId,
    this.subName,
    this.riders = 0,
  });

  final TripDir lastDir;

  /// سواق اليوم إذا في بديل.
  final String? subId;
  final String? subName;

  /// كم موظف داخل بكوده.
  final int riders;

  /// حضور اليوم، وآخر رحلة: متى بدأت، وآخر محطة وصلها ومتى.
  final DateTime? presentAt;
  final DateTime? lastStart;
  final String? lastStationId;
  final DateTime? lastAt;

  final String id;
  final String name;
  final String phone;
  final String lineId;
  final String lineName;
  final String employeeCode;
  final bool onRoad;

  factory AdminDriver.fromJson(Map<String, dynamic> j) => AdminDriver(
        id: j['id'] as String,
        name: j['name'] as String,
        phone: j['phone'] as String,
        lineId: j['line_id'] as String,
        lineName: j['line_name'] as String,
        employeeCode: j['employee_code'] as String,
        onRoad: j['on_road'] as bool,
        presentAt: DateTime.tryParse(j['present_at'] as String? ?? ''),
        lastStart: DateTime.tryParse(j['last_start'] as String? ?? ''),
        lastStationId: j['last_station_id'] as String?,
        lastDir: tripDir(j['last_dir']),
        lastAt: DateTime.tryParse(j['last_at'] as String? ?? ''),
        subId: j['sub_id'] as String?,
        subName: j['sub_name'] as String?,
        riders: (j['riders'] as num?)?.toInt() ?? 0,
      );
}

class AdminOverview {
  const AdminOverview(
      {required this.lines,
      required this.drivers,
      this.smsStart = kSmsStartDefault,
      this.smsBroken = kSmsBrokenDefault,
      this.contactPhone});

  final String? contactPhone;

  final String smsStart;
  final String smsBroken;

  final List<AdminLine> lines;
  final List<AdminDriver> drivers;

  factory AdminOverview.fromJson(Map<String, dynamic> j) => AdminOverview(
        lines: [for (final l in j['lines'] as List) AdminLine.fromJson((l as Map).cast<String, dynamic>())],
        drivers: [for (final d in j['drivers'] as List) AdminDriver.fromJson((d as Map).cast<String, dynamic>())],
        smsStart: j['sms_start'] as String? ?? kSmsStartDefault,
        smsBroken: j['sms_broken'] as String? ?? kSmsBrokenDefault,
        contactPhone: j['contact_phone'] as String?,
      );
}

class NewDriverCodes {
  const NewDriverCodes({required this.loginCode, required this.employeeCode});

  final String loginCode;
  final String employeeCode;
}

/// رقم بتوصله رسائل SMS، بيضيفه المسؤول.
class SmsSub {
  const SmsSub({required this.phone, this.stationId, this.name = '', this.id, this.driverId});

  final String phone;

  /// null إذا المحطة انحذفت.
  final String? stationId;
  final String name;

  /// للمسؤول بس.
  final String? id;
  final String? driverId;

  Map<String, dynamic> toJson() => {'phone': phone, 'station_id': stationId, 'name': name};

  factory SmsSub.fromJson(Map<String, dynamic> j) => SmsSub(
      phone: j['phone'] as String,
      stationId: j['station_id'] as String?,
      name: j['name'] as String? ?? '',
      id: j['id'] as String?,
      driverId: j['driver_id'] as String?);
}

/// رحلة بسجل المسؤول، مع وقت وصول كل محطة.
class ReportTrip {
  const ReportTrip(
      {required this.driver,
      required this.line,
      required this.startedAt,
      required this.stops,
      this.presentAt,
      this.dir = TripDir.go,
      this.by});

  final TripDir dir;

  /// البديل اللي ساقها، أو null إذا السواق نفسه.
  final String? by;

  /// حضور السواق قبل هالرحلة.
  final DateTime? presentAt;

  final String driver;
  final String line;
  final DateTime startedAt;
  final List<({String name, DateTime at, DateTime? leftAt})> stops;

  factory ReportTrip.fromJson(Map<String, dynamic> j) => ReportTrip(
        dir: tripDir(j['dir']),
        by: j['by'] as String?,
        driver: j['driver'] as String,
        line: j['line'] as String,
        startedAt: DateTime.parse(j['started_at'] as String),
        stops: [
          for (final s in (j['stops'] as List? ?? const []))
            (
              name: (s as Map)['name'] as String,
              at: DateTime.parse(s['at'] as String),
              leftAt: DateTime.tryParse(s['left_at'] as String? ?? ''),
            )
        ],
        presentAt: DateTime.tryParse(j['present_at'] as String? ?? ''),
      );
}

class AdminReport {
  const AdminReport({required this.trips, required this.breakdowns});

  final List<ReportTrip> trips;
  final List<({String driver, DateTime at, DateTime? fixedAt})> breakdowns;

  factory AdminReport.fromJson(Map<String, dynamic> j) => AdminReport(
        trips: [for (final t in j['trips'] as List) ReportTrip.fromJson((t as Map).cast<String, dynamic>())],
        breakdowns: [
          for (final b in (j['breakdowns'] as List? ?? const []))
            (
              driver: (b as Map)['driver'] as String,
              at: DateTime.parse(b['at'] as String),
              fixedAt: DateTime.tryParse(b['fixed_at'] as String? ?? ''),
            )
        ],
      );
}
