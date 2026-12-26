import '../models.dart';
import 'direction.dart';

/// متأخر: وصل بعد وقته المعتاد بأكتر من هيك.
const kLateAfter = Duration(minutes: 5);

const _months = [
  'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران',
  'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول',
];
const _days = ['الإثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'];

String monthName(DateTime d) => '${_months[d.month - 1]} ${d.year}';

String dayName(DateTime d) => '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';

int _minuteOfDay(DateTime t) => t.toLocal().hour * 60 + t.toLocal().minute;

/// «7:05» من دقيقة باليوم.
String minuteText(int m) => '${(m ~/ 60) % 12 == 0 ? 12 : (m ~/ 60) % 12}:${(m % 60).toString().padLeft(2, '0')} '
    '${m < 720 ? 'ص' : 'م'}';

class StationStat {
  const StationStat({required this.name, required this.usualMinute, required this.visits, required this.late});

  final String name;

  /// الوقت المعتاد للوصول (وسيط) كدقيقة باليوم.
  final int usualMinute;
  final int visits;
  final int late;
}

class LineStat {
  const LineStat(
      {required this.line,
      required this.driver,
      required this.trips,
      this.average,
      required this.stations,
      this.dir = TripDir.go});

  final TripDir dir;

  final String line;
  final String driver;
  final int trips;

  /// معدل المدة من البداية لآخر محطة.
  final Duration? average;

  /// بترتيب الطريق.
  final List<StationStat> stations;
}

/// إحصائيات لكل سواق على خطه. بتنحسب على موبايل المسؤول من سجل الرحلات.
/// الرحلات اللي ما وصلت ولا محطة (كبسة تجربة) ما بتنحسب.
List<LineStat> lineStats(List<ReportTrip> trips) {
  final groups = <(String, String, TripDir), List<ReportTrip>>{};
  for (final t in trips) {
    if (t.stops.isNotEmpty) groups.putIfAbsent((t.line, t.driver, t.dir), () => []).add(t);
  }
  return [
    for (final MapEntry(key: (line, driver, dir), value: list) in groups.entries)
      () {
        final times = <String, List<int>>{};
        final offsets = <String, List<int>>{};
        var total = 0;
        for (final t in list) {
          total += t.stops.last.at.difference(t.startedAt).inSeconds;
          for (final s in t.stops) {
            times.putIfAbsent(s.name, () => []).add(_minuteOfDay(s.at));
            offsets.putIfAbsent(s.name, () => []).add(s.at.difference(t.startedAt).inSeconds);
          }
        }
        int median(List<int> v) {
          final sorted = [...v]..sort();
          return sorted[(sorted.length - 1) ~/ 2];
        }

        final names = times.keys.toList()..sort((a, b) => median(offsets[a]!).compareTo(median(offsets[b]!)));
        return LineStat(
          dir: dir,
          line: line,
          driver: driver,
          trips: list.length,
          average: Duration(seconds: total ~/ list.length),
          stations: [
            for (final n in names)
              StationStat(
                name: n,
                usualMinute: median(times[n]!),
                visits: times[n]!.length,
                late: times[n]!.where((m) => m - median(times[n]!) > kLateAfter.inMinutes).length,
              )
          ],
        );
      }()
  ];
}

/// التقرير كجدول CSV للمشاركة.
String reportCsv(AdminReport r) {
  String cell(String s) => s.contains(RegExp('[,"\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  String two(int n) => n.toString().padLeft(2, '0');
  String date(DateTime t) => '${t.toLocal().year}-${two(t.toLocal().month)}-${two(t.toLocal().day)}';
  String time(DateTime t) => '${two(t.toLocal().hour)}:${two(t.toLocal().minute)}';
  String line(ReportTrip t) => cell(t.dir == TripDir.back ? '${t.line} (رجعة)' : t.line);
  return [
    'التاريخ,السواق,الخط,المحطة,وقت الوصول',
    for (final t in r.trips) ...[
      '${date(t.startedAt)},${cell(t.driver)},${line(t)},بداية الرحلة,${time(t.startedAt)}',
      for (final s in t.stops) '${date(t.startedAt)},${cell(t.driver)},${line(t)},${cell(s.name)},${time(s.at)}',
    ],
    for (final b in r.breakdowns) ...[
      '${date(b.at)},${cell(b.driver)},,عطل بالباص,${time(b.at)}',
      if (b.fixedAt != null) '${date(b.fixedAt!)},${cell(b.driver)},,تصلّح الباص,${time(b.fixedAt!)}',
    ],
  ].join('\n');
}
