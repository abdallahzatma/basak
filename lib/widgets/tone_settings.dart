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
    Widget choice(String label, VoidCallback onTap) => Expanded(
          child: Pill(label, size: 13, background: C.bg, foreground: C.ink, onTap: onTap),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text('نغمة المنبّه: ${_tone?.name ?? 'منبّه الموبايل'}',
          style: ts(13, weight: FontWeight.w700, color: C.muted)),
      const SizedBox(height: 6),
      Row(children: [
        if (_tone?.bundled ?? false) ...[
          choice('قم يا عبد', () => _set('wake_up')),
          const SizedBox(width: 6),
        ],
        choice('زمور باصك', () => _set('horn')),
      ]),
      const SizedBox(height: 6),
      Row(children: [
        choice('من نغمات الموبايل', _ringtone),
        const SizedBox(width: 6),
        choice('ملف صوتي', _file),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(child: Btn('اسمعها', kind: Kind.soft, height: 44, size: 14, onTap: () => unawaited(previewAlarm()))),
        const SizedBox(width: 8),
        Expanded(
          child: Btn('جرّب بعد دقيقة', key: const Key('test-alarm'), kind: Kind.soft, height: 44, size: 14, onTap: () async {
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
