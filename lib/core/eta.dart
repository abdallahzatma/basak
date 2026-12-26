import '../config.dart';
import '../models.dart';
import 'geo.dart';

class Eta {
  const Eta({required this.arrival, required this.rough});

  /// وقت الوصول المتوقع لمحطة الموظف (بساعة السيرفر).
  final DateTime arrival;

  /// true إذا في مقطع ما إله رحلات سابقة وحسبناه من المسافة.
  final bool rough;
}

/// تقدير متى بوصل الباص للمحطة [target]، من آخر معلومة وصلت.
///
/// بينحسب على موبايل الموظف، فالعد بضل ماشي حتى لو انقطعت التحديثات.
/// بيرجع null إذا الباص مر من المحطة أو ما في معلومة كافية.
Eta? estimateArrival({
  required List<Station> stations,
  required List<int?> typical,
  required TripInfo trip,
  required int target,
}) {
  if (target < 0 || target >= stations.length) return null;
  var last = -1;
  for (var i = 0; i < stations.length; i++) {
    if (trip.reached.containsKey(stations[i].id)) last = i;
  }
  if (target <= last) return null;

  var rough = false;
  double meters(double lat, double lng, Station s) => distanceMeters(lat, lng, s.lat, s.lng);
  double drive(double m) => m * kRoadFactor / kAssumedSpeed;
  double leg(int i) {
    if (i < typical.length && typical[i] != null) return typical[i]!.toDouble();
    rough = true;
    return drive(meters(stations[i].lat, stations[i].lng, stations[i + 1])) + 30;
  }

  double legs(int from) {
    var sum = 0.0;
    for (var i = from; i < target; i++) {
      sum += leg(i);
    }
    return sum;
  }

  DateTime after(DateTime base, double seconds) => base.add(Duration(seconds: seconds.round()));

  final hasPosition = trip.lat != null && trip.lng != null && trip.positionAt != null;

  if (last < 0) {
    if (!hasPosition) return null;
    final toFirst = drive(meters(trip.lat!, trip.lng!, stations.first));
    return Eta(arrival: after(trip.positionAt!, toFirst + legs(0)), rough: true);
  }

  final reachedAt = trip.reached[stations[last].id]!;
  // الموقع أقدم من آخر محطة (وصلت المحطة والموقع لسا لأ): بنحسب من المحطة.
  if (!hasPosition || trip.positionAt!.isBefore(reachedAt)) {
    final total = legs(last);
    return Eta(arrival: after(reachedAt, total), rough: rough);
  }
  final fromLast = meters(trip.lat!, trip.lng!, stations[last]);
  var first = leg(last);
  if (fromLast > kStationRadiusMeters) {
    final toNext = meters(trip.lat!, trip.lng!, stations[last + 1]);
    first *= toNext / (fromLast + toNext);
  }
  final total = first + legs(last + 1);
  return Eta(arrival: after(trip.positionAt!, total), rough: rough);
}
