import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'config.dart';

/// بيرجّع رمز موبايل الموظف عند Firebase (بعد ما ينطلب إذن الإشعارات)،
/// أو null إذا الإشعارات مش مجهزة أو مرفوضة.
typedef PushToken = Future<String?> Function();

Future<String?> firebasePushToken() async {
  if (!kPushConfigured) return null;
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: kFirebaseApiKey,
          appId: kFirebaseAppId,
          messagingSenderId: kFirebaseSenderId,
          projectId: kFirebaseProjectId,
        ),
      );
    }
    final permission = await FirebaseMessaging.instance.requestPermission();
    if (permission.authorizationStatus == AuthorizationStatus.denied) return null;
    return await FirebaseMessaging.instance.getToken().timeout(const Duration(seconds: 60));
  } on Exception catch (e) {
    debugPrint('push: $e');
    return null;
  }
}
