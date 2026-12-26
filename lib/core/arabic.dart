/// «6:45 ص» بتوقيت الموبايل.
String clock(DateTime time, {bool period = true}) {
  final t = time.toLocal();
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final m = t.minute.toString().padLeft(2, '0');
  return period ? '$h:$m ${t.hour < 12 ? 'ص' : 'م'}' : '$h:$m';
}

/// دقايق من نص الليل (مواعيد الجدول) كساعة: «6:45 ص».
String clockMinutes(int minutes) => clock(DateTime(2026, 1, 1, minutes ~/ 60, minutes % 60));

/// «يوصل 6:55 ص، يطلع 7:00 ص»، أو null إذا ما في موعد.
String? scheduleText(int? arrive, int? depart) => arrive == null && depart == null
    ? null
    : [if (arrive != null) 'يوصل ${clockMinutes(arrive)}', if (depart != null) 'يطلع ${clockMinutes(depart)}'].join('، ');

String _count(int n, String one, String two, String few, String many) {
  if (n == 1) return one;
  if (n == 2) return two;
  if (n >= 3 && n <= 10) return '$n $few';
  return '$n $many';
}

String stationsCount(int n) => n == 0 ? 'ولا محطة' : _count(n, 'محطة وحدة', 'محطتين', 'محطات', 'محطة');

String employeesCount(int n) => _count(n, 'موظف واحد', 'موظفين اثنين', 'موظفين', 'موظف');

/// «7 دقايق»، مقربة لفوق.
String minutesText(Duration d) {
  final m = (d.inSeconds / 60).ceil();
  return _count(m, 'دقيقة', 'دقيقتين', 'دقايق', 'دقيقة');
}

/// «قبل 20 ثانية»
String ago(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  if (s < 5) return 'هلأ';
  if (s < 60) return 'قبل ${_count(s, 'ثانية', 'ثانيتين', 'ثواني', 'ثانية')}';
  if (s < 3600) return 'قبل ${_count(s ~/ 60, 'دقيقة', 'دقيقتين', 'دقايق', 'دقيقة')}';
  return 'قبل ${_count(s ~/ 3600, 'ساعة', 'ساعتين', 'ساعات', 'ساعة')}';
}

/// بيحوّل الأرقام العربية (٠-٩) لأرقام عادية عشان الأكواد وأرقام الموبايل.
String westernDigits(String input) {
  final out = StringBuffer();
  for (final c in input.runes) {
    if (c >= 0x0660 && c <= 0x0669) {
      out.writeCharCode(0x30 + c - 0x0660);
    } else if (c >= 0x06F0 && c <= 0x06F9) {
      out.writeCharCode(0x30 + c - 0x06F0);
    } else {
      out.writeCharCode(c);
    }
  }
  return out.toString();
}
