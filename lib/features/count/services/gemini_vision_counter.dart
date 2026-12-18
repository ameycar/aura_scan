import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Rect;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'object_counter_engine.dart';

typedef _JsonMap = Map<String, dynamic>;

class VisionNetworkException implements Exception {
  const VisionNetworkException(this.message);
  final String message;
  @override
  String toString() => message;
}

class VisionBox {
  const VisionBox({
    required this.ymin,
    required this.xmin,
    required this.ymax,
    required this.xmax,
  });

  final double ymin;
  final double xmin;
  final double ymax;
  final double xmax;

  double get width => math.max(0.0, xmax - xmin);
  double get height => math.max(0.0, ymax - ymin);
  double get area => width * height;
  double get centerX => ((xmin + xmax) * 0.5).clamp(0.01, 0.99).toDouble();
  double get centerY => ((ymin + ymax) * 0.5).clamp(0.01, 0.99).toDouble();
}

class VisionCountResult {
  const VisionCountResult({
    required this.pins,
    required this.detectedLabel,
    required this.confidence,
    required this.notes,
    required this.modelUsed,
    this.boxes = const [],
    this.elapsedMs = 0,
  });

  final List<CountPin> pins;
  final String detectedLabel;
  final String confidence;
  final String notes;
  final String modelUsed;
  final List<VisionBox> boxes;
  final int elapsedMs;
}

class _TileSpec {
  const _TileSpec({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.imageBase64,
    this.localSampleX,
    this.localSampleY,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;
  final String imageBase64;
  final double? localSampleX;
  final double? localSampleY;
}

class _PreparedBundle {
  const _PreparedBundle({
    required this.tiles,
    required this.samplePatchBase64,
  });

  final List<_TileSpec> tiles;
  final String samplePatchBase64;
}

class _PrepareRequest {
  const _PrepareRequest({
    required this.bytes,
    required this.cropLeft,
    required this.cropTop,
    required this.cropRight,
    required this.cropBottom,
    required this.massive,
    this.sampleX,
    this.sampleY,
  });

  final Uint8List bytes;
  final double cropLeft;
  final double cropTop;
  final double cropRight;
  final double cropBottom;
  final bool massive;
  final double? sampleX;
  final double? sampleY;
}

void _drawThinTarget(img.Image work, double nx, double ny) {
  final w = work.width;
  final h = work.height;
  final cx = (nx.clamp(0.0, 1.0).toDouble() * (w - 1)).round();
  final cy = (ny.clamp(0.0, 1.0).toDouble() * (h - 1)).round();
  final rOuter = math.max(9, (math.min(w, h) * 0.022).round());
  final rInner = math.max(6, rOuter - 2);

  void plot(int x, int y, int r, int g, int b) {
    if (x >= 0 && x < w && y >= 0 && y < h) {
      work.setPixelRgb(x, y, r, g, b);
    }
  }

  for (var dy = -rOuter - 1; dy <= rOuter + 1; dy++) {
    for (var dx = -rOuter - 1; dx <= rOuter + 1; dx++) {
      final d = math.sqrt(dx * dx + dy * dy);
      if (d >= rInner && d <= rOuter) {
        plot(cx + dx, cy + dy, 255, 0, 210);
      } else if (d > rOuter && d <= rOuter + 1.0) {
        plot(cx + dx, cy + dy, 255, 255, 255);
      }
    }
  }
}

img.Image _resizeMax(img.Image src, int maxSide) {
  if (src.width <= maxSide && src.height <= maxSide) return src;
  if (src.width >= src.height) {
    return img.copyResize(src, width: maxSide);
  }
  return img.copyResize(src, height: maxSide);
}

_PreparedBundle _prepareBundleIsolate(_PrepareRequest req) {
  final decoded = img.decodeImage(req.bytes);
  if (decoded == null) {
    return _PreparedBundle(
      tiles: [
        _TileSpec(
          left: 0,
          top: 0,
          right: 1,
          bottom: 1,
          imageBase64: base64Encode(req.bytes),
          localSampleX: req.sampleX,
          localSampleY: req.sampleY,
        ),
      ],
      samplePatchBase64: '',
    );
  }

  final full = img.bakeOrientation(decoded);
  final fw = full.width;
  final fh = full.height;

  var samplePatchBase64 = '';
  final sx = req.sampleX;
  final sy = req.sampleY;
  if (sx != null && sy != null) {
    final int patchSide = math.max(48, (math.min(fw, fh) * 0.16).round());
    final int maxPx = math.max(0, fw - patchSide);
    final int maxPy = math.max(0, fh - patchSide);
    final int px = ((sx.clamp(0.0, 1.0).toDouble() * fw) - patchSide * 0.5)
        .round()
        .clamp(0, maxPx)
        .toInt();
    final int py = ((sy.clamp(0.0, 1.0).toDouble() * fh) - patchSide * 0.5)
        .round()
        .clamp(0, maxPy)
        .toInt();
    final int pw = math.min(patchSide, fw - px);
    final int ph = math.min(patchSide, fh - py);
    if (pw > 16 && ph > 16) {
      final patch = _resizeMax(
        img.copyCrop(full, x: px, y: py, width: pw, height: ph),
        160,
      );
      samplePatchBase64 = base64Encode(img.encodeJpg(patch, quality: 72));
    }
  }

  final double cL = req.cropLeft.clamp(0.0, 0.95).toDouble();
  final double cT = req.cropTop.clamp(0.0, 0.95).toDouble();
  final double cR = req.cropRight.clamp(cL + 0.05, 1.0).toDouble();
  final double cB = req.cropBottom.clamp(cT + 0.05, 1.0).toDouble();
  final double cW = cR - cL;
  final double cH = cB - cT;

  final rawZones = req.massive
      ? const [
          [0.00, 0.00, 0.55, 0.55],
          [0.45, 0.00, 1.00, 0.55],
          [0.00, 0.45, 0.55, 1.00],
          [0.45, 0.45, 1.00, 1.00],
        ]
      : const [
          [0.00, 0.00, 1.00, 1.00],
        ];

  final targetSide = req.massive ? 576 : 640;
  final tiles = <_TileSpec>[];

  for (final z in rawZones) {
    final tL = cL + z[0] * cW;
    final tT = cT + z[1] * cH;
    final tR = cL + z[2] * cW;
    final tB = cT + z[3] * cH;

    final int x0 = (tL * fw).round().clamp(0, math.max(0, fw - 2)).toInt();
    final int y0 = (tT * fh).round().clamp(0, math.max(0, fh - 2)).toInt();
    final int x1 = (tR * fw).round().clamp(x0 + 1, fw).toInt();
    final int y1 = (tB * fh).round().clamp(y0 + 1, fh).toInt();

    var tileImg = img.copyCrop(
      full,
      x: x0,
      y: y0,
      width: math.max(1, x1 - x0),
      height: math.max(1, y1 - y0),
    );
    tileImg = _resizeMax(tileImg, targetSide);

    double? localSx;
    double? localSy;
    if (sx != null && sy != null && sx >= tL && sx <= tR && sy >= tT && sy <= tB) {
      localSx = ((sx - tL) / math.max(0.001, tR - tL)).clamp(0.01, 0.99).toDouble();
      localSy = ((sy - tT) / math.max(0.001, tB - tT)).clamp(0.01, 0.99).toDouble();
      _drawThinTarget(tileImg, localSx, localSy);
    }

    tiles.add(
      _TileSpec(
        left: tL,
        top: tT,
        right: tR,
        bottom: tB,
        imageBase64: base64Encode(img.encodeJpg(tileImg, quality: 72)),
        localSampleX: localSx,
        localSampleY: localSy,
      ),
    );
  }

  return _PreparedBundle(
    tiles: tiles,
    samplePatchBase64: samplePatchBase64,
  );
}

String _buildThumbnailBase64Isolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return '';
  final thumb = _resizeMax(img.bakeOrientation(decoded), 260);
  return base64Encode(img.encodeJpg(thumb, quality: 70));
}

class GeminiVisionCounter {
  static Future<String> buildThumbnailBase64(Uint8List bytes) {
    return compute(_buildThumbnailBase64Isolate, bytes);
  }

  static String _extractErrorMessage(String body, int statusCode) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is _JsonMap) {
        final err = decoded['error'];
        if (err is _JsonMap) {
          final msg = (err['message'] as String?)?.trim();
          if (msg != null && msg.isNotEmpty) {
            return 'Error Visión IA ($statusCode): $msg';
          }
        } else if (err is String && err.trim().isNotEmpty) {
          return 'Error Visión IA ($statusCode): ${err.trim()}';
        }
      }
    } catch (_) {}
    return 'Error del servidor de Visión IA ($statusCode).';
  }

  static Future<_JsonMap> _callSingleTile({
    required Uri uri,
    required Map<String, String> headers,
    required _TileSpec tile,
    required String targetDescription,
    required String model,
    required bool massive,
    required String samplePatchBase64,
  }) async {
    final payload = _JsonMap.from({
      'imageBase64': tile.imageBase64,
      'targetDescription': targetDescription.trim(),
      'mode': massive ? 'massive' : 'fast',
      if (model.trim().isNotEmpty) 'preferredModel': model.trim(),
      if (tile.localSampleX != null) 'sampleX': tile.localSampleX,
      if (tile.localSampleY != null) 'sampleY': tile.localSampleY,
      if (samplePatchBase64.isNotEmpty) 'samplePatchBase64': samplePatchBase64,
    });

    try {
      final resp = await http
          .post(uri, headers: headers, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 18));

      if (resp.statusCode != 200) {
        throw Exception(_extractErrorMessage(resp.body, resp.statusCode));
      }

      final decoded = jsonDecode(resp.body) as _JsonMap;
      if (decoded['ok'] != true) {
        throw Exception(
          (decoded['error'] as String?)?.trim() ??
              'El servidor no pudo completar el conteo.',
        );
      }
      return decoded;
    } on http.ClientException {
      throw const VisionNetworkException(
        'Sin conexión a internet o servidor inalcanzable.',
      );
    } on TimeoutException {
      throw const VisionNetworkException(
        'La conexión tardó demasiado. Verifica tu señal o usa modo Offline.',
      );
    }
  }

  static Future<VisionCountResult> countObjects({
    required Uint8List bytes,
    required String cloudUrl,
    String cloudToken = '',
    String model = 'gemini-3.8-flash',
    String targetDescription = '',
    double? sampleX,
    double? sampleY,
    Rect? cropRect,
    bool massive = false,
  }) async {
    final cleanCloudUrl = cloudUrl.trim();
    if (cleanCloudUrl.isEmpty) {
      throw Exception('Configura tu servidor AURA Cloud para usar Visión IA.');
    }

    final sw = Stopwatch()..start();
    final roi = cropRect ?? const Rect.fromLTWH(0, 0, 1, 1);

    final bundle = await compute(
      _prepareBundleIsolate,
      _PrepareRequest(
        bytes: bytes,
        cropLeft: roi.left,
        cropTop: roi.top,
        cropRight: roi.right,
        cropBottom: roi.bottom,
        massive: massive,
        sampleX: sampleX,
        sampleY: sampleY,
      ),
    ).timeout(const Duration(seconds: 8));

    final uri = Uri.parse(cleanCloudUrl);
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (cloudToken.trim().isNotEmpty) 'X-Aura-App-Token': cloudToken.trim(),
    };

    final responses = await Future.wait(
      bundle.tiles.map(
        (tile) => _callSingleTile(
          uri: uri,
          headers: headers,
          tile: tile,
          targetDescription: targetDescription,
          model: model,
          massive: massive,
          samplePatchBase64: bundle.samplePatchBase64,
        ),
      ),
    );

    final rawPins = <CountPin>[];
    var detectedLabel = '';
    var confidence = 'media';
    var engineUsed = 'AURA Cloud';

    for (var i = 0; i < responses.length; i++) {
      final res = responses[i];
      final tile = bundle.tiles[i];

      final lbl = ((res['detectedLabel'] as String?) ?? '').trim();
      if (detectedLabel.isEmpty && lbl.isNotEmpty) detectedLabel = lbl;
      final eng = ((res['engineUsed'] as String?) ?? '').trim();
      if (eng.isNotEmpty) engineUsed = eng;
      final cf = ((res['confidence'] as String?) ?? '').trim();
      if (cf == 'alta') confidence = 'alta';

      final ptsList = (res['pts'] as List<dynamic>?) ?? const [];
      for (final item in ptsList) {
        double? yRaw;
        double? xRaw;
        if (item is List && item.length >= 2) {
          yRaw = (item[0] as num?)?.toDouble();
          xRaw = (item[1] as num?)?.toDouble();
        } else if (item is _JsonMap) {
          yRaw = (item['y'] as num?)?.toDouble();
          xRaw = (item['x'] as num?)?.toDouble();
        }
        if (yRaw == null || xRaw == null) continue;
        final ny = (yRaw > 1.0 ? yRaw / 1000.0 : yRaw).clamp(0.0, 1.0).toDouble();
        final nx = (xRaw > 1.0 ? xRaw / 1000.0 : xRaw).clamp(0.0, 1.0).toDouble();

        final fullX = (tile.left + nx * (tile.right - tile.left)).clamp(0.01, 0.99).toDouble();
        final fullY = (tile.top + ny * (tile.bottom - tile.top)).clamp(0.01, 0.99).toDouble();
        rawPins.add(CountPin(x: fullX, y: fullY, isAuto: true));
      }
    }

    final minDist = (massive ? 0.014 : 0.018) * math.min(roi.width, roi.height);
    final minDistSq = minDist * minDist;
    final deduped = <CountPin>[];

    for (final p in rawPins) {
      var tooClose = false;
      for (final kept in deduped) {
        final dx = p.x - kept.x;
        final dy = p.y - kept.y;
        if (dx * dx + dy * dy < minDistSq) {
          tooClose = true;
          break;
        }
      }
      if (!tooClose) deduped.add(p);
    }

    deduped.sort((a, b) {
      final rowA = (a.y / 0.05).floor();
      final rowB = (b.y / 0.05).floor();
      if (rowA != rowB) return rowA.compareTo(rowB);
      return a.x.compareTo(b.x);
    });

    return VisionCountResult(
      pins: deduped,
      boxes: const [],
      detectedLabel: detectedLabel.isNotEmpty
          ? detectedLabel
          : (targetDescription.trim().isNotEmpty
              ? targetDescription.trim()
              : 'Objetos detectados'),
      confidence: confidence,
      notes: massive
          ? 'Modo Masivo 2×2 (${deduped.length} unidades) · $engineUsed'
          : engineUsed,
      modelUsed: massive ? 'Masivo · $engineUsed' : engineUsed,
      elapsedMs: sw.elapsedMilliseconds,
    );
  }
}
