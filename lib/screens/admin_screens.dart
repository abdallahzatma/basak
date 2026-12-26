import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../art/scenes.dart';
import '../backend/backend.dart';
import '../core/arabic.dart';
import '../core/sms_text.dart';
import '../driver/location_source.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/kit.dart';
import '../widgets/map_tiles.dart';
import 'pick_stop.dart';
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

Future<bool> _confirm(BuildContext context, String title, String action) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title, style: ts(18, weight: FontWeight.w700)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لأ')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action, style: const TextStyle(color: C.coralDark)),
          ),
        ],
      ),
    ) ??
    false;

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
      builder: (context) => AlertDialog(
        title: Text('خط جديد', style: ts(18, weight: FontWeight.w700)),
        content: TextField(controller: name, autofocus: true, decoration: const InputDecoration(hintText: 'اسم الخط')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('ضيف')),
        ],
      ),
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
    if (data == null) {
      return Scaffold(
        backgroundColor: C.white,
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('عم نحمّل...', style: ts(16, color: C.muted)),
            TextLink('جرّب كمان مرة', onTap: _load),
            TextLink('تسجيل الخروج', onTap: state.logout),
          ]),
        ),
      );
    }
    return PopScope(
      canPop: _tab == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _tab = 0);
      },
      child: _tab == 0 ? _drivers(data) : _stations(data),
    );
  }

  Widget _drivers(AdminOverview data) {
    final onRoad = data.drivers.where((d) => d.onRoad).length;
    return Scaffold(
      backgroundColor: C.white,
      body: Column(children: [
        Expanded(
          child: SafeArea(
            bottom: false,
            child: Column(children: [
              const PageHeader('السواقين'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Wrap(spacing: 8, runSpacing: 6, children: [
                  Tag('المحطات', background: C.bg, size: 14, onTap: () => setState(() => _tab = 1)),
                  Tag('التقارير', background: C.bg, size: 14, onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => ReportsScreen(state: state)))),
                  Tag('نصوص الرسائل', background: C.bg, size: 14, onTap: () => _editSms(data)),
                ]),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 12), children: [
                    StatusLine(
                      onRoad == 0
                          ? 'ولا باص طالع هلأ'
                          : onRoad == 1
                              ? 'في سواق واحد على الطريق هلأ'
                              : onRoad == 2
                                  ? 'في سواقين على الطريق هلأ'
                                  : 'في $onRoad ${onRoad <= 10 ? 'سواقين' : 'سواق'} على الطريق هلأ',
                      dot: onRoad == 0 ? C.line : C.teal,
                    ),
                    for (final d in data.drivers) ...[const SizedBox(height: 10), _driverCard(d)],
                    const SizedBox(height: 6),
                    Center(child: TextLink('تسجيل الخروج', onTap: state.logout)),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: BigButton('ضيف سواق', color: C.navy, textColor: C.white, onTap: _addDriver),
              ),
            ]),
          ),
        ),
        const ArtFooter(),
      ]),
    );
  }

  Future<void> _editSms(AdminOverview data) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SmsTextsScreen(state: state, start: data.smsStart, broken: data.smsBroken)));
    if (mounted) await _load();
  }

  Widget _driverCard(AdminDriver d) => Container(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 4, 10),
        decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          ExcludeSemantics(child: SvgPicture.string(miniBus(parked: !d.onRoad), width: 72, height: 38)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.name, style: ts(16, weight: FontWeight.w800, color: C.navy)),
              Text(d.lineName, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(13, color: C.muted)),
              Text(d.phone, textDirection: TextDirection.ltr, style: ts(13, color: C.muted)),
              Text(d.onRoad ? 'على الطريق' : 'مش طالع هلأ',
                  style: ts(13, weight: FontWeight.w800, color: d.onRoad ? C.teal : C.muted)),
            ]),
          ),
          Column(children: [
            Text('كود الموظفين', style: ts(12, color: C.muted)),
            Text(d.employeeCode,
                textDirection: TextDirection.ltr, style: ts(16, weight: FontWeight.w800, color: C.navy).copyWith(letterSpacing: 1.5)),
          ]),
          IconButton(
            tooltip: 'رمز دخول جديد لـ ${d.name}',
            icon: const Icon(Icons.key_rounded, color: C.muted, size: 21),
            onPressed: () => _resetCode(d),
          ),
          IconButton(
            tooltip: 'احذف ${d.name}',
            icon: const Icon(Icons.delete_outline_rounded, color: C.muted, size: 21),
            onPressed: () async {
              if (await _confirm(context, 'بدك تحذف ${d.name}؟ رحلاته كلها رح تنمسح من التقارير.', 'احذف')) {
                await _change(() => state.backend.adminDeleteDriver(_token, d.id));
              }
            },
          ),
        ]),
      );

  Future<void> _resetCode(AdminDriver d) async {
    if (!await _confirm(context, 'رمز دخول جديد لـ ${d.name}؟ القديم ببطل، ولازم يدخل من جديد.', 'اعمل رمز')) return;
    String? code;
    await _change(() async => code = await state.backend.adminResetCode(_token, d.id));
    if (code == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('رمز ${d.name} الجديد', style: ts(18, weight: FontWeight.w800, color: C.navy)),
        content: Text(code!,
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: ts(34, weight: FontWeight.w800, color: C.navy).copyWith(letterSpacing: 6)),
        actions: [
          TextButton(
              onPressed: () => unawaited(SharePlus.instance.share(ShareParams(text: 'رمز دخولك بتطبيق باصك: $code'))),
              child: const Text('ابعته')),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('تمام')),
        ],
      ),
    );
  }

  Future<void> _setReport(AdminLine line) async {
    final at = line.reportMin ?? 6 * 60 + 30;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: at ~/ 60, minute: at % 60));
    if (t == null) return;
    await _change(() => state.backend.adminSetLineReport(_token, line.id, t.hour * 60 + t.minute));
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

  Widget _stations(AdminOverview data) {
    final line = _line;
    final stations = line?.stations ?? const <Station>[];
    return Scaffold(
      backgroundColor: C.white,
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PageHeader(line == null ? 'المحطات' : 'محطات ${line.name}', onBack: () => setState(() => _tab = 0)),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              for (final l in data.lines) ...[
                Tag(l.name,
                    size: 14,
                    background: l.id == line?.id ? C.navy : C.bg,
                    foreground: l.id == line?.id ? C.white : C.navy,
                    onTap: () => setState(() => _lineId = l.id)),
                const SizedBox(width: 8),
              ],
              Tag('+ خط جديد', size: 14, background: C.bg, onTap: _addLine),
            ]),
          ),
          if (line != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(children: [
                Expanded(child: Text('وقت حضور السواق', style: ts(14, weight: FontWeight.w800, color: C.navy))),
                Tag(line.reportMin == null ? 'حدّده' : clockMinutes(line.reportMin!),
                    size: 14, background: C.bg, onTap: () => _setReport(line)),
              ]),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
            child: Text(
                stations.isEmpty ? 'لسا ما في محطات. ضيف أول محطة' : 'مرتّبة من أول الخط لآخره. اسحب المحطة لتغيّر مكانها بالترتيب',
                style: ts(13, color: C.muted)),
          ),
          Expanded(
            child: ReorderableListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              buildDefaultDragHandles: false,
              itemCount: stations.length,
              onReorderItem: (from, to) => _reorder(stations, from, to),
              itemBuilder: (context, i) => StopRow(
                key: ValueKey(stations[i].id),
                first: i == 0,
                last: i == stations.length - 1,
                mine: i == stations.length - 1,
                child: _stationRow(i, stations),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: BigButton('ضيف محطة', color: C.navy, textColor: C.white, onTap: line == null ? null : () => _addStation(line)),
          ),
        ]),
      ),
    );
  }

  Widget _stationRow(int i, List<Station> stations) {
    final s = stations[i];
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 2, 6, 2),
      decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(16, weight: FontWeight.w800, color: C.navy)),
            if (i == stations.length - 1 && stations.length > 1)
              Text('مقر العمل', style: ts(13, weight: FontWeight.w800, color: C.teal)),
            if (scheduleText(s.arrive, s.depart) case final times?) Text(times, style: ts(13, color: C.muted)),
          ]),
        ),
        IconButton(
          tooltip: 'عدّل ${s.name}',
          icon: const Icon(Icons.edit_location_alt_outlined, color: C.navy, size: 21),
          onPressed: () => _addStation(_line!, s),
        ),
        IconButton(
          tooltip: 'احذف ${s.name}',
          icon: const Icon(Icons.delete_outline_rounded, color: C.muted, size: 21),
          onPressed: () async {
            if (await _confirm(context, 'بدك تحذف «${s.name}»؟', 'احذف')) {
              await _change(() => state.backend.adminDeleteStation(_token, s.id));
            }
          },
        ),
        ReorderableDragStartListener(
          index: i,
          child: Semantics(
            label: 'اسحب ${s.name}',
            child: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.drag_handle_rounded, color: C.muted)),
          ),
        ),
      ]),
    );
  }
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
  Widget build(BuildContext context) => ArtPage(
        header: PageHeader('سواق جديد', onBack: () => Navigator.pop(context)),
        children: [
          Labeled('اسم السواق', TextField(key: const Key('driver-name'), controller: _name, textInputAction: TextInputAction.next)),
          const SizedBox(height: 14),
          Labeled('رقم موبايله', DigitsField(key: const Key('driver-phone'), controller: _phone, hint: '05X XXX XXXX', maxLength: 15)),
          const SizedBox(height: 16),
          Text('على أي خط؟', style: ts(13, weight: FontWeight.w700, color: C.muted)),
          for (final l in widget.lines) ...[
            const SizedBox(height: 8),
            Material(
              color: C.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: l.id == _lineId ? C.navy : C.line, width: 2),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => setState(() => _lineId = l.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(children: [
                    Expanded(
                      child: Text('${l.name} (${stationsCount(l.stations.length)})',
                          style: ts(15, weight: FontWeight.w800, color: C.navy)),
                    ),
                    if (l.id == _lineId) const Icon(Icons.check_rounded, color: C.navy),
                  ]),
                ),
              ),
            ),
          ],
          const Spacer(),
          const SizedBox(height: 16),
          BigButton(_busy ? 'لحظة...' : 'ضيف', color: C.navy, textColor: C.white, onTap: _busy ? null : _save),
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
          child: BigButton('انسخ', color: C.bg, height: 46, onTap: () {
            unawaited(Clipboard.setData(ClipboardData(text: code)));
            toast(context, 'نسخنا');
          }),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: BigButton('ابعته',
              height: 46, onTap: () => unawaited(SharePlus.instance.share(ShareParams(text: '$title بتطبيق باصك: $code')))),
        ),
      ]);

  @override
  Widget build(BuildContext context) => ArtPage(
        header: PageHeader('ضفنا $name', onBack: () => Navigator.pop(context)),
        footer: MediaQuery.sizeOf(context).height >= 700,
        children: [
          Text('$lineName. ابعت رمز الدخول للسواق هلأ، لأنه ما رح يبين مرة تانية',
              textAlign: TextAlign.center, style: ts(13, weight: FontWeight.w700, color: C.muted)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(14)),
            child: Text(codes.loginCode,
                textAlign: TextAlign.center,
                textDirection: TextDirection.ltr,
                style: ts(34, weight: FontWeight.w800, color: C.navy).copyWith(letterSpacing: 8)),
          ),
          const SizedBox(height: 8),
          _actions(context, 'رمز دخول السواق', codes.loginCode),
          const SizedBox(height: 20),
          Text('كود الموظفين', textAlign: TextAlign.center, style: ts(15, weight: FontWeight.w800, color: C.navy)),
          const SizedBox(height: 8),
          CodeTiles(codes.employeeCode),
          const SizedBox(height: 10),
          _actions(context, 'كود الموظفين', codes.employeeCode),
          const Spacer(),
          const SizedBox(height: 16),
          BigButton('تمام', color: C.navy, textColor: C.white, onTap: () => Navigator.pop(context)),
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

  Future<void> _pickTime(bool arrive) async {
    final now = (arrive ? _arrive : _depart) ?? _arrive ?? 7 * 60;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay(hour: now ~/ 60, minute: now % 60));
    if (t == null || !mounted) return;
    setState(() {
      final minutes = t.hour * 60 + t.minute;
      if (arrive) {
        _arrive = minutes;
      } else {
        _depart = minutes;
      }
    });
  }

  Widget _timeTag(String label, int? value, bool arrive) => Expanded(
        child: Tag(value == null ? label : '$label ${clockMinutes(value)}',
            size: 13, background: C.bg, onTap: () => _pickTime(arrive)),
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
    final key = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('صور الأقمار الصناعية', style: ts(18, weight: FontWeight.w800, color: C.navy)),
        content: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text(
                'الصور من شركة Esri، ومجانية للاستعمال العادي. بدها مفتاح من حسابك:\n'
                '١. افتح location.arcgis.com واعمل حساب مجاني.\n'
                '٢. اعمل API key وعلّم صلاحيات Basemaps.\n'
                '٣. الصقه هون. المفتاح بضل على موبايلك بس.',
                style: ts(14)),
            const SizedBox(height: 10),
            TextField(
              key: const Key('esri-key'),
              controller: field,
              autocorrect: false,
              textDirection: TextDirection.ltr,
              decoration: const InputDecoration(hintText: 'API key'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(context, field.text.trim()), child: const Text('احفظ')),
        ],
      ),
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
      if (_arrive == station?.arrive && _depart == station?.depart) return;
      // المحطة الجديدة بتنضاف آخر الخط.
      id ??= (await backend.adminOverview(token)).lines.firstWhere((l) => l.id == widget.line.id).stations.last.id;
      await backend.adminSetStationTimes(token, id, _arrive, _depart);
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
                        Marker(point: LatLng(s.lat, s.lng), width: 22, height: 22, child: const Icon(Icons.circle, size: 16, color: C.navy)),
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
                              style: ts(12, color: C.navy)),
                        ),
                      ),
                    ),
                  ],
                ),
                // رأس الدبوس على منتصف الخريطة.
                const IgnorePointer(
                  child: Padding(padding: EdgeInsets.only(bottom: 52), child: Icon(Icons.location_on, size: 58, color: C.coral)),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: IconButton.filled(
                    tooltip: 'رجوع',
                    style: IconButton.styleFrom(backgroundColor: C.white, foregroundColor: C.navy),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                ),
                const Positioned(top: 70, child: Tag('حرّك الخريطة لمكان المحطة', background: C.navy, foreground: C.white)),
                Positioned(
                  top: 16,
                  left: 12,
                  child: GestureDetector(
                    onLongPress: _askKey,
                    child: Tag(_satellite ? 'خريطة' : 'قمر صناعي', size: 13, onTap: _toggleSatellite),
                  ),
                ),
                if (_failed)
                  Positioned(
                    bottom: 30,
                    child: Tag('في قطع من الخريطة ما وصلت. اكبس لتجيبها', background: C.amberBg, onTap: _retry),
                  ),
              ]),
            )
          else
            const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(widget.station == null ? 'محطة جديدة على ${widget.line.name}' : 'تعديل المحطة',
                  style: ts(18, weight: FontWeight.w800, color: C.navy)),
              const SizedBox(height: 10),
              Labeled('اسم المحطة', TextField(key: const Key('station-name'), controller: _name)),
              const SizedBox(height: 8),
              Row(children: [
                _timeTag('موعد الوصول', _arrive, true),
                const SizedBox(width: 8),
                _timeTag('موعد الانطلاق', _depart, false),
              ]),
              const SizedBox(height: 10),
              TextLink(_locating ? 'عم نحدد مكانك...' : 'أنا واقف عند المحطة، خذ مكاني',
                  color: C.navy, onTap: _locating ? () {} : _fromMyLocation),
              const SizedBox(height: 4),
              BigButton(_busy ? 'لحظة...' : 'احفظ المحطة', color: C.navy, textColor: C.white, onTap: _busy ? null : _save),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// نصوص رسائل SMS لكل السواقين، مع عدّاد الأحرف.
class SmsTextsScreen extends StatefulWidget {
  const SmsTextsScreen({super.key, required this.state, required this.start, required this.broken});

  final AppState state;
  final String start;
  final String broken;

  @override
  State<SmsTextsScreen> createState() => _SmsTextsScreenState();
}

class _SmsTextsScreenState extends State<SmsTextsScreen> {
  late final _start = TextEditingController(text: widget.start);
  late final _broken = TextEditingController(text: widget.broken);
  bool _busy = false;

  @override
  void dispose() {
    _start.dispose();
    _broken.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final ok = await _run(context, widget.state,
        () => widget.state.backend.adminSetSms(widget.state.staff!.token, _start.text, _broken.text));
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) navigator.pop();
  }

  Widget _field(String label, Key key, TextEditingController c, String fallback) {
    final text = c.text.trim().isEmpty ? fallback : c.text.trim();
    final parts = smsSegments(text);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Labeled(
        label,
        TextField(
          key: key,
          controller: c,
          minLines: 2,
          maxLines: 4,
          style: ts(16, weight: FontWeight.w500, color: C.navy),
          inputFormatters: [LengthLimitingTextInputFormatter(kSmsMaxLength)],
          decoration: InputDecoration(hintText: fallback),
          onChanged: (_) => setState(() {}),
        ),
      ),
      const SizedBox(height: 4),
      Text(
        parts == 1 ? '${text.length} حرف: رسالة وحدة' : '${text.length} حرف: بتنحسب ${parts == 2 ? 'رسالتين' : '$parts رسائل'} على كل موظف',
        style: ts(13, weight: FontWeight.w700, color: parts == 1 ? C.muted : C.coralDark),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) => ArtPage(
        header: PageHeader('نصوص الرسائل', onBack: () => Navigator.pop(context)),
        footer: false,
        children: [
          _field('لما يطلع الباص', const Key('sms-start'), _start, kSmsStartDefault),
          const SizedBox(height: 18),
          _field('لما الباص يخرب', const Key('sms-broken'), _broken, kSmsBrokenDefault),
          const SizedBox(height: 12),
          Text('الرسالة العربي الوحدة 70 حرف، وإذا زادت بتنحسب أكتر من رسالة. بنضيف ساعة الانطلاق لآخر رسالة الانطلاق إذا بتوسع. إذا مسحت النص، بيرجع النص الأصلي.', style: ts(13, color: C.muted)),
          const Spacer(),
          const SizedBox(height: 16),
          BigButton(_busy ? 'لحظة...' : 'احفظ', color: C.navy, textColor: C.white, onTap: _busy ? null : _save),
        ],
      );
}
