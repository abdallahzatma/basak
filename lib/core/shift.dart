/// منبّه الدوام: أوقات الدوام وأيامه، والمنبّه برن قبلها.
class ShiftPlan {
  const ShiftPlan({
    this.on = false,
    this.morning = 7 * 60,
    this.evening,
    this.days = const [6, 7, 1, 2, 3, 4],
    this.lead = 30,
  });

  final bool on;

  /// دقايق من نص الليل. المسا اختياري.
  final int morning;
  final int? evening;

  /// أيام الدوام بترقيم Dart (الإثنين 1، الأحد 7). الافتراضي السبت للخميس.
  final List<int> days;

  /// قديش قبل الدوام برن المنبّه، بالدقايق.
  final int lead;

  List<int> get times => [morning, ?evening];

  /// متى برن المنبّه الجاي، أو null إذا مطفي.
  DateTime? next(DateTime now) {
    if (!on || days.isEmpty) return null;
    DateTime? best;
    for (var offset = 0; offset <= 8; offset++) {
      for (final t in times) {
        final shift = DateTime(now.year, now.month, now.day + offset, t ~/ 60, t % 60);
        if (!days.contains(shift.weekday)) continue;
        final ring = shift.subtract(Duration(minutes: lead));
        if (ring.isAfter(now) && (best == null || ring.isBefore(best))) best = ring;
      }
    }
    return best;
  }

  ShiftPlan copyWith({bool? on, int? morning, int? Function()? evening, List<int>? days, int? lead}) => ShiftPlan(
        on: on ?? this.on,
        morning: morning ?? this.morning,
        evening: evening == null ? this.evening : evening(),
        days: days ?? this.days,
        lead: lead ?? this.lead,
      );

  Map<String, dynamic> toJson() => {'on': on, 'morning': morning, 'evening': evening, 'days': days, 'lead': lead};

  factory ShiftPlan.fromJson(Map<String, dynamic> j) => ShiftPlan(
        on: j['on'] as bool? ?? false,
        morning: j['morning'] as int? ?? 7 * 60,
        evening: j['evening'] as int?,
        days: (j['days'] as List? ?? const [6, 7, 1, 2, 3, 4]).cast<int>(),
        lead: j['lead'] as int? ?? 30,
      );
}

/// أيام الأسبوع بالترتيب المحلي (السبت أول).
const kWeekDays = [(6, 'السبت'), (7, 'الأحد'), (1, 'الإثنين'), (2, 'التلاتا'), (3, 'الأربعا'), (4, 'الخميس'), (5, 'الجمعة')];

String daysText(List<int> days) {
  if (days.length == 7) return 'كل الأيام';
  if (days.length == 6 && days.toSet().containsAll(const [6, 7, 1, 2, 3, 4])) return 'من السبت للخميس';
  return [for (final (d, name) in kWeekDays) if (days.contains(d)) name].join('، ');
}
