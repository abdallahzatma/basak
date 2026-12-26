import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../core/arabic.dart';
import '../core/smart.dart';
import '../driver/location_source.dart';
import '../rider_controller.dart';
import '../theme.dart';
import '../widgets/kit.dart';
import '../widgets/map_tiles.dart';

/// قديش المشي من البيت للمحطة: يا بتكتبها، يا بتحدد بيتك عالخريطة.
class WalkPicker extends StatefulWidget {
  const WalkPicker(this.c, {super.key, this.tiles = true});

  final RiderController c;

  /// للاختبارات: بدون مربعات خريطة.
  final bool tiles;

  @override
  State<WalkPicker> createState() => _WalkPickerState();
}

class _WalkPickerState extends State<WalkPicker> {
  late bool _map = widget.c.walkFromHome;
  late final _minutes = TextEditingController(text: '${widget.c.walk ?? kDefaultWalk}');

  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  void _typed(String text) {
    final m = int.tryParse(text);
    if (m != null && m >= 1 && m <= 60) unawaited(widget.c.typeWalk(m));
  }

  Future<void> _pickHome() async {
    final c = widget.c;
    final station = c.stations.where((s) => s.id == c.myStation).firstOrNull;
    final home = c.home;
    final picked = await Navigator.of(context).push(MaterialPageRoute<LatLng>(
      builder: (_) => HomeMapScreen(
        start: home != null
            ? LatLng(home.lat, home.lng)
            : LatLng((station ?? c.stations.first).lat, (station ?? c.stations.first).lng),
        station: station == null ? null : LatLng(station.lat, station.lng),
        tiles: widget.tiles,
      ),
    ));
    if (picked == null) return;
    await c.setHome(picked.latitude, picked.longitude);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.c,
        builder: (context, _) {
          final meters = widget.c.homeMeters;
          final walk = widget.c.walk;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text('قديش المشي من البيت لمحطتك؟', style: ts(15, weight: FontWeight.w800, color: C.ink)),
            const SizedBox(height: 8),
            Segmented<bool>(
              options: const [(false, 'أكتبها', null), (true, 'بيتي عالخريطة', null)],
              value: _map,
              onChanged: (v) {
                setState(() => _map = v);
                if (!v) {
                  final m = int.tryParse(_minutes.text) ?? widget.c.walk ?? kDefaultWalk;
                  _minutes.text = '$m';
                  unawaited(widget.c.typeWalk(m.clamp(1, 60)));
                } else if (widget.c.home != null) {
                  unawaited(widget.c.setHome(widget.c.home!.lat, widget.c.home!.lng));
                }
              },
            ),
            const SizedBox(height: 8),
            if (!_map)
              Row(children: [
                SizedBox(
                  width: 96,
                  child: DigitsField(key: const Key('walk-minutes'), controller: _minutes, maxLength: 2, onChanged: _typed),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text('دقيقة مشي (من 1 لـ60)', style: ts(14, color: C.muted))),
              ])
            else ...[
              if (widget.c.walkFromHome && meters != null && walk != null)
                Text(
                    'من بيتك لمحطتك حوالي ${meters < 950 ? '${(meters / 10).round() * 10} متر' : '${(meters / 1000).toStringAsFixed(1)} كيلو'}، يعني ${minutesText(Duration(minutes: walk))} مشي',
                    textAlign: TextAlign.center,
                    style: ts(14, weight: FontWeight.w800, color: C.green))
              else if (widget.c.walkFromHome)
                Text('اختار محطتك، ومنحسب المسافة', textAlign: TextAlign.center, style: ts(14, color: C.muted)),
              const SizedBox(height: 6),
              Btn(widget.c.home == null ? 'حدّد بيتك عالخريطة' : 'غيّر مكان البيت',
                  key: const Key('pick-home'),
                  kind: Kind.soft,
                  height: 46,
                  size: 14,
                  icon: Icons.home_rounded,
                  onTap: widget.c.stations.isEmpty ? null : _pickHome),
              const SizedBox(height: 4),
              Text('مكان بيتك بضل على موبايلك، وما بنبعته لحدا',
                  textAlign: TextAlign.center, style: ts(13, color: C.muted)),
            ],
          ]);
        },
      );
}

/// دبوس بنص الخريطة: الموظف بحرّك الخريطة لبيته.
class HomeMapScreen extends StatefulWidget {
  const HomeMapScreen({super.key, required this.start, this.station, this.tiles = true});

  final LatLng start;
  final LatLng? station;
  final bool tiles;

  @override
  State<HomeMapScreen> createState() => _HomeMapScreenState();
}

class _HomeMapScreenState extends State<HomeMapScreen> {
  final _map = MapController();
  final _client = tileClient();
  late LatLng _point = widget.start;
  bool _locating = false;

  @override
  void dispose() {
    _map.dispose();
    _client.close();
    super.dispose();
  }

  Future<void> _here() async {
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
      setState(() => _point = LatLng(p.latitude, p.longitude));
      _map.move(_point, 17);
    } on Exception {
      if (mounted) toast(context, 'ما قدرنا نحدد مكانك. حرّك الخريطة لبيتك');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: C.white,
        body: SafeArea(
          child: Column(children: [
            Expanded(
              child: Stack(alignment: Alignment.center, children: [
                FlutterMap(
                  mapController: _map,
                  options: MapOptions(
                    initialCenter: widget.start,
                    initialZoom: 16,
                    maxZoom: 19,
                    interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
                    onPositionChanged: (camera, gesture) {
                      if (gesture) _point = camera.center;
                    },
                  ),
                  children: [
                    if (widget.tiles)
                      TileLayer(
                        urlTemplate: kStreetTiles,
                        userAgentPackageName: 'app.basak.basak',
                        maxNativeZoom: 19,
                        tileProvider: NetworkTileProvider(httpClient: _client, silenceExceptions: true),
                        tileBuilder: loadingTile,
                      ),
                    if (widget.station != null)
                      MarkerLayer(markers: [
                        Marker(
                            point: widget.station!,
                            width: 30,
                            height: 30,
                            child: const Icon(Icons.directions_bus_rounded, size: 26, color: C.navy)),
                      ]),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: ColoredBox(
                        color: const Color(0xCCFFFFFF),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Text('© OpenStreetMap contributors',
                              textDirection: TextDirection.ltr, style: ts(12, color: C.ink)),
                        ),
                      ),
                    ),
                  ],
                ),
                const IgnorePointer(
                  child: Padding(padding: EdgeInsets.only(bottom: 52), child: Icon(Icons.home_rounded, size: 52, color: C.red)),
                ),
                Positioned(
                  top: 12,
                  right: 12,
                  child: SquareButton(Icons.arrow_back_rounded, tooltip: 'رجوع', onTap: () => Navigator.pop(context)),
                ),
                const Positioned(
                    top: 68, child: Pill('حرّك الخريطة لبيتك', background: C.ink, foreground: C.white, size: 14, height: 34)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Btn(_locating ? 'عم ناخد الموقع...' : 'أنا هلأ بالبيت، خذ مكاني',
                    kind: Kind.ghost, height: 46, size: 14, onTap: _locating ? null : _here),
                const SizedBox(height: 10),
                Btn('هون بيتي', onTap: () => Navigator.pop(context, _point)),
              ]),
            ),
          ]),
        ),
      );
}
