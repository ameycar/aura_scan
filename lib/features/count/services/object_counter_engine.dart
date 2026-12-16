import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

class CountPin {
  const CountPin({
    required this.x,
    required this.y,
    this.isAuto = true,
  });

  /// Coordenadas normalizadas (0.0 .. 1.0) sobre la imagen original.
  final double x;
  final double y;
  final bool isAuto;
}

class _AutoCountTask {
  const _AutoCountTask({
    required this.bytes,
    required this.sensitivity,
    required this.maxPins,
  });

  final Uint8List bytes;
  final double sensitivity;
  final int maxPins;
}

class _SampleCountTask {
  const _SampleCountTask({
    required this.bytes,
    required this.sampleX,
    required this.sampleY,
    required this.sensitivity,
    required this.maxPins,
  });

  final Uint8List bytes;
  final double sampleX;
  final double sampleY;
  final double sensitivity;
  final int maxPins;
}

class _RawBlob {
  _RawBlob({
    required this.pixels,
    required this.minX,
    required this.maxX,
    required this.minY,
    required this.maxY,
    required this.sumX,
    required this.sumY,
  });

  final List<int> pixels;
  final int minX;
  final int maxX;
  final int minY;
  final int maxY;
  final double sumX;
  final double sumY;

  int get area => pixels.length;
  double get cx => sumX / pixels.length;
  double get cy => sumY / pixels.length;
}

(Uint8List, int, int)? _decodeDownscaledRgb(Uint8List bytes, int maxSide) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null || decoded.width < 24 || decoded.height < 24) {
    return null;
  }

  img.Image work = decoded;
  if (work.width > maxSide || work.height > maxSide) {
    if (work.width >= work.height) {
      work = img.copyResize(work, width: maxSide);
    } else {
      work = img.copyResize(work, height: maxSide);
    }
  }

  final w = work.width;
  final h = work.height;
  final scale = work.maxChannelValue > 0 ? 255.0 / work.maxChannelValue : 1.0;
  final rgb = Uint8List(w * h * 3);
  var pos = 0;

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = work.getPixel(x, y);
      rgb[pos++] = (p.r * scale).round().clamp(0, 255);
      rgb[pos++] = (p.g * scale).round().clamp(0, 255);
      rgb[pos++] = (p.b * scale).round().clamp(0, 255);
    }
  }
  return (rgb, w, h);
}

Uint8List _boxBlurRgbSeparable(Uint8List src, int w, int h, int radius) {
  final temp = Uint8List(w * h * 3);
  final dst = Uint8List(w * h * 3);

  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final x0 = math.max(0, x - radius);
      final x1 = math.min(w - 1, x + radius);
      var sr = 0;
      var sg = 0;
      var sb = 0;
      for (var k = x0; k <= x1; k++) {
        final idx = (row + k) * 3;
        sr += src[idx];
        sg += src[idx + 1];
        sb += src[idx + 2];
      }
      final cnt = x1 - x0 + 1;
      final outIdx = (row + x) * 3;
      temp[outIdx] = sr ~/ cnt;
      temp[outIdx + 1] = sg ~/ cnt;
      temp[outIdx + 2] = sb ~/ cnt;
    }
  }

  for (var y = 0; y < h; y++) {
    final y0 = math.max(0, y - radius);
    final y1 = math.min(h - 1, y + radius);
    final cnt = y1 - y0 + 1;
    for (var x = 0; x < w; x++) {
      var sr = 0;
      var sg = 0;
      var sb = 0;
      for (var k = y0; k <= y1; k++) {
        final idx = (k * w + x) * 3;
        sr += temp[idx];
        sg += temp[idx + 1];
        sb += temp[idx + 2];
      }
      final outIdx = (y * w + x) * 3;
      dst[outIdx] = sr ~/ cnt;
      dst[outIdx + 1] = sg ~/ cnt;
      dst[outIdx + 2] = sb ~/ cnt;
    }
  }

  return dst;
}

double _otsuFromBytes(Uint8List data) {
  final hist = Int32List(256);
  for (var i = 0; i < data.length; i++) {
    hist[data[i]]++;
  }
  final total = data.length.toDouble();
  var sumAll = 0.0;
  for (var i = 0; i < 256; i++) {
    sumAll += i * hist[i];
  }

  var sumB = 0.0;
  var wB = 0.0;
  var maxVar = -1.0;
  var bestT = 40;

  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0.0) continue;
    final wF = total - wB;
    if (wF == 0.0) break;
    sumB += t * hist[t];
    final mB = sumB / wB;
    final mF = (sumAll - sumB) / wF;
    final diff = mB - mF;
    final variance = wB * wF * diff * diff;
    if (variance > maxVar) {
      maxVar = variance;
      bestT = t;
    }
  }
  return bestT.toDouble();
}

Uint8List _erodeMask(Uint8List src, int w, int h) {
  final dst = Uint8List(w * h);
  for (var y = 1; y < h - 1; y++) {
    final row = y * w;
    for (var x = 1; x < w - 1; x++) {
      final p = row + x;
      if (src[p] != 0 &&
          src[p - 1] != 0 &&
          src[p + 1] != 0 &&
          src[p - w] != 0 &&
          src[p + w] != 0) {
        dst[p] = 1;
      }
    }
  }
  return dst;
}

Uint8List _dilateMask(Uint8List src, int w, int h) {
  final dst = Uint8List(w * h);
  for (var y = 1; y < h - 1; y++) {
    final row = y * w;
    for (var x = 1; x < w - 1; x++) {
      final p = row + x;
      if (src[p] != 0 ||
          src[p - 1] != 0 ||
          src[p + 1] != 0 ||
          src[p - w] != 0 ||
          src[p + w] != 0) {
        dst[p] = 1;
      }
    }
  }
  return dst;
}

List<_RawBlob> _extractBlobs(Uint8List mask, int w, int h) {
  final visited = Uint8List(w * h);
  final queue = Int32List(w * h);
  final blobs = <_RawBlob>[];

  for (var i = 0; i < mask.length; i++) {
    if (mask[i] == 0 || visited[i] != 0) continue;

    var head = 0;
    var tail = 0;
    queue[tail++] = i;
    visited[i] = 1;

    final pixels = <int>[];
    var minX = w;
    var maxX = 0;
    var minY = h;
    var maxY = 0;
    var sumX = 0.0;
    var sumY = 0.0;

    while (head < tail) {
      final p = queue[head++];
      pixels.add(p);
      final px = p % w;
      final py = p ~/ w;
      if (px < minX) minX = px;
      if (px > maxX) maxX = px;
      if (py < minY) minY = py;
      if (py > maxY) maxY = py;
      sumX += px;
      sumY += py;

      if (px > 0) {
        final n = p - 1;
        if (mask[n] != 0 && visited[n] == 0) {
          visited[n] = 1;
          queue[tail++] = n;
        }
      }
      if (px + 1 < w) {
        final n = p + 1;
        if (mask[n] != 0 && visited[n] == 0) {
          visited[n] = 1;
          queue[tail++] = n;
        }
      }
      if (py > 0) {
        final n = p - w;
        if (mask[n] != 0 && visited[n] == 0) {
          visited[n] = 1;
          queue[tail++] = n;
        }
      }
      if (py + 1 < h) {
        final n = p + w;
        if (mask[n] != 0 && visited[n] == 0) {
          visited[n] = 1;
          queue[tail++] = n;
        }
      }
    }

    blobs.add(
      _RawBlob(
        pixels: pixels,
        minX: minX,
        maxX: maxX,
        minY: minY,
        maxY: maxY,
        sumX: sumX,
        sumY: sumY,
      ),
    );
  }

  return blobs;
}

/// Separa objetos que se tocan dentro de un mismo blob usando picos locales
/// de transformada de distancia Chamfer en 2 pasadas.
List<(double, double)> _splitTouchingBlob(
  _RawBlob blob,
  int fullW,
  double minSeparationPx,
) {
  final bw = blob.maxX - blob.minX + 3;
  final bh = blob.maxY - blob.minY + 3;
  final dist = Int32List(bw * bh);

  for (final p in blob.pixels) {
    final lx = (p % fullW) - blob.minX + 1;
    final ly = (p ~/ fullW) - blob.minY + 1;
    dist[ly * bw + lx] = 9999;
  }

  // Pasada adelante
  for (var y = 1; y < bh - 1; y++) {
    final row = y * bw;
    for (var x = 1; x < bw - 1; x++) {
      final idx = row + x;
      if (dist[idx] == 0) continue;
      var best = dist[idx];
      final up = dist[idx - bw] + 2;
      final left = dist[idx - 1] + 2;
      final ul = dist[idx - bw - 1] + 3;
      final ur = dist[idx - bw + 1] + 3;
      if (up < best) best = up;
      if (left < best) best = left;
      if (ul < best) best = ul;
      if (ur < best) best = ur;
      dist[idx] = best;
    }
  }

  // Pasada atrás
  for (var y = bh - 2; y >= 1; y--) {
    final row = y * bw;
    for (var x = bw - 2; x >= 1; x--) {
      final idx = row + x;
      if (dist[idx] == 0) continue;
      var best = dist[idx];
      final down = dist[idx + bw] + 2;
      final right = dist[idx + 1] + 2;
      final dl = dist[idx + bw - 1] + 3;
      final dr = dist[idx + bw + 1] + 3;
      if (down < best) best = down;
      if (right < best) best = right;
      if (dl < best) best = dl;
      if (dr < best) best = dr;
      dist[idx] = best;
    }
  }

  // Recoger máximos locales
  final peaks = <(int, int, int)>[];
  for (var y = 1; y < bh - 1; y++) {
    final row = y * bw;
    for (var x = 1; x < bw - 1; x++) {
      final idx = row + x;
      final v = dist[idx];
      if (v < 4) continue;
      var isPeak = true;
      for (var dy = -1; dy <= 1 && isPeak; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          if (dist[(y + dy) * bw + (x + dx)] > v) {
            isPeak = false;
            break;
          }
        }
      }
      if (isPeak) {
        peaks.add((x, y, v));
      }
    }
  }

  if (peaks.isEmpty) {
    return [(blob.cx, blob.cy)];
  }

  peaks.sort((a, b) => b.$3.compareTo(a.$3));
  final minDistSq = minSeparationPx * minSeparationPx;
  final chosen = <(double, double)>[];

  for (final pk in peaks) {
    final gx = (pk.$1 + blob.minX - 1).toDouble();
    final gy = (pk.$2 + blob.minY - 1).toDouble();
    var tooClose = false;
    for (final c in chosen) {
      final dx = c.$1 - gx;
      final dy = c.$2 - gy;
      if (dx * dx + dy * dy < minDistSq) {
        tooClose = true;
        break;
      }
    }
    if (!tooClose) {
      chosen.add((gx, gy));
      if (chosen.length >= 24) break;
    }
  }

  return chosen.isEmpty ? [(blob.cx, blob.cy)] : chosen;
}

List<CountPin> _finalizePins(
  List<(double, double)> rawPoints,
  int w,
  int h,
  int maxPins,
) {
  final minNormDistSq = 0.024 * 0.024;
  final filtered = <(double, double)>[];

  for (final pt in rawPoints) {
    final nx = (pt.$1 / (w - 1)).clamp(0.015, 0.985);
    final ny = (pt.$2 / (h - 1)).clamp(0.015, 0.985);
    var dup = false;
    for (final existing in filtered) {
      final dx = existing.$1 - nx;
      final dy = existing.$2 - ny;
      if (dx * dx + dy * dy < minNormDistSq) {
        dup = true;
        break;
      }
    }
    if (!dup) {
      filtered.add((nx, ny));
      if (filtered.length >= maxPins) break;
    }
  }

  // Orden natural de lectura (por filas de arriba a abajo, izquierda a derecha)
  filtered.sort((a, b) {
    final rowA = (a.$2 / 0.08).floor();
    final rowB = (b.$2 / 0.08).floor();
    if (rowA != rowB) return rowA.compareTo(rowB);
    return a.$1.compareTo(b.$1);
  });

  return filtered
      .map((p) => CountPin(x: p.$1, y: p.$2, isAuto: true))
      .toList();
}

List<CountPin> _autoCountIsolate(_AutoCountTask task) {
  final decoded = _decodeDownscaledRgb(task.bytes, 260);
  if (decoded == null) return const [];
  final rgb = decoded.$1;
  final w = decoded.$2;
  final h = decoded.$3;
  final totalPx = w * h;

  // 1. Color dominante del fondo tomado del marco exterior (mediana robusta)
  final borderR = <int>[];
  final borderG = <int>[];
  final borderB = <int>[];
  final bandX = math.max(3, (w * 0.05).floor());
  final bandY = math.max(3, (h * 0.05).floor());

  for (var y = 0; y < h; y += 2) {
    for (var x = 0; x < w; x += 2) {
      if (x < bandX || x >= w - bandX || y < bandY || y >= h - bandY) {
        final idx = (y * w + x) * 3;
        borderR.add(rgb[idx]);
        borderG.add(rgb[idx + 1]);
        borderB.add(rgb[idx + 2]);
      }
    }
  }
  borderR.sort();
  borderG.sort();
  borderB.sort();
  final bgR = borderR.isNotEmpty ? borderR[borderR.length ~/ 2] : 128;
  final bgG = borderG.isNotEmpty ? borderG[borderG.length ~/ 2] : 128;
  final bgB = borderB.isNotEmpty ? borderB[borderB.length ~/ 2] : 128;

  // 2. Contraste local contra fondo suavizado para compensar sombras
  final blurred = _boxBlurRgbSeparable(rgb, w, h, 11);
  final score = Uint8List(totalPx);

  for (var i = 0; i < totalPx; i++) {
    final idx = i * 3;
    final r = rgb[idx];
    final g = rgb[idx + 1];
    final b = rgb[idx + 2];

    final gDist = ((r - bgR).abs() + (g - bgG).abs() + (b - bgB).abs()) / 3.0;
    final lDist = ((r - blurred[idx]).abs() +
            (g - blurred[idx + 1]).abs() +
            (b - blurred[idx + 2]).abs()) /
        3.0;
    score[i] = (gDist * 0.65 + lDist * 0.85).round().clamp(0, 255);
  }

  final otsu = _otsuFromBytes(score);
  final sens = task.sensitivity.clamp(0.0, 1.0);
  final thresh = (otsu * (1.35 - sens * 0.72)).clamp(14.0, 145.0);

  var mask = Uint8List(totalPx);
  var fgCount = 0;
  for (var i = 0; i < totalPx; i++) {
    if (score[i] >= thresh) {
      mask[i] = 1;
      fgCount++;
    }
  }

  if (fgCount > totalPx * 0.76) {
    for (var i = 0; i < totalPx; i++) {
      mask[i] = mask[i] == 0 ? 1 : 0;
    }
  }

  // Apertura morfológica para eliminar ruido de 1 px
  mask = _dilateMask(_erodeMask(mask, w, h), w, h);

  final allBlobs = _extractBlobs(mask, w, h);
  final minArea = math.max(14, (totalPx * 0.0007).round());
  final maxArea = (totalPx * 0.24).round();
  final valid =
      allBlobs.where((b) => b.area >= minArea && b.area <= maxArea).toList();
  if (valid.isEmpty) return const [];

  final areas = valid.map((b) => b.area).toList()..sort();
  final medianArea = areas[areas.length ~/ 2].toDouble();
  final splitMinSep = math.max(7.0, math.sqrt(medianArea) * 0.78);

  final points = <(double, double)>[];
  for (final blob in valid) {
    if (blob.area > medianArea * 2.25 && blob.area >= minArea * 3) {
      points.addAll(_splitTouchingBlob(blob, w, splitMinSep));
    } else {
      points.add((blob.cx, blob.cy));
    }
  }

  return _finalizePins(points, w, h, task.maxPins);
}

List<CountPin> _sampleCountIsolate(_SampleCountTask task) {
  final decoded = _decodeDownscaledRgb(task.bytes, 260);
  if (decoded == null) return const [];
  final rgb = decoded.$1;
  final w = decoded.$2;
  final h = decoded.$3;
  final totalPx = w * h;

  final sx = (task.sampleX.clamp(0.0, 1.0) * (w - 1)).round();
  final sy = (task.sampleY.clamp(0.0, 1.0) * (h - 1)).round();

  // Muestreo de color y cromaticidad alrededor del objeto tocado
  const sampleR = 4;
  var sumR = 0.0;
  var sumG = 0.0;
  var sumB = 0.0;
  var count = 0;

  for (var dy = -sampleR; dy <= sampleR; dy++) {
    final ny = (sy + dy).clamp(0, h - 1);
    for (var dx = -sampleR; dx <= sampleR; dx++) {
      if (dx * dx + dy * dy > sampleR * sampleR) continue;
      final nx = (sx + dx).clamp(0, w - 1);
      final idx = (ny * w + nx) * 3;
      sumR += rgb[idx];
      sumG += rgb[idx + 1];
      sumB += rgb[idx + 2];
      count++;
    }
  }
  if (count == 0) return const [];

  final refR = sumR / count;
  final refG = sumG / count;
  final refB = sumB / count;
  final refSum = math.max(1.0, refR + refG + refB);
  final refCr = refR / refSum;
  final refCg = refG / refSum;
  final refCb = refB / refSum;

  var spreadSum = 0.0;
  for (var dy = -sampleR; dy <= sampleR; dy++) {
    final ny = (sy + dy).clamp(0, h - 1);
    for (var dx = -sampleR; dx <= sampleR; dx++) {
      if (dx * dx + dy * dy > sampleR * sampleR) continue;
      final nx = (sx + dx).clamp(0, w - 1);
      final idx = (ny * w + nx) * 3;
      spreadSum += ((rgb[idx] - refR).abs() +
              (rgb[idx + 1] - refG).abs() +
              (rgb[idx + 2] - refB).abs()) /
          3.0;
    }
  }
  final refSpread = spreadSum / count;

  final sens = task.sensitivity.clamp(0.0, 1.0);
  final tol = (14.0 + refSpread * 0.85 + sens * 38.0).clamp(14.0, 74.0);

  var mask = Uint8List(totalPx);
  for (var i = 0; i < totalPx; i++) {
    final idx = i * 3;
    final r = rgb[idx].toDouble();
    final g = rgb[idx + 1].toDouble();
    final b = rgb[idx + 2].toDouble();

    final dRgb = ((r - refR).abs() + (g - refG).abs() + (b - refB).abs()) / 3.0;
    final s = math.max(1.0, r + g + b);
    final dChr =
        ((r / s - refCr).abs() + (g / s - refCg).abs() + (b / s - refCb).abs()) *
            180.0;
    final dist = dRgb * 0.68 + dChr * 0.32;
    if (dist <= tol) {
      mask[i] = 1;
    }
  }

  mask = _dilateMask(_erodeMask(mask, w, h), w, h);
  final allBlobs = _extractBlobs(mask, w, h);
  if (allBlobs.isEmpty) {
    return [CountPin(x: task.sampleX, y: task.sampleY, isAuto: true)];
  }

  // Ubicar el blob que contiene o está más cerca de la muestra tocada
  final sampleIdx = sy * w + sx;
  _RawBlob? sampleBlob;
  var bestDistSq = double.infinity;

  for (final blob in allBlobs) {
    if (blob.pixels.contains(sampleIdx)) {
      sampleBlob = blob;
      break;
    }
    final dx = blob.cx - sx;
    final dy = blob.cy - sy;
    final dSq = dx * dx + dy * dy;
    if (dSq < bestDistSq) {
      bestDistSq = dSq;
      sampleBlob = blob;
    }
  }

  final refArea = math.max(16.0, (sampleBlob?.area ?? 36).toDouble());
  final minArea = math.max(10, (refArea * 0.25).round());
  final maxArea = math.min((totalPx * 0.20).round(), (refArea * 6.5).round());
  final splitMinSep = math.max(6.5, math.sqrt(refArea) * 0.72);

  final points = <(double, double)>[];
  for (final blob in allBlobs) {
    if (blob.area < minArea || blob.area > maxArea) continue;
    if (blob.area > refArea * 1.95 && blob.area >= minArea * 3) {
      points.addAll(_splitTouchingBlob(blob, w, splitMinSep));
    } else {
      points.add((blob.cx, blob.cy));
    }
  }

  if (points.isEmpty) {
    points.add((sx.toDouble(), sy.toDouble()));
  }

  return _finalizePins(points, w, h, task.maxPins);
}

class ObjectCounterEngine {
  static Future<List<CountPin>> autoDetect({
    required Uint8List bytes,
    double sensitivity = 0.55,
    int maxPins = 150,
  }) {
    return compute(
      _autoCountIsolate,
      _AutoCountTask(
        bytes: bytes,
        sensitivity: sensitivity,
        maxPins: maxPins,
      ),
    );
  }

  static Future<List<CountPin>> detectSimilarToSample({
    required Uint8List bytes,
    required double sampleX,
    required double sampleY,
    double sensitivity = 0.52,
    int maxPins = 150,
  }) {
    return compute(
      _sampleCountIsolate,
      _SampleCountTask(
        bytes: bytes,
        sampleX: sampleX,
        sampleY: sampleY,
        sensitivity: sensitivity,
        maxPins: maxPins,
      ),
    );
  }
}
