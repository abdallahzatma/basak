/// الأشياء «الذكية»: متأخر ولا بوقته، ومتى تطلع من البيت.
library;

import '../models.dart';
import 'arabic.dart';

/// قديش الوقت [at] بعد موعد المحطة بالجدول، بالدقايق. null إذا ما في موعد،
/// أو الفرق كبير لدرجة إنه غالباً دوام تاني.
int? lateMinutes(Station station, DateTime at) {
  final scheduled = station.arrive ?? station.depart;
  if (scheduled == null) return null;
  final t = at.toLocal();
  var diff = t.hour * 60 + t.minute - scheduled;
  // رحلة حوالين نص الليل.
  if (diff > 720) diff -= 1440;
  if (diff < -720) diff += 1440;
  return diff.abs() > 120 ? null : diff;
}

/// أقل من هيك بنعتبره بوقته.
const kLateMinutes = 2;

String lateText(int minutes) => minutes >= kLateMinutes
    ? 'متأخر ${minutesText(Duration(minutes: minutes))}'
    : minutes <= -3
        ? 'بدري ${minutesText(Duration(minutes: -minutes))}'
        : 'بوقته';

/// للشارة الصغيرة: «متأخر 2 د».
String lateShort(int minutes) => minutes >= kLateMinutes
    ? 'متأخر $minutes د'
    : minutes <= -3
        ? 'بدري ${-minutes} د'
        : 'بوقته';

/// متى لازم تطلع من البيت عشان توصل المحطة مع الباص.
DateTime leaveAt(DateTime arrival, int walkMinutes) => arrival.subtract(Duration(minutes: walkMinutes));

/// خيارات «قديش المشي من البيت لمحطتك» بالدقايق.
const kDefaultWalk = 5;

/// دقايق المشي من مسافة خط مستقيم: الطريق الحقيقي أطول بشوي (×1.3)، ومشي 75 متر بالدقيقة.
int walkMinutesFor(double meters) => (meters * 1.3 / 75).ceil().clamp(1, 60);

/// متى الموظف بده إشعار.
enum RiderAlert { leave, start, two, one }
