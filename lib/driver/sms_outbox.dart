import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models.dart';
import 'device_guard.dart';

/// رسالة وحدة بتستوعب 70 حرف عربي. أطول من هيك بتنحسب رسالتين.
const kSmsLimit = 70;

/// أندرويد بيوقف التطبيق ويسأل السواق إذا بعت 30 رسالة بالدقيقة.
const kSmsGap = Duration(seconds: 3);

String _fit(String Function(String) build, String name) {
  var text = build(name);
  if (text.length <= kSmsLimit) return text;
  final keep = (name.length - (text.length - kSmsLimit) - 1).clamp(0, name.length);
  text = build('${name.substring(0, keep)}…');
  return text.length <= kSmsLimit ? text : text.substring(0, kSmsLimit);
}

/// «الباص تحرك».
String smsStarted(String? station) =>
    station == null ? 'باصك: تحرّك الباص.' : _fit((s) => 'باصك: تحرّك الباص. محطتك: $s', station);

/// «الباص بالمحطة اللي قبلك».
String smsNext(String previous) => _fit((s) => 'باصك: الباص وصل $s. محطتك الجاية، جهّز حالك.', previous);

class _Sms {
  _Sms(this.phone, this.kind, this.text, this.expires, [this.attempts = 0]);

  final String phone;
  final String kind;
  final String text;
  final DateTime expires;
  int attempts;

  String get key => '$phone|$kind';

  Map<String, dynamic> toJson() =>
      {'phone': phone, 'kind': kind, 'text': text, 'expires': expires.toIso8601String(), 'attempts': attempts};

  factory _Sms.fromJson(Map<String, dynamic> j) => _Sms(j['phone'] as String, j['kind'] as String,
      j['text'] as String, DateTime.parse(j['expires'] as String), j['attempts'] as int);
}

/// طابور رسائل السواق: رسالة وحدة لكل موظف لكل حدث بالرحلة، وحدة ورا وحدة.
/// بيشتغل بدون نت، لأنه القائمة محفوظة على الموبايل.
class SmsOutbox {
  SmsOutbox(this.prefs, this.owner, this.guard, {DateTime Function()? now, this.gap = kSmsGap})
      : _now = now ?? DateTime.now {
    final saved = prefs.getString(_key);
    if (saved != null) {
      final j = (jsonDecode(saved) as Map).cast<String, dynamic>();
      _trip = j['trip'] as String?;
      _done.addAll((j['done'] as List).cast<String>());
      _pending.addAll([for (final m in j['pending'] as List) _Sms.fromJson((m as Map).cast())]);
      sentCount = j['sent'] as int? ?? 0;
    }
  }

  final SharedPreferences prefs;
  final String owner;
  final DeviceGuard Function() guard;
  final DateTime Function() _now;
  final Duration gap;

  String get _key => 'sms_outbox:$owner';

  String? _trip;
  final Set<String> _done = {};
  final List<_Sms> _pending = [];
  bool _pumping = false;
  bool _stopped = false;

  /// قديش انبعت بهالرحلة.
  int sentCount = 0;
  int get waiting => _pending.length;

  void Function()? onChange;

  Future<void> _save() => prefs.setString(
      _key,
      jsonEncode({
        'trip': _trip,
        'done': _done.toList(),
        'sent': sentCount,
        'pending': [for (final m in _pending) m.toJson()],
      }));

  /// رحلة جديدة: بنمسح اللي قبلها.
  void newTrip(String tripId) {
    if (_trip == tripId) return;
    _trip = tripId;
    _done.clear();
    _pending.clear();
    sentCount = 0;
    unawaited(_save());
  }

  /// انتهت الرحلة: اللي ما انبعت ما عاد إله لزوم.
  void clear() {
    _pending.clear();
    unawaited(_save());
  }

  void _add(String phone, String kind, String text, Duration life) {
    final m = _Sms(phone, kind, text, _now().add(life));
    if (_done.contains(m.key) || _pending.any((p) => p.key == m.key)) return;
    _pending.add(m);
  }

  /// تحرك الباص: رسالة لكل المشتركين. اللي محطته التانية بيعرف إنه هي الجاية.
  void started(List<SmsSub> subs, List<Station> stations) {
    final names = {for (final s in stations) s.id: s.name};
    for (final sub in subs) {
      _add(sub.phone, 'start', smsStarted(names[sub.stationId]), const Duration(minutes: 15));
    }
    unawaited(_save());
    unawaited(pump());
  }

  /// الباص وصل المحطة i: رسالة للي محطتهم i+1.
  void reached(int i, List<SmsSub> subs, List<Station> stations, {required Duration sinceStart}) {
    if (i + 1 >= stations.length) return;
    // أول محطة هي نقطة الانطلاق: رسالة «تحرك الباص» لسا واصلة، فما بنكررها.
    if (i == 0 && sinceStart < const Duration(minutes: 3)) return;
    final next = stations[i + 1].id;
    for (final sub in subs.where((s) => s.stationId == next)) {
      _add(sub.phone, 'near', smsNext(stations[i].name), const Duration(minutes: 10));
    }
    unawaited(_save());
    unawaited(pump());
  }

  Future<void> pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_pending.isNotEmpty && !_stopped) {
        final m = _pending.removeAt(0);
        if (_now().isAfter(m.expires)) continue;
        // بنسجلها قبل الإرسال: إذا انطفى التطبيق بالنص، ما بتنبعت مرتين.
        _done.add(m.key);
        await _save();
        final ok = await guard().sendSms(m.phone, m.text);
        if (ok) {
          sentCount++;
        } else {
          _done.remove(m.key);
          if (++m.attempts < 3) _pending.add(m);
        }
        await _save();
        onChange?.call();
        if (_pending.isNotEmpty) await Future<void>.delayed(ok ? gap : gap * 5);
      }
    } finally {
      _pumping = false;
    }
  }

  void stop() => _stopped = true;
}
