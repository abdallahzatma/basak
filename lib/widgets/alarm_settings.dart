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
        Btn('احفظ', height: 48, onTap: () {
          final v = int.tryParse(field.text);
          if (v != null && v >= 1 && v <= 180) Navigator.pop(context, v);
        }),
        Btn('إلغاء', kind: Kind.soft, height: 48, onTap: () => Navigator.pop(context)),
      ]),
    );
    return m;
  }

  Future<void> _set(BuildContext context, ShiftPlan plan) async {
    if (!await onSet(plan) && context.mounted) {
      toast(context, 'اسمح للتطبيق بالإشعارات عشان المنبّه يرن');
    }
  }

  Future<int?> _pick(BuildContext context, int minutes) async {
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60));
    return t == null ? null : t.hour * 60 + t.minute;
  }

  Future<void> _editDays(BuildContext context) async {
    final days = {...plan.days};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AppDialog(title: 'أيام المنبّه', children: [
          DayChips(days: days, onToggle: (d) => set(() => days.contains(d) ? days.remove(d) : days.add(d))),
        ], actions: [
          Btn('احفظ', height: 48, onTap: days.isEmpty ? null : () => Navigator.pop(context, true)),
          Btn('إلغاء', kind: Kind.soft, height: 48, onTap: () => Navigator.pop(context, false)),
        ]),
      ),
    );
    if (ok == true && context.mounted) await _set(context, plan.copyWith(days: days.toList()..sort()));
  }

  Future<void> _editLead(BuildContext context) async {
    final picked = await showAppSheet<int>(
      context,
      title: 'يرن قبل الوقت بـ',
      builder: (context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        RowCard([
          for (final lead in _leads)
            SettingRow(leadText(lead),
                trailing: Icon(plan.lead == lead ? Icons.check_rounded : null, color: C.navy),
                onTap: () => Navigator.pop(context, lead)),
          SettingRow(_leads.contains(plan.lead) ? 'غيرها' : 'غيرها (${leadText(plan.lead)})',
              onTap: () => Navigator.pop(context, -1)),
        ]),
      ]),
    );
    if (picked == null || !context.mounted) return;
    final lead = picked == -1 ? await _askLead(context, plan.lead) : picked;
    if (lead != null && context.mounted) await _set(context, plan.copyWith(lead: lead));
  }

  static const _lock =
      Padding(padding: EdgeInsetsDirectional.only(start: 8), child: Icon(Icons.lock_outline_rounded, size: 18, color: C.muted));

  static String leadText(int m) => m == 60 ? 'ساعة' : minutesText(Duration(minutes: m));

  @override
  Widget build(BuildContext context) {
    final next = plan.next(DateTime.now());
    final evening = plan.evening;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      RowCard([
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: SwitchRow(
            title: title,
            subtitle: subtitle,
            value: plan.on,
            onChanged: (v) => _set(context, plan.copyWith(on: v)),
          ),
        ),
        if (plan.on) ...[
          if (goLocked case final locked?)
            SettingRow(locked,
                value: clockMinutes(plan.morning),
                trailing: _lock,
                onTap: () => toast(context, lockedNote))
          else
            SettingRow(goLabel, value: clockMinutes(plan.morning), onTap: () async {
              final t = await _pick(context, plan.morning);
              if (t != null && context.mounted) await _set(context, plan.copyWith(morning: t));
            }),
          if (backLocked case final locked?)
            SettingRow(locked,
                value: clockMinutes(evening!),
                trailing: _lock,
                onTap: () => toast(context, lockedNote))
          else
            SettingRow(
              backLabel,
              value: evening == null ? 'ضيف' : clockMinutes(evening),
              trailing: evening == null
                  ? null
                  : IconButton(
                      tooltip: 'شيل $backLabel',
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _set(context, plan.copyWith(evening: () => null)),
                      icon: const Icon(Icons.close_rounded, size: 18, color: C.muted)),
              onTap: () async {
                final t = await _pick(context, evening ?? 15 * 60);
                if (t != null && context.mounted) await _set(context, plan.copyWith(evening: () => t));
              },
            ),
          SettingRow('أيام المنبّه', subtitle: daysText(plan.days), onTap: () => _editDays(context)),
          SettingRow('يرن قبل الوقت بـ', value: leadText(plan.lead), onTap: () => _editLead(context)),
          const ToneRow(),
        ],
      ]),
      if (plan.on) ...[
        const SizedBox(height: 8),
        Text(next == null ? 'اختار يوم واحد على الأقل' : 'المنبّه الجاي: ${dayName(next)}، ${clock(next)}',
            textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.green)),
      ],
    ]);
  }
}

/// أيام الأسبوع، بتختار منها.
class DayChips extends StatelessWidget {
  const DayChips({super.key, required this.days, required this.onToggle});

  final Set<int> days;
  final ValueChanged<int> onToggle;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
        for (final (d, name) in kWeekDays)
          Press(
            color: days.contains(d) ? C.navy : C.bg,
            onTap: () => onToggle(d),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Text(name, style: ts(13, weight: FontWeight.w800, color: days.contains(d) ? C.white : C.ink)),
            ),
          ),
      ]);
}
