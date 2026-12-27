import 'dart:async';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../core/arabic.dart';
import '../core/direction.dart';
import '../core/report.dart';
import '../models.dart';
import '../theme.dart';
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
    final share = report == null || (report.trips.isEmpty && report.breakdowns.isEmpty)
        ? null
        : SquareButton(Icons.share_rounded,
            tooltip: 'ابعت التقرير',
            onTap: () => unawaited(SharePlus.instance
                .share(ShareParams(text: reportCsv(report), subject: 'تقرير باصك ${monthName(_month)}'))));
    return Material(
      color: C.bg,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppHeader('التقارير', logo: true, trailing: share),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Panel(
            radius: 16,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(children: [
              IconButton(tooltip: 'الشهر اللي قبل', onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left_rounded)),
              Expanded(
                child: Text(monthName(_month),
                    textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.ink)),
              ),
              IconButton(tooltip: 'الشهر اللي بعد', onPressed: () => _move(1), icon: const Icon(Icons.chevron_right_rounded)),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Container(
            decoration: BoxDecoration(color: const Color(0xFFE9E8E2), borderRadius: BorderRadius.circular(18)),
            child: Segmented<bool>(
              options: const [(false, 'الرحلات', null), (true, 'الإحصائيات', null)],
              value: _stats,
              selected: C.white,
              selectedText: C.ink,
              onChanged: (v) => setState(() => _stats = v),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: report == null
              ? _error == null
                  ? Center(child: Text('عم نحمّل...', style: ts(15, weight: FontWeight.w700, color: C.muted)))
                  : ListView(children: [
                      EmptyState(Icons.wifi_off_rounded, 'ما قدرنا نجيب التقارير', _error!,
                          action: Btn('حاول مرة ثانية', onTap: _load)),
                    ])
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 16), children: _stats ? _statsList(report) : _days(report)),
        ),
      ]),
    );
  }

  Widget _empty() => const EmptyState(Icons.schedule_rounded, 'ما في رحلات بهالشهر', 'أول رحلة بتخلص، بتبين هون');

  Widget _box(Widget child, {Color color = C.white, Color? border = C.line}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Panel(color: color, border: border, padding: EdgeInsets.zero, child: child),
      );

  Widget _tripTile(ReportTrip t) {
    final last = t.stops.isEmpty ? null : t.stops.last.at;
    Widget cell(String s, {bool head = false}) => SizedBox(
          width: 56,
          child: Text(s,
              textAlign: TextAlign.center,
              style: ts(14, weight: FontWeight.w800, color: head ? C.muted : C.ink)),
        );
    String time(DateTime? d) => d == null ? '–' : clock(d, period: false);
    return _box(ExpansionTile(
      shape: const Border(),
      collapsedShape: const Border(),
      iconColor: C.ink,
      collapsedIconColor: C.ink,
      tilePadding: const EdgeInsets.symmetric(horizontal: 14),
      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      title: Text('${t.driver}، ${t.line}${t.dir == TripDir.back ? '، رجعة' : ''}${t.by == null ? '' : '، ساقها ${t.by}'}', style: ts(15, weight: FontWeight.w800, color: C.ink)),
      subtitle: Text(
          [
            if (t.presentAt != null) 'حضر ${time(t.presentAt)}',
            'بدأ ${time(t.startedAt)}',
            last == null ? 'وما وصل ولا محطة' : 'آخر محطة ${time(last)}',
          ].join('، '),
          style: ts(13, color: C.muted)),
      children: [
        if (t.stops.isEmpty)
          Text('ما تسجّلت ولا محطة', style: ts(13, color: C.muted))
        else ...[
          const Divider(height: 1, color: C.line),
          Row(children: [const Spacer(), cell('وصول', head: true), cell('مغادرة', head: true)]),
          for (final s in t.stops)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Expanded(child: Text(s.name, style: ts(14, weight: FontWeight.w700, color: C.ink))),
                cell(time(s.at)),
                cell(time(s.leftAt)),
              ]),
            ),
        ],
      ],
    ));
  }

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
              child: Row(children: [
                const Icon(Icons.warning_amber_rounded, color: C.red, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                      '${b.driver}: عطل بالباص، بلّغ ${clock(b.at, period: false)}'
                      '${b.fixedAt == null ? '' : '، وتصلّح ${clock(b.fixedAt!, period: false)}'}',
                      style: ts(14, weight: FontWeight.w800, color: C.red)),
                ),
              ]),
            ),
            color: C.redSoft,
            border: null,
          ));
    }
    for (final t in r.trips) {
      days.putIfAbsent(day(t.startedAt), () => []).add(_tripTile(t));
    }
    if (days.isEmpty) return [_empty()];
    final order = days.keys.toList()..sort((a, b) => b.compareTo(a));
    return [
      for (final d in order) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
          child: Text(dayName(d), style: ts(14, weight: FontWeight.w800, color: C.muted)),
        ),
        ...days[d]!,
      ],
    ];
  }

  List<Widget> _statsList(AdminReport r) {
    final lines = lineStats(r.trips);
    final brokenDays = {for (final b in r.breakdowns) '${b.driver}|${b.at.toLocal().day}'}.length;
    Widget figure(String n, String label, Color color) => Expanded(
          child: Panel(
            child: Column(children: [
              Text(n, style: ts(30, weight: FontWeight.w800, color: color, height: 1.2)),
              Text(label, style: ts(14, weight: FontWeight.w700, color: C.muted)),
            ]),
          ),
        );
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          figure('${lines.fold(0, (n, l) => n + l.trips)}', 'عدد الرحلات', C.ink),
          const SizedBox(width: 8),
          figure('$brokenDays', 'أيام العطل', brokenDays == 0 ? C.ink : C.red),
        ]),
      ),
      if (lines.isEmpty) _empty(),
      for (final l in lines)
        _box(Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${l.line}، ${l.driver}${l.dir == TripDir.back ? '، رجعة' : ''}', style: ts(16, weight: FontWeight.w800, color: C.ink)),
            Text('رحلات: ${l.trips}${l.average == null ? '' : '، معدل المدة ${minutesText(l.average!)}'}',
                style: ts(13, color: C.muted)),
            const SizedBox(height: 6),
            for (final s in l.stations) ...[
              const Divider(height: 1, color: C.line),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(s.name, style: ts(14, weight: FontWeight.w800, color: C.ink)),
                      Text(s.late > 0 ? 'تأخر ${s.late} من ${s.visits}' : 'بوقته',
                          style: ts(13, weight: FontWeight.w800, color: s.late > 0 ? C.red : C.green)),
                    ]),
                  ),
                  Text(minuteText(s.usualMinute), style: ts(14, weight: FontWeight.w800, color: C.ink)),
                ]),
              ),
            ],
          ]),
        )),
      Text('الوقت جنب المحطة هو وقت الوصول المعتاد. «تأخر» يعني وصل بعده بأكتر من ${kLateAfter.inMinutes} دقايق.',
          textAlign: TextAlign.center, style: ts(13, color: C.muted)),
    ];
  }
}
