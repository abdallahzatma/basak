import 'package:flutter/material.dart';

import '../rider_controller.dart';
import '../widgets/alarm_settings.dart';
import '../widgets/kit.dart';

/// منبّه الموظف: تذكير قبل موعد الباص.
Future<void> showBusAlarmSheet(BuildContext context, RiderController c) => showAppSheet<void>(
      context,
      title: 'منبّه الباص',
      builder: (context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) => AlarmSettings(
          title: 'ذكّرني بالباص',
          subtitle: 'بيرن قبل موعده، حتى والتطبيق مسكر',
          plan: c.busAlarm,
          onSet: c.setBusAlarm,
          goLabel: 'الباص على محطتي الصبح',
          goLocked: c.alarmGoTime == null ? null : 'الباص على محطتك (من الجدول)',
          backLabel: 'باص الرجعة من الشغل',
          backLocked: c.alarmBackTime == null ? null : 'باص الرجعة (من الجدول)',
          lockedNote: 'هالوقت من جدول المسؤول',
        ),
      ),
    );
