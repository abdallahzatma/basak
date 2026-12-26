import '../config.dart';

const kBadPhone = 'اكتب رقم جوال أو أوريدو: 10 أرقام بتبدأ بـ 059 أو 056';

/// الرسائل بتنبعت من رصيد السواق، فما بنقبل غير أرقام جوال وأوريدو.
/// بيرجّع الرقم بشكله المحلي (059XXXXXXX)، أو null إذا غلط.
String? normalizeMobile(String input) {
  var n = input.replaceAll(RegExp(r'[\s\-()]'), '');
  for (final prefix in kCountryPrefixes) {
    if (n.startsWith(prefix)) {
      n = '0${n.substring(prefix.length)}';
      break;
    }
  }
  return RegExp(r'^05[69][0-9]{7}$').hasMatch(n) ? n : null;
}
