import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../core/arabic.dart';
import '../core/report.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/kit.dart';

/// سجل الرحلات اليومي وإحصائيات الشهر. بدها نت.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.state, this.now});

  final AppState state;

  /// للاختبارات.
  final DateTime? now;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late DateTime _month = () {
    final n = widget.now ?? DateTime.now();
    return DateTime(n.year, n.month);
  }();
  AdminReport? _report;
  String? _error;
  bool _stats = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _report = null;
      _error = null;
    });
    AdminReport? report;
    String? error;
    try {
      report = await widget.state.backend
          .adminReport(widget.state.staff!.token, _month, DateTime(_month.year, _month.month + 1, 0));
    } on NetworkException {
      error = 'التقارير بدها نت. جرّب لما يرجع النت';
    } on BackendException catch (e) {
      error = e.message;
    } on AuthException {
      await widget.state.logout();
      return;
    }
    if (!mounted || request != _request) return;
    setState(() {
      _report = report;
      _error = error;
    });
  }

  void _move(int delta) {
    _month = DateTime(_month.year, _month.month + delta);
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Scaffold(
      backgroundColor: C.white,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PageHeader('التقارير',
              onBack: () => Navigator.pop(context),
              trailing: report == null || (report.trips.isEmpty && report.breakdowns.isEmpty)
                  ? null
                  : IconButton(
                      tooltip: 'ابعت التقرير',
                      icon: const Icon(Icons.share_rounded, color: C.navy),
                      onPressed: () => unawaited(SharePlus.instance
                          .share(ShareParams(text: reportCsv(report), subject: 'تقرير باصك ${monthName(_month)}'))),
                    )),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(tooltip: 'الشهر اللي قبل', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left_rounded)),
            SizedBox(
              width: 180,
              child: Text(monthName(_month),
                  textAlign: TextAlign.center, style: ts(17, weight: FontWeight.w800, color: C.navy)),
            ),
            IconButton(tooltip: 'الشهر اللي بعد', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right_rounded)),
          ]),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (final (label, stats) in const [('الرحلات', false), ('الإحصائيات', true)]) ...[
              Tag(label,
                  size: 14,
                  background: _stats == stats ? C.navy : C.bg,
                  foreground: _stats == stats ? C.white : C.navy,
                  onTap: () => setState(() => _stats = stats)),
              const SizedBox(width: 8),
            ],
          ]),
          const SizedBox(height: 8),
          Expanded(
            child: report == null
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error ?? 'عم نحمّل...', textAlign: TextAlign.center, style: ts(15, color: C.muted)),
                      if (_error != null) TextLink('جرّب كمان مرة', onTap: _load),
                    ]),
                  )
                : ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), children: _stats ? _statsList(report) : _days(report)),
          ),
        ]),
      ),
    );
  }

  Widget _empty() => Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Text('ما في رحلات بهالشهر', textAlign: TextAlign.center, style: ts(15, color: C.muted)),
      );

  Widget _box(Widget child, [Color color = C.bg]) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
        clipBehavior: Clip.antiAlias,
        child: Material(type: MaterialType.transparency, child: child),
      );

  Widget _row(String a, String b, [Color color = C.navy]) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(a, style: ts(14, color: color))),
          Text(b, style: ts(14, weight: FontWeight.w800, color: color)),
        ]),
      );

  /// الأحدث فوق، ومجمعة باليوم.
  List<Widget> _days(AdminReport r) {
    final days = <DateTime, List<Widget>>{};
    DateTime day(DateTime t) {
      final l = t.toLocal();
      return DateTime(l.year, l.month, l.day);
    }

    for (final b in r.breakdowns) {
      days.putIfAbsent(day(b.at), () => []).add(_box(
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                  '${b.driver}: الباص خرب، وبلّغ الساعة ${clock(b.at)}'
                  '${b.fixedAt == null ? '' : '، وتصلّح الساعة ${clock(b.fixedAt!)}'}',
                  style: ts(14, weight: FontWeight.w800, color: C.coralDark)),
            ),
            C.rose,
          ));
    }
    for (final t in r.trips) {
      final last = t.stops.isEmpty ? null : t.stops.last.at;
      days.putIfAbsent(day(t.startedAt), () => []).add(_box(ExpansionTile(
            shape: const Border(),
            collapsedShape: const Border(),
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            title: Text('${t.driver}، ${t.line}', style: ts(15, weight: FontWeight.w800, color: C.navy)),
            subtitle: Text(
                'بدأت ${clock(t.startedAt)}، ${last == null ? 'وما وصل ولا محطة' : '${stationsCount(t.stops.length)}، آخرها ${clock(last)}'}',
                style: ts(13, color: C.muted)),
            children: [
              for (final s in t.stops) _row(s.name, clock(s.at)),
              if (t.stops.isEmpty) Text('ما تسجّلت ولا محطة', style: ts(13, color: C.muted)),
            ],
          )));
    }
    if (days.isEmpty) return [_empty()];
    final order = days.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final d in order) ...[
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          child: Text(dayName(d), style: ts(14, weight: FontWeight.w800, color: C.muted)),
        ),
        ...days[d]!,
      ],
    ];
  }

  List<Widget> _statsList(AdminReport r) {
    final lines = lineStats(r.trips);
    final brokenDays = {for (final b in r.breakdowns) '${b.driver}|${b.at.toLocal().day}'}.length;
    return [
      _box(Padding(
        padding: const EdgeInsets.all(14),
        child: Column(children: [
          _row('عدد الرحلات', '${lines.fold(0, (n, l) => n + l.trips)}'),
          _row('أيام خرب فيها الباص', '$brokenDays', brokenDays == 0 ? C.navy : C.coralDark),
        ]),
      )),
      if (lines.isEmpty) _empty(),
      for (final l in lines)
        _box(Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${l.line}، ${l.driver}', style: ts(16, weight: FontWeight.w800, color: C.navy)),
            Text(
                'عدد الرحلات: ${l.trips}${l.average == null ? '' : '، الرحلة بتاخد بالعادة ${minutesText(l.average!)}'}',
                style: ts(13, color: C.muted)),
            const SizedBox(height: 8),
            for (final s in l.stations) ...[
              _row(s.name, minuteText(s.usualMinute)),
              if (s.late > 0)
                Text('تأخّر ${s.late} من ${s.visits}', style: ts(13, weight: FontWeight.w800, color: C.coralDark)),
            ],
          ]),
        )),
      Text('الوقت اللي جنب المحطة هو متى بيوصلها الباص بالعادة. «تأخّر» يعني وصلها بعد هالوقت بأكتر من 5 دقايق.',
          style: ts(13, color: C.muted)),
    ];
  }
}
