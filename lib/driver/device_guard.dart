import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

/// الأشياء اللي لازم تضل شغالة طول الرحلة على موبايل السواق.
abstract class DeviceGuard {
  Future<bool> gpsOn();

  /// «البيانات مشغلة»، مش «في إشارة». الإشارة الضعيفة ما بتوقف الرحلة.
  Future<bool> dataOn();

  Future<void> openGpsSettings();
  Future<void> openDataSettings();

  /// إشعار بصوت ورجّة بضل ظاهر لحد ما ينحل.
  Future<void> alert(String title, String text);
  Future<void> clearAlert();

  /// بيبدأ/بيوقف خدمة Kotlin اللي بتنبه إذا انسكر التطبيق أثناء الرحلة.
  Future<void> tripRunning(bool running);
}

/// للمحاكاة والاختبارات.
class AlwaysOnGuard implements DeviceGuard {
  @override
  Future<bool> gpsOn() async => true;
  @override
  Future<bool> dataOn() async => true;
  @override
  Future<void> openGpsSettings() async {}
  @override
  Future<void> openDataSettings() async {}
  @override
  Future<void> alert(String title, String text) async {}
  @override
  Future<void> clearAlert() async {}
  @override
  Future<void> tripRunning(bool running) async {}
}

/// الجزء الأصلي بملف MainActivity.kt.
class AndroidGuard implements DeviceGuard {
  static const _channel = MethodChannel('basak/device');

  @override
  Future<bool> gpsOn() async {
    try {
      return await Geolocator.isLocationServiceEnabled();
    } on Exception catch (e) {
      debugPrint('gpsOn: $e');
      return true; // ما بنوقف السواق إذا الموبايل ما جاوب. prepare() بيتأكد كمان.
    }
  }

  @override
  Future<bool> dataOn() async {
    try {
      return await _channel.invokeMethod<bool>('dataOn') ?? true;
    } on PlatformException catch (e) {
      debugPrint('dataOn: ${e.message}');
      return true; // ما بنوقف السواق إذا الموبايل ما جاوب.
    } on MissingPluginException {
      return true;
    }
  }

  @override
  Future<void> openGpsSettings() => Geolocator.openLocationSettings();

  @override
  Future<void> openDataSettings() => _call('openDataSettings');

  @override
  Future<void> alert(String title, String text) => _call('alert', {'title': title, 'text': text});

  @override
  Future<void> clearAlert() => _call('clearAlert');

  @override
  Future<void> tripRunning(bool running) => _call('tripRunning', {'running': running});

  Future<void> _call(String method, [Map<String, Object>? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on PlatformException catch (e) {
      debugPrint('$method: ${e.message}');
    } on MissingPluginException {
      // مش أندرويد.
    }
  }
}
