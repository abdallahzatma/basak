import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../core/phone.dart';
import '../core/sms_text.dart';
import '../models.dart';
import 'device_guard.dart';

/// أندرويد بيوقف التطبيق ويسأل السواق إذا بعت 30 رسالة بالدقيقة.
const kSmsGap = Duration(seconds: 3);

/// رسالة ما انبعتت (ما في إشارة أو رصيد) بنعيدها بعد هالمدة، لحد ما تفوت فايدتها.
const kSmsRetry = Duration(seconds: 20);

class _Sms {
  _Sms(this.phone, this.text, this.expires, [this.attempts = 0]);

  final String phone;
  final String text;
  final DateTime expires;
  int attempts;

  /// ما بنجربها قبل هالوقت.
  DateTime? notBefore;

  Map<String, dynamic> toJson() =>
      {'phone': phone, 'text': text, 'expires': expires.toIso8601String(), 'attempts': attempts};

  factory _Sms.fromJson(Map<String, dynamic> j) => _Sms(j['phone'] as String,
      j['text'] as String? ?? kSmsStartDefault, DateTime.parse(j['expires'] as String), j['attempts'] as int);
}

/// طابور رسائل السواق: رسالة وحدة لكل موظف بكل رحلة، وحدة ورا وحدة.
/// بيشتغل بدون نت، لأنه القائمة محفوظة على الموبايل.
class SmsOutbox {
  SmsOutbox(this.prefs, this.owner, this.guard,
      {DateTime Function()? now, this.gap = kSmsGap, this.retry = kSmsRetry, this.sim})
      : _now = now ?? DateTime.now {
    final saved = prefs.getString(_key);
    if (saved != null) {
      final j = (jsonDecode(saved) as Map).cast<String, dynamic>();
      _trip = j['trip'] as String?;
      _done.addAll((j['done'] as List).cast<String>());
      _pending.addAll([for (final m in j['pending'] as List) _Sms.fromJson((m as Map).cast())]);
      sentCount = j['sent'] as int? ?? 0;
      failedCount = j['failed'] as int? ?? 0;
    }
  }

  final SharedPreferences prefs;
  final String owner;
  final DeviceGuard Function() guard;
  final DateTime Function() _now;
  final Duration gap;
  final Duration retry;

  /// الشريحة المختارة، أو null يعني شريحة الموبايل الافتراضية.
  final int? Function()? sim;

  String get _key => 'sms_outbox:$owner';

  String? _trip;
  final Set<String> _done = {};
  final List<_Sms> _pending = [];
  bool _pumping = false;
  bool _stopped = false;
  Timer? _later;

  /// بيزيد مع كل مسح، عشان رسالة كانت عم تنبعت ما ترجع للطابور بعده.
  int _generation = 0;

  /// قديش انبعت بهالرحلة.
  int sentCount = 0;

  /// قديش فات وقتها وما انبعتت.
  int failedCount = 0;

  int get waiting => _pending.length;

  /// في رسالة فشلت وعم نعيدها.
  bool get retrying => _pending.any((m) => m.attempts > 0);

  String? get trip => _trip;

  /// الأرقام اللي وصلتها رسالة هالرحلة.
  Set<String> get reached => {
        for (final phone in _done) phone,
      };

  void Function()? onChange;

  Future<void> _save() => prefs.setString(
      _key,
      jsonEncode({
        'trip': _trip,
        'done': _done.toList(),
        'sent': sentCount,
        'failed': failedCount,
        'pending': [for (final m in _pending) m.toJson()],
      }));

  /// رحلة جديدة: بنمسح اللي قبلها.
  void newTrip(String tripId) {
    if (_trip == tripId) return;
    _trip = tripId;
    _generation++;
    _done.clear();
    _pending.clear();
    sentCount = 0;
    failedCount = 0;
    unawaited(_save());
  }

  /// انتهت الرحلة: اللي ما انبعت ما عاد إله لزوم.
  void clear() {
    _generation++;
    _pending.clear();
    unawaited(_save());
  }

  /// رسالة وحدة لكل مشترك، مرة وحدة بنفس الرحلة (أو بنفس العطل).
  void send(List<SmsSub> subs, String text, {Duration life = const Duration(minutes: 15)}) {
    final expires = _now().add(life);
    for (final sub in subs) {
      final phone = normalizeMobile(sub.phone);
      if (phone == null || _done.contains(phone) || _pending.any((p) => p.phone == phone)) continue;
      _pending.add(_Sms(phone, text, expires));
    }
    unawaited(_save());
    unawaited(pump());
  }

  Future<void> pump() async {
    if (_pumping || _stopped) return;
    _pumping = true;
    _later?.cancel();
    try {
      while (_pending.isNotEmpty && !_stopped) {
        final now = _now();
        final i = _pending.indexWhere((m) => m.notBefore == null || !m.notBefore!.isAfter(now));
        if (i < 0) {
          // كلها مستنية إعادة المحاولة.
          _later = Timer(retry, () => unawaited(pump()));
          break;
        }
        final m = _pending.removeAt(i);
        if (now.isAfter(m.expires)) {
          failedCount++;
          await _save();
          onChange?.call();
          continue;
        }
        // بنسجلها قبل الإرسال: إذا انطفى التطبيق بالنص، ما بتنبعت مرتين.
        _done.add(m.phone);
        await _save();
        final generation = _generation;
        final ok = await guard().sendSms(m.phone, m.text, sim: sim?.call());
        if (generation != _generation) continue; // الطابور انمسح وهي عم تنبعت.
        if (ok) {
          sentCount++;
        } else {
          _done.remove(m.phone);
          m.attempts++;
          m.notBefore = _now().add(retry);
          _pending.add(m);
        }
        await _save();
        onChange?.call();
        // الرسالة الطويلة بتنحسب أكتر من وحدة بحد أندرويد.
        if (_pending.isNotEmpty) await Future<void>.delayed(gap * (ok ? smsSegments(m.text) : 1));
      }
    } finally {
      _pumping = false;
    }
  }

  void stop() {
    _stopped = true;
    _later?.cancel();
  }
}
