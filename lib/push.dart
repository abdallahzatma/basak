import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'config.dart';

/// بيرجّع رمز موبايل الموظف عند Firebase (بعد ما ينطلب إذن الإشعارات)،
/// أو null إذا الإشعارات مش مجهزة أو مرفوضة.
typedef PushToken = Future<String?> Function();

Future<void>? _ready;

Future<void> _init() async {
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
  // أندرويد ما بيعرض الإشعار لحاله والتطبيق مفتوح، فبنعرضه إحنا.
  FirebaseMessaging.onMessage.listen((message) {
    final n = message.notification;
    if (n == null) return;
    unawaited(const MethodChannel('basak/device')
        .invokeMethod<void>('notice', {'title': n.title, 'text': n.body}).catchError((_) {}));
  });
}

/// بتنادى أول ما يفتح التطبيق، عشان الإشعارات تبين وهو مفتوح.
Future<void> initPush() async {
  if (!kPushConfigured) return;
  try {
    await (_ready ??= _init());
  } on Exception catch (e) {
    _ready = null;
    debugPrint('push init: $e');
  }
}

Future<String?> firebasePushToken() async {
  if (!kPushConfigured) return null;
  try {
    await (_ready ??= _init());
    final permission = await FirebaseMessaging.instance.requestPermission();
    if (permission.authorizationStatus == AuthorizationStatus.denied) return null;
    return await FirebaseMessaging.instance.getToken().timeout(const Duration(seconds: 60));
  } on Exception catch (e) {
    if (Firebase.apps.isEmpty) _ready = null;
    debugPrint('push: $e');
    return null;
  }
}
