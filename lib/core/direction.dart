import '../models.dart';

/// الصبح: من أول محطة للشغل. المسا: رجعة من الشغل بنفس المحطات بالعكس.
enum TripDir { go, back }

TripDir tripDir(Object? name) => TripDir.values.asNameMap()[name] ?? TripDir.go;

/// المحطات بترتيب الرحلة ومواعيدها.
List<Station> routeFor(List<Station> stations, TripDir dir) =>
    dir == TripDir.go ? stations : [for (final s in stations.reversed) s.forBack()];

/// أي رحلة جاي دورها بهالدقيقة من اليوم: من نص المدة بين الطلعتين بتصير «رجعة».
TripDir dirAt(List<Station> stations, int minute) {
  final a = stations.isEmpty ? null : stations.first.depart ?? stations.first.arrive;
  final b = stations.isEmpty ? null : stations.last.backDepart ?? stations.last.backArrive;
  final split = a != null && b != null && b > a ? (a + b) ~/ 2 : 12 * 60;
  return minute >= split ? TripDir.back : TripDir.go;
}

TripDir dirOfTime(List<Station> stations, DateTime at) => dirAt(stations, at.hour * 60 + at.minute);
