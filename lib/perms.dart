import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

/// أذونات أول التطبيق.
enum AppPermission { notifications, battery, location, sms, phone }

Permission _of(AppPermission p) => switch (p) {
      AppPermission.notifications => Permission.notification,
      AppPermission.battery => Permission.ignoreBatteryOptimizations,
      AppPermission.location => Permission.locationWhenInUse,
      AppPermission.sms => Permission.sms,
      AppPermission.phone => Permission.phone,
    };

abstract class Permissions {
  Future<bool> granted(AppPermission p);
  Future<bool> request(AppPermission p);
  Future<void> openSettings();

  /// اسم الشركة المصنعة للموبايل (samsung, xiaomi...).
  Future<String> maker();
}

class AndroidPermissions implements Permissions {
  static const _channel = MethodChannel('basak/device');

  @override
  Future<bool> granted(AppPermission p) async {
    try {
      return await _of(p).isGranted;
    } on Exception catch (e) {
      debugPrint('permission: $e');
      return false;
    }
  }

  @override
  Future<bool> request(AppPermission p) async {
    try {
      final status = await _of(p).request();
      // رفض مرتين: أندرويد ما عاد يسأل، بنفتح الإعدادات.
      if (status.isPermanentlyDenied && p != AppPermission.sms) await openAppSettings();
      return status.isGranted;
    } on Exception catch (e) {
      debugPrint('permission: $e');
      return false;
    }
  }

  @override
  Future<void> openSettings() async {
    await openAppSettings();
  }

  @override
  Future<String> maker() async {
    try {
      return (await _channel.invokeMethod<String>('maker') ?? '').toLowerCase();
    } on Exception {
      return '';
    }
  }
}
