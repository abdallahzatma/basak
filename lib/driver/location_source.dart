import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models.dart';

class Fix {
  const Fix(this.lat, this.lng, this.accuracy, this.at, {this.mock = false});

  /// موقع من تطبيق موقع وهمي: ما بنقبله.
  final bool mock;

  final double lat;
  final double lng;
  final double accuracy;
  final DateTime at;
}

abstract class LocationSource {
  /// بيرجع رسالة خطأ إذا ما منقدر ناخد الموقع.
  Future<String?> prepare();
  Stream<Fix> fixes();
}

/// GPS الموبايل، بخدمة أمامية عشان يضل شغال والشاشة مطفية.
class GpsLocationSource implements LocationSource {
  @override
  Future<String?> prepare() => prepareGps(askNotification: true);

  @override
  Stream<Fix> fixes() => Geolocator.getPositionStream(
        locationSettings: AndroidSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 0,
          intervalDuration: const Duration(seconds: 5),
          foregroundNotificationConfig: const ForegroundNotificationConfig(
            notificationTitle: 'باصك: الرحلة شغالة',
            notificationText: 'الموظفين شايفين وين إنت لحد ما تنهي الرحلة',
            notificationChannelName: 'الرحلة',
            enableWakeLock: true,
            setOngoing: true,
          ),
        ),
      ).map((p) => Fix(p.latitude, p.longitude, p.accuracy, DateTime.now(), mock: p.isMocked));
}

const kLocationDenied = 'التطبيق محتاج يعرف موقعك. اسمحله من إعدادات الموبايل';
const kLocationCoarse = 'من إعدادات الموبايل، شغّل «الموقع الدقيق» للتطبيق';

Future<String?> prepareGps({bool askNotification = false}) async {
  if (!await Geolocator.isLocationServiceEnabled()) return 'الـGPS مطفي. شغّله من إعدادات الموبايل';
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
  if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
    return kLocationDenied;
  }
  if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced) {
    return kLocationCoarse;
  }
  // أندرويد 13 وفوق: بدون هالإذن الإشعار ما بظهر (الخدمة بتشتغل برضه).
  if (askNotification) await Permission.notification.request();
  return null;
}

/// للتجربة: باص وهمي بمشي على محطات الخط.
class SimulatedLocationSource implements LocationSource {
  SimulatedLocationSource(this.stations, {this.step = const Duration(seconds: 2), this.stepsPerLeg = 8});

  final List<Station> stations;
  final Duration step;
  final int stepsPerLeg;

  @override
  Future<String?> prepare() async => null;

  @override
  Stream<Fix> fixes() async* {
    for (var i = 0; i < stations.length; i++) {
      final from = stations[i];
      final to = i + 1 < stations.length ? stations[i + 1] : from;
      final parts = i + 1 < stations.length ? stepsPerLeg : 1;
      for (var k = 0; k < parts; k++) {
        final f = k / parts;
        yield Fix(from.lat + (to.lat - from.lat) * f, from.lng + (to.lng - from.lng) * f, 5, DateTime.now());
        await Future<void>.delayed(step);
      }
    }
  }
}
