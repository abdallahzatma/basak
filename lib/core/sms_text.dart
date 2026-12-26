/// نصوص الرسائل الافتراضية. المسؤول بقدر يغيرها، ولازم تطابق basak.sms_text
/// بملف supabase/schema.sql.
const kSmsStartDefault = 'باصك: الباص طلع، جهّز حالك.';
const kSmsBrokenDefault = 'باصك: ما في مواصلات اليوم، الباص خربان.';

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
