import 'dart:math';

import 'art.dart';

Point<double> _p(double x, double y) => Point(x, y);

/// الطريق الرئيسي لشاشة الموظف. ارتفاع التصميم الأصلي 664، وبينضغط أو
/// بيتمدد حسب الموبايل (من تحت الأفق بس).
Road riderRoad(double height, [double horizon = 298]) {
  double y(double v) => horizon + (v - 298) * (height - horizon) / (664 - 298);
  Point<double> p(double x, double v) => _p(x, y(v));
  return Road([
    [p(420, 322), p(300, 296), p(100, 322), p(82, 378)],
    [p(82, 378), p(66, 438), p(300, 420), p(318, 498)],
    [p(318, 498), p(336, 576), p(120, 556), p(10, 668)],
  ], 10, 44);
}

/// مكان المحطة i من n على الطريق (0..1).
double stopFraction(int i, int n) => n <= 1 ? .5 : .09 + .84 * i / (n - 1);

class RouteScene {
  RouteScene({
    required this.height,
    required this.stations,
    required this.lastReached,
    required this.mine,
    required this.busAt,
    this.ghost = false,
    this.foggy = false,
    this.colors = kMorning,
    this.sunX = 316,
    this.horizon = 298,
  }) : road = riderRoad(height, horizon);

  final double height;
  final double horizon;
  final int stations;
  final int lastReached;
  final int mine;

  /// مكان الباص على الطريق (0..1)، أو null بدون باص.
  final double? busAt;
  final bool ghost;
  final bool foggy;
  final Sky colors;
  final double? sunX;
  final Road road;

  String svg() {
    final k = ((height - horizon) / 366).clamp(.55, 1.2);
    final b = StringBuffer(land(horizon, colors: colors, sunX: sunX))
      ..write(olive(352, horizon + 122 * k, 1.25, 3))
      ..write(olive(34, horizon + 222 * k, 1.5, 4))
      ..write(olive(372, horizon + 262 * k, 1.1, 9))
      ..write(road.draw());
    for (var i = 0; i < stations; i++) {
      final at = road.at(stopFraction(i, stations));
      b.write(stopPin(at.x, at.y, done: i <= lastReached, mine: i == mine));
    }
    if (foggy) b.write(fog(horizon + 118 * k, 190 * k));
    if (busAt != null) {
      final at = road.at(busAt!);
      b.write(bus(at.x, at.y + 4, .95, ghost));
    }
    if (mine >= 0 && mine < stations) {
      final at = road.at(stopFraction(mine, stations));
      if (foggy) b.write(stopPin(at.x, at.y, mine: true));
      final x = at.x > 290 ? at.x - 60 : at.x + 62;
      b.write(person(x, min(at.y + 34, height - 6), 108 * k.clamp(.75, 1), woman: true));
    }
    return svgDoc(height, b.toString());
  }
}

/// أعلى شاشة إدخال الكود. الأرض ثابتة تحت، والسما بتطول أو بتنقص.
String heroScene([double height = 400]) {
  final road = Road([
    [_p(430, 232), _p(280, 210), _p(90, 240), _p(110, 280)],
    [_p(110, 280), _p(135, 330), _p(360, 300), _p(440, 360)],
  ], 10, 40);
  final at = road.at(.40);
  return svgDoc(
      height,
      top: 400 - height,
      skyAbove(kMorning) +
          land(196, sunX: 72, sunY: 150) +
          road.draw() +
          olive(30, 300, 1.2, 2) +
          bus(at.x + 20, at.y + 6, 1.25) +
          olive(356, 268, .9, 7) +
          person(58, 366, 118));
}

String splashScene() {
  final road = Road([
    [_p(430, 420), _p(280, 390), _p(60, 430), _p(100, 520)],
    [_p(100, 520), _p(140, 610), _p(380, 580), _p(300, 720)],
    [_p(300, 720), _p(250, 800), _p(180, 820), _p(150, 880)],
  ], 9, 60);
  final at = road.at(.36);
  return svgDoc(
      844,
      land(372, sunX: 78, sunY: 330) +
          road.draw() +
          olive(352, 540, 1.6, 2) +
          olive(40, 660, 2, 5) +
          bus(at.x + 22, at.y + 10, 1.55) +
          person(92, 812, 190, woman: true) +
          person(152, 826, 200));
}

/// شريط تحت: طريق وباص وشخص (لشاشات الإعدادات والمسؤول). ارتفاعه 176.
String footerScene({bool driver = false}) => svgDoc(
      176,
      path('M0 34C70 4 150 2 220 30S330 10 390 24V176H0z', kRose) +
          house(40, 30, 30, 22) +
          house(306, 28, 34, 24, solar: true) +
          path('M0 62C100 34 220 82 390 48V176H0z', kSage) +
          rect(0, 98, 390, 40, kRoad) +
          path('M0 118h390', 'none', 'stroke="$kWhite" stroke-width="3" stroke-dasharray="14 14"') +
          rect(0, 136, 390, 40, kOlive) +
          olive(34, 90, 1.1, 6) +
          olive(356, 84, 1, 8) +
          bus(driver ? 180 : 196, 120, 1.35) +
          person(driver ? 298 : 300, 132, 86, woman: !driver),
    );

/// خلفية شاشة السواق قبل الرحلة (ارتفاع 480).
String depotScene([double height = 480]) => svgDoc(
      height,
      top: 480 - height,
      skyAbove(kMorning) +
          land(270, sunX: 316, sunY: 236) +
          rect(0, 386, 390, 64, kRoad) +
          path('M0 424h390', 'none', 'stroke="$kWhite" stroke-width="3" stroke-dasharray="16 16"') +
          olive(36, 384, 1.3, 11) +
          bus(208, 404, 2.35) +
          person(52, 436, 142),
    );

/// أعلى شاشة الرحلة (ارتفاع 330).
String tripScene({required bool offline, double height = 330}) {
  final road = Road([
    [_p(420, 178), _p(290, 150), _p(70, 190), _p(110, 240)],
    [_p(110, 240), _p(150, 292), _p(350, 270), _p(430, 360)],
  ], 9, 46);
  final at = road.at(.42);
  return svgDoc(
      height,
      top: height >= 330 ? 330 - height : (330 - height) * .3,
      skyAbove(offline ? kFoggy : kMorning) +
          land(150, colors: offline ? kFoggy : kMorning, sunX: offline ? null : 318, sunY: 108) +
          road.draw() +
          olive(34, 262, 1.2, 2) +
          olive(350, 238, 1, 7) +
          (offline ? fog(120, 110, .7) : '') +
          bus(at.x + 10, at.y + 8, 1.5));
}

/// باص صغير لقائمة السواقين.
String miniBus({required bool parked}) =>
    '<svg xmlns="http://www.w3.org/2000/svg" width="96" height="50" viewBox="0 0 96 50">${bus(49, 46, .8, parked)}</svg>';
