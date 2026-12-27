import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../config.dart';
import '../push.dart';
import '../core/arabic.dart';
import '../core/phone.dart';
import '../core/smart.dart';
import '../core/direction.dart';
import '../core/sms_text.dart';
import 'sms_numbers.dart';
import '../driver/location_source.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import '../widgets/map_tiles.dart';
import '../widgets/now_line.dart';
import '../widgets/road.dart';
import 'reports_screen.dart';

/// بينفذ طلب للسيرفر وبيعرض رسالة إذا فشل.
Future<bool> _run(BuildContext context, AppState state, Future<void> Function() action) async {
  // ScaffoldMessenger بنجيبه بعد الطلب، لأنه أول تحميل بصير من initState.
  void show(String message) {
    if (context.mounted) toast(context, message);
  }

  try {
    await action();
    return true;
  } on NetworkException {
    show('ما في نت. جرّب لما يرجع النت');
  } on BackendException catch (e) {
    show(e.message);
  } on AuthException {
    await state.logout();
  }
  return false;
}

class AdminShell extends StatefulWidget {
  const AdminShell({super.key, required this.state});

  final AppState state;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _tab = 0;
  AdminOverview? _data;
  bool _loading = false;
  String? _lineId;
  Timer? _timer;

  AppState get state => widget.state;
  String get _token => state.staff!.token;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_registerPush());
    // حالة «بالطريق» بتتجدد لحالها.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      final visible = WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused &&
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.hidden;
      // ما بنصرف حزمة والتطبيق مش قدام المسؤول.
      if (visible && _tab == 0 && state.staff != null) unawaited(_load(quiet: true));
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// عشان يوصل المسؤول «الباص ما بدأ».
  Future<void> _registerPush() async {
    if (!kPushConfigured) return;
    try {
      final token = await firebasePushToken();
      if (token != null && mounted && state.staff != null) await state.backend.adminPushSet(_token, token);
    } on Exception catch (e) {
      debugPrint('admin push: $e'); // بالمرة الجاية.
    }
  }

  Future<void> _load({bool quiet = false}) async {
    if (_loading) return;
    _loading = true;
    Future<void> get() async {
      final data = await state.backend.adminOverview(_token);
      if (mounted) setState(() => _data = data);
    }

    if (quiet) {
      try {
        await get();
      } on NetworkException {
        // بنخلي آخر معلومة.
      } on Exception {
        // المحاولة الجاية.
      }
    } else {
      await _run(context, state, get);
    }
    _loading = false;
    if (mounted) setState(() {});
  }

  /// تعديل وبعده تحديث القائمة.
  Future<bool> _change(Future<void> Function() action) async {
    final ok = await _run(context, state, action);
    if (mounted && state.staff != null) await _load();
    return ok;
  }

  AdminLine? get _line {
    final lines = _data?.lines ?? const <AdminLine>[];
    return lines.where((l) => l.id == _lineId).firstOrNull ?? lines.firstOrNull;
  }

  Future<void> _addLine() async {
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(title: 'خط جديد', children: [
        TextField(controller: name, autofocus: true, decoration: const InputDecoration(hintText: 'اسم الخط')),
      ], actions: [
        Btn('ضيف', height: 48, size: 15, onTap: () => Navigator.pop(context, true)),
        Btn('إلغاء', kind: Kind.soft, height: 48, size: 15, onTap: () => Navigator.pop(context, false)),
      ]),
    );
    if (ok == true && name.text.trim().isNotEmpty) {
      await _change(() => state.backend.adminAddLine(_token, name.text.trim()));
      final added = _data?.lines.where((l) => l.name == name.text.trim()).firstOrNull;
      if (mounted && added != null) setState(() => _lineId = added.id);
    }
  }

  Future<void> _addDriver() async {
    final lines = _data?.lines ?? const <AdminLine>[];
    if (lines.isEmpty) return _addLine();
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AddDriverScreen(state: state, lines: lines)));
    if (mounted) await _load();
  }

  Future<void> _addStation(AdminLine line, [Station? station]) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => AddStationScreen(state: state, line: line, station: station)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _tab = 0);
      },
      child: Scaffold(
        backgroundColor: C.bg,
        body: SafeArea(
          bottom: false,
          child: data == null
              ? _loadingView()
              : AnimatedSwitcher(
                  duration: anim(context, 250),
                  child: KeyedSubtree(
                    key: ValueKey(_tab),
                    child: switch (_tab) {
                      0 => _drivers(data),
                      1 => _stations(data),
                      2 => ReportsScreen(state: state),
                      _ => SmsTextsScreen(
                          state: state,
                          data: data,
                          start: data.smsStart,
                          broken: data.smsBroken,
                          contact: data.contactPhone,
                          onSaved: () => unawaited(_load(quiet: true))),
                    },
                  ),
                ),
        ),
        bottomNavigationBar: MediaQuery.viewInsetsOf(context).bottom > 0 ? null : _Nav(tab: _tab, onTab: (i) => setState(() => _tab = i)),
      ),
    );
  }

  Widget _loadingView() => ListView(padding: const EdgeInsets.all(16), children: [
        const AppHeader('السواقين', logo: true),
        for (var i = 0; i < 3; i++)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Panel(
              child: Row(children: [
                Skeleton(width: 44, height: 44),
                SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Skeleton(width: 120),
                    SizedBox(height: 10),
                    Skeleton(width: 80, height: 12),
                  ]),
                ),
                Skeleton(width: 70),
              ]),
            ),
          ),
        const SizedBox(height: 8),
        Text('عم نحمّل...', textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w700, color: C.muted)),
        LinkText('حاول مرة ثانية', onTap: _load),
        LinkText('تسجيل الخروج', onTap: state.logout),
      ]);

  static bool _today(DateTime? t) {
    final l = t?.toLocal();
    final now = DateTime.now();
    return l != null && l.year == now.year && l.month == now.month && l.day == now.day;
  }

  /// سواق ما بدأ بموعده، أو متأخر: «محتاج انتباهك».
  List<(String, bool)> _attention(AdminOverview data) {
    final now = DateTime.now();
    final minute = now.hour * 60 + now.minute;
    final out = <(String, bool)>[];
    for (final d in data.drivers) {
      final line = data.lines.where((l) => l.id == d.lineId).firstOrNull;
      if (line == null || line.stations.isEmpty) continue;
      if (!d.onRoad) {
        if (line.offOn(now)) continue;
        final dir = dirAt(line.stations, minute);
        final first = routeFor(line.stations, dir).first;
        final leave = first.depart ?? first.arrive;
        // «بدأ» يعني بدأ رحلة هالاتجاه اليوم.
        final started = _today(d.lastStart) && dirOfTime(line.stations, d.lastStart!.toLocal()) == dir;
        if (leave != null && minute > leave + kLateMinutes && minute - leave <= 90 && !started) {
          out.add(('${d.name} ما بدأ، وموعده ${clockMinutes(leave).split(' ').first}', true));
        }
        continue;
      }
      final station = routeFor(line.stations, d.lastDir).where((s) => s.id == d.lastStationId).firstOrNull;
      final late = station == null || d.lastAt == null ? null : lateMinutes(station, d.lastAt!);
      if (late != null && late >= kLateMinutes) out.add(('${d.name} ${lateText(late)}', false));
    }
    out.sort((a, b) => a.$2 == b.$2 ? 0 : (a.$2 ? -1 : 1));
    return out;
  }

  Widget _drivers(AdminOverview data) {
    final attention = _attention(data);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      AppHeader('السواقين',
          logo: true, trailing: SquareButton(Icons.logout_rounded, tooltip: 'تسجيل الخروج', onTap: state.logout)),
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: data.drivers.isEmpty
              ? ListView(children: const [
                  EmptyState(Icons.group_outlined, 'لسا ما في سواقين', 'ضيف أول سواق، وبيطلعلك رمز دخوله وكود الموظفين'),
                ])
              : ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), children: [
                  const NowLine(),
                  const SizedBox(height: 6),
                  if (data.lines.isNotEmpty) ...[_holidayBar(data), const SizedBox(height: 10)],
                  if (attention.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(color: C.mustSoft, borderRadius: BorderRadius.circular(14)),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Icon(Icons.warning_amber_rounded, color: C.amber, size: 22),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            for (final (text, missed) in attention)
                              Text(text, style: ts(15, weight: FontWeight.w800, color: missed ? C.ink : C.amber)),
                          ]),
                        ),
                      ]),
                    ),
                  for (final d in data.drivers) ...[_driverCard(data, d), const SizedBox(height: 10)],
                ]),
        ),
      ),
      Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Btn('ضيف سواق', onTap: _addDriver)),
    ]);
  }

  // ---------- اليوم عطلة ----------

  Widget _holidayBar(AdminOverview data) {
    final off = [for (final l in data.lines) if (l.holiday) l];
    if (off.isEmpty) {
      return Btn('اليوم عطلة', icon: Icons.event_busy_rounded, kind: Kind.ghost, height: 46, size: 15, onTap: () => _setHoliday(data));
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(color: C.greenSoft, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Expanded(
          child: Text(data.lines.length == 1 ? 'اليوم عطلة' : 'اليوم عطلة: ${off.map((l) => l.name).join('، ')}',
              style: ts(15, weight: FontWeight.w800, color: C.green)),
        ),
        LinkText('غيّر', onTap: () => _setHoliday(data)),
      ]),
    );
  }

  Future<void> _setHoliday(AdminOverview data) async {
    AdminLine? line = data.lines.singleOrNull;
    line ??= await showDialog<AdminLine>(
      context: context,
      builder: (context) => AppDialog(title: 'أي خط؟', children: [
        for (final l in data.lines) ...[
          Btn(l.holiday ? '${l.name}: الغي العطلة' : '${l.name}: اليوم عطلة',
              kind: Kind.ghost, height: 46, size: 15, onTap: () => Navigator.pop(context, l)),
          const SizedBox(height: 8),
        ],
      ], actions: [
        Btn('سكّر', kind: Kind.soft, height: 48, size: 15, onTap: () => Navigator.pop(context)),
      ]),
    );
    if (line == null || !mounted) return;
    final on = !line.holiday;
    if (!await askDialog(context,
        title: on ? 'اليوم عطلة على ${line.name}؟' : 'تلغي العطلة على ${line.name}؟',
        body: on
            ? 'ما بيوصلك «ما بدأ» لهالخط اليوم، وموظفينه بيوصلهم إشعار إنو ما في باص.'
            : 'إذا وصلهم خبر العطلة، بيوصلهم إنو الباص ماشي.',
        ok: on ? 'اليوم عطلة' : 'الغيها',
        kind: Kind.primary)) {
      return;
    }
    final id = line.id;
    await _change(() async {
      await state.backend.adminSetHoliday(_token, id, on);
      try {
        await state.backend.lineNotify();
      } on NetworkException {
        // السيرفر بيبعتها لحاله خلال 5 دقايق.
      }
    });
  }

  // ---------- سواق اليوم وكود الموظفين ----------

  Future<void> _pickSub(AdminOverview data, AdminDriver d) async {
    final others = [for (final x in data.drivers) if (x.id != d.id) x];
    if (others.isEmpty) {
      toast(context, 'ضيف سواق تاني أول، وبعدها اختاره بدل ${d.name}');
      return;
    }
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => AppDialog(title: 'مين بيسوق خط ${d.name} اليوم؟', children: [
        for (final (id, name) in [(d.id, '${d.name} نفسه'), for (final x in others) (x.id, x.name)]) ...[
          Btn(name,
              kind: id == (d.subId ?? d.id) ? Kind.primary : Kind.ghost,
              height: 46,
              size: 15,
              onTap: () => Navigator.pop(context, id)),
          const SizedBox(height: 8),
        ],
        Text('البديل ليوم واحد. بيفتح التطبيق بحسابه، وبيطلعله خط ${d.name}.',
            textAlign: TextAlign.center, style: ts(13, color: C.muted)),
      ], actions: [
        Btn('سكّر', kind: Kind.soft, height: 48, size: 15, onTap: () => Navigator.pop(context)),
      ]),
    );
    if (picked == null || picked == (d.subId ?? d.id)) return;
    await _change(() => state.backend.adminSetSub(_token, d.id, picked == d.id ? null : picked));
  }

  Future<void> _newEmployeeCode(AdminDriver d) async {
    if (!await askDialog(context,
        title: 'كود موظفين جديد لـ ${d.name}؟',
        body: '${d.riders == 0 ? 'كل اللي داخلين بالقديم' : 'كل اللي داخلين (${d.riders})'} بيطلعوا، ولازم يدخلوا من جديد بالكود الجديد. '
            'أرقام الرسائل بتضل، فشيل رقم اللي ترك من «الرسائل».',
        ok: 'غيّر الكود')) {
      return;
    }
    String? code;
    if (!mounted || !await _run(context, state, () async => code = await state.backend.adminNewEmployeeCode(_token, d.id))) {
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AppDialog(title: 'كود الموظفين الجديد', children: [
        CodeTiles(code!),
        const SizedBox(height: 8),
        Text('ابعته للموظفين اللي لسا بيركبوا معه', textAlign: TextAlign.center, style: ts(14, color: C.muted)),
      ], actions: [
        Btn('ابعته', height: 48, size: 15,
            onTap: () => unawaited(SharePlus.instance.share(ShareParams(text: 'كود الموظفين الجديد بتطبيق باصك: $code')))),
        Btn('سكّر', kind: Kind.soft, height: 48, size: 15, onTap: () => Navigator.pop(context)),
      ]),
    );
    if (mounted) await _load();
  }

  Widget _driverCard(AdminOverview data, AdminDriver d) {
    final line = data.lines.where((l) => l.id == d.lineId).firstOrNull;
    final duty = [
      if (line?.reportMin != null) 'الصبح ${clockMinutes(line!.reportMin!).split(' ').first}',
      if (line?.reportBackMin != null) 'المسا ${clockMinutes(line!.reportBackMin!).split(' ').first}',
    ].join('، ');
    final (status, fg, bg) = d.onRoad
        ? ('بالطريق', C.green, C.greenSoft)
        : _today(d.lastStart)
            ? ('خلص', C.navy, C.bg)
            : line != null && line.offOn(DateTime.now())
                ? ('عطلة', C.green, C.greenSoft)
                : ('ما بدأ', C.muted, C.bg);
    Widget action(IconData icon, String tooltip, VoidCallback onTap) => IconButton(
          tooltip: tooltip,
          visualDensity: VisualDensity.compact,
          icon: Icon(icon, color: C.muted, size: 20),
          onPressed: onTap,
        );
    return Panel(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: d.onRoad ? C.greenSoft : C.bg, borderRadius: BorderRadius.circular(14)),
            child: ExcludeSemantics(child: BusGlyph(color: d.onRoad ? C.must : const Color(0xFFD5D7DF))),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(17, weight: FontWeight.w800, color: C.ink)),
              Text(d.lineName, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(13, color: C.muted)),
              const SizedBox(height: 4),
              Pill(status, background: bg, foreground: fg, size: 12, height: 26),
            ]),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('كود الموظفين', style: ts(11, color: C.muted)),
              Text(d.employeeCode, textDirection: TextDirection.ltr, style: ts(16, weight: FontWeight.w800, color: C.ink)),
              Text(d.phone, textDirection: TextDirection.ltr, style: ts(12, color: C.muted)),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: Wrap(spacing: 8, runSpacing: 6, children: [
              Pill(d.subName == null ? 'سواق اليوم: هو' : 'سواق اليوم: ${d.subName}',
                  icon: Icons.swap_horiz_rounded,
                  background: d.subName == null ? C.bg : C.mustSoft,
                  size: 12,
                  height: 32,
                  onTap: () => _pickSub(data, d)),
              Pill(d.riders == 0 ? 'كود جديد' : 'كود جديد (${d.riders} داخلين)',
                  icon: Icons.autorenew_rounded, background: C.bg, size: 12, height: 32, onTap: () => _newEmployeeCode(d)),
            ]),
          ),
          action(Icons.key_rounded, 'رمز دخول جديد لـ ${d.name}', () => _resetCode(d)),
          action(Icons.delete_outline_rounded, 'احذف ${d.name}', () async {
            if (await askDialog(context,
                title: 'تحذف ${d.name}؟', body: 'ورح ينمسح سجل رحلاته من التقارير.', ok: 'احذف')) {
              await _change(() => state.backend.adminDeleteDriver(_token, d.id));
            }
          }),
        ]),
        const Divider(height: 1, color: C.line),
        Padding(
          padding: const EdgeInsets.only(top: 8, left: 6, bottom: 4),
          child: Row(children: [
            Expanded(
              child: Text(duty.isEmpty ? 'دوامه: ما تحدد' : 'دوامه $duty',
                  style: ts(14, weight: FontWeight.w700, color: C.muted)),
            ),
            Text(d.presentAt == null ? 'لسا ما سجّل حضور' : 'حضر ${clock(d.presentAt!, period: false)}',
                style: ts(14, weight: FontWeight.w800, color: d.presentAt == null ? C.amber : C.green)),
          ]),
        ),
      ]),
    );
  }

  Future<void> _resetCode(AdminDriver d) async {
    if (!await askDialog(context,
        title: 'رمز دخول جديد لـ ${d.name}؟',
        body: 'القديم ببطل، ولازم يدخل من جديد.',
        ok: 'اعمل رمز',
        kind: Kind.primary)) {
      return;
    }
    String? code;
    await _change(() async => code = await state.backend.adminResetCode(_token, d.id));
    if (code == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AppDialog(title: 'رمز ${d.name} الجديد', children: [
        Text(code!,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: ts(34, weight: FontWeight.w800, color: C.ink).copyWith(letterSpacing: 6)),
      ], actions: [
        Btn('ابعته',
            kind: Kind.brand,
            height: 48,
            size: 15,
            onTap: () => unawaited(SharePlus.instance.share(ShareParams(text: 'رمز دخولك بتطبيق باصك: $code')))),
        Btn('تمام', kind: Kind.soft, height: 48, size: 15, onTap: () => Navigator.pop(context)),
      ]),
    );
  }

  Future<void> _setReport(AdminLine line, TripDir dir) async {
    final back = dir == TripDir.back;
    final at = (back ? line.reportBackMin : line.reportMin) ?? (back ? 14 * 60 + 45 : 6 * 60 + 30);
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: at ~/ 60, minute: at % 60));
    if (t == null) return;
    final minutes = t.hour * 60 + t.minute;
    await _change(() => back
        ? state.backend.adminSetLineReportBack(_token, line.id, minutes)
        : state.backend.adminSetLineReport(_token, line.id, minutes));
  }

  /// السحب: السيرفر بيبدّل محطة بمحطة، فبنكررها.
  Future<void> _reorder(List<Station> stations, int from, int to) async {
    final delta = to - from;
    if (delta == 0) return;
    final id = stations[from].id;
    await _change(() async {
      for (var i = 0; i < delta.abs(); i++) {
        await state.backend.adminMoveStation(_token, id, delta.sign);
      }
    });
  }

  static const _weekDays = [(6, 'السبت'), (7, 'الأحد'), (1, 'الإثنين'), (2, 'التلاتا'), (3, 'الأربعا'), (4, 'الخميس'), (5, 'الجمعة')];

  static String _daysText(List<int> days) {
    if (days.length == 7) return 'كل الأيام';
    if (days.toSet().containsAll(kDefaultWorkDays) && days.length == 6) return 'السبت للخميس';
    return [for (final (d, name) in _weekDays) if (days.contains(d)) name].join('، ');
  }

  Future<void> _editWorkDays(AdminLine line) async {
    final days = {...line.workDays};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, set) => AppDialog(title: 'أيام دوام ${line.name}', children: [
          Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
            for (final (d, name) in _weekDays)
              Press(
                radius: 20,
                color: days.contains(d) ? C.navy : C.bg,
                onTap: () => set(() => days.contains(d) ? days.remove(d) : days.add(d)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Text(name, style: ts(14, weight: FontWeight.w800, color: days.contains(d) ? C.white : C.ink)),
                ),
              ),
          ]),
          const SizedBox(height: 10),
          Text('بالأيام التانية الموظف بيشوف «ما في دوام»، وما بيوصلك «ما بدأ».',
              textAlign: TextAlign.center, style: ts(13, color: C.muted)),
        ], actions: [
          Btn('احفظ', height: 48, size: 15, onTap: days.isEmpty ? null : () => Navigator.pop(context, true)),
          Btn('إلغاء', kind: Kind.soft, height: 48, size: 15, onTap: () => Navigator.pop(context, false)),
        ]),
      ),
    );
    if (ok == true) await _change(() => state.backend.adminSetWorkDays(_token, line.id, days.toList()..sort()));
  }

  Widget _stations(AdminOverview data) {
    final line = _line;
    final stations = line?.stations ?? const <Station>[];
    Widget chip(String label, bool on, VoidCallback onTap) => Padding(
          padding: const EdgeInsetsDirectional.only(end: 8),
          child: Press(
            radius: 20,
            color: on ? C.ink : C.white,
            side: BorderSide(color: on ? C.ink : C.line),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Text(label, style: ts(14, weight: FontWeight.w800, color: on ? C.white : C.ink)),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const AppHeader('المحطات', logo: true),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(children: [
          for (final l in data.lines) chip(l.name, l.id == line?.id, () => setState(() => _lineId = l.id)),
          chip('+ خط جديد', false, _addLine),
        ]),
      ),
      if (line != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Pill('أيام الدوام: ${_daysText(line.workDays)}',
                icon: Icons.calendar_today_rounded, background: C.white, size: 14, onTap: () => _editWorkDays(line)),
            const SizedBox(height: 6),
            Text('وقت حضور السواق', style: ts(14, weight: FontWeight.w800, color: C.ink)),
            const SizedBox(height: 4),
            Row(children: [
              for (final (dir, label, at) in [
                (TripDir.go, 'الصبح', line.reportMin),
                (TripDir.back, 'المسا', line.reportBackMin),
              ]) ...[
                if (dir == TripDir.back) const SizedBox(width: 8),
                Expanded(
                  child: Pill(at == null ? '$label: حدّده' : '$label ${clockMinutes(at)}',
                      background: C.white, size: 14, onTap: () => _setReport(line, dir)),
                ),
              ],
            ]),
          ]),
        ),
      if (stations.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
          child: Text('من الانطلاق لمقر العمل. اسحب عشان ترتّب', style: ts(14, color: C.muted)),
        ),
      Expanded(
        child: stations.isEmpty
            ? ListView(children: const [
                EmptyState(Icons.place_outlined, 'لسا ما في محطات', 'ضيف أول محطة، وبعدها رتّبهم من الانطلاق لمقر العمل'),
              ])
            : ReorderableListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                buildDefaultDragHandles: false,
                itemCount: stations.length,
                onReorderItem: (from, to) => _reorder(stations, from, to),
                itemBuilder: (context, i) => _stationRow(i, stations, key: ValueKey(stations[i].id)),
              ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
        child: Btn('ضيف محطة', onTap: line == null ? null : () => _addStation(line)),
      ),
    ]);
  }

  Widget _stationRow(int i, List<Station> stations, {required Key key}) {
    final s = stations[i];
    final end = i == stations.length - 1 && stations.length > 1;
    Widget action(IconData icon, String tooltip, VoidCallback onTap) => IconButton(
          tooltip: tooltip,
          visualDensity: VisualDensity.compact,
          icon: Icon(icon, color: C.ink, size: 20),
          onPressed: onTap,
        );
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        radius: 16,
        padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 4).resolve(TextDirection.rtl),
        child: Row(children: [
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
                color: end ? C.must : C.white, shape: BoxShape.circle, border: Border.all(color: C.road, width: 3)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(16, weight: FontWeight.w800, color: C.ink)),
              if (end) Text('مقر العمل', style: ts(13, weight: FontWeight.w800, color: C.green)),
              if (scheduleText(s.arrive, s.depart) case final times?)
                FittedBox(fit: BoxFit.scaleDown, child: Text('الصبح: $times', style: ts(13, color: C.muted))),
              if (scheduleText(s.backArrive, s.backDepart) case final times?)
                FittedBox(fit: BoxFit.scaleDown, child: Text('الرجعة: $times', style: ts(13, color: C.muted))),
            ]),
          ),
          action(Icons.edit_outlined, 'عدّل ${s.name}', () => _addStation(_line!, s)),
          action(Icons.delete_outline_rounded, 'احذف ${s.name}', () async {
            if (await askDialog(context, title: 'تحذف ${s.name}؟', body: 'بتنشال من الخط ومن عند الموظفين.', ok: 'احذف')) {
              await _change(() => state.backend.adminDeleteStation(_token, s.id));
            }
          }),
          ReorderableDragStartListener(
            index: i,
            child: Semantics(
              label: 'اسحب ${s.name}',
              child: const Padding(padding: EdgeInsets.all(10), child: Icon(Icons.drag_handle_rounded, color: C.muted)),
            ),
          ),
        ]),
      ),
    );
  }
}

/// شريط التنقل العايم.
class _Nav extends StatelessWidget {
  const _Nav({required this.tab, required this.onTab});

  final int tab;
  final ValueChanged<int> onTab;

  static const _items = [
    ('السواقين', Icons.group_outlined),
    ('المحطات', Icons.add_road_rounded),
    ('التقارير', Icons.bar_chart_rounded),
    ('الرسائل', Icons.sms_outlined),
  ];

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(28)),
          child: Row(children: [
            for (final (i, (label, icon)) in _items.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == tab,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onTab(i),
                    child: AnimatedContainer(
                      duration: anim(context, 220),
                      curve: Curves.easeOut,
                      height: 58,
                      decoration: BoxDecoration(
                          color: C.white.withValues(alpha: i == tab ? 1 : 0), borderRadius: BorderRadius.circular(22)),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(icon, size: 24, color: i == tab ? C.navy : const Color(0xFFC9C8EE)),
                        Text(label,
                            maxLines: 1,
                            style: ts(13,
                                weight: i == tab ? FontWeight.w800 : FontWeight.w500,
                                color: i == tab ? C.navy : const Color(0xFFC9C8EE),
                                height: 1.3)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}

class AddDriverScreen extends StatefulWidget {
  const AddDriverScreen({super.key, required this.state, required this.lines});

  final AppState state;
  final List<AdminLine> lines;

  @override
  State<AddDriverScreen> createState() => _AddDriverScreenState();
}
class _AddDriverScreenState extends State<AddDriverScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  late String _lineId = widget.lines.first.id;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || _phone.text.length < 9) {
      toast(context, 'اكتب اسم السواق ورقم موبايله');
      return;
    }
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    NewDriverCodes? codes;
    await _run(context, widget.state, () async {
      codes = await widget.state.backend
          .adminAddDriver(widget.state.staff!.token, _name.text.trim(), _phone.text, _lineId);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (codes == null) return;
    final line = widget.lines.firstWhere((l) => l.id == _lineId);
    await navigator.pushReplacement(MaterialPageRoute<void>(
        builder: (_) => DriverCodesScreen(name: _name.text.trim(), lineName: line.name, codes: codes!)));
  }

  @override
  Widget build(BuildContext context) => AppPage(
        header: AppHeader('سواق جديد', onBack: () => Navigator.pop(context)),
        bottom: Btn(_busy ? 'لحظة...' : 'ضيف', onTap: _busy ? null : _save),
        children: [
          Labeled('اسم السواق', TextField(key: const Key('driver-name'), controller: _name, textInputAction: TextInputAction.next)),
          const SizedBox(height: 14),
          Labeled('رقم موبايله', DigitsField(key: const Key('driver-phone'), controller: _phone, hint: '05X XXX XXXX', maxLength: 15)),
          const SizedBox(height: 16),
          Text('أي خط؟', style: ts(13, weight: FontWeight.w700, color: C.muted)),
          for (final l in widget.lines) ...[
            const SizedBox(height: 8),
            Press(
              color: C.white,
              side: BorderSide(color: l.id == _lineId ? C.ink : C.line, width: 2),
              onTap: () => setState(() => _lineId = l.id),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(children: [
                  Expanded(
                    child: Text('${l.name} (${stationsCount(l.stations.length)})',
                        style: ts(15, weight: FontWeight.w800, color: C.ink)),
                  ),
                  if (l.id == _lineId) const Icon(Icons.check_rounded, color: C.ink),
                ]),
              ),
            ),
          ],
        ],
      );
}

/// رمز الدخول بظهر هون مرة وحدة بس.
class DriverCodesScreen extends StatelessWidget {
  const DriverCodesScreen({super.key, required this.name, required this.lineName, required this.codes});

  final String name;
  final String lineName;
  final NewDriverCodes codes;

  Widget _actions(BuildContext context, String title, String code) => Row(children: [
        Expanded(
          child: Btn('ابعته',
              kind: Kind.brand,
              height: 46,
              size: 15,
              onTap: () => unawaited(SharePlus.instance.share(ShareParams(text: '$title بتطبيق باصك: $code')))),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Btn('انسخ', kind: Kind.ghost, height: 46, size: 15, onTap: () {
            unawaited(Clipboard.setData(ClipboardData(text: code)));
            toast(context, 'نسخنا');
          }),
        ),
      ]);

  Widget _card(List<Widget> children) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  @override
  Widget build(BuildContext context) => AppPage(
        header: AppHeader('انضم $name', subtitle: lineName, onBack: () => Navigator.pop(context)),
        bottom: Btn('تمام', onTap: () => Navigator.pop(context)),
        children: [
          _card([
            Text('رمز دخول السواق', textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.ink)),
            Text('إله لحاله، وما رح يظهر مرة تانية',
                textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w800, color: C.red)),
            const SizedBox(height: 8),
            Text(codes.loginCode,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: ts(34, weight: FontWeight.w800, color: C.ink).copyWith(letterSpacing: 8)),
            const SizedBox(height: 10),
            _actions(context, 'رمز دخول السواق', codes.loginCode),
          ]),
          const SizedBox(height: 14),
          _card([
            Text('كود الموظفين', textAlign: TextAlign.center, style: ts(16, weight: FontWeight.w800, color: C.ink)),
            const SizedBox(height: 10),
            CodeTiles(codes.employeeCode),
            const SizedBox(height: 12),
            _actions(context, 'كود الموظفين', codes.employeeCode),
          ]),
        ],
      );
}

/// المحطة بتتحدد بتحريك الخريطة تحت الدبوس، أو من مكان المسؤول.
class AddStationScreen extends StatefulWidget {
  const AddStationScreen({super.key, required this.state, required this.line, this.station, this.tiles = true});

  final AppState state;
  final AdminLine line;

  /// null = محطة جديدة، وإلا تعديل هالمحطة (ترتيبها بضل).
  final Station? station;

  /// false بالاختبارات عشان ما نحمّل من النت.
  final bool tiles;

  @override
  State<AddStationScreen> createState() => _AddStationScreenState();
}

class _AddStationScreenState extends State<AddStationScreen> {
  final _map = MapController();
  late final _name = TextEditingController(text: widget.station?.name);
  late LatLng _point = widget.station != null
      ? LatLng(widget.station!.lat, widget.station!.lng)
      : widget.line.stations.isEmpty
          ? const LatLng(31.95, 35.2)
          : LatLng(widget.line.stations.last.lat, widget.line.stations.last.lng);
  late bool _picked = widget.station != null;

  late int? _arrive = widget.station?.arrive;
  late int? _depart = widget.station?.depart;
  late int? _backArrive = widget.station?.backArrive;
  late int? _backDepart = widget.station?.backDepart;

  Future<void> _pickTime(int? current, int fallback, ValueChanged<int> set) async {
    final now = current ?? fallback;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: now ~/ 60, minute: now % 60));
    if (t == null || !mounted) return;
    setState(() => set(t.hour * 60 + t.minute));
  }

  Widget _timeTag(String label, int? value, VoidCallback onTap) => Expanded(
        child: Btn(value == null ? label : '$label ${clockMinutes(value)}',
            kind: value == null ? Kind.ghost : Kind.soft, height: 44, size: 13, onTap: onTap),
      );

  final _client = tileClient();
  final _reload = StreamController<void>.broadcast();
  bool _failed = false;
  late bool _satellite = widget.state.prefs.getBool('satellite') ?? false;

  String get _esriKey => widget.state.prefs.getString('esri_key') ?? '';

  void _retry() {
    setState(() => _failed = false);
    _reload.add(null);
  }

  Future<void> _toggleSatellite() async {
    if (!_satellite && _esriKey.isEmpty) {
      await _askKey();
      if (!mounted || _esriKey.isEmpty) return;
    }
    setState(() {
      _satellite = !_satellite;
      _failed = false;
    });
    await widget.state.prefs.setBool('satellite', _satellite);
  }

  /// المفتاح بيكتبه صاحب التطبيق بنفسه، وبضل على هالموبايل.
  Future<void> _askKey() async {
    final field = TextEditingController(text: _esriKey);
    Widget step(int n, String text) => Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            CircleAvatar(radius: 13, backgroundColor: C.mustSoft, child: Text('$n', style: ts(13, weight: FontWeight.w800, color: C.ink))),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: ts(14, weight: FontWeight.w700, color: C.ink))),
          ]),
        );
    final key = await showDialog<String>(
      context: context,
      builder: (context) => AppDialog(title: 'صور الأقمار الصناعية', children: [
        Text('من شركة Esri، ومجانية للاستعمال العادي. بدها مفتاح من حسابك:', style: ts(14, color: C.muted)),
        step(1, 'افتح location.arcgis.com واعمل حساب'),
        step(2, 'اعمل API key بصلاحية Basemaps'),
        step(3, 'الصقه هون. بضل على هالموبايل بس'),
        const SizedBox(height: 12),
        TextField(
          key: const Key('esri-key'),
          controller: field,
          autocorrect: false,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(hintText: 'API key'),
        ),
      ], actions: [
        Btn('احفظ', height: 48, size: 15, onTap: () => Navigator.pop(context, field.text.trim())),
        Btn('إلغاء', kind: Kind.soft, height: 48, size: 15, onTap: () => Navigator.pop(context)),
      ]),
    );
    if (key == null) return;
    await widget.state.prefs.setString('esri_key', key);
    if (key.isEmpty && mounted) setState(() => _satellite = false);
  }

  bool _busy = false;
  bool _locating = false;

  @override
  void dispose() {
    _name.dispose();
    _map.dispose();
    _client.close();
    _reload.close();
    super.dispose();
  }

  Future<void> _fromMyLocation() async {
    setState(() => _locating = true);
    try {
      final error = await prepareGps();
      if (error != null) {
        if (mounted) toast(context, error);
        return;
      }
      final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 30)));
      if (!mounted) return;
      setState(() {
        _point = LatLng(p.latitude, p.longitude);
        _picked = true;
      });
      _map.move(_point, 17);
      toast(context, 'أخدنا مكانك، ودقته حوالي ${p.accuracy.round()} متر');
    } on Exception {
      if (mounted) toast(context, 'ما قدرنا نحدد مكانك. اطلع على مكان مكشوف وجرّب');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      toast(context, 'اكتب اسم المحطة');
      return;
    }
    if (!_picked) {
      toast(context, 'حرّك الخريطة لمكان المحطة، أو اكبس «خذ مكاني»');
      return;
    }
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final token = widget.state.staff!.token;
    final station = widget.station;
    final backend = widget.state.backend;
    final ok = await _run(context, widget.state, () async {
      var id = station?.id;
      if (station == null) {
        await backend.adminAddStation(token, widget.line.id, _name.text.trim(), _point.latitude, _point.longitude);
      } else {
        await backend.adminUpdateStation(token, station.id, _name.text.trim(), _point.latitude, _point.longitude);
      }
      final go = _arrive != station?.arrive || _depart != station?.depart;
      final back = _backArrive != station?.backArrive || _backDepart != station?.backDepart;
      if (!go && !back) return;
      // المحطة الجديدة بتنضاف آخر الخط.
      id ??= (await backend.adminOverview(token)).lines.firstWhere((l) => l.id == widget.line.id).stations.last.id;
      if (go) await backend.adminSetStationTimes(token, id, _arrive, _depart);
      if (back) await backend.adminSetStationBackTimes(token, id, _backArrive, _backDepart);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      backgroundColor: C.white,
      body: SafeArea(
        child: Column(children: [
          if (!keyboard)
            Expanded(
              child: Stack(alignment: Alignment.center, children: [
                FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: _point,
                    initialZoom: widget.station != null
                        ? 17
                        : widget.line.stations.isEmpty
                            ? 11
                            : 15,
                    maxZoom: 19,
                    interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                    onPositionChanged: (camera, hasGesture) {
                      if (!hasGesture) return;
                      _point = camera.center;
                      if (!_picked) setState(() => _picked = true);
                    },
                  ),
                  children: [
                    if (widget.tiles)
                      TileLayer(
                        key: ValueKey(_satellite),
                        urlTemplate: _satellite ? kSatelliteTiles : kStreetTiles,
                        additionalOptions: {if (_satellite) 'key': _esriKey},
                        userAgentPackageName: 'app.basak.basak',
                        maxNativeZoom: 19,
                        tileProvider: NetworkTileProvider(httpClient: _client, silenceExceptions: false),
                        reset: _reload.stream,
                        evictErrorTileStrategy: EvictErrorTileStrategy.notVisibleRespectMargin,
                        errorTileCallback: (_, _, _) {
                          if (!_failed && mounted) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) setState(() => _failed = true);
                            });
                          }
                        },
                        tileBuilder: loadingTile,
                      ),
                    MarkerLayer(markers: [
                      for (final s in widget.line.stations.where((s) => s.id != widget.station?.id))
                        Marker(point: LatLng(s.lat, s.lng), width: 22, height: 22, child: const Icon(Icons.circle, size: 16, color: C.ink)),
                    ]),
                    // ذكر مصدر الخريطة شرط من أصحابها.
                    Align(
                      alignment: Alignment.bottomRight,
                      child: ColoredBox(
                        color: const Color(0xCCFFFFFF),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Text(
                              _satellite
                                  ? 'Powered by Esri | Esri, Maxar, Earthstar Geographics'
                                  : '© OpenStreetMap contributors',
                              textDirection: TextDirection.ltr,
                              style: ts(12, color: C.ink)),
                        ),
                      ),
                    ),
                  ],
                ),
                // رأس الدبوس على منتصف الخريطة.
                const IgnorePointer(
                  child: Padding(padding: EdgeInsets.only(bottom: 52), child: Icon(Icons.location_on, size: 58, color: C.red)),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: SquareButton(Icons.arrow_back_rounded, tooltip: 'رجوع', onTap: () => Navigator.pop(context)),
                ),
                const Positioned(
                    top: 68, child: Pill('حرّك الخريطة لمكان المحطة', background: C.ink, foreground: C.white, size: 14, height: 34)),
                Positioned(
                  top: 14,
                  left: 12,
                  child: GestureDetector(
                    onLongPress: _askKey,
                    child: Pill(_satellite ? 'خريطة' : 'قمر صناعي', background: C.white, size: 14, onTap: _toggleSatellite),
                  ),
                ),
                if (_failed)
                  Positioned(
                    bottom: 30,
                    child: Pill('في أجزاء ما تحمّلت. اكبس لتعيد', background: C.mustSoft, foreground: C.amber, size: 14, onTap: _retry),
                  ),
              ]),
            )
          else
            const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(widget.station == null ? 'محطة جديدة على ${widget.line.name}' : 'تعديل المحطة',
                  style: ts(20, weight: FontWeight.w800, color: C.ink)),
              const SizedBox(height: 10),
              Labeled('اسم المحطة', TextField(key: const Key('station-name'), controller: _name)),
              const SizedBox(height: 8),
              Text('الصبح (للشغل)', style: ts(13, weight: FontWeight.w700, color: C.muted)),
              Row(children: [
                _timeTag('يوصل', _arrive, () => _pickTime(_arrive, 7 * 60, (m) => _arrive = m)),
                const SizedBox(width: 8),
                _timeTag('يطلع', _depart, () => _pickTime(_depart, _arrive ?? 7 * 60, (m) => _depart = m)),
              ]),
              const SizedBox(height: 4),
              Text('المسا (رجعة)', style: ts(13, weight: FontWeight.w700, color: C.muted)),
              Row(children: [
                _timeTag('يوصل', _backArrive, () => _pickTime(_backArrive, 15 * 60, (m) => _backArrive = m)),
                const SizedBox(width: 8),
                _timeTag('يطلع', _backDepart, () => _pickTime(_backDepart, _backArrive ?? 15 * 60, (m) => _backDepart = m)),
              ]),
              const SizedBox(height: 10),
              Btn(_locating ? 'عم ناخد الموقع...' : 'أنا واقف عند المحطة، خذ مكاني',
                  kind: Kind.ghost, height: 46, size: 14, onTap: _locating ? null : _fromMyLocation),
              const SizedBox(height: 10),
              Btn(_busy ? 'لحظة...' : 'احفظ المحطة', onTap: _busy ? null : _save),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// نصوص رسائل SMS لكل السواقين، ورقم التواصل وقت العطل.
class SmsTextsScreen extends StatefulWidget {
  const SmsTextsScreen(
      {super.key, required this.state, required this.data, required this.start, required this.broken, this.contact, this.onSaved});

  final AppState state;
  final AdminOverview data;
  final String start;
  final String broken;
  final String? contact;
  final VoidCallback? onSaved;

  @override
  State<SmsTextsScreen> createState() => _SmsTextsScreenState();
}

class _SmsTextsScreenState extends State<SmsTextsScreen> {
  late final _start = TextEditingController(text: widget.start);
  late final _broken = TextEditingController(text: widget.broken);
  late final _contact = TextEditingController(text: widget.contact);
  bool _busy = false;

  @override
  void dispose() {
    _start.dispose();
    _broken.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final contact = westernDigits(_contact.text.trim());
    if (contact.isNotEmpty && normalizeMobile(contact) == null) {
      toast(context, kBadPhone);
      return;
    }
    setState(() => _busy = true);
    final ok = await _run(context, widget.state, () async {
      final token = widget.state.staff!.token;
      await widget.state.backend.adminSetSms(token, _start.text, _broken.text);
      await widget.state.backend.adminSetContact(token, contact.isEmpty ? '' : normalizeMobile(contact)!);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      toast(context, 'انحفظ');
      widget.onSaved?.call();
    }
  }

  Widget _field(String label, Key key, TextEditingController c, String fallback) {
    final text = c.text.trim().isEmpty ? fallback : c.text.trim();
    final parts = smsSegments(text);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(label, style: ts(14, weight: FontWeight.w800, color: C.ink)),
      const SizedBox(height: 6),
      TextField(
        key: key,
        controller: c,
        minLines: 2,
        maxLines: 4,
        style: ts(15, color: C.ink),
        inputFormatters: [LengthLimitingTextInputFormatter(kSmsMaxLength)],
        decoration: InputDecoration(
          hintText: fallback,
          enabledBorder: parts == 1
              ? null
              : OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: C.red, width: 2)),
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 4),
      Text(
        parts == 1 ? '${text.length} حرف: رسالة وحدة' : '${text.length} حرف: بتنحسب ${parts == 2 ? 'رسالتين' : '$parts رسائل'} لكل موظف',
        style: ts(13, weight: FontWeight.w700, color: parts == 1 ? C.muted : C.red),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const AppHeader('الرسائل', logo: true),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), children: [
            Text('أرقام الموظفين', style: ts(16, weight: FontWeight.w800, color: C.ink)),
            const SizedBox(height: 4),
            Text('بتوصلهم رسائل من شريحة السواق. السواق بيختار لمين ومتى', style: ts(13, color: C.muted)),
            const SizedBox(height: 8),
            SmsNumbersSummary(state: widget.state, data: widget.data),
            const SizedBox(height: 18),
            Text('نصوص الرسائل', style: ts(16, weight: FontWeight.w800, color: C.ink)),
            const SizedBox(height: 10),
            _field('لما ينطلق الباص', const Key('sms-start'), _start, kSmsStartDefault),
            const SizedBox(height: 14),
            _field('لما الباص يخرب', const Key('sms-broken'), _broken, kSmsBrokenDefault),
            const SizedBox(height: 10),
            Text('الرسالة العربية الوحدة 70 حرف. بنضيف ساعة الانطلاق لرسالة الانطلاق إذا بتوسع. إذا فضّيت الخانة برجع النص الأصلي.',
                style: ts(13, color: C.muted)),
            const SizedBox(height: 18),
            Text('رقم التواصل وقت العطل (اختياري)', style: ts(14, weight: FontWeight.w800, color: C.ink)),
            const SizedBox(height: 6),
            DigitsField(key: const Key('contact-phone'), controller: _contact, hint: '05X XXX XXXX', maxLength: 15),
            const SizedBox(height: 4),
            Text('بيشوفه الموظفين مع زر «اتصل بالمسؤول» لما الباص يخرب أو ما يبدأ بموعده. إذا فاضي، ما في زر.',
                style: ts(13, color: C.muted)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Btn(_busy ? 'لحظة...' : 'احفظ', onTap: _busy ? null : _save),
        ),
      ]);
}
