import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';

import '../app_state.dart';
import '../backend/backend.dart';
import '../core/arabic.dart';
import '../driver/location_source.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/schematic_map.dart';
import 'driver_screens.dart';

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
    show('ما في نت. جرّب لما يرجع');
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
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('لا')),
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

  Future<void> _addStation(AdminLine line) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AddStationScreen(state: state, line: line)));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.bg,
        body: _data == null
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('عم نحمّل...', style: ts(16, color: C.muted)),
                  TextLink('حاول مرة ثانية', onTap: _load),
                  TextLink('تسجيل الخروج', onTap: state.logout),
                ]),
              )
            : _tab == 0
                ? _drivers(_data!)
                : _stations(_data!),
        bottomNavigationBar: AppTabs(
          index: _tab,
          onTap: (i) => setState(() => _tab = i),
          items: const [('السواقين', Icons.groups_rounded), ('المحطات', Icons.place_rounded)],
        ),
      );

  Widget _drivers(AdminOverview data) {
    final onRoad = data.drivers.where((d) => d.onRoad).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        color: C.navy,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('لوحة المسؤول', style: ts(24, weight: FontWeight.w700, color: C.white)),
                  Text('كل السواقين والخطوط', style: ts(13, color: C.mutedDark)),
                  TextButton(
                    onPressed: state.logout,
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: C.bus),
                    child: Text('تسجيل الخروج', style: ts(13, weight: FontWeight.w700)),
                  ),
                ]),
              ),
              Image.asset('assets/logo/basak-logo-onnavy.png', height: 38),
            ]),
          ),
        ),
      ),
      Expanded(
        child: RefreshIndicator(
          onRefresh: _load,
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 14), children: [
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  onRoad == 0
                      ? 'ما في حدا بالطريق هلأ'
                      : onRoad == 1
                          ? 'سواق واحد بالطريق هلأ'
                          : onRoad == 2
                              ? 'سواقين اثنين بالطريق هلأ'
                              : '$onRoad سواقين بالطريق هلأ',
                  style: ts(20, weight: FontWeight.w700, color: onRoad == 0 ? C.navy : C.tealDark),
                ),
                Text('السواقين: ${data.drivers.length}، الخطوط: ${data.lines.length}', style: ts(13, color: C.muted)),
              ]),
            ),
            for (final d in data.drivers) ...[const SizedBox(height: 12), _driverCard(d)],
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
        child: BigButton('ضيف سواق', icon: Icons.add_rounded, onTap: _addDriver),
      ),
    ]);
  }

  Widget _driverCard(AdminDriver d) => Panel(
        child: Column(children: [
          Row(children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(16)),
              child: const Icon(Icons.person_rounded, color: C.bus),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.name, style: ts(16, weight: FontWeight.w700, color: C.navy)),
                Text('${d.lineName}، ${d.phone}', style: ts(13, color: C.muted)),
              ]),
            ),
            d.onRoad
                ? const Pill('بالطريق', background: C.mint, foreground: C.tealDark, dot: C.teal)
                : const Pill('واقف', background: C.bg, foreground: C.muted, dot: Color(0xFF9AA7BD)),
            IconButton(
              tooltip: 'احذف ${d.name}',
              icon: const Icon(Icons.delete_outline_rounded, color: C.muted),
              onPressed: () async {
                if (await _confirm(context, 'تحذف ${d.name}؟', 'احذف')) {
                  await _change(() => state.backend.adminDeleteDriver(_token, d.id));
                }
              },
            ),
          ]),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(color: C.bg, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Expanded(child: Text('كود الموظفين', style: ts(13, weight: FontWeight.w500, color: C.muted))),
              Text(d.employeeCode,
                  textDirection: TextDirection.ltr, style: ts(18, weight: FontWeight.w700, color: C.navy).copyWith(letterSpacing: 3)),
            ]),
          ),
        ]),
      );

  Widget _stations(AdminOverview data) {
    final line = _line;
    final stations = line?.stations ?? const <Station>[];
    final height = MediaQuery.sizeOf(context).height;
    return SafeArea(
      bottom: false,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: height < 700 ? 130 : 210,
          child: SchematicMap(names: [for (final s in stations) s.name]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Row(children: [
            for (final l in data.lines) ...[
              ChoiceChip(
                label: Text(l.name, style: ts(14, weight: FontWeight.w700)),
                selected: l.id == line?.id,
                onSelected: (_) => setState(() => _lineId = l.id),
              ),
              const SizedBox(width: 8),
            ],
            ActionChip(avatar: const Icon(Icons.add_rounded, size: 18), label: Text('خط جديد', style: ts(14)), onPressed: _addLine),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('محطات الخط', style: ts(19, weight: FontWeight.w700, color: C.navy)),
            Text(
                stations.isEmpty ? 'لسا ما في محطات. ضيف أول محطة' : 'بالترتيب من الانطلاق للشغل (${stationsCount(stations.length)})',
                style: ts(13, color: C.muted)),
          ]),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            itemCount: stations.length,
            separatorBuilder: (_, _) => const Divider(height: 1, color: C.line),
            itemBuilder: (context, i) => _stationRow(i, stations),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
          child: BigButton('ضيف محطة', icon: Icons.add_rounded, height: 52, onTap: line == null ? null : () => _addStation(line)),
        ),
      ]),
    );
  }

  Widget _stationRow(int i, List<Station> stations) {
    final s = stations[i];
    Widget move(IconData icon, String label, int delta, bool enabled) => IconButton.filledTonal(
          tooltip: '$label ${s.name}',
          style: IconButton.styleFrom(backgroundColor: C.bg, foregroundColor: C.navy),
          onPressed: enabled ? () => _change(() => state.backend.adminMoveStation(_token, s.id, delta)) : null,
          icon: Icon(icon),
        );
    return SizedBox(
      height: 58,
      child: Row(children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: C.navy, borderRadius: BorderRadius.circular(11)),
          child: Text('${i + 1}', style: ts(14, weight: FontWeight.w700, color: C.bus, height: 1.2)),
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(15, weight: FontWeight.w700, color: C.navy))),
        move(Icons.keyboard_arrow_up_rounded, 'ارفع', -1, i > 0),
        move(Icons.keyboard_arrow_down_rounded, 'نزّل', 1, i < stations.length - 1),
        IconButton(
          tooltip: 'احذف ${s.name}',
          icon: const Icon(Icons.delete_outline_rounded, color: C.muted),
          onPressed: () async {
            if (await _confirm(context, 'تحذف ${s.name}؟', 'احذف')) {
              await _change(() => state.backend.adminDeleteStation(_token, s.id));
            }
          },
        ),
      ]),
    );
  }
}

class _BackHeader extends StatelessWidget {
  const _BackHeader(this.title, this.sub);

  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        child: Row(children: [
          IconButton.outlined(
            tooltip: 'رجوع',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 12),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: ts(20, weight: FontWeight.w700, color: C.navy)),
            Text(sub, style: ts(13, color: C.muted)),
          ]),
        ]),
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
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const _BackHeader('سواق جديد', 'بياناته وخطه'),
            Expanded(
              child: FillScroll(children: [
                Panel(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    Labeled('اسم السواق', TextField(key: const Key('driver-name'), controller: _name, textInputAction: TextInputAction.next)),
                    const SizedBox(height: 12),
                    Labeled('رقم موبايله', DigitsField(key: const Key('driver-phone'), controller: _phone, hint: '05X XXX XXXX', maxLength: 15)),
                  ]),
                ),
                const SizedBox(height: 14),
                Text('خط المحطات', style: ts(15, weight: FontWeight.w700, color: C.navy)),
                for (final l in widget.lines) ...[
                  const SizedBox(height: 10),
                  Panel(
                    border: l.id == _lineId ? C.navy : C.line,
                    onTap: () => setState(() => _lineId = l.id),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(l.name, style: ts(16, weight: FontWeight.w700, color: C.navy)),
                          Text(stationsCount(l.stations.length), style: ts(12, color: C.muted)),
                        ]),
                      ),
                      Icon(l.id == _lineId ? Icons.check_circle_rounded : Icons.circle_outlined,
                          color: l.id == _lineId ? C.navy : C.line),
                    ]),
                  ),
                ],
                const Spacer(),
                const SizedBox(height: 16),
                BigButton(_busy ? 'لحظة...' : 'ضيف السواق', icon: Icons.check_rounded, onTap: _busy ? null : _save),
              ]),
            ),
          ]),
        ),
      );
}

/// رمز الدخول بظهر هون مرة وحدة بس.
class DriverCodesScreen extends StatelessWidget {
  const DriverCodesScreen({super.key, required this.name, required this.lineName, required this.codes});

  final String name;
  final String lineName;
  final NewDriverCodes codes;

  Widget _ticket(BuildContext context, String title, String sub, String code, IconData icon) => Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(color: C.amberBg, borderRadius: BorderRadius.circular(13)),
              child: Icon(icon, size: 21, color: C.navy),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: ts(15, weight: FontWeight.w700, color: C.navy)),
                Text(sub, style: ts(12, color: C.muted)),
              ]),
            ),
          ]),
          const SizedBox(height: 8),
          Text(code,
              textAlign: TextAlign.center,
              textDirection: TextDirection.ltr,
              style: ts(36, weight: FontWeight.w700, color: C.navy).copyWith(letterSpacing: 8)),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: SoftButton('انسخ', icon: Icons.copy_rounded, onTap: () {
                unawaited(Clipboard.setData(ClipboardData(text: code)));
                toast(context, 'انتسخ');
              }),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SoftButton('ابعته', icon: Icons.share_rounded,
                  onTap: () => unawaited(SharePlus.instance.share(ShareParams(text: '$title بتطبيق باصك: $code')))),
            ),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: FillScroll(children: [
            const Center(child: CircleAvatar(radius: 28, backgroundColor: C.teal, child: Icon(Icons.check_rounded, color: C.white, size: 34))),
            const SizedBox(height: 8),
            Text('انضاف $name', textAlign: TextAlign.center, style: ts(24, weight: FontWeight.w700, color: C.navy)),
            Text(lineName, textAlign: TextAlign.center, style: ts(13, color: C.muted)),
            const SizedBox(height: 12),
            _ticket(context, 'رمز دخول السواق', 'للسواق لحاله. ما رح يظهر مرة تانية', codes.loginCode, Icons.person_rounded),
            const SizedBox(height: 12),
            _ticket(context, 'كود الموظفين', 'للي بيركبوا مع هالسواق', codes.employeeCode, Icons.groups_rounded),
            const Spacer(),
            const SizedBox(height: 16),
            BigButton('تمام', color: C.navy, textColor: C.white, onTap: () => Navigator.pop(context)),
          ]),
        ),
      );
}

/// المحطة بتتحدد بتحريك الخريطة تحت الدبوس، أو من مكان المسؤول.
class AddStationScreen extends StatefulWidget {
  const AddStationScreen({super.key, required this.state, required this.line, this.tiles = true});

  final AppState state;
  final AdminLine line;

  /// false بالاختبارات عشان ما نحمّل من النت.
  final bool tiles;

  @override
  State<AddStationScreen> createState() => _AddStationScreenState();
}

class _AddStationScreenState extends State<AddStationScreen> {
  final _map = MapController();
  final _name = TextEditingController();
  late LatLng _point = widget.line.stations.isEmpty
      ? const LatLng(31.95, 35.2)
      : LatLng(widget.line.stations.last.lat, widget.line.stations.last.lng);
  bool _picked = false;
  bool _busy = false;
  bool _locating = false;

  @override
  void dispose() {
    _name.dispose();
    _map.dispose();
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
      toast(context, 'أخدنا مكانك، دقته حوالي ${p.accuracy.round()} متر');
    } on Exception {
      if (mounted) toast(context, 'ما قدرنا ناخد الموقع. جرّب برا تحت السما');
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
      toast(context, 'حرّك الخريطة لمكان المحطة، أو اكبس «من مكاني هلأ»');
      return;
    }
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final ok = await _run(
        context,
        widget.state,
        () => widget.state.backend.adminAddStation(
            widget.state.staff!.token, widget.line.id, _name.text.trim(), _point.latitude, _point.longitude));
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
                    initialZoom: widget.line.stations.isEmpty ? 11 : 15,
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
                        urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                        userAgentPackageName: 'app.basak.basak',
                      ),
                    MarkerLayer(markers: [
                      for (final s in widget.line.stations)
                        Marker(point: LatLng(s.lat, s.lng), width: 22, height: 22, child: const Icon(Icons.circle, size: 16, color: C.navy)),
                    ]),
                    SimpleAttributionLayer.singleLink(text: '© OpenStreetMap'),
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
                const Positioned(top: 70, child: Pill('حرّك الخريطة لمكان المحطة', background: C.navy, foreground: C.white)),
              ]),
            )
          else
            const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('محطة جديدة', style: ts(20, weight: FontWeight.w700, color: C.navy)),
              Text(widget.line.name, style: ts(13, color: C.muted)),
              const SizedBox(height: 10),
              Labeled('اسم المحطة', TextField(key: const Key('station-name'), controller: _name)),
              const SizedBox(height: 10),
              SoftButton(_locating ? 'عم ناخد الموقع...' : 'من مكاني هلأ',
                  icon: Icons.gps_fixed_rounded, onTap: _locating ? () {} : _fromMyLocation),
              const SizedBox(height: 6),
              Text('استعملها إذا إنت واقف عند المحطة، وما بدها خريطة', textAlign: TextAlign.center, style: ts(12, color: C.muted)),
              const SizedBox(height: 10),
              BigButton(_busy ? 'لحظة...' : 'احفظ المحطة', icon: Icons.check_rounded, onTap: _busy ? null : _save),
            ]),
          ),
        ]),
      ),
    );
  }
}
