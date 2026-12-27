import 'package:flutter/material.dart';

import '../widgets/kit.dart';

/// «تسجيل الخروج» للسواق: بنحكي شو رح يصير قبل ما يطلع.
Future<bool> confirmDriverLogout(BuildContext context, {bool running = false}) => _confirm(context,
    title: 'تسجيل الخروج؟',
    body: '${running ? 'الرحلة الشغالة بتنتهي. ' : ''}منبّه الدوام بيوقف، ولترجع بدك رقمك ورمز الدخول.',
    ok: 'اخرج');

Future<bool> confirmAdminLogout(BuildContext context) => _confirm(context,
    title: 'تسجيل الخروج؟',
    body: 'ما بتوصلك تنبيهات «ما بدأ» لحد ما ترجع، ولترجع بدك رقمك ورمز الدخول.',
    ok: 'اخرج');

/// الموظف ما عنده حساب: «غيّر كود السواق» هو خروجه.
Future<bool> confirmRiderLeave(BuildContext context, String line) => _confirm(context,
    title: 'تطلع من «$line»؟',
    body: 'منبّه الباص وتنبيهاته بتوقف، ولترجع بدك كود السواق.',
    ok: 'غيّر الكود');

Future<bool> _confirm(BuildContext context, {required String title, required String body, required String ok}) =>
    askDialog(context, title: title, body: body, ok: ok, cancel: 'إلغاء');
