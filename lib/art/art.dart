// الرسومات منقولة عن لوحة التصميم المعتمدة: تلال، بيوت حجر، زيتون، باص الشغل،
// وأشخاص. كلها رسم متجهي داخل التطبيق، ما في ولا صورة بتنزل من النت.
import 'dart:math';

const kInk = '#1B2340';
const kMust = '#FFC93C';
const kOlive = '#5C7A57';
const kOliveD = '#3D5A45';
const kSage = '#93A77C';
const kRose = '#C98D86';
const kStone = '#F1E2C6';
const kStoneD = '#C9B08A';
const kClay = '#C4472F';
const kWhite = '#FFFFFF';
const kRoad = '#4A4F68';

String _n(num v) => v.toStringAsFixed(1);

String path(String d, String fill, [String extra = '']) => '<path d="$d" fill="$fill" $extra/>';

String rect(num x, num y, num w, num h, String fill, [num rx = 0, String extra = '']) =>
    '<rect x="${_n(x)}" y="${_n(y)}" width="${_n(w)}" height="${_n(h)}" rx="$rx" fill="$fill" $extra/>';

String circle(num x, num y, num r, String fill, [String extra = '']) =>
    '<circle cx="${_n(x)}" cy="${_n(y)}" r="${_n(r)}" fill="$fill" $extra/>';

String grain(num x0, num y0, num w, num h, int n, String color, double op, int seed, [double r = 1.1]) {
  final g = Random(seed);
  final b = StringBuffer();
  for (var i = 0; i < n; i++) {
    b.write(circle(x0 + g.nextDouble() * w, y0 + g.nextDouble() * h, r * (.5 + g.nextDouble() * .6), color,
        'fill-opacity="$op"'));
  }
  return b.toString();
}

typedef Sky = ({String top, String mid, String low});

const Sky kMorning = (top: '#F4B59F', mid: '#F8CBA8', low: '#FBE0BC');
const Sky kSoon = (top: '#F2A58E', mid: '#F9C79A', low: '#FDE2AE');
const Sky kDawn = (top: '#8F9DC9', mid: '#B6B5D5', low: '#EBCBC0');
const Sky kFoggy = (top: '#B9B4CC', mid: '#D2C6CE', low: '#EAD8C8');

String sky(num h, Sky c) =>
    rect(0, 0, 390, h, c.top) +
    path('M0 ${h * .42}C90 ${h * .36} 200 ${h * .5} 390 ${h * .40}V${h}H0z', c.mid) +
    path('M0 ${h * .70}C120 ${h * .62} 260 ${h * .78} 390 ${h * .66}V${h}H0z', c.low);

String sun(num x, num y, [num r = 34]) => circle(x, y, r + 14, kMust, 'fill-opacity="0.28"') + circle(x, y, r, kMust);

String house(num x, num y, num w, num h,
    {bool tank = true, bool solar = false, String wall = kStone, String side = kStoneD}) {
  final b = StringBuffer(path('M${x + w} ${y - h}l${w * .28} ${h * .14}V${y}H${x + w}z', side))
    ..write(rect(x, y - h, w, h, wall))
    ..write(rect(x - 1.5, y - h - 3, w + 3, 4, side));
  final n = max(1, w ~/ 16);
  final step = w / n;
  for (var i = 0; i < n; i++) {
    final cx = x + step * i + step / 2;
    b.write(path('M${cx - 3.5} ${y - h * .38}v-${h * .22}a3.5 3.5 0 017 0v${h * .22}z', kInk, 'fill-opacity="0.82"'));
  }
  if (tank) {
    final tx = x + w * .18;
    b
      ..write(rect(tx, y - h - 15, 11, 12, kInk, 3))
      ..write(rect(tx + 1, y - h - 15, 9, 2.5, kWhite, 1))
      ..write(path('M${tx + 2} ${y - h - 3}v-2M${tx + 9} ${y - h - 3}v-2', 'none', 'stroke="$kInk" stroke-width="1.5"'));
  }
  if (solar) {
    final sx = x + w * .55;
    b
      ..write(path('M$sx ${y - h - 3}l5 -9h14l-5 9z', '#4A5A86'))
      ..write(circle(sx + 17, y - h - 11, 3.2, kWhite));
  }
  return b.toString();
}

String olive(num x, num y, [double k = 1, int seed = 0]) {
  final b = StringBuffer(path(
      'M${x - 2 * k} ${y}c${1 * k} ${-6 * k} ${-3 * k} ${-8 * k} ${-1 * k} ${-15 * k}l${4 * k} ${1 * k}c${-2 * k} ${6 * k} ${4 * k} ${8 * k} ${3 * k} ${14 * k}z',
      '#4B3A33'));
  for (final (dx, dy, r, c) in const [
    (-9, -19, 9, kOliveD),
    (8, -20, 10, kOliveD),
    (0, -27, 11, kOlive),
    (-4, -19, 8, kOlive),
    (5, -28, 6, kSage),
    (-7, -25, 5, kSage),
  ]) {
    b.write(circle(x + dx * k, y + dy * k, r * k, c));
  }
  b.write(grain(x - 14 * k, y - 36 * k, 28 * k, 22 * k, (14 * k).toInt(), kInk, .22, seed, 1 * k));
  return b.toString();
}

String shadow(num x, num y, num w, [num h = 5, double op = .2]) =>
    '<ellipse cx="${_n(x)}" cy="${_n(y)}" rx="${_n(w)}" ry="${_n(h)}" fill="$kInk" fill-opacity="$op"/>';

/// باص الشغل من الجنب، (x,y) منتصف الأرض. ghost = مكان قديم.
String bus(num x, num y, [double k = 1, bool ghost = false]) {
  final body = ghost ? kWhite : kMust;
  final st = ghost ? 'stroke="$kInk" stroke-width="1.6" stroke-dasharray="4 3"' : '';
  final b = StringBuffer(ghost ? '' : shadow(8, 0, 60, 6, .25))
    ..write(path(
        'M-54 -8V-27C-53-34-50-42-44-46Q-41-48-35-48H45Q53-48 54-40V-8Q54-5 50-5H-50Q-54-5-54-8Z', body, st));
  final glass = ghost ? 'none' : kInk;
  b.write(path('M-50 -27L-45 -41Q-44-43-41-43H-35V-25H-50Z', glass, st));
  const riders = {-31: ('#D9A47E', true), -12: ('#B77F5C', false), 7: ('#E2B08C', false), 26: ('#C68E69', true)};
  for (final wx in const [-31, -12, 7, 26]) {
    b.write(rect(wx, -43, 16, 18, glass, 3, st));
    if (!ghost) {
      final (skin, scarf) = riders[wx]!;
      b
        ..write(circle(wx + 8, -35, 3.6, skin))
        ..write(path('M${wx + 2} -25q1-7 6-7t6 7z', scarf ? '#7D8FB8' : kClay));
      if (scarf) b.write(path('M${wx + 4} -34q0-6 5-5.5t4 6v3l-2-6q-4 2-7 2z', '#2A2A3A'));
    }
  }
  b.write(rect(44, -43, 7, 32, glass, 2, st));
  if (!ghost) {
    b
      ..write(rect(-54, -19, 108, 4, kInk))
      ..write(rect(-54, -14, 108, 2, kClay))
      ..write(path('M-54 -20h4v7h-4z', kWhite))
      ..write(rect(51, -22, 3, 8, kClay, 1))
      ..write(path('M-47 -45h84', 'none', 'stroke="$kWhite" stroke-width="1.5" stroke-opacity="0.75"'));
  }
  for (final wx in const [-33, 32]) {
    if (ghost) {
      b.write(circle(wx, -5, 8, kWhite, st));
    } else {
      b
        ..write(circle(wx, -5, 10.5, kWhite, 'fill-opacity="0.35"'))
        ..write(circle(wx, -5, 9, kInk))
        ..write(circle(wx, -5, 3.8, '#B9C1D6'));
    }
  }
  return '<g transform="translate(${_n(x)} ${_n(y)}) scale($k)">$b</g>';
}

/// موظف أو موظفة (بالغين، بدون ملامح)، (x,y) عند القدمين.
String person(num x, num y, num h, {bool woman = false, String? coat}) {
  final k = h / 200;
  final skin = woman ? '#DDA982' : '#C68E69';
  final b = StringBuffer(path('M0 0L78 -16 112 -12 26 4Z', kInk, 'fill-opacity="0.18"'));
  if (!woman) {
    final c = coat ?? '#2F4A78';
    b
      ..write(path('M-17 -88L-20 -2h11l7-60 3 0 10 60h11L14 -90z', '#2A2F45'))
      ..write(path('M-23 0q1-7 14-6v6zM10 0q0-8 12-6 6 1 8 6z', kInk))
      ..write(path('M-23 -150q2-12 17-14h12q16 2 19 16l5 56q-9 4-15 3l-2-34-3 43H-21l1-46-7 36q-8 0-11-4z', c))
      ..write(path('M-6 -164h12l-6 14z', kWhite))
      ..write(path('M-13 -160L12 -96', 'none', 'stroke="#8A5A3B" stroke-width="5"'))
      ..write(rect(5, -101, 24, 20, '#8A5A3B', 5))
      ..write(circle(0, -180, 12.5, skin))
      ..write(path('M-13 -180c-2-12 6-18 14-18s14 5 12 15c-4-7-9-6-15-6-5 0-7 4-9 11z', '#231F2B'))
      ..write(path('M-9 -173q9 10 19 0l-2 8q-7 6-14 0z', '#231F2B', 'fill-opacity="0.85"'))
      ..write(path('M-27 -112l-9-16', 'none', 'stroke="$c" stroke-width="10" stroke-linecap="round"'))
      ..write(path('M-43 -141h13l-2 17h-9z', kWhite))
      ..write(rect(-44, -134, 14, 5, kClay))
      ..write(circle(-36, -124, 5, skin));
  } else {
    final c = coat ?? '#7A3E5C';
    b
      ..write(path('M-10 -40v38h8v-38zM5 -40v38h8v-38z', '#2A2F45'))
      ..write(path('M-13 0q0-7 11-6v6zM4 0q1-7 10-6 6 1 7 6z', kInk))
      ..write(path('M-17 -152q3-12 17-13t18 13l13 112q-30 10-62 0z', c))
      ..write(path('M16 -140L32 -36q-8 4-16 3z', kInk, 'fill-opacity="0.16"'))
      ..write(path('M0 -196c-13 0-18 10-17 21 1 9-3 18-8 26 12 8 34 8 50 2-7-7-9-17-8-28 1-12-5-21-17-21z', '#2E6F6B'))
      ..write(path('M-1 -188c-8 0-11 7-10 14 1 8 5 13 11 13s10-6 10-13c0-8-3-14-11-14z', skin))
      ..write(path('M17 -142q12 26 8 46', 'none', 'stroke="$c" stroke-width="10" stroke-linecap="round"'))
      ..write(circle(25, -94, 4.5, skin))
      ..write(path('M15 -92q10-12 20 0', 'none', 'stroke="$kInk" stroke-width="2.5"'))
      ..write(path('M12 -90h27l3 24H9z', '#3A2C2C'));
  }
  return '<g transform="translate(${_n(x)} ${_n(y)}) scale(${k.toStringAsFixed(3)})">$b</g>';
}

/// طريق متعرج من منحنيات بيزيه، بعرض بيكبر كل ما قرّب.
class Road {
  Road(List<List<Point<double>>> segments, this.w0, this.w1) {
    for (final s in segments) {
      for (var i = points.isEmpty ? 0 : 1; i <= 60; i++) {
        points.add(_bez(s, i / 60));
      }
    }
    lengths.add(0);
    for (var i = 1; i < points.length; i++) {
      lengths.add(lengths.last + points[i - 1].distanceTo(points[i]));
    }
  }

  final double w0;
  final double w1;
  final List<Point<double>> points = [];
  final List<double> lengths = [];

  static Point<double> _bez(List<Point<double>> p, double t) {
    final u = 1 - t;
    double f(double a, double b, double c, double d) =>
        u * u * u * a + 3 * u * u * t * b + 3 * u * t * t * c + t * t * t * d;
    return Point(f(p[0].x, p[1].x, p[2].x, p[3].x), f(p[0].y, p[1].y, p[2].y, p[3].y));
  }

  /// النقطة على بعد نسبة f (0..1) من أول الطريق.
  Point<double> at(double f) {
    final d = f * lengths.last;
    for (var i = 1; i < points.length; i++) {
      if (lengths[i] >= d) return points[i];
    }
    return points.last;
  }

  String edge(double extra) {
    final left = <String>[];
    final right = <String>[];
    final n = points.length;
    for (var i = 0; i < n; i++) {
      final f = lengths[i] / lengths.last;
      final a = points[max(i - 1, 0)];
      final b = points[min(i + 1, n - 1)];
      final dx = b.x - a.x, dy = b.y - a.y;
      final m = sqrt(dx * dx + dy * dy) == 0 ? 1.0 : sqrt(dx * dx + dy * dy);
      final nx = -dy / m, ny = dx / m, w = (w0 + (w1 - w0) * f) / 2 + extra;
      final p = points[i];
      left.add('${_n(p.x + nx * w)} ${_n(p.y + ny * w)}');
      right.add('${_n(p.x - nx * w)} ${_n(p.y - ny * w)}');
    }
    return 'M${[...left, ...right.reversed].join(' L')}Z';
  }

  String draw() {
    final b = StringBuffer(path(edge(3), kStone))..write(path(edge(0), kRoad));
    final total = lengths.last;
    for (var d = 0.0; d < total - 6; d += 18) {
      final f = d / total;
      final a = at(f), c = at(min(1, (d + 7) / total));
      b.write(
          '<path d="M${_n(a.x)} ${_n(a.y)}L${_n(c.x)} ${_n(c.y)}" stroke="$kWhite" stroke-width="${_n(1.2 + 2 * f)}" fill="none" stroke-linecap="round"/>');
    }
    return b.toString();
  }
}

String stopPin(num x, num y, {bool done = false, bool mine = false}) {
  if (mine) {
    return shadow(x + 6, y + 1, 13, 4) +
        path('M$x ${y}v-26', 'none', 'stroke="$kInk" stroke-width="3"') +
        circle(x, y - 33, 12, kClay) +
        circle(x, y - 33, 4.5, kWhite);
  }
  return circle(x, y, 8, kWhite) + circle(x, y, 4.5, done ? kOlive : kInk);
}

String fog(num y, num h, [double op = .78]) {
  final b = StringBuffer();
  for (final (dy, o) in [(0.0, op * .55), (h * .22, op * .8), (h * .5, op), (h * .74, op * .7)]) {
    b.write(path(
        'M-20 ${y + dy + 14}C60 ${y + dy - 8} 120 ${y + dy + 28} 200 ${y + dy + 8}S340 ${y + dy - 10} 410 ${y + dy + 12}V${y + dy + h * .3}C300 ${y + dy + h * .38} 120 ${y + dy + h * .22} -20 ${y + dy + h * .34}Z',
        '#EDEBF2',
        'fill-opacity="${o.toStringAsFixed(2)}"'));
  }
  return b.toString();
}

String hills(num y) {
  final b = StringBuffer(
      path('M0 ${y + 18}C50 ${y - 22} 112 ${y - 30} 170 ${y}S300 ${y - 42} 390 ${y - 8}V1600H0z', kRose))
    ..write(house(30, y + 2, 34, 26))
    ..write(house(66, y + 8, 24, 20, tank: false, solar: true, wall: kStoneD, side: '#AD936C'))
    ..write(house(250, y - 10, 40, 30, solar: true))
    ..write(house(292, y - 2, 26, 22))
    ..write(house(322, y + 4, 30, 18, tank: false, wall: kStoneD, side: '#AD936C'))
    ..write(path('M0 ${y + 52}C80 ${y + 14} 150 ${y + 66} 240 ${y + 36}S350 ${y + 20} 390 ${y + 38}V1600H0z', kSage));
  for (var i = 0; i < 3; i++) {
    b.write(path(
        'M0 ${y + 70 + i * 13}C90 ${y + 40 + i * 14} 160 ${y + 84 + i * 12} 240 ${y + 56 + i * 13}S340 ${y + 44 + i * 13} 390 ${y + 58 + i * 13}',
        'none',
        'stroke="$kStone" stroke-opacity="0.45" stroke-width="1.5"'));
  }
  b
    ..write(path('M0 ${y + 120}C110 ${y + 84} 230 ${y + 140} 390 ${y + 96}V1600H0z', kOlive))
    ..write(grain(0, y + 120, 390, 200, 120, kInk, .14, 5));
  return b.toString();
}

/// سما وشمس وتلال بأفق عند y.
String land(num y, {Sky colors = kMorning, num? sunX = 318, num? sunY}) =>
    sky(y + 60, colors) + (sunX == null ? '' : sun(sunX, sunY ?? y - 28)) + hills(y);

String svgDoc(num h, String body, {num top = 0}) =>
    '<svg xmlns="http://www.w3.org/2000/svg" width="390" height="${_n(h)}" viewBox="0 ${_n(top)} 390 ${_n(h)}">$body</svg>';

/// سما إضافية فوق الرسمة للموبايلات الطويلة.
String skyAbove(Sky c) => rect(0, -900, 390, 901, c.top);
