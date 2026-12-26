import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/retry.dart';

import '../theme.dart';

/// على النت الضعيف: بنعيد طلب المربع إذا انقطع، مش بس إذا السيرفر قال «مشغول».
/// المربعات اللي تحمّلت بتنحفظ على الموبايل (flutter_map بعملها لحاله).
http.Client tileClient() => RetryClient(
      IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 30)),
      retries: 4,
      when: (r) => r.statusCode >= 500 || r.statusCode == 429 || r.statusCode == 408,
      whenError: (e, _) =>
          e is! http.RequestAbortedException && (e is http.ClientException || e is SocketException || e is TimeoutException),
      delay: (n) => Duration(seconds: 1 << n),
    );

/// خريطة الشوارع، مجانية وبدون مفتاح.
const kStreetTiles = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

/// صور الأقمار من Esri. بدها مفتاح من حساب مجاني بيعمله صاحب التطبيق.
const kSatelliteTiles =
    'https://ibasemaps-api.arcgis.com/arcgis/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}?token={key}';

/// مربع لسا عم يتحمّل: دايرة صغيرة بدل الفراغ.
Widget loadingTile(BuildContext context, Widget tile, TileImage image) => image.loadFinishedAt == null
    ? Stack(fit: StackFit.expand, children: [
        const Center(
          child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: C.muted)),
        ),
        tile,
      ])
    : tile;
