import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

/// ليش الموقع مش صالح. السواق ما بقدر يستعمل التطبيق لحد ما ينحل.
enum LocationIssue { off, denied, coarse, mock }

/// شريحة بموبايل السواق.
typedef SimInfo = ({int id, String name});

/// الأشياء اللي لازم تضل شغالة على موبايل السواق.
abstract class DeviceGuard {
  Future<bool> gpsOn();

  /// «البيانات مشغلة»، مش «في إشارة». الإشارة الضعيفة ما بتوقف الرحلة.
  Future<bool> dataOn();

  Future<void> openGpsSettings();
  Future<void> openDataSettings();

  /// الـGPS، وإذن الموقع، والموقع الدقيق. null يعني كله تمام.
  Future<LocationIssue?> locationIssue();

  /// بيثبّت منبّه الدوام بأندرويد. قائمة أوقات فاضية بتلغيه.
  /// [kind]: 'driver' منبّه الدوام، 'rider' تذكير الموظف بالباص.
  Future<void> setShiftAlarm(List<int> times, List<int> days, int lead, {String kind = 'driver'});

  /// إذن الإشعارات، عشان المنبّه يبين.
  Future<bool> askNotifications();

  /// بيطلب الإذن أو بيفتح الإعدادات المناسبة.
  Future<void> fixLocation(LocationIssue issue);

  /// إشعار بصوت ورجّة بضل ظاهر لحد ما ينحل.
  Future<void> alert(String title, String text);
  Future<void> clearAlert();

  /// بيبدأ/بيوقف خدمة Kotlin اللي بتنبه إذا انسكر التطبيق أثناء الرحلة.
  Future<void> tripRunning(bool running);

  /// إذن إرسال الرسائل. بينطلب مرة وحدة لما السواق يفعّلها.
  Future<bool> askSms();

  /// true إذا الشبكة أخدت الرسالة. [sim] null يعني الشريحة الافتراضية.
  Future<bool> sendSms(String phone, String text, {int? sim});

  /// إذن الرسائل لسا موجود؟
  Future<bool> smsAllowed();

  /// الشرائح الشغالة. [ask] بيطلب إذن «الهاتف» عشان نعرف أسماءها.
  Future<List<SimInfo>> sims({bool ask = false});

  /// إشعار عادي للسواق.
  Future<void> notice(String title, String text);

  /// صفحة التطبيق بإعدادات الموبايل (للأذونات).
  Future<void> openAppSettings();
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
  Future<LocationIssue?> locationIssue() async => await gpsOn() ? null : LocationIssue.off;
  @override
  Future<void> fixLocation(LocationIssue issue) async {}
  @override
  Future<void> setShiftAlarm(List<int> times, List<int> days, int lead, {String kind = 'driver'}) async {}
  @override
  Future<bool> askNotifications() async => true;
  @override
  Future<void> alert(String title, String text) async {}
  @override
  Future<void> clearAlert() async {}
  @override
  Future<void> tripRunning(bool running) async {}
  @override
  Future<bool> askSms() async => true;
  @override
  Future<bool> sendSms(String phone, String text, {int? sim}) async => true;
  @override
  Future<bool> smsAllowed() async => true;
  @override
  Future<List<SimInfo>> sims({bool ask = false}) async => const [];
  @override
  Future<void> notice(String title, String text) async {}
  @override
  Future<void> openAppSettings() async {}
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
  Future<void> setShiftAlarm(List<int> times, List<int> days, int lead, {String kind = 'driver'}) =>
      _call('shiftAlarm', {'times': times, 'days': days, 'lead': lead, 'kind': kind});

  @override
  Future<bool> askNotifications() async => (await ph.Permission.notification.request()).isGranted;

  @override
  Future<LocationIssue?> locationIssue() async {
    if (!await gpsOn()) return LocationIssue.off;
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        return LocationIssue.denied;
      }
      if (await Geolocator.getLocationAccuracy() == LocationAccuracyStatus.reduced) return LocationIssue.coarse;
    } on Exception catch (e) {
      debugPrint('location: $e'); // prepare() بيتأكد كمان.
    }
    return null;
  }

  @override
  Future<void> fixLocation(LocationIssue issue) async {
    try {
      if (issue == LocationIssue.off) {
        await openGpsSettings();
      } else if (issue == LocationIssue.denied) {
        // إذا رفض مرتين، أندرويد ما بسأل كمان: بنفتح الإعدادات.
        if (await Geolocator.requestPermission() == LocationPermission.deniedForever) await ph.openAppSettings();
      } else {
        await ph.openAppSettings();
      }
    } on Exception catch (e) {
      debugPrint('fix location: $e');
    }
  }

  @override
  Future<void> alert(String title, String text) => _call('alert', {'title': title, 'text': text});

  @override
  Future<void> clearAlert() => _call('clearAlert');

  @override
  Future<void> tripRunning(bool running) => _call('tripRunning', {'running': running});

  @override
  Future<bool> askSms() async => (await ph.Permission.sms.request()).isGranted;

  @override
  Future<bool> smsAllowed() => ph.Permission.sms.isGranted;

  @override
  Future<List<SimInfo>> sims({bool ask = false}) async {
    try {
      if (ask) {
        await ph.Permission.phone.request();
      } else if (!await ph.Permission.phone.isGranted) {
        return const [];
      }
      final list = await _channel.invokeListMethod<Map<Object?, Object?>>('sims') ?? const [];
      return [for (final s in list) (id: s['id']! as int, name: s['name']! as String)];
    } on PlatformException catch (e) {
      debugPrint('sims: ${e.message}');
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  Future<void> notice(String title, String text) => _call('notice', {'title': title, 'text': text});

  @override
  Future<bool> sendSms(String phone, String text, {int? sim}) async {
    try {
      return await _channel
              .invokeMethod<bool>('sendSms', {'phone': phone, 'text': text, 'sim': sim})
              .timeout(const Duration(seconds: 60), onTimeout: () => true) ??
          false; // ما وصل جواب: بنعتبرها انبعتت عشان ما تتكرر.
    } on PlatformException catch (e) {
      debugPrint('sendSms: ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> openAppSettings() => ph.openAppSettings();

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
