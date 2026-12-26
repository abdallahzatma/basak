import '../config.dart';
import '../models.dart';
import 'geo.dart';

/// بيرجع رقم ترتيب المحطة اللي وصلها الباص هلأ، أو null.
///
/// المحطات بتنحسب بالترتيب لقدام بس. إذا محطة انفاتت (GPS ضعيف أو الباص ما
/// مر فيها) بنكمل من اللي بعدها.
int? detectStation({
  required List<Station> stations,
  required int lastReached,
  required double lat,
  required double lng,
  required double accuracy,
  double radius = kStationRadiusMeters,
}) {
  if (accuracy > kMaxAccuracyMeters) return null;
  for (var i = lastReached + 1; i < stations.length; i++) {
    final s = stations[i];
    if (distanceMeters(lat, lng, s.lat, s.lng) > radius) continue;
    // آخر محطة (مقر العمل) بتنحسب بس إذا الباص مرّ قبل على المحطات اللي قريبة منها.
    // وإلا رحلة بتبدأ من عندها بتنحسب كلها «وصلت».
    final last = i == stations.length - 1;
    if (last && stations.length > 1 && (lastReached < 0 || lastReached < i - 3)) continue;
    // خط دائري: محطة بعيدة بالترتيب بس قريبة من محطة قطعناها، ما بنقفز إلها.
    if (i > lastReached + 1) {
      final overlaps = stations
          .take(lastReached + 1)
          .any((p) => distanceMeters(p.lat, p.lng, s.lat, s.lng) <= radius * 2);
      if (overlaps) continue;
    }
    return i;
  }
  return null;
}
