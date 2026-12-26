import 'package:flutter/services.dart';

/// بيفتح شاشة الاتصال على الرقم (بدون أي صلاحية: الموظف هو اللي بيكبس اتصال).
Future<bool> dialPhone(String phone) async {
  try {
    await const MethodChannel('basak/device').invokeMethod<void>('dial', {'phone': phone});
    return true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
