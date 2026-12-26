import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../core/phone.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/kit.dart';

/// كل سواق وقديش رقم إله، وبكبسة بتفتح قائمته.
class SmsNumbersSummary extends StatefulWidget {
  const SmsNumbersSummary({super.key, required this.state, required this.data});

  final AppState state;
  final AdminOverview data;

  @override
  State<SmsNumbersSummary> createState() => _SmsNumbersSummaryState();
}

class _SmsNumbersSummaryState extends State<SmsNumbersSummary> {
  List<SmsSub>? _numbers;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final list = await widget.state.backend.adminSmsList(widget.state.staff!.token);
      if (mounted) setState(() {
        _numbers = list;
        _error = null;
      });
    } on NetworkException {
      if (mounted) setState(() => _error = 'ما في نت. اكبس لتعيد');
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on AuthException {
      await widget.state.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.data.drivers.isEmpty) {
      return Text('ضيف سواق بالأول', style: ts(14, color: C.muted));
    }
    if (_error case final error?) return LinkText(error, onTap: _load);
    final numbers = _numbers;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final d in widget.data.drivers) ...[
        Btn(
          '${d.name}: ${numbers == null ? '...' : numbers.where((n) => n.driverId == d.id).length} رقم',
          key: Key('numbers-${d.id}'),
          kind: Kind.ghost,
          height: 46,
          size: 14,
          icon: Icons.sms_outlined,
          onTap: () async {
            await Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => SmsNumbersScreen(
                state: widget.state,
                driver: d,
                stations: widget.data.lines.where((l) => l.id == d.lineId).firstOrNull?.stations ?? const [],
              ),
            ));
            await _load();
          },
        ),
        const SizedBox(height: 8),
      ],
    ]);
  }
}

/// أرقام سواق واحد: إضافة وحذف.
class SmsNumbersScreen extends StatefulWidget {
  const SmsNumbersScreen({super.key, required this.state, required this.driver, required this.stations});

  final AppState state;
  final AdminDriver driver;
  final List<Station> stations;

  @override
  State<SmsNumbersScreen> createState() => _SmsNumbersScreenState();
}

class _SmsNumbersScreenState extends State<SmsNumbersScreen> {
  List<SmsSub>? _numbers;
  String? _error;

  String get _token => widget.state.staff!.token;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final list = await widget.state.backend.adminSmsList(_token);
      if (mounted) {
        setState(() {
          _numbers = [for (final n in list) if (n.driverId == widget.driver.id) n];
          _error = null;
        });
      }
    } on NetworkException {
      if (mounted) setState(() => _error = 'ما في نت. جرّب لما يرجع');
    } on BackendException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on AuthException {
      await widget.state.logout();
    }
  }

  Future<void> _remove(SmsSub n) async {
    if (!await askDialog(context,
        title: 'تشيل ${n.name.isEmpty ? n.phone : n.name}؟', body: 'ما عاد توصله رسائل.', ok: 'شيله')) {
      return;
    }
    try {
      await widget.state.backend.adminSmsRemove(_token, n.id!);
    } on Exception {
      if (mounted) toast(context, 'ما قدرنا نشيله. جرّب كمان مرة');
    }
    await _load();
  }

  Future<void> _add() async {
    await showAppSheet<void>(
      context,
      title: 'رقم جديد',
      builder: (context) => _AddNumber(
        stations: widget.stations,
        onSave: (name, phone, station) async {
          await widget.state.backend.adminSmsAdd(_token, widget.driver.id, name, phone, station);
        },
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final names = {for (final s in widget.stations) s.id: s.name};
    final numbers = _numbers;
    return Scaffold(
      backgroundColor: C.bg,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          AppHeader('أرقام ${widget.driver.name}', onBack: () => Navigator.pop(context)),
          Expanded(
            child: _error != null
                ? Center(child: LinkText(_error!, onTap: _load))
                : numbers == null
                    ? Center(child: Text('عم نحمّل...', style: ts(15, color: C.muted)))
                    : numbers.isEmpty
                        ? ListView(children: const [
                            EmptyState(Icons.sms_outlined, 'لسا ما في أرقام', 'ضيف رقم الموظف ومحطته'),
                          ])
                        : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), children: [
                            for (final n in numbers)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Panel(
                                  radius: 16,
                                  padding: const EdgeInsets.fromLTRB(4, 6, 14, 6),
                                  child: Row(children: [
                                    Expanded(
                                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        Text(n.name.isEmpty ? n.phone : n.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: ts(16, weight: FontWeight.w800, color: C.ink)),
                                        Text('${names[n.stationId] ?? 'بدون محطة'}، ${n.phone}', style: ts(13, color: C.muted)),
                                      ]),
                                    ),
                                    IconButton(
                                      tooltip: 'شيل ${n.phone}',
                                      icon: const Icon(Icons.delete_outline_rounded, color: C.muted),
                                      onPressed: () => _remove(n),
                                    ),
                                  ]),
                                ),
                              ),
                          ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Btn('ضيف رقم', key: const Key('add-number'), onTap: widget.stations.isEmpty ? null : _add),
          ),
        ]),
      ),
    );
  }
}

class _AddNumber extends StatefulWidget {
  const _AddNumber({required this.stations, required this.onSave});

  final List<Station> stations;
  final Future<void> Function(String name, String phone, String stationId) onSave;

  @override
  State<_AddNumber> createState() => _AddNumberState();
}

class _AddNumberState extends State<_AddNumber> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String? _station;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = message;
    });
  }

  Future<void> _save() async {
    final phone = normalizeMobile(_phone.text);
    final station = _station;
    if (phone == null || station == null) {
      setState(() => _error = phone == null ? kBadPhone : 'اختار محطته');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    try {
      await widget.onSave(_name.text.trim(), phone, station);
      navigator.pop();
    } on NetworkException {
      _fail('ما في نت. جرّب لما يرجع');
    } on BackendException catch (e) {
      _fail(e.message);
    } on AuthException {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Labeled('الاسم (اختياري)', TextField(
            key: const Key('number-name'), controller: _name, maxLength: 40, decoration: const InputDecoration(counterText: ''))),
        Labeled('رقم الموبايل', DigitsField(key: const Key('number-phone'), controller: _phone, hint: '05X XXX XXXX', maxLength: 15)),
        const SizedBox(height: 10),
        Text('محطته', style: ts(14, weight: FontWeight.w800, color: C.ink)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in widget.stations)
            Pill(s.name,
                size: 14,
                background: _station == s.id ? C.navy : C.bg,
                foreground: _station == s.id ? C.white : C.ink,
                onTap: () => setState(() => _station = s.id)),
        ]),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, textAlign: TextAlign.center, style: ts(14, weight: FontWeight.w800, color: C.red)),
        ],
        const SizedBox(height: 12),
        Btn(_busy ? 'لحظة...' : 'ضيف', key: const Key('save-number'), onTap: _busy ? null : _save),
      ]);
}
