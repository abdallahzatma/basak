import 'package:basak/backend/backend.dart';
import 'package:basak/backend/demo_backend.dart';
import 'package:basak/core/arabic.dart';
import 'package:basak/core/station_detector.dart';
import 'package:basak/core/eta.dart';
import 'package:basak/core/phone.dart';
import 'package:basak/core/report.dart';
import 'package:basak/core/shift.dart';
import 'package:basak/core/direction.dart';
import 'package:basak/core/smart.dart';
import 'package:basak/core/sms_text.dart';
import 'package:basak/driver/device_guard.dart';
import 'package:basak/driver/location_source.dart';
import 'package:basak/driver/trip_controller.dart';
import 'package:basak/models.dart';
import 'package:basak/rider_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class NoLocation implements LocationSource {
  @override
  Future<String?> prepare() async => null;
  @override
  Stream<Fix> fixes() => const Stream.empty();
}

class FakeGuard extends AlwaysOnGuard {
  bool gps = true;
  bool data = true;
  bool smsWorks = true;
  final alerts = <String>[];
  final sent = <(String, String)>[];
  @override
  Future<bool> sendSms(String phone, String text, {int? sim}) async {
    if (!smsWorks) return false;
    sent.add((phone, text));
    return true;
  }
  @override
  Future<bool> gpsOn() async => gps;
  @override
  Future<bool> dataOn() async => data;
  LocationIssue? issue;
  @override
  Future<LocationIssue?> locationIssue() async => gps ? issue : LocationIssue.off;
  @override
  Future<void> alert(String title, String text) async => alerts.add(title);
  final alarms = <(String, List<int>)>[];
  @override
  Future<void> setShiftAlarm(List<int> times, List<int> days, int lead, {String kind = 'driver'}) async =>
      alarms.add((kind, times));
}

const stations = [
  Station(id: 'a', name: 'أ', lat: 31.9000, lng: 35.2000),
  Station(id: 'b', name: 'ب', lat: 31.9050, lng: 35.2000),
  Station(id: 'c', name: 'ج', lat: 31.9100, lng: 35.2000),
  Station(id: 'd', name: 'د', lat: 31.9001, lng: 35.2000), // خط دائري: جنب الأولى
];

void main() {
  int? at(int last, double lat, [double accuracy = 10]) =>
      detectStation(stations: stations, lastReached: last, lat: lat, lng: 35.2, accuracy: accuracy);

  group('station detector', () {
    test('detects in order', () {
      expect(at(-1, 31.9000), 0);
      expect(at(0, 31.9050), 1);
      expect(at(1, 31.9100), 2);
      expect(at(2, 31.9001), 3);
    });
    test('does not jump to the end of a loop at the start', () => expect(at(0, 31.9000), isNull));
    test('skips a missed station', () => expect(at(0, 31.9100), 2));
    test('ignores bad accuracy and far points', () {
      expect(at(-1, 31.9000, 200), isNull);
      expect(at(-1, 31.9020), isNull);
    });
  });

  group('eta', () {
    final t0 = DateTime(2026, 12, 27, 7);
    TripInfo trip({Map<String, DateTime> reached = const {}, double? lat, DateTime? at}) =>
        TripInfo(startedAt: t0, reached: reached, lat: lat, lng: lat == null ? null : 35.2, positionAt: at);
    final line = stations.sublist(0, 3);

    test('uses past segment times and the current progress', () {
      final eta = estimateArrival(
          stations: line,
          typical: [200, 300],
          trip: trip(reached: {'a': t0}, lat: 31.9025, at: t0.add(const Duration(seconds: 90))),
          target: 2)!;
      // نص المقطع الأول (100 ثانية) + المقطع التاني (300).
      expect(eta.arrival.difference(t0).inSeconds, inInclusiveRange(488, 492));
      expect(eta.rough, isFalse);
    });
    test('without history it is marked rough', () {
      final eta = estimateArrival(stations: line, typical: const [], trip: trip(reached: {'a': t0}), target: 1)!;
      expect(eta.rough, isTrue);
      expect(eta.arrival.isAfter(t0.add(const Duration(seconds: 60))), isTrue);
    });
    test('none once the bus passed the station, or with no information', () {
      expect(estimateArrival(stations: line, typical: const [], trip: trip(reached: {'b': t0}), target: 1), isNull);
      expect(estimateArrival(stations: line, typical: const [], trip: trip(), target: 1), isNull);
    });
  });

  test('with mobile data off the trip starts only when texts can reach riders', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final backend = DemoBackend(prefs);
    final guard = FakeGuard();
    final c = TripController(
        backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation(), guard: () => guard, smsGap: Duration.zero);
    final first = (await backend.driverHome('driver:d1')).stations.first;
    await backend.adminSmsAdd('admin', 'd1', '', '0599000001', first.id);
    await c.load();
    // آخر مرة كان في نت، وبعدها انقطع.
    await c.setSmsOn(true);
    backend.offline = true;
    guard.data = false;
    await c.setSmsMode(SmsMode.picked);
    await c.start();
    expect(c.running, isFalse);
    expect(c.error, contains('ما في أرقام'));
    await c.setSmsMode(SmsMode.all);
    await c.start();
    expect(c.running, isTrue);
    expect(c.error, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(guard.sent.map((m) => m.$1), ['0599000001']);
    await c.end();
    c.dispose();
  });

  test('trip needs GPS and data, and alerts if they are turned off', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final backend = DemoBackend(prefs);
    final guard = FakeGuard()..gps = false;
    final c = TripController(
        backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation(), guard: () => guard);
    await c.load();
    await c.start();
    expect(c.running, isFalse);
    expect(c.error, contains('GPS'));
    guard
      ..gps = true
      ..data = false;
    await c.start();
    expect(c.running, isFalse);
    expect(c.error, contains('بيانات'));
    guard.data = true;
    await c.start();
    expect(c.running, isTrue);

    guard.gps = false;
    await c.checkDevice();
    await c.flush();
    expect(guard.alerts, ['الـGPS مطفي']);
    expect((await backend.riderSnapshot('rider:d1', null)).trip!.gpsOff, isTrue);
    guard.gps = true;
    await c.checkDevice();
    await c.flush();
    expect((await backend.riderSnapshot('rider:d1', null)).trip!.gpsOff, isFalse);

    // النت ضعيف (الإرسال بيفشل) بس البيانات مشغلة: الرحلة بتكمل بدون تنبيه.
    backend.offline = true;
    await c.checkDevice();
    await c.flush();
    expect(c.running, isTrue);
    expect(c.online, isFalse);
    expect(guard.alerts.length, 1);
    await c.end();
    c.dispose();
  });

  group('sms', () {
    test('default texts fit one Arabic segment, longer ones count more', () {
      expect(smsSegments(kSmsStartDefault), 1);
      expect(smsSegments(kSmsBrokenDefault), 1);
      expect(smsSegments('ا' * 70), 1);
      expect(smsSegments('ا' * 71), 2);
      expect(smsSegments('a' * 160), 1);
    });

    test('bus broke down: admin text, one message each, offline report reaches riders later', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final backend = DemoBackend(prefs);
      await backend.adminSetSms('admin', '', 'الباص معطل اليوم');
      final home = await backend.driverHome('driver:d1');
      expect(home.smsStart, kSmsStartDefault);
      expect(home.smsBroken, 'الباص معطل اليوم');
      final link = await backend.riderJoin(home.employeeCode);
      await backend.adminSmsAdd('admin', 'd1', '', '0599000001', home.stations[1].id);
      final guard = FakeGuard();
      TripController make() => TripController(
          backend: backend,
          prefs: prefs,
          token: 'driver:d1',
          sourceFor: (_) => NoLocation(),
          guard: () => guard,
          smsGap: Duration.zero);
      final c = make();
      await c.load();
      await c.setSmsOn(true);
      await c.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      backend.offline = true;
      await c.reportBreakdown();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.running, isFalse);
      expect(c.brokenPending, isTrue);
      expect(guard.sent.map((m) => m.$2), [startsWith('باصك: الباص طلع الساعة'), 'الباص معطل اليوم']);
      // كبسة تانية بنفس اليوم ما بتعيد الرسالة.
      await c.reportBreakdown();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(guard.sent.length, 2);

      backend.offline = false;
      c.dispose();
      final again = make();
      await again.load();
      expect(again.brokenPending, isFalse);
      final rider = RiderController(backend: backend, prefs: prefs, link: link);
      await rider.refresh();
      expect(rider.phase, RiderPhase.broken);
      expect(rider.snapshot!.brokenText, 'الباص معطل اليوم');
      // «الباص تصلّح» بيلغي العطل، حتى لو النت قاطع ساعتها.
      backend.offline = true;
      await again.fixBreakdown();
      expect(again.brokenAt, isNull);
      expect(again.fixPending, isTrue);
      backend.offline = false;
      again.dispose();
      final fixed = make();
      await fixed.load();
      expect(fixed.fixPending, isFalse);
      await rider.refresh();
      expect(rider.phase, isNot(RiderPhase.broken));
      final today = DateTime.now();
      final month = DateTime(today.year, today.month);
      final report = await backend.adminReport('admin', month, DateTime(today.year, today.month + 1, 0));
      expect(report.breakdowns.single.fixedAt, isNotNull);
      // وممكن يخرب كمان مرة، ورحلة جديدة بتلغي العطل لحالها.
      await fixed.reportBreakdown();
      await rider.refresh();
      expect(rider.phase, RiderPhase.broken);
      await fixed.start();
      await fixed.flush();
      await rider.refresh();
      expect(rider.phase, RiderPhase.live);
      await fixed.end();
      fixed.dispose();
      rider.dispose();
    });

    test('one message per employee per trip, at departure only, not repeated after a restart', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final backend = DemoBackend(prefs);
      final home = await backend.driverHome('driver:d1');
      final s = home.stations;
      await backend.riderJoin(home.employeeCode);
      await backend.adminSmsAdd('admin', 'd1', '', '0599000001', s[1].id);
      await backend.adminSmsAdd('admin', 'd1', '', '0599000002', s[3].id);
      // نفس الرقم ما بينضاف مرتين.
      await expectLater(backend.adminSmsAdd('admin', 'd1', '', '0599000002', s[3].id), throwsA(isA<BackendException>()));
      expect((await backend.driverSmsList('driver:d1')).length, 2);
      await expectLater(backend.adminSmsAdd('admin', 'd1', '', 'abc', s[1].id), throwsA(isA<BackendException>()));

      var now = DateTime(2026, 12, 27, 7);
      final guard = FakeGuard();
      TripController make() => TripController(
          backend: backend,
          prefs: prefs,
          token: 'driver:d1',
          sourceFor: (_) => NoLocation(),
          guard: () => guard,
          now: () => now,
          smsGap: Duration.zero);
      var c = make();
      await c.load();
      expect(await c.setSmsOn(true), isTrue);
      await c.start();
      await c.sms.pump();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(guard.sent.map((m) => m.$1), ['0599000001', '0599000002']);
      expect(guard.sent.first.$2, 'باصك: الباص طلع الساعة 7:00 ص.');

      // المحطات ما بتبعت رسائل، حتى بدون نت.
      backend.offline = true;
      now = now.add(const Duration(minutes: 10));
      for (final i in [0, 1, 2]) {
        await c.onFix(Fix(s[i].lat, s[i].lng, 5, now));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(guard.sent.length, 2);

      // التطبيق انسكر ورجع: ولا رسالة بتتكرر.
      c.dispose();
      c = make();
      await c.load();
      await c.onFix(Fix(s[3].lat, s[3].lng, 5, now));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(guard.sent.length, 2);
      await c.end();
      c.dispose();
    });
  });

  test('push: the rider registers once per station, the driver asks to notify on new stations', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final backend = DemoBackend(prefs);
    final link = await backend.riderJoin('482715');
    var asked = 0;
    final rider = RiderController(
        backend: backend,
        prefs: prefs,
        link: link,
        pushToken: () async {
          asked++;
          return 'fcm-1';
        });
    await rider.refresh();
    rider.myStation = rider.stations[2].id;
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await rider.refresh();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(asked, 1);
    expect(backend.pushTokens[link.token], ('fcm-1', rider.stations[2].id));
    rider.dispose();

    final c = TripController(
        backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation(), push: true);
    await c.load();
    await c.start();
    await c.flush();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final s = c.trip!.stations;
    final before = backend.notified;
    expect(before, 1);
    await c.onFix(Fix(s[0].lat, s[0].lng, 5, DateTime.now()));
    await c.flush();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(backend.notified, 2);
    await c.end();
    c.dispose();
  });

  group('reports', () {
    ReportTrip trip(int day, int minute) {
      final start = DateTime(2026, 12, day, 7, minute);
      return ReportTrip(driver: 's', line: 'l', startedAt: start, stops: [
        (name: 'أ', at: start, leftAt: null),
        (name: 'ب', at: start.add(const Duration(minutes: 10)), leftAt: null),
      ]);
    }

    test('usual time per station, late days, average duration, csv', () {
      final empty = ReportTrip(driver: 's', line: 'l', startedAt: DateTime(2026, 12, 5, 9), stops: const []);
      final stats = lineStats([trip(1, 0), trip(2, 1), trip(3, 20), empty]).single;
      expect(stats.trips, 3);
      expect(stats.average, const Duration(minutes: 10));
      expect(stats.stations.map((s) => s.name), ['أ', 'ب']);
      expect(stats.stations.first.usualMinute, 7 * 60 + 1);
      expect(stats.stations.first.late, 1);
      final csv = reportCsv(AdminReport(trips: [trip(1, 0)], breakdowns: [(driver: 's', at: DateTime(2026, 12, 2, 6), fixedAt: null)]));
      expect(csv.split('\n'), hasLength(5));
      expect(csv, contains('2026-12-01,s,l,ب,07:10'));
    });

    test('a trip and a breakdown show in the month report', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final backend = DemoBackend(prefs);
      final c = TripController(backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation());
      await c.load();
      await c.start();
      final s = c.trip!.stations;
      await c.onFix(Fix(s[0].lat, s[0].lng, 5, DateTime.now()));
      await c.end();
      await c.flush();
      await backend.driverBreakdown('driver:d1', Duration.zero);
      final now = DateTime.now();
      final r = await backend.adminReport('admin', DateTime(now.year, now.month), DateTime(now.year, now.month + 1, 0));
      expect(r.trips.single.stops.single.name, s[0].name);
      expect(r.breakdowns, hasLength(1));
      c.dispose();
    });
  });

  test('admin moves and renames a station, order stays', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final backend = DemoBackend(prefs);
    final before = (await backend.adminOverview('admin')).lines.first.stations;
    await backend.adminUpdateStation('admin', before[2].id, 'دوار', 31.91, 35.21);
    final after = (await backend.adminOverview('admin')).lines.first.stations;
    expect(after.map((s) => s.id), before.map((s) => s.id));
    expect((after[2].name, after[2].lat, after[2].lng), ('دوار', 31.91, 35.21));
  });

  test('location must be real and allowed', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final backend = DemoBackend(prefs);
    final guard = FakeGuard()..issue = LocationIssue.denied;
    final c = TripController(
        backend: backend,
        prefs: prefs,
        token: 'driver:d1',
        sourceFor: (_) => NoLocation(),
        guard: () => guard);
    await c.load();
    await c.start();
    expect(c.running, isFalse);
    expect(c.blocker, LocationIssue.denied);
    guard.issue = null;
    await c.start();
    expect(c.running, isTrue);
    expect(c.blocker, isNull);
    final s = c.trip!.stations.first;
    await c.onFix(Fix(s.lat, s.lng, 5, DateTime.now(), mock: true));
    expect(c.blocker, LocationIssue.mock);
    expect(c.trip!.lastFix, isNull);
    await c.onFix(Fix(s.lat, s.lng, 5, DateTime.now()));
    expect(c.blocker, isNull);
    expect(c.trip!.lastFix, isNotNull);
    c.dispose();
  });

  test('shift alarm rings before the next shift on a work day', () {
    const plan = ShiftPlan(on: true, evening: 15 * 60);
    // 2026-12-24 خميس.
    expect(plan.next(DateTime(2026, 12, 24, 5)), DateTime(2026, 12, 24, 6, 30));
    expect(plan.next(DateTime(2026, 12, 24, 6, 30)), DateTime(2026, 12, 24, 14, 30));
    // بعد دوام الخميس: الجمعة عطلة، فالسبت.
    expect(plan.next(DateTime(2026, 12, 24, 16)), DateTime(2026, 12, 26, 6, 30));
    expect(const ShiftPlan().next(DateTime(2026, 12, 24)), isNull);
    expect(ShiftPlan.fromJson(plan.toJson()).times, [420, 900]);
  });

  group('review fixes', () {
    Future<(DemoBackend, SharedPreferences)> setUp() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      return (DemoBackend(prefs), prefs);
    }

    test('only Jawwal and Ooredoo numbers, in local form', () {
      expect(normalizeMobile('0599123456'), '0599123456');
      expect(normalizeMobile('+970 599 123456'), '0599123456');
      expect(normalizeMobile('00972569000001'), '0569000001');
      expect(normalizeMobile('970599123456'), '0599123456');
      expect(normalizeMobile('059912345'), isNull);
      expect(normalizeMobile('+1 202 555 0100'), isNull);
    });

    test('a trip that starts at the workplace does not mark every station', () async {
      final (backend, _) = await setUp();
      final stations = (await backend.driverHome('driver:d1')).stations;
      final end = stations.last;
      expect(detectStation(stations: stations, lastReached: -1, lat: end.lat, lng: end.lng, accuracy: 5), isNull);
      expect(detectStation(stations: stations, lastReached: 2, lat: end.lat, lng: end.lng, accuracy: 5), 4);
    });

    test('a forgotten trip ends itself, and an old one is not resumed', () async {
      final (backend, prefs) = await setUp();
      var now = DateTime(2026, 12, 27, 7);
      TripController make() => TripController(
          backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation(), now: () => now);
      final c = make();
      await c.load();
      await c.start();
      final s = c.trip!.stations.first;
      await c.onFix(Fix(s.lat, s.lng, 5, now));
      now = now.add(const Duration(minutes: 30));
      await c.endIfForgotten();
      expect(c.running, isTrue);
      now = now.add(const Duration(minutes: 20));
      await c.endIfForgotten();
      expect(c.running, isFalse);
      await c.start();
      c.dispose();
      now = now.add(const Duration(days: 1));
      final next = make();
      await next.load();
      expect(next.running, isFalse);
      next.dispose();
    });

    test('restarting a trip does not text employees again; a fixed bus texts those told it broke', () async {
      final (backend, prefs) = await setUp();
      final home = await backend.driverHome('driver:d1');
      await backend.riderJoin(home.employeeCode);
      await backend.adminSmsAdd('admin', 'd1', '', '0599000001', home.stations[1].id);
      var now = DateTime(2026, 12, 27, 7, 5);
      final guard = FakeGuard();
      final c = TripController(
          backend: backend,
          prefs: prefs,
          token: 'driver:d1',
          sourceFor: (_) => NoLocation(),
          guard: () => guard,
          now: () => now,
          smsGap: Duration.zero);
      Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));
      await c.load();
      await c.setSmsOn(true);
      expect(c.startSmsCount, 1);
      await c.start();
      await settle();
      await c.end();
      expect(c.startSmsCount, 0);
      await c.start();
      await settle();
      expect(guard.sent.map((m) => m.$2), ['باصك: الباص طلع الساعة 7:05 ص.']);
      await c.reportBreakdown();
      await settle();
      await c.fixBreakdown();
      await settle();
      expect(guard.sent.map((m) => m.$2).skip(1), [kSmsBrokenDefault, kSmsFixed]);
      c.dispose();
    });

    test('a failed text is retried until it goes', () async {
      final (backend, prefs) = await setUp();
      final home = await backend.driverHome('driver:d1');
      await backend.adminSmsAdd('admin', 'd1', '', '0599000001', home.stations[1].id);
      final guard = FakeGuard()..smsWorks = false;
      final c = TripController(
          backend: backend,
          prefs: prefs,
          token: 'driver:d1',
          sourceFor: (_) => NoLocation(),
          guard: () => guard,
          smsGap: Duration.zero,
          smsRetry: const Duration(milliseconds: 10));
      await c.load();
      await c.setSmsOn(true);
      await c.start();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(guard.sent, isEmpty);
      expect(c.sms.retrying, isTrue);
      guard.smsWorks = true;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(guard.sent.length, 1);
      await backend.adminSmsRemove('admin', (await backend.adminSmsList('admin')).single.id!);
      await c.refreshSms();
      expect(c.smsSubs, isEmpty);
      c.dispose();
    });

    test('station times and driver report time reach the driver and the alarm', () async {
      final (backend, prefs) = await setUp();
      final line = (await backend.adminOverview('admin')).lines.first;
      await backend.adminSetStationTimes('admin', line.stations.first.id, 405, 410);
      await backend.adminSetLineReport('admin', line.id, 390);
      final c = TripController(
          backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation());
      await c.load();
      expect(c.home!.stations.first.depart, 410);
      expect(c.shift.morning, 390);
      expect(scheduleText(405, 410), 'يوصل 6:45 ص، يطلع 6:50 ص');
      final code = await backend.adminResetCode('admin', 'd1');
      expect((await backend.staffLogin(DemoBackend.driverPhone, code)).role, Role.driver);
      c.dispose();
    });
  });

  test('arabic helpers', () {
    expect(stationsCount(1), 'محطة وحدة');
    expect(stationsCount(2), 'محطتين');
    expect(stationsCount(5), '5 محطات');
    expect(ago(const Duration(seconds: 20)), 'قبل 20 ثانية');
    expect(ago(const Duration(minutes: 6)), 'قبل 6 دقايق');
    expect(westernDigits('٤٨٢٧'), '4827');
  });

  group('morning, evening, who gets the text, home on the map', () {
    Future<(DemoBackend, SharedPreferences)> demo() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      return (DemoBackend(prefs), prefs);
    }

    test('the evening trip runs the stations backwards with its own times', () async {
      final (backend, prefs) = await demo();
      final s = (await backend.driverHome('driver:d1')).stations;
      await backend.adminSetStationTimes('admin', s.first.id, 400, 400);
      await backend.adminSetStationBackTimes('admin', s.last.id, null, 900);
      await backend.adminSetStationBackTimes('admin', s.first.id, 940, null);
      final home = await backend.driverHome('driver:d1');
      expect(dirAt(home.stations, 6 * 60), TripDir.go);
      expect(dirAt(home.stations, 14 * 60), TripDir.back);
      final back = routeFor(home.stations, TripDir.back);
      expect(back.first.id, s.last.id);
      expect(back.first.depart, 900);
      expect(back.last.arrive, 940);

      var now = DateTime(2026, 12, 27, 15);
      final guard = FakeGuard();
      final c = TripController(
          backend: backend,
          prefs: prefs,
          token: 'driver:d1',
          sourceFor: (_) => NoLocation(),
          guard: () => guard,
          now: () => now);
      await c.load();
      expect(c.nextDir, TripDir.back);
      await c.start();
      expect(c.trip!.stations.first.id, s.last.id);
      await c.onFix(Fix(s.last.lat, s.last.lng, 5, now));
      expect(c.trip!.lastReached, 0);
      await c.flush();
      final overview = await backend.adminOverview('admin');
      expect(overview.drivers.first.lastDir, TripDir.back);
      final link = await backend.riderJoin(home.employeeCode);
      final rider = RiderController(backend: backend, prefs: prefs, link: link);
      await rider.refresh();
      expect(rider.dir, TripDir.back);
      expect(rider.stations.first.id, s.last.id);
      await c.end();
      c.dispose();
      rider.dispose();
    });

    test('evening duty needs its own attendance', () async {
      final (backend, prefs) = await demo();
      var now = DateTime(2026, 12, 27, 6);
      final c = TripController(
          backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation(), now: () => now);
      await c.load();
      await c.markPresent();
      expect(c.presentAt, isNotNull);
      now = DateTime(2026, 12, 27, 15);
      expect(c.presentAt, isNull);
      c.dispose();
    });

    test('station by station: each employee gets one text when the bus leaves the station before theirs', () async {
      final (backend, prefs) = await demo();
      final s = (await backend.driverHome('driver:d1')).stations;
      await backend.adminSmsAdd('admin', 'd1', 'أول', '0599000001', s[0].id);
      await backend.adminSmsAdd('admin', 'd1', 'تاني', '0599000002', s[1].id);
      await backend.adminSmsAdd('admin', 'd1', 'رابع', '0599000004', s[3].id);
      var now = DateTime(2026, 12, 27, 7);
      final guard = FakeGuard();
      final c = TripController(
          backend: backend,
          prefs: prefs,
          token: 'driver:d1',
          sourceFor: (_) => NoLocation(),
          guard: () => guard,
          now: () => now,
          smsGap: Duration.zero);
      Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));
      Future<void> at(double lat, double lng) async {
        now = now.add(const Duration(minutes: 2));
        await c.onFix(Fix(lat, lng, 5, now));
        await settle();
      }

      await c.load();
      await c.setSmsOn(true);
      await c.setSmsMode(SmsMode.stations);
      expect(c.startSmsCount, 1);
      await c.start();
      await settle();
      expect(guard.sent.map((m) => m.$1), ['0599000001']);
      await at(s[0].lat, s[0].lng);
      expect(guard.sent.length, 1);
      await at((s[0].lat + s[1].lat) / 2, (s[0].lng + s[1].lng) / 2);
      expect(guard.sent.last, ('0599000002', smsNextText(s[0].name)));
      await at(s[1].lat, s[1].lng);
      await at(s[2].lat, s[2].lng);
      await at((s[2].lat + s[3].lat) / 2, (s[2].lng + s[3].lng) / 2);
      expect(guard.sent.map((m) => m.$1), ['0599000001', '0599000002', '0599000004']);
      expect(smsSegments(smsNextText('محطة ' * 20)), 1);
      await c.end();
      c.dispose();
    });

    test('picked mode texts only the chosen numbers', () async {
      final (backend, prefs) = await demo();
      final s = (await backend.driverHome('driver:d1')).stations;
      await backend.adminSmsAdd('admin', 'd1', '', '0599000001', s[1].id);
      await backend.adminSmsAdd('admin', 'd1', '', '0599000002', s[2].id);
      final guard = FakeGuard();
      final c = TripController(
          backend: backend,
          prefs: prefs,
          token: 'driver:d1',
          sourceFor: (_) => NoLocation(),
          guard: () => guard,
          smsGap: Duration.zero);
      await c.load();
      await c.setSmsOn(true);
      await c.setSmsMode(SmsMode.picked);
      await c.setSmsPicked('0599000002', true);
      expect(c.startSmsCount, 1);
      // ولا حدا محدد: ما في ولا رسالة، وسطر الإعدادات بينبّه.
      await c.setSmsPicked('0599000002', false);
      expect(c.smsTargets, isEmpty);
      await c.setSmsPicked('0599000002', true);
      await c.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(guard.sent.map((m) => m.$1), ['0599000002']);
      await c.end();
      c.dispose();
    });

    test('walking time from a home pinned on the map', () async {
      final (backend, prefs) = await demo();
      final link = await backend.riderJoin('482715');
      final c = RiderController(backend: backend, prefs: prefs, link: link);
      await c.refresh();
      final s = c.stations[2];
      c.myStation = s.id;
      expect(walkMinutesFor(0), 1);
      expect(walkMinutesFor(575), 10);
      // حوالي 556 متر شمال المحطة.
      await c.setHome(s.lat + 0.005, s.lng);
      expect(c.walkFromHome, isTrue);
      expect(c.walk, 10);
      c.myStation = c.stations[1].id;
      expect(c.walk, isNot(10));
      await c.typeWalk(4);
      c.myStation = s.id;
      expect(c.walk, 4);
      c.dispose();
    });
  });

  group('new design', () {
    Future<(DemoBackend, SharedPreferences)> demo() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      return (DemoBackend(prefs), prefs);
    }

    test('late or on time compares with the station schedule', () {
      const s = Station(id: 'a', name: 'أ', lat: 0, lng: 0, arrive: 410);
      expect(lateMinutes(s, DateTime(2026, 12, 27, 6, 52)), 2);
      expect(lateText(2), 'متأخر دقيقتين');
      expect(lateText(0), 'بوقته');
      expect(lateShort(-4), 'بدري 4 د');
      expect(lateMinutes(s, DateTime(2026, 12, 27, 15)), isNull, reason: 'another shift');
      expect(leaveAt(DateTime(2026, 12, 27, 6, 57), 5), DateTime(2026, 12, 27, 6, 52));
    });

    test('the departure from a station and the driver attendance reach riders and admin', () async {
      final (backend, prefs) = await demo();
      final c = TripController(backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation());
      await c.load();
      expect(c.presentAt, isNull);
      await c.markPresent();
      expect(c.presentAt, isNotNull);
      await c.start();
      final s = c.trip!.stations;
      await c.onFix(Fix(s[0].lat, s[0].lng, 5, DateTime.now()));
      expect(c.trip!.leftAt(0), isNull);
      await c.onFix(Fix((s[0].lat + s[1].lat) / 2, (s[0].lng + s[1].lng) / 2, 5, DateTime.now()));
      expect(c.trip!.leftAt(0), isNotNull);
      await c.flush();
      final snap = await backend.riderSnapshot('rider:d1', null);
      expect(snap.trip!.left.keys, [s[0].id]);
      final overview = await backend.adminOverview('admin');
      final d = overview.drivers.first;
      expect(d.presentAt, isNotNull);
      expect(d.lastStationId, s[0].id);
      final report = await backend.adminReport('admin', DateTime.now().subtract(const Duration(days: 1)), DateTime.now());
      expect(report.trips.single.stops.single.leftAt, isNotNull);
      expect(report.trips.single.presentAt, isNotNull);
      await c.end();
      c.dispose();
    });

    test('the rider alert choice is saved, and resent when the net returns', () async {
      final (backend, prefs) = await demo();
      final link = await backend.riderJoin('482715');
      final c = RiderController(backend: backend, prefs: prefs, link: link);
      await c.refresh();
      c.myStation = 's3';
      c.walk = 10;
      backend.offline = true;
      expect(await c.setAlert(RiderAlert.leave), isFalse);
      expect(c.alert, RiderAlert.leave);
      backend.offline = false;
      await c.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(backend.alerts[link.token], ('leave', 10));
      c.dispose();
    });

    test('the employee alarm follows the station schedule', () async {
      final (backend, prefs) = await demo();
      final link = await backend.riderJoin('482715');
      final guard = FakeGuard();
      final c = RiderController(backend: backend, prefs: prefs, link: link, guard: guard);
      await c.refresh();
      // ما شغّله: التطبيق ما بيلمس المنبّه.
      expect(guard.alarms, isEmpty);
      final line = (await backend.adminOverview('admin')).lines.first;
      await backend.adminSetStationTimes('admin', line.stations[2].id, 7 * 60 + 10, 7 * 60 + 12);
      await c.refresh();
      c.myStation = line.stations[2].id;
      expect(await c.setBusAlarm(c.busAlarm.copyWith(on: true, lead: 15)), isTrue);
      expect(guard.alarms.last.$1, 'rider');
      expect(guard.alarms.last.$2.first, 7 * 60 + 10);
      // المسؤول غيّر الموعد: المنبّه بيلحقه.
      await backend.adminSetStationTimes('admin', line.stations[2].id, 7 * 60 + 20, 7 * 60 + 22);
      await c.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(guard.alarms.last.$2.first, 7 * 60 + 20);
      await c.setBusAlarm(c.busAlarm.copyWith(on: false));
      expect(guard.alarms.last.$2, isEmpty);
      c.dispose();
    });

    test('the contact number shows only when the bus is broken', () async {
      final (backend, _) = await demo();
      await backend.adminSetContact('admin', '0599000000');
      expect((await backend.adminOverview('admin')).contactPhone, '0599000000');
      await backend.adminSetContact('admin', '');
      expect((await backend.adminOverview('admin')).contactPhone, isNull);
    });
  });

  group('trip end to end on demo backend', () {
    late DateTime now;
    late SharedPreferences prefs;
    late DemoBackend backend;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      now = DateTime(2026, 12, 27, 6, 45);
      backend = DemoBackend(prefs, now: () => now);
    });

    Future<TripController> driver() async {
      final s = await backend.staffLogin(DemoBackend.driverPhone, DemoBackend.driverCode);
      final c = TripController(
          backend: backend, prefs: prefs, token: s.token, sourceFor: (_) => NoLocation(), now: () => now);
      await c.load();
      return c;
    }

    Fix fixAt(Station s) => Fix(s.lat, s.lng, 8, now);

    test('rider sees stations, offline ones arrive later with the right time', () async {
      final d = await driver();
      final link = await backend.riderJoin('482715');
      final rider = RiderController(backend: backend, prefs: prefs, link: link, now: () => now);
      await rider.refresh();
      expect(rider.phase, RiderPhase.waiting);
      expect(rider.stations.length, 5);

      await d.start();
      final route = d.trip!.stations;
      await d.onFix(fixAt(route[0]));
      await rider.refresh();
      expect(rider.phase, RiderPhase.live);
      expect(describeBus(rider.stations, rider.trip!).lastReached, 0);

      backend.offline = true;
      now = now.add(const Duration(minutes: 4));
      await d.onFix(fixAt(route[1]));
      final passedAt = now;
      expect(d.online, isFalse);
      expect(d.pendingStations, 1);
      now = now.add(const Duration(minutes: 3));
      await rider.refresh();
      expect(rider.offline, isTrue);
      expect(rider.phase, RiderPhase.stale);

      backend.offline = false;
      await d.flush();
      expect(d.pendingStations, 0);
      await rider.refresh();
      expect(rider.trip!.reached[route[1].id]!.toUtc(), passedAt.toUtc());
      // آخر موقع عمره 3 دقايق: لازم يبين قديم حتى لو انبعت هلأ.
      expect(rider.age, const Duration(minutes: 3));
      expect(rider.phase, RiderPhase.stale);

      await d.end();
      expect(d.queue, isEmpty);
      await rider.refresh();
      expect(rider.phase, RiderPhase.finished);
      // رحلة هالاتجاه خلصت اليوم: ما بنرجع نقول «لسا ما طلع».
      now = now.add(const Duration(hours: 1));
      expect(rider.phase, RiderPhase.finished);
      d.dispose();
      rider.dispose();
    });

    test('a whole trip done offline survives an app restart', () async {
      var d = await driver();
      backend.offline = true;
      await d.start();
      final route = d.trip!.stations;
      await d.onFix(fixAt(route[0]));
      now = now.add(const Duration(minutes: 5));
      await d.onFix(fixAt(route[1]));
      await d.end();
      expect(d.queue.length, 1);
      d.dispose();

      d = await driver0(prefs, backend, () => now);
      expect(d.queue.length, 1);
      expect(d.home, isNotNull, reason: 'cached line is available offline');
      backend.offline = false;
      await d.flush();
      expect(d.queue, isEmpty);
      final snap = await backend.riderSnapshot('rider:d1', null);
      expect(snap.trip!.reached.length, 2);
      expect(snap.trip!.endedAt, isNotNull);
      d.dispose();
    });

    test('sending the same batch twice counts once', () async {
      final batch = SyncBatch(
          tripId: 't1',
          startedAgo: Duration.zero,
          events: [(id: 'e1', stationId: 's1', ago: Duration.zero)]);
      await backend.driverSync('driver:d1', batch);
      await backend.driverSync('driver:d1', batch);
      expect((await backend.riderSnapshot('rider:d1', null)).trip!.reached.length, 1);
    });

    test('admin adds a driver and a station', () async {
      final admin = await backend.staffLogin(DemoBackend.adminPhone, DemoBackend.adminCode);
      final codes = await backend.adminAddDriver(admin.token, 'سواق جديد', '0591234567', 'line-morning');
      expect(codes.loginCode, hasLength(6));
      expect(codes.employeeCode, hasLength(6));
      expect((await backend.staffLogin('0591234567', codes.loginCode)).name, 'سواق جديد');
      await expectLater(backend.adminAddDriver(admin.token, 'x', '0591234567', 'line-morning'),
          throwsA(isA<BackendException>()));
      await backend.adminAddStation(admin.token, 'line-morning', 'جديدة', 31.95, 35.2);
      var line = (await backend.adminOverview(admin.token)).lines.first;
      expect(line.stations.last.name, 'جديدة');
      await backend.adminMoveStation(admin.token, line.stations.last.id, -1);
      line = (await backend.adminOverview(admin.token)).lines.first;
      expect(line.stations[4].name, 'جديدة');
      final snap = await backend.riderSnapshot('rider:d1', 1);
      expect(snap.stations, isNotNull, reason: 'version changed, so stations are resent');
      expect((await backend.riderSnapshot('rider:d1', snap.version)).stations, isNull);
    });
  });
  group('a day that does not go as planned', () {
    Future<(DemoBackend, SharedPreferences, void Function(DateTime))> setup(DateTime start) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var now = start;
      final backend = DemoBackend(prefs, now: () => now);
      await backend.adminSetStationTimes('admin', 's1', 7 * 60, 7 * 60);
      await backend.adminSetStationTimes('admin', 's2', 7 * 60 + 10, 7 * 60 + 12);
      return (backend, prefs, (DateTime t) => now = t);
    }

    test('bus not started five minutes after its time, holiday, and a finished trip', () async {
      var clock = DateTime(2026, 12, 28, 7, 3);
      final (backend, prefs, set) = await setup(clock);
      final link = await backend.riderJoin('482715');
      final c = RiderController(backend: backend, prefs: prefs, link: link, now: () => clock);
      await c.refresh();
      c.myStation = 's2';
      expect(c.phase, RiderPhase.waiting);
      clock = DateTime(2026, 12, 28, 7, 6);
      set(clock);
      await c.refresh();
      expect(c.phase, RiderPhase.notStarted);
      // معلومة قديمة والنت قاطع: ما بنقول «ما بدأ».
      backend.offline = true;
      clock = clock.add(const Duration(minutes: 3));
      set(clock);
      await c.refresh();
      expect(c.phase, RiderPhase.waiting);
      backend.offline = false;
      await backend.adminSetHoliday('admin', 'line-morning', true);
      await c.refresh();
      expect(c.phase, RiderPhase.off);
      await backend.adminSetHoliday('admin', 'line-morning', false);
      await backend.driverSync('driver:d1',
          const SyncBatch(tripId: 't1', startedAgo: Duration(minutes: 5), endedAgo: Duration.zero, events: []));
      clock = clock.add(const Duration(minutes: 45));
      set(clock);
      await c.refresh();
      expect(c.phase, RiderPhase.finished);
      // يوم الجمعة مش دوام.
      await backend.adminSetWorkDays('admin', 'line-morning', [6, 7, 1, 2, 3, 4]);
      clock = DateTime(2027, 1, 1, 8, 0);
      set(clock);
      await c.refresh();
      expect(c.phase, RiderPhase.off);
      c.dispose();
    });

    test('the substitute drives the line for one day only', () async {
      var clock = DateTime(2026, 12, 28, 6, 50);
      final (backend, prefs, set) = await setup(clock);
      final link = await backend.riderJoin('482715');
      await backend.adminSetSub('admin', 'd1', 'd2');
      await expectLater(backend.adminSetSub('admin', 'd2', 'd2'), completes);
      final home = await backend.driverHome('driver:d2');
      expect(home.subFor, 'السواق 1');
      expect(home.employeeCode, '482715');
      expect(home.stations.first.id, 's1');
      expect((await backend.driverHome('driver:d1')).subBy, 'السواق 2');
      await backend.driverSync('driver:d2',
          const SyncBatch(tripId: 't2', startedAgo: Duration.zero, events: [(id: 'e', stationId: 's1', ago: Duration.zero)]));
      expect((await backend.riderSnapshot(link.token, null)).trip!.reached.keys, ['s1']);
      final report = await backend.adminReport('admin', DateTime(2026, 12, 28), DateTime(2026, 12, 28));
      expect((report.trips.single.driver, report.trips.single.by), ('السواق 1', 'السواق 2'));

      // البديل بيفتح تطبيقه تاني يوم بدون نت: بيرجع لخطه، وأرقام خط مبارح بتنمسح.
      await backend.adminSmsAdd('admin', 'd1', '', '0599000001', 's2');
      TripController open() => TripController(
          backend: backend, prefs: prefs, token: 'driver:d2', sourceFor: (_) => NoLocation(), now: () => clock);
      var d = open();
      await d.load();
      await d.refreshSms();
      expect(d.subFor, 'السواق 1');
      expect(d.smsSubs, hasLength(1));
      d.dispose();
      clock = DateTime(2026, 12, 29, 6, 50);
      set(clock);
      backend.offline = true;
      d = open();
      await d.load();
      expect(d.subFor, isNull);
      expect(d.smsSubs, isEmpty);
      d.dispose();
      backend.offline = false;
      expect((await backend.driverHome('driver:d2')).employeeCode, '615324');
    });

    test('stations are copied or moved to another line before its workplace', () async {
      final (backend, _, _) = await setup(DateTime(2026, 12, 28, 6, 50));
      await backend.adminAddLine('admin', 'خط جديد');
      Future<AdminLine> line(String name) async =>
          (await backend.adminOverview('admin')).lines.firstWhere((l) => l.name == name);
      final from = await line('خط الصبح');
      var to = await line('خط جديد');
      await backend.adminSmsAdd('admin', 'd1', '', '0599000001', 's2');
      // نسخ لخط فاضي: نفس الترتيب والمواعيد، والخط الأصلي زي ما هو.
      expect(await backend.adminCopyStations('admin', ['s2', 's1'], to.id, move: false), 0);
      to = await line('خط جديد');
      expect([for (final s in to.stations) s.name], [from.stations[0].name, from.stations[1].name]);
      expect(to.stations.first.arrive, 7 * 60);
      expect(to.stations.first.id, isNot('s1'));
      expect((await line('خط الصبح')).stations.length, from.stations.length);
      // نقل: بتنشال من هناك، وبتنضاف قبل آخر محطة، ورقمها بصير بدون محطة.
      expect(await backend.adminCopyStations('admin', ['s2'], to.id, move: true), 1);
      to = await line('خط جديد');
      expect(to.stations[1].id, 's2');
      expect(to.stations.length, 3);
      expect((await line('خط الصبح')).stations.map((s) => s.id), isNot(contains('s2')));
      expect((await backend.adminSmsList('admin')).single.stationId, isNull);
      await expectLater(backend.adminCopyStations('admin', ['s1'], from.id, move: true), throwsA(isA<BackendException>()));
    });

    test('a line is renamed, and deleted only when it has no stations', () async {
      final (backend, _, _) = await setup(DateTime(2026, 12, 28, 6, 50));
      await backend.adminAddLine('admin', 'خط جديد');
      Future<List<AdminLine>> lines() async => (await backend.adminOverview('admin')).lines;
      final from = (await lines()).firstWhere((l) => l.name == 'خط الصبح');
      final to = (await lines()).firstWhere((l) => l.name == 'خط جديد');
      final link = await backend.riderJoin('482715');
      await backend.adminRenameLine('admin', from.id, ' خط أبو رمضان ');
      expect((await lines()).firstWhere((l) => l.id == from.id).name, 'خط أبو رمضان');
      await expectLater(backend.adminDeleteLine('admin', from.id, moveTo: to.id), throwsA(isA<BackendException>()));
      await backend.adminCopyStations('admin', [for (final s in from.stations) s.id], to.id, move: true);
      // على الخط سواق: ما بينحذف بدون ما ننقله.
      await expectLater(backend.adminDeleteLine('admin', from.id), throwsA(isA<BackendException>()));
      await backend.adminDeleteLine('admin', from.id, moveTo: to.id);
      expect((await lines()).map((l) => l.id), isNot(contains(from.id)));
      final d = (await backend.adminOverview('admin')).drivers.firstWhere((d) => d.id == 'd1');
      expect(d.lineId, to.id);
      // الموظف بضل داخل، وبيشوف محطات الخط الجديد.
      expect((await backend.riderSnapshot(link.token, null)).stations!.length, from.stations.length);
    });

    test('a new employee code signs the old riders out', () async {
      final (backend, _, _) = await setup(DateTime(2026, 12, 28, 6, 50));
      final old = await backend.riderJoin('482715');
      final code = await backend.adminNewEmployeeCode('admin', 'd1');
      expect(code, isNot('482715'));
      await expectLater(backend.riderSnapshot(old.token, null), throwsA(isA<AuthException>()));
      await expectLater(backend.riderJoin('482715'), throwsA(isA<BackendException>()));
      final fresh = await backend.riderJoin(code);
      expect(fresh.token, isNot(old.token));
      await backend.riderSnapshot(fresh.token, null);
    });

    test('the driver closes the day, changes the code, and riders see who drives', () async {
      var clock = DateTime(2026, 12, 28, 6, 50);
      final (backend, prefs, _) = await setup(clock);
      final link = await backend.riderJoin('482715');
      expect((await backend.riderSnapshot(link.token, null)).driver, 'السواق 1');
      await backend.adminSetSub('admin', 'd1', 'd2');
      expect((await backend.riderSnapshot(link.token, null)).driver, 'السواق 2');
      // البديل ما بغيّر كود خط غيره.
      await expectLater(backend.driverNewEmployeeCode('driver:d2'), throwsA(isA<BackendException>()));
      await backend.adminSetSub('admin', 'd1', null);

      final c = await driver0(prefs, backend, () => clock);
      await c.refreshHome();
      await c.setHoliday(true);
      expect(c.offReason, 'holiday');
      expect((await backend.riderSnapshot(link.token, null)).off, 'holiday');
      await c.setHoliday(false);
      expect(c.offReason, isNull);
      final code = await c.newEmployeeCode();
      expect(c.home!.employeeCode, code);
      expect(code, isNot('482715'));
      await expectLater(backend.riderSnapshot(link.token, null), throwsA(isA<AuthException>()));
      c.dispose();
    });
  });
}

Future<TripController> driver0(SharedPreferences prefs, DemoBackend backend, DateTime Function() now) async {
  final c = TripController(backend: backend, prefs: prefs, token: 'driver:d1', sourceFor: (_) => NoLocation(), now: now);
  await c.load();
  return c;
}
