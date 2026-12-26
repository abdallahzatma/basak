import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/sms_text.dart';
import '../models.dart';
import 'device_guard.dart';

/// أندرويد بيوقف التطبيق ويسأل السواق إذا بعت 30 رسالة بالدقيقة.
const kSmsGap = Duration(seconds: 3);

class _Sms {
  _Sms(this.phone, this.text, this.expires, [this.attempts = 0]);

  final String phone;
  final String text;
  final DateTime expires;
  int attempts;

  Map<String, dynamic> toJson() =>
      {'phone': phone, 'text': text, 'expires': expires.toIso8601String(), 'attempts': attempts};

  factory _Sms.fromJson(Map<String, dynamic> j) => _Sms(j['phone'] as String,
      j['text'] as String? ?? kSmsStartDefault, DateTime.parse(j['expires'] as String), j['attempts'] as int);
}

/// طابور رسائل السواق: رسالة وحدة لكل موظف بكل رحلة، وحدة ورا وحدة.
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

  /// رسالة وحدة لكل مشترك، مرة وحدة بنفس الرحلة (أو بنفس العطل).
  void send(List<SmsSub> subs, String text, {Duration life = const Duration(minutes: 15)}) {
    final expires = _now().add(life);
    for (final sub in subs) {
      if (_done.contains(sub.phone) || _pending.any((p) => p.phone == sub.phone)) continue;
      _pending.add(_Sms(sub.phone, text, expires));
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
        _done.add(m.phone);
        await _save();
        final ok = await guard().sendSms(m.phone, m.text);
        if (ok) {
          sentCount++;
        } else {
          _done.remove(m.phone);
          if (++m.attempts < 3) _pending.add(m);
        }
        await _save();
        onChange?.call();
        // الرسالة الطويلة بتنحسب أكتر من وحدة بحد أندرويد.
        if (_pending.isNotEmpty) await Future<void>.delayed(gap * (ok ? smsSegments(m.text) : 5));
      }
    } finally {
      _pumping = false;
    }
  }

  void stop() => _stopped = true;
}
