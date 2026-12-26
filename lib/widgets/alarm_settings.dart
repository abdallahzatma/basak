import 'package:flutter/material.dart';

import '../core/arabic.dart';
import '../core/report.dart';
import '../core/shift.dart';
import '../theme.dart';
import 'kit.dart';
import 'switch_row.dart';
import 'tone_settings.dart';

/// منبّه: تشغيل، وأوقاته، وأيامه، وقديش قبلها يرن، ونغمته. للسواق وللموظف.
class AlarmSettings extends StatelessWidget {
  const AlarmSettings(
      {super.key,
      required this.title,
      required this.subtitle,
      required this.plan,
      required this.onSet,
      required this.goLabel,
      required this.backLabel,
      this.goLocked,
      this.backLocked,
      this.lockedNote = ''});

  final String title;
  final String subtitle;
  final ShiftPlan plan;

  /// false إذا الإشعارات مرفوضة.
  final Future<bool> Function(ShiftPlan) onSet;

  final String goLabel;
  final String backLabel;

  /// إذا الوقت جاي من الجدول: اسم السطر، وما بيتغير من هون.
  final String? goLocked;
  final String? backLocked;
  final String lockedNote;

  static const _leads = [10, 15, 30, 45, 60];

  Future<int?> _askLead(BuildContext context, int current) async {
    final field = TextEditingController(text: '$current');
    final m = await showDialog<int>(
      context: context,
      builder: (context) => AppDialog(title: 'قديش قبل الوقت؟', children: [
        DigitsField(key: const Key('lead-minutes'), controller: field, maxLength: 3, hint: 'دقايق'),
        Text('من دقيقة لـ180', style: ts(13, color: C.muted)),
      ], actions: [
        Btn('احفظ', height: 48, size: 15, onTap: () {
          final v = int.tryParse(field.text);
          if (v != null && v >= 1 && v <= 180) Navigator.pop(context, v);
        }),
        Btn('إلغاء', kind: Kind.soft, height: 48, size: 15, onTap: () => Navigator.pop(context)),
      ]),
    );
    return m;
  }

  static const _days = [(6, 'السبت'), (7, 'الأحد'), (1, 'الإثنين'), (2, 'التلاتا'), (3, 'الأربعا'), (4, 'الخميس'), (5, 'الجمعة')];

  Future<void> _set(BuildContext context, ShiftPlan plan) async {
    if (!await onSet(plan) && context.mounted) {
      toast(context, 'اسمح للتطبيق بالإشعارات عشان المنبّه يرن');
    }
  }

  Future<int?> _pick(BuildContext context, int minutes) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
    return t == null ? null : t.hour * 60 + t.minute;
  }

  ShiftPlan _toggle(ShiftPlan plan, int day) =>
      plan.copyWith(days: plan.days.contains(day) ? ([...plan.days]..remove(day)) : [...plan.days, day]);

  Widget _chip(String label, bool on, VoidCallback onTap) =>
      Pill(label, size: 13, background: on ? C.navy : C.bg, foreground: on ? C.white : C.ink, onTap: onTap);

  Widget _chips(List<Widget> chips) => Row(children: [
        for (final (i, chip) in chips.indexed) ...[if (i > 0) const SizedBox(width: 6), Expanded(child: chip)],
      ]);

  Widget _row(String label, String value, VoidCallback onTap, {VoidCallback? onClear}) => Row(children: [
        Expanded(child: Text(label, style: ts(15, weight: FontWeight.w700, color: C.ink))),
        if (onClear != null)
          IconButton(
              tooltip: 'شيل $label',
              onPressed: onClear,
              icon: const Icon(Icons.close_rounded, size: 18, color: C.muted)),
        Pill(value, size: 15, onTap: onTap),
      ]);

  @override
  Widget build(BuildContext context) {
    final next = plan.next(DateTime.now());
    final evening = plan.evening;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SwitchRow(
        icon: Icons.alarm_rounded,
        title: title,
        subtitle: subtitle,
        value: plan.on,
        onChanged: (v) => _set(context, plan.copyWith(on: v)),
      ),
      if (plan.on) ...[
        const Divider(color: C.line),
        if (goLocked case final locked?)
          _row(locked, clockMinutes(plan.morning), () => toast(context, lockedNote))
        else
          _row(goLabel, clockMinutes(plan.morning), () async {
            final t = await _pick(context, plan.morning);
            if (t != null && context.mounted) await _set(context, plan.copyWith(morning: t));
          }),
        const SizedBox(height: 8),
        if (backLocked case final locked?)
          _row(locked, clockMinutes(evening!), () => toast(context, lockedNote))
        else
          _row(backLabel, evening == null ? 'ضيف' : clockMinutes(evening), () async {
            final t = await _pick(context, evening ?? 15 * 60);
            if (t != null && context.mounted) await _set(context, plan.copyWith(evening: () => t));
          }, onClear: evening == null ? null : () => _set(context, plan.copyWith(evening: () => null))),
        const SizedBox(height: 12),
        Text('أيام المنبّه', style: ts(13, weight: FontWeight.w700, color: C.muted)),
        const SizedBox(height: 6),
        _chips([
          for (final (day, name) in _days.take(4))
            _chip(name, plan.days.contains(day), () => _set(context, _toggle(plan, day))),
        ]),
        const SizedBox(height: 6),
        _chips([
          for (final (day, name) in _days.skip(4))
            _chip(name, plan.days.contains(day), () => _set(context, _toggle(plan, day))),
        ]),
        const SizedBox(height: 12),
        Text('يرن قبل الوقت بـ', style: ts(13, weight: FontWeight.w700, color: C.muted)),
        const SizedBox(height: 6),
        _chips([
          for (final lead in _leads.take(3))
            _chip(lead == 10 ? '10 دقايق' : '$lead دقيقة', plan.lead == lead, () => _set(context, plan.copyWith(lead: lead))),
        ]),
        const SizedBox(height: 6),
        _chips([
          for (final lead in _leads.skip(3))
            _chip(lead == 60 ? 'ساعة' : '$lead دقيقة', plan.lead == lead, () => _set(context, plan.copyWith(lead: lead))),
          _chip(_leads.contains(plan.lead) ? 'غيرها' : '${plan.lead} د', !_leads.contains(plan.lead), () async {
            final m = await _askLead(context, plan.lead);
            if (m != null && context.mounted) await _set(context, plan.copyWith(lead: m));
          }),
        ]),
        const Divider(color: C.line),
        const ToneSettings(),
        const SizedBox(height: 8),
        Text(next == null ? 'اختار يوم واحد على الأقل' : 'المنبّه الجاي: ${dayName(next)}، ${clock(next)}',
            textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.green)),
      ],
    ]);
  }
}
