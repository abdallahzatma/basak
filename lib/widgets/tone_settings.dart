import 'dart:async';

import 'package:flutter/material.dart';

import '../sound.dart';
import '../theme.dart';
import 'kit.dart';

/// نغمة المنبّه: اختيار، وسماع، وتجربة منبّه حقيقي بعد دقيقة.
class ToneSettings extends StatefulWidget {
  const ToneSettings({super.key});

  @override
  State<ToneSettings> createState() => _ToneSettingsState();
}

class _ToneSettingsState extends State<ToneSettings> {
  ({String name, bool bundled})? _tone;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final t = await alarmTone();
    if (mounted) setState(() => _tone = t);
  }

  Future<void> _set(String id) async {
    await setAlarmTone(id);
    await _refresh();
    await previewAlarm();
  }

  Future<void> _ringtone() async {
    if (await pickRingtone() == null) return;
    await _refresh();
  }

  Future<void> _file() async {
    final name = await pickToneFile();
    if (name == null) return;
    if (!mounted) return;
    if (name.isEmpty) {
      toast(context, 'ما زبط هالملف. على الموبايلات القديمة اختار من نغمات الموبايل');
      return;
    }
    await _refresh();
    await previewAlarm();
  }

  @override
  Widget build(BuildContext context) {
    final name = _tone?.name ?? 'منبّه الموبايل';
    final bundled = _tone?.bundled ?? false;
    final custom = !const ['قم يا عبد', 'زمور باصك'].contains(name);
    Widget choice(String label, bool on, VoidCallback onTap, {String? subtitle}) => Semantics(
          inMutuallyExclusiveGroup: true,
          checked: on,
          child: SettingRow(label,
              subtitle: subtitle,
              trailing: Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  color: on ? C.navy : C.muted),
              onTap: onTap),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      RowCard([
        if (bundled) choice('قم يا عبد', name == 'قم يا عبد', () => _set('wake_up')),
        choice('زمور باصك', name == 'زمور باصك', () => _set('horn')),
        choice('من نغمات الموبايل', custom, _ringtone, subtitle: custom ? name : null),
        SettingRow('ملف صوتي', subtitle: 'من ملفات الموبايل', onTap: _file),
      ]),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: Btn('اسمعها', kind: Kind.outline, height: 48, onTap: () => unawaited(previewAlarm()))),
        const SizedBox(width: 8),
        Expanded(
          child: Btn('جرّب بعد دقيقة', key: const Key('test-alarm'), kind: Kind.soft, height: 48, onTap: () async {
            await testAlarmSoon();
            if (context.mounted) toast(context, 'رح يرن بعد دقيقة. طفّي الشاشة واستنى');
          }),
        ),
      ]),
    ]);
  }
}

/// سطر «النغمة»، بيفتح خياراتها.
class ToneRow extends StatefulWidget {
  const ToneRow({super.key});

  @override
  State<ToneRow> createState() => _ToneRowState();
}

class _ToneRowState extends State<ToneRow> {
  String? _name;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final t = await alarmTone();
    if (mounted) setState(() => _name = t?.name);
  }

  @override
  Widget build(BuildContext context) => SettingRow('النغمة', value: _name ?? 'منبّه الموبايل', onTap: () async {
        await showAppSheet<void>(context, title: 'نغمة المنبّه', builder: (context) => const ToneSettings());
        await _refresh();
      });
}
