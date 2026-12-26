import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// ليش التنبيه ما بينسمع على هالموبايل.
enum SoundState { ok, blocked, muted, silent, volume, dnd }

const _channel = MethodChannel('basak/device');

/// null إذا ما منقدر نعرف (مثلاً مش أندرويد).
Future<SoundState?> soundState({required bool driver}) async {
  try {
    final name = await _channel.invokeMethod<String>('soundState', {'driver': driver});
    return SoundState.values.asNameMap()[name];
  } on Exception catch (e) {
    debugPrint('sound state: $e');
    return null;
  }
}

/// بيطلب إذن الإشعارات إذا ناقص، وبيرن تنبيه تجربة.
Future<void> testSound({required bool driver}) async {
  try {
    await Permission.notification.request();
    await _channel.invokeMethod<void>('testSound', {'driver': driver});
  } on Exception catch (e) {
    debugPrint('sound test: $e');
  }
}

Future<void> openSoundSettings({required bool driver}) async {
  try {
    await _channel.invokeMethod<void>('soundSettings', {'driver': driver});
  } on Exception catch (e) {
    debugPrint('sound settings: $e');
  }
}

// ---------- نغمة منبّه الدوام ----------

Future<T?> _tone<T>(String method, [Map<String, Object>? args]) async {
  try {
    return await _channel.invokeMethod<T>(method, args);
  } on Exception catch (e) {
    debugPrint('$method: $e');
    return null;
  }
}

/// اسم النغمة المختارة، وإذا النغمة الأصلية موجودة مع التطبيق.
Future<({String name, bool bundled})?> alarmTone() async {
  try {
    final m = await _channel.invokeMapMethod<String, Object?>('toneInfo');
    return m == null ? null : (name: m['name']! as String, bundled: m['bundled'] == true);
  } on Exception catch (e) {
    debugPrint('tone: $e');
    return null;
  }
}

Future<void> setAlarmTone(String id) => _tone<void>('setTone', {'id': id});

/// نغمات المنبّه اللي بالموبايل. null إذا رجع بدون ما يختار.
Future<String?> pickRingtone() => _tone<String>('pickRingtone');

/// ملف صوتي من الموبايل. null إذا رجع، و'' إذا ما زبط.
Future<String?> pickToneFile() => _tone<String>('pickToneFile');

Future<void> previewAlarm() async {
  await Permission.notification.request().catchError((_) => PermissionStatus.denied);
  await _tone<void>('previewAlarm');
}

/// منبّه حقيقي بعد دقيقة.
Future<void> testAlarmSoon() async {
  await Permission.notification.request().catchError((_) => PermissionStatus.denied);
  await _tone<void>('testAlarm');
}
