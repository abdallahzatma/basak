import 'arabic.dart';

/// نصوص الرسائل الافتراضية. المسؤول بقدر يغيرها، ولازم تطابق basak.sms_text
/// بملف supabase/schema.sql.
const kSmsStartDefault = 'باصك: الباص طلع.';
const kSmsBrokenDefault = 'باصك: ما في مواصلات اليوم، الباص خربان.';

/// للي وصلتهم رسالة العطل، لما الباص يتصلح.
const kSmsFixed = 'باصك: الباص تصلّح، في مواصلات اليوم.';

/// نص الانطلاق مع الساعة، إذا ما بتخليه رسالة زيادة.
String smsStartText(String base, DateTime at) {
  final trimmed = base.replaceFirst(RegExp(r'[.\s]+$'), '');
  final timed = '$trimmed الساعة ${clock(at)}.';
  return smsSegments(timed) == smsSegments(base) ? timed : base;
}

/// «محطة محطة»: الباص طلع من المحطة اللي قبل الموظف. دايماً رسالة وحدة.
String smsNextText(String station) {
  String text(String name) => 'باصك: الباص طلع من $name، محطتك بعدها.';
  final room = 70 - text('').length;
  return text(station.length <= room ? station : '${station.substring(0, room - 1).trim()}…');
}

/// أطول نص بنقبله.
const kSmsMaxLength = 200;

/// كم رسالة بتنحسب: العربي 70 حرف بالرسالة (67 إذا أكتر من وحدة)،
/// والإنجليزي 160 (153).
int smsSegments(String text) {
  final ascii = text.runes.every((c) => c < 128);
  final one = ascii ? 160 : 70;
  final part = ascii ? 153 : 67;
  return text.length <= one ? 1 : (text.length / part).ceil();
}
