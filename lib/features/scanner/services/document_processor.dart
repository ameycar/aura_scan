import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

enum ScanFilter {
  magicColor,
  noShadows,
  grayscalePro,
  blackAndWhite,
  original,
}

extension ScanFilterLabel on ScanFilter {
  String get label => switch (this) {
        ScanFilter.magicColor => 'Magia Color',
        ScanFilter.noShadows => 'Sin Sombras',
        ScanFilter.grayscalePro => 'Grises Pro',
        ScanFilter.blackAndWhite => 'B/N Nítido',
        ScanFilter.original => 'Original',
      };
}

enum CompressionPreset {
  standard,
  under2Mb,
  under1Mb,
}

extension CompressionPresetInfo on CompressionPreset {
  String get label => switch (this) {
        CompressionPreset.standard => 'Estándar',
        CompressionPreset.under2Mb => '< 2 MB',
        CompressionPreset.under1Mb => '< 1 MB',
      };

  int? get maxBytes => switch (this) {
        CompressionPreset.standard => null,
        CompressionPreset.under2Mb => 2 * 1024 * 1024,
        CompressionPreset.under1Mb => 1 * 1024 * 1024,
      };
}

enum ExportFormat {
  pdf,
  idCardSinglePagePdf,
  jpg,
  png,
}

extension ExportFormatInfo on ExportFormat {
  String get label => switch (this) {
        ExportFormat.pdf => 'PDF',
        ExportFormat.idCardSinglePagePdf => 'DNI 1 hoja',
        ExportFormat.jpg => 'JPG',
        ExportFormat.png => 'PNG',
      };

  String get fileFormat => switch (this) {
        ExportFormat.jpg => 'JPG',
        ExportFormat.png => 'PNG',
        _ => 'PDF',
      };
}

class StraightenResult {
  const StraightenResult({
    required this.bytes,
    required this.didPerspectiveWarp,
    required this.correctedSkewDeg,
  });

  final Uint8List bytes;
  final bool didPerspectiveWarp;
  final double correctedSkewDeg;
}

class _ImageEditTask {
  const _ImageEditTask({
    required this.bytes,
    required this.filterIndex,
    required this.quarterTurns,
    required this.quality,
    required this.maxDimension,
  });

  final Uint8List bytes;
  final int filterIndex;
  final int quarterTurns;
  final int quality;
  final int maxDimension;
}

class _StraightenTrimTask {
  const _StraightenTrimTask({
    required this.bytes,
    required this.skewAngleDeg,
    required this.maxDimension,
  });

  final Uint8List bytes;
  final double skewAngleDeg;
  final int maxDimension;
}

class _CropPerspectiveTask {
  const _CropPerspectiveTask({
    required this.bytes,
    required this.corners,
    required this.maxDimension,
  });

  final Uint8List bytes;
  final List<double> corners;
  final int maxDimension;
}

class _EncodePngTask {
  const _EncodePngTask({
    required this.bytes,
    required this.maxDimension,
  });

  final Uint8List bytes;
  final int maxDimension;
}

class _Pt {
  const _Pt(this.x, this.y);
  final double x;
  final double y;
}

double _applyLevels(
  double value,
  double blackPoint,
  double whitePoint,
  double gamma,
) {
  final range = whitePoint - blackPoint;
  if (range <= 0) return value.clamp(0.0, 255.0);
  final norm = ((value - blackPoint) / range).clamp(0.0, 1.0);
  if (norm <= 0.0) return 0.0;
  if (norm >= 1.0) return 255.0;
  return (math.pow(norm, gamma).toDouble() * 255.0).clamp(0.0, 255.0);
}

Float32List _dilateScalarSeparable(
  Float32List src,
  int w,
  int h,
  int radius,
) {
  final temp = Float32List(w * h);
  final dst = Float32List(w * h);

  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var maxV = 0.0;
      final xStart = math.max(0, x - radius);
      final xEnd = math.min(w - 1, x + radius);
      for (var k = xStart; k <= xEnd; k++) {
        final v = src[row + k];
        if (v > maxV) maxV = v;
      }
      temp[row + x] = maxV;
    }
  }

  for (var y = 0; y < h; y++) {
    final yStart = math.max(0, y - radius);
    final yEnd = math.min(h - 1, y + radius);
    for (var x = 0; x < w; x++) {
      var maxV = 0.0;
      for (var k = yStart; k <= yEnd; k++) {
        final v = temp[k * w + x];
        if (v > maxV) maxV = v;
      }
      dst[y * w + x] = maxV;
    }
  }

  return dst;
}

Float32List _boxBlurScalarSeparable(
  Float32List src,
  int w,
  int h,
  int radius,
) {
  final temp = Float32List(w * h);
  final dst = Float32List(w * h);

  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final xStart = math.max(0, x - radius);
      final xEnd = math.min(w - 1, x + radius);
      var sum = 0.0;
      for (var k = xStart; k <= xEnd; k++) {
        sum += src[row + k];
      }
      temp[row + x] = sum / (xEnd - xStart + 1);
    }
  }

  for (var y = 0; y < h; y++) {
    final yStart = math.max(0, y - radius);
    final yEnd = math.min(h - 1, y + radius);
    final count = (yEnd - yStart + 1).toDouble();
    for (var x = 0; x < w; x++) {
      var sum = 0.0;
      for (var k = yStart; k <= yEnd; k++) {
        sum += temp[k * w + x];
      }
      dst[y * w + x] = sum / count;
    }
  }

  return dst;
}

(int, int, int, double) _estimatePaperBackground(
  Uint8List rgb,
  int w,
  int h,
) {
  final x0 = (w * 0.22).floor();
  final x1 = (w * 0.78).ceil();
  final y0 = (h * 0.22).floor();
  final y1 = (h * 0.78).ceil();

  final lums = <double>[];
  var sumR = 0.0;
  var sumG = 0.0;
  var sumB = 0.0;
  var brightCount = 0;

  for (var y = y0; y < y1; y += 4) {
    final row = y * w;
    for (var x = x0; x < x1; x += 4) {
      final idx = (row + x) * 3;
      final r = rgb[idx];
      final g = rgb[idx + 1];
      final b = rgb[idx + 2];
      final maxC = math.max(r, math.max(g, b));
      final minC = math.min(r, math.min(g, b));
      final lum = 0.299 * r + 0.587 * g + 0.114 * b;

      if ((maxC - minC) <= 38) {
        lums.add(lum);
        if (maxC >= 120) {
          sumR += r;
          sumG += g;
          sumB += b;
          brightCount++;
        }
      }
    }
  }

  double paperLum = 160.0;
  if (lums.isNotEmpty) {
    lums.sort();
    paperLum = lums[((lums.length - 1) * 0.80).round()];
  }

  if (brightCount > 25) {
    final r = (sumR / brightCount).round().clamp(160, 252);
    final g = (sumG / brightCount).round().clamp(160, 252);
    final b = (sumB / brightCount).round().clamp(160, 252);
    return (r, g, b, paperLum);
  }
  return (242, 242, 242, paperLum);
}

double _computeOtsuThreshold(Uint8List lum) {
  final hist = Int32List(256);
  for (var i = 0; i < lum.length; i++) {
    hist[lum[i]]++;
  }

  final total = lum.length.toDouble();
  var sumAll = 0.0;
  for (var i = 0; i < 256; i++) {
    sumAll += i * hist[i];
  }

  var sumB = 0.0;
  var wB = 0.0;
  var maxVar = -1.0;
  var bestT = 128;

  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0.0) continue;
    final wF = total - wB;
    if (wF == 0.0) break;

    sumB += t * hist[t];
    final mB = sumB / wB;
    final mF = (sumAll - sumB) / wF;
    final diff = mB - mF;
    final betweenVar = wB * wF * diff * diff;
    if (betweenVar > maxVar) {
      maxVar = betweenVar;
      bestT = t;
    }
  }
  return bestT.toDouble();
}

Uint8List _erodeBinary(Uint8List src, int w, int h, int radius) {
  final temp = Uint8List(w * h);
  final dst = Uint8List(w * h);

  // Replicamos borde para no encoger lados de la hoja pegados al marco
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var val = 1;
      for (var k = -radius; k <= radius; k++) {
        final nx = (x + k).clamp(0, w - 1);
        if (src[row + nx] == 0) {
          val = 0;
          break;
        }
      }
      temp[row + x] = val;
    }
  }

  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var val = 1;
      for (var k = -radius; k <= radius; k++) {
        final ny = (y + k).clamp(0, h - 1);
        if (temp[ny * w + x] == 0) {
          val = 0;
          break;
        }
      }
      dst[row + x] = val;
    }
  }
  return dst;
}

Uint8List _dilateBinary(Uint8List src, int w, int h, int radius) {
  final temp = Uint8List(w * h);
  final dst = Uint8List(w * h);

  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var val = 0;
      for (var k = -radius; k <= radius; k++) {
        final nx = (x + k).clamp(0, w - 1);
        if (src[row + nx] != 0) {
          val = 1;
          break;
        }
      }
      temp[row + x] = val;
    }
  }

  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var val = 0;
      for (var k = -radius; k <= radius; k++) {
        final ny = (y + k).clamp(0, h - 1);
        if (temp[ny * w + x] != 0) {
          val = 1;
          break;
        }
      }
      dst[row + x] = val;
    }
  }
  return dst;
}

double _cross(_Pt o, _Pt a, _Pt b) {
  return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
}

List<_Pt> _computeConvexHull(List<_Pt> pts) {
  if (pts.length <= 3) return pts;
  final sorted = List<_Pt>.from(pts)
    ..sort((a, b) {
      final c = a.x.compareTo(b.x);
      return c != 0 ? c : a.y.compareTo(b.y);
    });

  final lower = <_Pt>[];
  for (final p in sorted) {
    while (lower.length >= 2 &&
        _cross(lower[lower.length - 2], lower.last, p) <= 0) {
      lower.removeLast();
    }
    lower.add(p);
  }

  final upper = <_Pt>[];
  for (var i = sorted.length - 1; i >= 0; i--) {
    final p = sorted[i];
    while (upper.length >= 2 &&
        _cross(upper[upper.length - 2], upper.last, p) <= 0) {
      upper.removeLast();
    }
    upper.add(p);
  }

  lower.removeLast();
  upper.removeLast();
  return <_Pt>[...lower, ...upper];
}

double _quadArea(_Pt a, _Pt b, _Pt c, _Pt d) {
  return 0.5 *
      ((a.x * b.y - a.y * b.x) +
              (b.x * c.y - b.y * c.x) +
              (c.x * d.y - c.y * d.x) +
              (d.x * a.y - d.y * a.x))
          .abs();
}

List<_Pt> _findBestQuadFromHull(List<_Pt> hull) {
  final n = hull.length;
  if (n <= 4) return hull;

  var idx = <int>[
    0,
    (n * 0.25).floor().clamp(1, n - 3),
    (n * 0.50).floor().clamp(2, n - 2),
    (n * 0.75).floor().clamp(3, n - 1),
  ];

  // Semilla inicial usando los 4 extremos diagonales
  var tlI = 0;
  var trI = 0;
  var brI = 0;
  var blI = 0;
  var minSum = double.infinity;
  var maxSum = -double.infinity;
  var maxDiff = -double.infinity;
  var minDiff = double.infinity;

  for (var i = 0; i < n; i++) {
    final p = hull[i];
    final s = p.x + p.y;
    final d = p.x - p.y;
    if (s < minSum) {
      minSum = s;
      tlI = i;
    }
    if (s > maxSum) {
      maxSum = s;
      brI = i;
    }
    if (d > maxDiff) {
      maxDiff = d;
      trI = i;
    }
    if (d < minDiff) {
      minDiff = d;
      blI = i;
    }
  }

  final unique = <int>{tlI, trI, brI, blI}.toList()..sort();
  if (unique.length == 4) {
    idx = unique;
  }

  // Optimización iterativa del cuadrilátero de área máxima sobre la envolvente
  for (var pass = 0; pass < 4; pass++) {
    var improved = false;
    for (var slot = 0; slot < 4; slot++) {
      final prev = idx[(slot + 3) % 4];
      final next = idx[(slot + 1) % 4];
      var bestK = idx[slot];
      var bestA = _quadArea(
        hull[idx[0]],
        hull[idx[1]],
        hull[idx[2]],
        hull[idx[3]],
      );

      var k = (prev + 1) % n;
      while (k != next) {
        final cand = List<int>.from(idx);
        cand[slot] = k;
        final a = _quadArea(
          hull[cand[0]],
          hull[cand[1]],
          hull[cand[2]],
          hull[cand[3]],
        );
        if (a > bestA) {
          bestA = a;
          bestK = k;
          improved = true;
        }
        k = (k + 1) % n;
      }
      idx[slot] = bestK;
    }
    if (!improved) break;
  }

  return <_Pt>[hull[idx[0]], hull[idx[1]], hull[idx[2]], hull[idx[3]]];
}

List<_Pt> _orderQuadCorners(List<_Pt> pts) {
  final byY = List<_Pt>.from(pts)..sort((a, b) => a.y.compareTo(b.y));
  final top = byY.sublist(0, 2)..sort((a, b) => a.x.compareTo(b.x));
  final bot = byY.sublist(2, 4)..sort((a, b) => a.x.compareTo(b.x));
  return <_Pt>[top[0], top[1], bot[1], bot[0]];
}

(_Pt, _Pt) _fitSideLine(_Pt a, _Pt b, List<_Pt> boundary) {
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  final len = math.sqrt(dx * dx + dy * dy);
  if (len < 12.0) return (a, b);

  final ux = dx / len;
  final uy = dy / len;
  final nx = -uy;
  final ny = ux;
  final maxPerp = math.max(4.5, len * 0.08);

  final samples = <(double, double)>[];
  for (final p in boundary) {
    final px = p.x - a.x;
    final py = p.y - a.y;
    final t = px * ux + py * uy;
    if (t < len * 0.12 || t > len * 0.88) continue;
    final d = px * nx + py * ny;
    if (d.abs() <= maxPerp) {
      samples.add((t, d));
    }
  }

  if (samples.length < 8) return (a, b);
  samples.sort((p1, p2) => p1.$1.compareTo(p2.$1));

  // Submuestreo uniforme a máximo 42 puntos para Theil-Sen ultrarrápido
  final picked = <(double, double)>[];
  final step = math.max(1, samples.length ~/ 42);
  for (var i = 0; i < samples.length; i += step) {
    picked.add(samples[i]);
  }
  if (picked.length < 6) return (a, b);

  final slopes = <double>[];
  final minDt = len * 0.08;
  for (var i = 0; i < picked.length; i++) {
    for (var j = i + 1; j < picked.length; j++) {
      final dt = picked[j].$1 - picked[i].$1;
      if (dt.abs() < minDt) continue;
      final s = (picked[j].$2 - picked[i].$2) / dt;
      if (s.abs() <= 0.35) slopes.add(s);
    }
  }

  if (slopes.isEmpty) return (a, b);
  slopes.sort();
  final slope = slopes[slopes.length ~/ 2];

  final intercepts = <double>[
    for (final s in picked) s.$2 - slope * s.$1,
  ]..sort();
  final intercept = intercepts[intercepts.length ~/ 2];

  final p0 = _Pt(a.x + nx * intercept, a.y + ny * intercept);
  final endD = slope * len + intercept;
  final p1 = _Pt(b.x + nx * endD, b.y + ny * endD);
  return (p0, p1);
}

_Pt? _intersectLines((_Pt, _Pt) l1, (_Pt, _Pt) l2) {
  final x1 = l1.$1.x;
  final y1 = l1.$1.y;
  final x2 = l1.$2.x;
  final y2 = l1.$2.y;
  final x3 = l2.$1.x;
  final y3 = l2.$1.y;
  final x4 = l2.$2.x;
  final y4 = l2.$2.y;

  final denom = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4);
  if (denom.abs() < 1e-6) return null;

  final det1 = x1 * y2 - y1 * x2;
  final det2 = x3 * y4 - y3 * x4;
  final px = (det1 * (x3 - x4) - (x1 - x2) * det2) / denom;
  final py = (det1 * (y3 - y4) - (y1 - y2) * det2) / denom;
  return _Pt(px, py);
}

double _cornerAngleDeg(_Pt prev, _Pt curr, _Pt next) {
  final v1x = prev.x - curr.x;
  final v1y = prev.y - curr.y;
  final v2x = next.x - curr.x;
  final v2y = next.y - curr.y;
  final l1 = math.sqrt(v1x * v1x + v1y * v1y);
  final l2 = math.sqrt(v2x * v2x + v2y * v2y);
  if (l1 < 1e-5 || l2 < 1e-5) return 0.0;
  final cosA = ((v1x * v2x + v1y * v2y) / (l1 * l2)).clamp(-1.0, 1.0);
  return math.acos(cosA) * (180.0 / math.pi);
}

bool _pointInConvexQuad(double px, double py, List<_Pt> q) {
  final p = _Pt(px, py);
  final c0 = _cross(q[0], q[1], p);
  final c1 = _cross(q[1], q[2], p);
  final c2 = _cross(q[2], q[3], p);
  final c3 = _cross(q[3], q[0], p);
  final allPos = c0 >= 0 && c1 >= 0 && c2 >= 0 && c3 >= 0;
  final allNeg = c0 <= 0 && c1 <= 0 && c2 <= 0 && c3 <= 0;
  return allPos || allNeg;
}

/// Detecta automáticamente las 4 esquinas normalizadas [x0,y0..x3,y3] (TL,TR,BR,BL)
/// del documento principal separándolo de mesa oscura o teclado.
List<double>? _detectDocumentQuad(
  Uint8List rgb,
  int w,
  int h,
  int paperR,
  int paperG,
  int paperB,
  double paperLum,
) {
  if (w < 100 || h < 100 || paperLum < 110.0) return null;

  // 1. Submuestreo rápido a grilla de trabajo (máx 240 px)
  const maxWorkSide = 240;
  final int sw;
  final int sh;
  if (w >= h) {
    sw = math.min(w, maxWorkSide);
    sh = math.max(32, (h * sw / w).round());
  } else {
    sh = math.min(h, maxWorkSide);
    sw = math.max(32, (w * sh / h).round());
  }

  final sLum = Uint8List(sw * sh);
  final sSat = Uint8List(sw * sh);
  final sColorDist = Uint8List(sw * sh);

  for (var sy = 0; sy < sh; sy++) {
    final srcY = ((sy + 0.5) * h / sh).floor().clamp(0, h - 1);
    final srcRow = srcY * w;
    final dstRow = sy * sw;
    for (var sx = 0; sx < sw; sx++) {
      final srcX = ((sx + 0.5) * w / sw).floor().clamp(0, w - 1);
      final idx = (srcRow + srcX) * 3;
      final r = rgb[idx];
      final g = rgb[idx + 1];
      final b = rgb[idx + 2];
      final lum = (0.299 * r + 0.587 * g + 0.114 * b).round().clamp(0, 255);
      final maxC = math.max(r, math.max(g, b));
      final minC = math.min(r, math.min(g, b));
      final dist = (((r - paperR).abs() +
                  (g - paperG).abs() +
                  (b - paperB).abs()) /
              3.0)
          .round()
          .clamp(0, 255);

      sLum[dstRow + sx] = lum;
      sSat[dstRow + sx] = maxC - minC;
      sColorDist[dstRow + sx] = dist;
    }
  }

  // 2. Umbral adaptativo (Otsu anclado al brillo real del papel)
  final otsu = _computeOtsuThreshold(sLum);
  final thresh = otsu.clamp(paperLum * 0.48, paperLum * 0.78);

  // Verificar que exista fondo oscuro/externo real en el perímetro
  var rimDark = 0;
  var rimTotal = 0;
  bool isOutsidePixel(int i) {
    final lum = sLum[i];
    if (lum < thresh) return true;
    return sSat[i] > 42 && sColorDist[i] > 52 && lum < paperLum * 0.86;
  }

  for (var x = 0; x < sw; x++) {
    if (isOutsidePixel(x)) rimDark++;
    if (isOutsidePixel((sh - 1) * sw + x)) rimDark++;
    rimTotal += 2;
  }
  for (var y = 0; y < sh; y++) {
    if (isOutsidePixel(y * sw)) rimDark++;
    if (isOutsidePixel(y * sw + sw - 1)) rimDark++;
    rimTotal += 2;
  }
  if (rimTotal == 0 || (rimDark / rimTotal) < 0.05) return null;

  // 3. Máscara inicial de papel + apertura morfológica (borra letras de teclado)
  final rawMask = Uint8List(sw * sh);
  for (var i = 0; i < rawMask.length; i++) {
    rawMask[i] = isOutsidePixel(i) ? 0 : 1;
  }

  final opened = _dilateBinary(_erodeBinary(rawMask, sw, sh, 2), sw, sh, 2);

  // 4. Conservar únicamente el componente conectado principal (la hoja)
  final labels = Int32List(sw * sh);
  final queue = Int32List(sw * sh);
  var currentLabel = 0;
  var bestLabel = 0;
  var bestCentralScore = 0;
  var bestTotalArea = 0;

  final cx0 = (sw * 0.20).floor();
  final cx1 = (sw * 0.80).ceil();
  final cy0 = (sh * 0.20).floor();
  final cy1 = (sh * 0.80).ceil();

  for (var i = 0; i < opened.length; i++) {
    if (opened[i] == 0 || labels[i] != 0) continue;
    currentLabel++;
    var head = 0;
    var tail = 0;
    queue[tail++] = i;
    labels[i] = currentLabel;
    var totalArea = 0;
    var centralArea = 0;

    while (head < tail) {
      final p = queue[head++];
      totalArea++;
      final px = p % sw;
      final py = p ~/ sw;
      if (px >= cx0 && px < cx1 && py >= cy0 && py < cy1) {
        centralArea++;
      }

      if (px > 0) {
        final n = p - 1;
        if (opened[n] != 0 && labels[n] == 0) {
          labels[n] = currentLabel;
          queue[tail++] = n;
        }
      }
      if (px + 1 < sw) {
        final n = p + 1;
        if (opened[n] != 0 && labels[n] == 0) {
          labels[n] = currentLabel;
          queue[tail++] = n;
        }
      }
      if (py > 0) {
        final n = p - sw;
        if (opened[n] != 0 && labels[n] == 0) {
          labels[n] = currentLabel;
          queue[tail++] = n;
        }
      }
      if (py + 1 < sh) {
        final n = p + sw;
        if (opened[n] != 0 && labels[n] == 0) {
          labels[n] = currentLabel;
          queue[tail++] = n;
        }
      }
    }

    final score = centralArea * 3 + totalArea;
    if (centralArea > 0 && score > bestCentralScore) {
      bestCentralScore = score;
      bestLabel = currentLabel;
      bestTotalArea = totalArea;
    }
  }

  final workArea = sw * sh;
  if (bestLabel == 0 || bestTotalArea < workArea * 0.12) return null;

  var docMask = Uint8List(workArea);
  for (var i = 0; i < workArea; i++) {
    docMask[i] = labels[i] == bestLabel ? 1 : 0;
  }

  // 5. Cierre suave + relleno de huecos internos (QR, textos, logos, firmas)
  docMask = _erodeBinary(_dilateBinary(docMask, sw, sh, 2), sw, sh, 2);

  final exterior = Uint8List(workArea);
  var qHead = 0;
  var qTail = 0;

  void seedExterior(int p) {
    if (docMask[p] == 0 && exterior[p] == 0) {
      exterior[p] = 1;
      queue[qTail++] = p;
    }
  }

  for (var x = 0; x < sw; x++) {
    seedExterior(x);
    seedExterior((sh - 1) * sw + x);
  }
  for (var y = 0; y < sh; y++) {
    seedExterior(y * sw);
    seedExterior(y * sw + sw - 1);
  }

  while (qHead < qTail) {
    final p = queue[qHead++];
    final px = p % sw;
    final py = p ~/ sw;
    if (px > 0) seedExterior(p - 1);
    if (px + 1 < sw) seedExterior(p + 1);
    if (py > 0) seedExterior(p - sw);
    if (py + 1 < sh) seedExterior(p + sw);
  }

  var filledArea = 0;
  for (var i = 0; i < workArea; i++) {
    if (exterior[i] == 0) {
      docMask[i] = 1;
      filledArea++;
    }
  }

  if (filledArea < workArea * 0.14 || filledArea > workArea * 0.985) {
    return null;
  }

  // 6. Contorno + envolvente convexa + ajuste de 4 rectas exactas
  final boundary = <_Pt>[];
  for (var y = 0; y < sh; y++) {
    final row = y * sw;
    for (var x = 0; x < sw; x++) {
      final p = row + x;
      if (docMask[p] == 0) continue;
      final isEdge = x == 0 ||
          x == sw - 1 ||
          y == 0 ||
          y == sh - 1 ||
          docMask[p - 1] == 0 ||
          docMask[p + 1] == 0 ||
          docMask[p - sw] == 0 ||
          docMask[p + sw] == 0;
      if (isEdge) {
        boundary.add(_Pt(x.toDouble(), y.toDouble()));
      }
    }
  }

  if (boundary.length < 20) return null;
  final hull = _computeConvexHull(boundary);
  if (hull.length < 4) return null;

  final hullQuad = _orderQuadCorners(_findBestQuadFromHull(hull));
  final topLine = _fitSideLine(hullQuad[0], hullQuad[1], boundary);
  final rightLine = _fitSideLine(hullQuad[1], hullQuad[2], boundary);
  final botLine = _fitSideLine(hullQuad[2], hullQuad[3], boundary);
  final leftLine = _fitSideLine(hullQuad[3], hullQuad[0], boundary);

  final maxJump = math.max(sw, sh) * 0.12;
  _Pt pickCorner(_Pt? inter, _Pt fallback) {
    if (inter == null) return fallback;
    final dist = math.sqrt(
      (inter.x - fallback.x) * (inter.x - fallback.x) +
          (inter.y - fallback.y) * (inter.y - fallback.y),
    );
    return dist <= maxJump ? inter : fallback;
  }

  var tl = pickCorner(_intersectLines(leftLine, topLine), hullQuad[0]);
  var tr = pickCorner(_intersectLines(topLine, rightLine), hullQuad[1]);
  var br = pickCorner(_intersectLines(rightLine, botLine), hullQuad[2]);
  var bl = pickCorner(_intersectLines(botLine, leftLine), hullQuad[3]);

  // Micro-recorte interno (~1.5 px en grilla) solo en lados que NO tocan el borde
  // del encuadre, evitando cualquier filo negro residual de mesa.
  final cx = (tl.x + tr.x + br.x + bl.x) * 0.25;
  final cy = (tl.y + tr.y + br.y + bl.y) * 0.25;

  _Pt nudgeInward(_Pt p) {
    var nx = p.x.clamp(0.0, (sw - 1).toDouble());
    var ny = p.y.clamp(0.0, (sh - 1).toDouble());
    final vx = cx - nx;
    final vy = cy - ny;
    final vl = math.sqrt(vx * vx + vy * vy);
    if (vl > 1.0) {
      if (nx > 2.5 && nx < sw - 3.5) {
        nx = (nx + (vx / vl) * 1.4).clamp(0.0, (sw - 1).toDouble());
      } else {
        nx = nx <= 2.5 ? 0.0 : (sw - 1).toDouble();
      }
      if (ny > 2.5 && ny < sh - 3.5) {
        ny = (ny + (vy / vl) * 1.4).clamp(0.0, (sh - 1).toDouble());
      } else {
        ny = ny <= 2.5 ? 0.0 : (sh - 1).toDouble();
      }
    }
    return _Pt(nx, ny);
  }

  final quad = _orderQuadCorners(<_Pt>[
    nudgeInward(tl),
    nudgeInward(tr),
    nudgeInward(br),
    nudgeInward(bl),
  ]);
  tl = quad[0];
  tr = quad[1];
  br = quad[2];
  bl = quad[3];

  // 7. Validación geométrica estricta + consistencia con la máscara del papel
  final qArea = _quadArea(tl, tr, br, bl);
  if (qArea < workArea * 0.14 || qArea > workArea * 0.975) return null;

  final angles = [
    _cornerAngleDeg(bl, tl, tr),
    _cornerAngleDeg(tl, tr, br),
    _cornerAngleDeg(tr, br, bl),
    _cornerAngleDeg(br, bl, tl),
  ];
  for (final a in angles) {
    if (a < 58.0 || a > 122.0) return null;
  }

  double segLen(_Pt a, _Pt b) =>
      math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));

  final topL = segLen(tl, tr);
  final botL = segLen(bl, br);
  final leftL = segLen(tl, bl);
  final rightL = segLen(tr, br);

  if (math.min(topL, botL) / math.max(topL, botL) < 0.52) return null;
  if (math.min(leftL, rightL) / math.max(leftL, rightL) < 0.52) return null;

  var inQuad = 0;
  var paperTotal = 0;
  var paperInQuad = 0;
  for (var y = 0; y < sh; y += 2) {
    final row = y * sw;
    for (var x = 0; x < sw; x += 2) {
      final isPaper = docMask[row + x] != 0;
      final inside = _pointInConvexQuad(x.toDouble(), y.toDouble(), quad);
      if (isPaper) paperTotal++;
      if (inside) inQuad++;
      if (isPaper && inside) paperInQuad++;
    }
  }

  if (inQuad == 0 || paperTotal == 0) return null;
  final precision = paperInQuad / inQuad;
  final recall = paperInQuad / paperTotal;
  if (precision < 0.84 || recall < 0.86) return null;

  final maxX = (sw - 1).toDouble();
  final maxY = (sh - 1).toDouble();

  final corners = <double>[
    (tl.x / maxX).clamp(0.0, 1.0),
    (tl.y / maxY).clamp(0.0, 1.0),
    (tr.x / maxX).clamp(0.0, 1.0),
    (tr.y / maxY).clamp(0.0, 1.0),
    (br.x / maxX).clamp(0.0, 1.0),
    (br.y / maxY).clamp(0.0, 1.0),
    (bl.x / maxX).clamp(0.0, 1.0),
    (bl.y / maxY).clamp(0.0, 1.0),
  ];

  // Verificar que exista un recorte o enderezado real significativo (>= 2.2%)
  final maxShift = [
    corners[0],
    corners[1],
    1.0 - corners[2],
    corners[3],
    1.0 - corners[4],
    1.0 - corners[5],
    corners[6],
    1.0 - corners[7],
  ].reduce(math.max);
  if (maxShift < 0.022) return null;

  return corners;
}

List<double>? _detectCornersIsolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null || decoded.width < 100 || decoded.height < 100) {
    return null;
  }

  final w = decoded.width;
  final h = decoded.height;
  final scale =
      decoded.maxChannelValue > 0 ? 255.0 / decoded.maxChannelValue : 1.0;

  final rgb = Uint8List(w * h * 3);
  var pos = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = decoded.getPixel(x, y);
      rgb[pos++] = (p.r * scale).round().clamp(0, 255);
      rgb[pos++] = (p.g * scale).round().clamp(0, 255);
      rgb[pos++] = (p.b * scale).round().clamp(0, 255);
    }
  }

  final bgInfo = _estimatePaperBackground(rgb, w, h);
  return _detectDocumentQuad(
    rgb,
    w,
    h,
    bgInfo.$1,
    bgInfo.$2,
    bgInfo.$3,
    bgInfo.$4,
  );
}

Float64List? _solveHomography(
  double outW,
  double outH,
  double x0,
  double y0,
  double x1,
  double y1,
  double x2,
  double y2,
  double x3,
  double y3,
) {
  final u = [0.0, outW, outW, 0.0];
  final v = [0.0, 0.0, outH, outH];
  final x = [x0, x1, x2, x3];
  final y = [y0, y1, y2, y3];

  final m = Float64List(8 * 9);
  for (var i = 0; i < 4; i++) {
    final r1 = (i * 2) * 9;
    m[r1 + 0] = u[i];
    m[r1 + 1] = v[i];
    m[r1 + 2] = 1.0;
    m[r1 + 6] = -u[i] * x[i];
    m[r1 + 7] = -v[i] * x[i];
    m[r1 + 8] = x[i];

    final r2 = (i * 2 + 1) * 9;
    m[r2 + 3] = u[i];
    m[r2 + 4] = v[i];
    m[r2 + 5] = 1.0;
    m[r2 + 6] = -u[i] * y[i];
    m[r2 + 7] = -v[i] * y[i];
    m[r2 + 8] = y[i];
  }

  for (var col = 0; col < 8; col++) {
    var pivotRow = col;
    var maxVal = m[col * 9 + col].abs();
    for (var r = col + 1; r < 8; r++) {
      final val = m[r * 9 + col].abs();
      if (val > maxVal) {
        maxVal = val;
        pivotRow = r;
      }
    }
    if (maxVal < 1e-10) return null;

    if (pivotRow != col) {
      for (var c = col; c < 9; c++) {
        final tmp = m[col * 9 + c];
        m[col * 9 + c] = m[pivotRow * 9 + c];
        m[pivotRow * 9 + c] = tmp;
      }
    }

    final pivot = m[col * 9 + col];
    for (var c = col; c < 9; c++) {
      m[col * 9 + c] /= pivot;
    }

    for (var r = 0; r < 8; r++) {
      if (r == col) continue;
      final factor = m[r * 9 + col];
      if (factor == 0.0) continue;
      for (var c = col; c < 9; c++) {
        m[r * 9 + c] -= factor * m[col * 9 + c];
      }
    }
  }

  final h = Float64List(8);
  for (var i = 0; i < 8; i++) {
    h[i] = m[i * 9 + 8];
  }
  return h;
}

Uint8List _warpQuadWithRgb(
  Uint8List srcRgb,
  int srcW,
  int srcH,
  List<double> corners,
  int maxDimension,
) {
  final x0 = corners[0].clamp(0.0, 1.0) * (srcW - 1);
  final y0 = corners[1].clamp(0.0, 1.0) * (srcH - 1);
  final x1 = corners[2].clamp(0.0, 1.0) * (srcW - 1);
  final y1 = corners[3].clamp(0.0, 1.0) * (srcH - 1);
  final x2 = corners[4].clamp(0.0, 1.0) * (srcW - 1);
  final y2 = corners[5].clamp(0.0, 1.0) * (srcH - 1);
  final x3 = corners[6].clamp(0.0, 1.0) * (srcW - 1);
  final y3 = corners[7].clamp(0.0, 1.0) * (srcH - 1);

  final topW = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
  final botW = math.sqrt((x2 - x3) * (x2 - x3) + (y2 - y3) * (y2 - y3));
  final leftH = math.sqrt((x3 - x0) * (x3 - x0) + (y3 - y0) * (y3 - y0));
  final rightH = math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));

  final rawW = math.max(topW, botW);
  final rawH = math.max(leftH, rightH);
  var outW = rawW.round().clamp(32, maxDimension);
  var outH = rawH.round().clamp(32, maxDimension);

  if (rawW > maxDimension || rawH > maxDimension) {
    final ratio = maxDimension / math.max(rawW, rawH);
    outW = math.max(32, (rawW * ratio).round());
    outH = math.max(32, (rawH * ratio).round());
  }

  final hMat = _solveHomography(
    (outW - 1).toDouble(),
    (outH - 1).toDouble(),
    x0,
    y0,
    x1,
    y1,
    x2,
    y2,
    x3,
    y3,
  );
  if (hMat == null) return Uint8List(0);

  final output = img.Image(width: outW, height: outH);
  final maxSrcX = srcW - 1.001;
  final maxSrcY = srcH - 1.001;

  for (var v = 0; v < outH; v++) {
    final h1v = hMat[1] * v + hMat[2];
    final h4v = hMat[4] * v + hMat[5];
    final h7v = hMat[7] * v + 1.0;

    for (var u = 0; u < outW; u++) {
      final denom = hMat[6] * u + h7v;
      if (denom.abs() < 1e-8) continue;

      final sx = ((hMat[0] * u + h1v) / denom).clamp(0.0, maxSrcX);
      final sy = ((hMat[3] * u + h4v) / denom).clamp(0.0, maxSrcY);

      final ix0 = sx.floor();
      final iy0 = sy.floor();
      final ix1 = math.min(srcW - 1, ix0 + 1);
      final iy1 = math.min(srcH - 1, iy0 + 1);

      final dx = sx - ix0;
      final dy = sy - iy0;
      final invDx = 1.0 - dx;
      final invDy = 1.0 - dy;

      final w00 = invDx * invDy;
      final w10 = dx * invDy;
      final w01 = invDx * dy;
      final w11 = dx * dy;

      final i00 = (iy0 * srcW + ix0) * 3;
      final i10 = (iy0 * srcW + ix1) * 3;
      final i01 = (iy1 * srcW + ix0) * 3;
      final i11 = (iy1 * srcW + ix1) * 3;

      output.setPixelRgb(
        u,
        v,
        (srcRgb[i00] * w00 +
                srcRgb[i10] * w10 +
                srcRgb[i01] * w01 +
                srcRgb[i11] * w11)
            .round()
            .clamp(0, 255),
        (srcRgb[i00 + 1] * w00 +
                srcRgb[i10 + 1] * w10 +
                srcRgb[i01 + 1] * w01 +
                srcRgb[i11 + 1] * w11)
            .round()
            .clamp(0, 255),
        (srcRgb[i00 + 2] * w00 +
                srcRgb[i10 + 2] * w10 +
                srcRgb[i01 + 2] * w01 +
                srcRgb[i11 + 2] * w11)
            .round()
            .clamp(0, 255),
      );
    }
  }

  return Uint8List.fromList(img.encodeJpg(output, quality: 96));
}

(int, int, int, int) _findStraightBorderTrim(
  Uint8List rgb,
  int w,
  int h,
  int paperR,
  int paperG,
  int paperB,
  double paperLum,
) {
  var cropL = 0;
  var cropR = w - 1;
  var cropT = 0;
  var cropB = h - 1;

  if (w < 100 || h < 100 || paperLum < 120.0) {
    return (cropL, cropT, cropR, cropB);
  }

  final darkCut = math.min(132.0, paperLum * 0.62);
  final maxTrimX = (w * 0.12).floor();
  final maxTrimY = (h * 0.12).floor();

  bool isOuterBgPixel(int x, int y) {
    final idx = (y * w + x) * 3;
    final r = rgb[idx];
    final g = rgb[idx + 1];
    final b = rgb[idx + 2];
    final lum = 0.299 * r + 0.587 * g + 0.114 * b;
    if (lum < darkCut) return true;

    final maxC = math.max(r, math.max(g, b));
    final minC = math.min(r, math.min(g, b));
    final satDiff = maxC - minC;
    final colorDist = ((r - paperR).abs() +
            (g - paperG).abs() +
            (b - paperB).abs()) /
        3.0;
    return satDiff > 32 && colorDist > 36 && lum < paperLum * 0.88;
  }

  bool isOuterBgCol(int x) {
    var bgCount = 0;
    var total = 0;
    final yStart = (h * 0.08).floor();
    final yEnd = (h * 0.92).ceil();
    final stepY = math.max(1, (yEnd - yStart) ~/ 100);
    for (var y = yStart; y < yEnd; y += stepY) {
      if (isOuterBgPixel(x, y)) bgCount++;
      total++;
    }
    return total > 0 && (bgCount / total) >= 0.72;
  }

  bool isOuterBgRow(int y) {
    var bgCount = 0;
    var total = 0;
    final xStart = (w * 0.08).floor();
    final xEnd = (w * 0.92).ceil();
    final stepX = math.max(1, (xEnd - xStart) ~/ 100);
    for (var x = xStart; x < xEnd; x += stepX) {
      if (isOuterBgPixel(x, y)) bgCount++;
      total++;
    }
    return total > 0 && (bgCount / total) >= 0.72;
  }

  while (cropL < maxTrimX && isOuterBgCol(cropL)) {
    cropL++;
  }
  while ((w - 1 - cropR) < maxTrimX && isOuterBgCol(cropR)) {
    cropR--;
  }
  while (cropT < maxTrimY && isOuterBgRow(cropT)) {
    cropT++;
  }
  while ((h - 1 - cropB) < maxTrimY && isOuterBgRow(cropB)) {
    cropB--;
  }

  if (cropL > 0) cropL = math.min(maxTrimX, cropL + 2);
  if (cropR < w - 1) cropR = math.max(w - 1 - maxTrimX, cropR - 2);
  if (cropT > 0) cropT = math.min(maxTrimY, cropT + 2);
  if (cropB < h - 1) cropB = math.max(h - 1 - maxTrimY, cropB - 2);

  return (cropL, cropT, cropR, cropB);
}

StraightenResult _straightenAndTrimIsolate(_StraightenTrimTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null || decoded.width < 24 || decoded.height < 24) {
    return StraightenResult(
      bytes: task.bytes,
      didPerspectiveWarp: false,
      correctedSkewDeg: 0.0,
    );
  }

  img.Image current = decoded;
  if (current.width > task.maxDimension || current.height > task.maxDimension) {
    if (current.width >= current.height) {
      current = img.copyResize(current, width: task.maxDimension);
    } else {
      current = img.copyResize(current, height: task.maxDimension);
    }
  }

  var w = current.width;
  var h = current.height;
  final scale =
      current.maxChannelValue > 0 ? 255.0 / current.maxChannelValue : 1.0;

  var rgb = Uint8List(w * h * 3);
  var pos = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = current.getPixel(x, y);
      rgb[pos++] = (p.r * scale).round().clamp(0, 255);
      rgb[pos++] = (p.g * scale).round().clamp(0, 255);
      rgb[pos++] = (p.b * scale).round().clamp(0, 255);
    }
  }

  final bgInfo = _estimatePaperBackground(rgb, w, h);
  final bgR = bgInfo.$1;
  final bgG = bgInfo.$2;
  final bgB = bgInfo.$3;
  final paperLum = bgInfo.$4;

  // 1. Detección automática real de las 4 esquinas de la hoja + perspectiva frontal
  final quad = _detectDocumentQuad(rgb, w, h, bgR, bgG, bgB, paperLum);
  if (quad != null) {
    final warped = _warpQuadWithRgb(rgb, w, h, quad, task.maxDimension);
    if (warped.isNotEmpty) {
      return StraightenResult(
        bytes: warped,
        didPerspectiveWarp: true,
        correctedSkewDeg: 0.0,
      );
    }
  }

  var changed = false;
  var appliedAngle = 0.0;

  // 2. Respaldo para hojas ya encuadradas: girar solo si el texto está inclinado
  final angleDeg = task.skewAngleDeg;
  if (angleDeg.abs() >= 1.2 && angleDeg.abs() <= 14.0) {
    final theta = -angleDeg * (math.pi / 180.0);
    final cosT = math.cos(theta);
    final sinT = math.sin(theta);

    final fillR = math.min(255, bgR + 20);
    final fillG = math.min(255, bgG + 20);
    final fillB = math.min(255, bgB + 20);

    final rotated = Uint8List(w * h * 3);
    final cx = (w - 1) * 0.5;
    final cy = (h - 1) * 0.5;
    final maxX = w - 1.001;
    final maxY = h - 1.001;

    for (var v = 0; v < h; v++) {
      final dv = v - cy;
      final sinDv = dv * sinT;
      final cosDv = dv * cosT;
      final rowOffset = v * w;

      for (var u = 0; u < w; u++) {
        final du = u - cx;
        final sx = cx + du * cosT + sinDv;
        final sy = cy - du * sinT + cosDv;
        final outIdx = (rowOffset + u) * 3;

        if (sx < 0.0 || sx > maxX || sy < 0.0 || sy > maxY) {
          rotated[outIdx] = fillR;
          rotated[outIdx + 1] = fillG;
          rotated[outIdx + 2] = fillB;
          continue;
        }

        final ix0 = sx.floor();
        final iy0 = sy.floor();
        final ix1 = math.min(w - 1, ix0 + 1);
        final iy1 = math.min(h - 1, iy0 + 1);
        final dx = sx - ix0;
        final dy = sy - iy0;
        final invDx = 1.0 - dx;
        final invDy = 1.0 - dy;

        final w00 = invDx * invDy;
        final w10 = dx * invDy;
        final w01 = invDx * dy;
        final w11 = dx * dy;

        final i00 = (iy0 * w + ix0) * 3;
        final i10 = (iy0 * w + ix1) * 3;
        final i01 = (iy1 * w + ix0) * 3;
        final i11 = (iy1 * w + ix1) * 3;

        rotated[outIdx] = (rgb[i00] * w00 +
                rgb[i10] * w10 +
                rgb[i01] * w01 +
                rgb[i11] * w11)
            .round()
            .clamp(0, 255);
        rotated[outIdx + 1] = (rgb[i00 + 1] * w00 +
                rgb[i10 + 1] * w10 +
                rgb[i01 + 1] * w01 +
                rgb[i11 + 1] * w11)
            .round()
            .clamp(0, 255);
        rotated[outIdx + 2] = (rgb[i00 + 2] * w00 +
                rgb[i10 + 2] * w10 +
                rgb[i01 + 2] * w01 +
                rgb[i11 + 2] * w11)
            .round()
            .clamp(0, 255);
      }
    }

    rgb = rotated;
    changed = true;
    appliedAngle = angleDeg;
  }

  // 3. Recorte recto de filos externos residuales
  final trim = _findStraightBorderTrim(rgb, w, h, bgR, bgG, bgB, paperLum);
  final cropL = trim.$1;
  final cropT = trim.$2;
  final cropR = trim.$3;
  final cropB = trim.$4;

  if (cropL > 0 || cropT > 0 || cropR < w - 1 || cropB < h - 1) {
    changed = true;
  }

  if (!changed) {
    return StraightenResult(
      bytes: task.bytes,
      didPerspectiveWarp: false,
      correctedSkewDeg: 0.0,
    );
  }

  final outW = cropR - cropL + 1;
  final outH = cropB - cropT + 1;
  final outImg = img.Image(width: outW, height: outH);

  for (var y = 0; y < outH; y++) {
    final srcRow = (cropT + y) * w;
    for (var x = 0; x < outW; x++) {
      final idx = (srcRow + cropL + x) * 3;
      outImg.setPixelRgb(x, y, rgb[idx], rgb[idx + 1], rgb[idx + 2]);
    }
  }

  return StraightenResult(
    bytes: Uint8List.fromList(img.encodeJpg(outImg, quality: 96)),
    didPerspectiveWarp: false,
    correctedSkewDeg: appliedAngle,
  );
}

void _cleanBorderStains(Uint8List rgb, int w, int h) {
  if (w < 64 || h < 64) return;

  var brightCenter = 0;
  var totalCenter = 0;
  for (var y = (h * 0.25).floor(); y < (h * 0.75).ceil(); y += 8) {
    final row = y * w;
    for (var x = (w * 0.25).floor(); x < (w * 0.75).ceil(); x += 8) {
      final idx = (row + x) * 3;
      final lum = 0.299 * rgb[idx] + 0.587 * rgb[idx + 1] + 0.114 * rgb[idx + 2];
      if (lum >= 210.0) brightCenter++;
      totalCenter++;
    }
  }
  if (totalCenter == 0 || (brightCenter / totalCenter) < 0.45) return;

  final maxDepthX = math.min(64, (w * 0.038).round());
  final maxDepthY = math.min(64, (h * 0.038).round());
  final maxComponentSize = (w * h * 0.045).round();
  final minEdgeSpan = math.max(10, math.min(w, h) ~/ 35);

  bool inBand(int x, int y) {
    return x < maxDepthX ||
        x >= w - maxDepthX ||
        y < maxDepthY ||
        y >= h - maxDepthY;
  }

  bool onOuterRim(int x, int y) {
    return x <= 1 || x >= w - 2 || y <= 1 || y >= h - 2;
  }

  bool onInnerWall(int x, int y) {
    return (x == maxDepthX - 1 && y >= maxDepthY && y < h - maxDepthY) ||
        (x == w - maxDepthX && y >= maxDepthY && y < h - maxDepthY) ||
        (y == maxDepthY - 1 && x >= maxDepthX && x < w - maxDepthX) ||
        (y == h - maxDepthY && x >= maxDepthX && x < w - maxDepthX);
  }

  bool isNeutralBorderStain(int p) {
    final idx = p * 3;
    final r = rgb[idx];
    final g = rgb[idx + 1];
    final b = rgb[idx + 2];
    final maxC = math.max(r, math.max(g, b));
    final minC = math.min(r, math.min(g, b));
    return maxC < 236 && (maxC - minC) <= 34;
  }

  final visited = Uint8List(w * h);

  void processSeed(int startX, int startY) {
    final startIdx = startY * w + startX;
    if (visited[startIdx] != 0 || !isNeutralBorderStain(startIdx)) return;

    final component = <int>[startIdx];
    visited[startIdx] = 1;
    var head = 0;
    var rimCount = 0;
    var wallCount = 0;
    var sumLum = 0.0;
    var maxDistFromEdge = 0;
    var overflow = false;

    while (head < component.length) {
      final curr = component[head++];
      final cx = curr % w;
      final cy = curr ~/ w;

      if (onOuterRim(cx, cy)) rimCount++;
      if (onInnerWall(cx, cy)) wallCount++;

      final edgeDist = math.min(
        math.min(cx, w - 1 - cx),
        math.min(cy, h - 1 - cy),
      );
      if (edgeDist > maxDistFromEdge) maxDistFromEdge = edgeDist;

      final cIdx = curr * 3;
      sumLum += 0.299 * rgb[cIdx] + 0.587 * rgb[cIdx + 1] + 0.114 * rgb[cIdx + 2];

      if (component.length >= maxComponentSize) {
        overflow = true;
        break;
      }

      if (cx > 0) {
        final nx = cx - 1;
        final n = curr - 1;
        if (visited[n] == 0 && inBand(nx, cy) && isNeutralBorderStain(n)) {
          visited[n] = 1;
          component.add(n);
        }
      }
      if (cx + 1 < w) {
        final nx = cx + 1;
        final n = curr + 1;
        if (visited[n] == 0 && inBand(nx, cy) && isNeutralBorderStain(n)) {
          visited[n] = 1;
          component.add(n);
        }
      }
      if (cy > 0) {
        final ny = cy - 1;
        final n = curr - w;
        if (visited[n] == 0 && inBand(cx, ny) && isNeutralBorderStain(n)) {
          visited[n] = 1;
          component.add(n);
        }
      }
      if (cy + 1 < h) {
        final ny = cy + 1;
        final n = curr + w;
        if (visited[n] == 0 && inBand(cx, ny) && isNeutralBorderStain(n)) {
          visited[n] = 1;
          component.add(n);
        }
      }
    }

    if (overflow) return;
    final avgLum = sumLum / component.length;
    final hitsWallHeavily =
        wallCount > (rimCount * 0.70) && maxDistFromEdge >= (maxDepthX - 2);
    if (hitsWallHeavily) return;

    final shouldClean = rimCount >= minEdgeSpan ||
        maxDistFromEdge <= 6 ||
        avgLum >= 75.0;
    if (!shouldClean) return;

    for (final p in component) {
      final idx = p * 3;
      rgb[idx] = 255;
      rgb[idx + 1] = 255;
      rgb[idx + 2] = 255;
    }
  }

  for (var x = 0; x < w; x++) {
    processSeed(x, 0);
    processSeed(x, 1);
    processSeed(x, h - 1);
    processSeed(x, h - 2);
  }
  for (var y = 0; y < h; y++) {
    processSeed(0, y);
    processSeed(1, y);
    processSeed(w - 1, y);
    processSeed(w - 2, y);
  }
}

img.Image _applyDocumentScannerEnhancement(
  img.Image source,
  ScanFilter filter,
) {
  final w = source.width;
  final h = source.height;
  final scale = source.maxChannelValue > 0 ? 255.0 / source.maxChannelValue : 1.0;

  final srcRgb = Uint8List(w * h * 3);
  var writePos = 0;
  var sumPaperR = 0.0;
  var sumPaperG = 0.0;
  var sumPaperB = 0.0;
  var paperSamples = 0;

  for (var y = 0; y < h; y++) {
    final sampleY = (y & 3) == 0;
    for (var x = 0; x < w; x++) {
      final p = source.getPixel(x, y);
      final r = (p.r * scale).round().clamp(0, 255);
      final g = (p.g * scale).round().clamp(0, 255);
      final b = (p.b * scale).round().clamp(0, 255);
      srcRgb[writePos++] = r;
      srcRgb[writePos++] = g;
      srcRgb[writePos++] = b;

      if (sampleY && (x & 3) == 0) {
        final maxC = math.max(r, math.max(g, b));
        final minC = math.min(r, math.min(g, b));
        if (maxC >= 115 && (maxC - minC) <= 36) {
          sumPaperR += r;
          sumPaperG += g;
          sumPaperB += b;
          paperSamples++;
        }
      }
    }
  }

  var wbR = 1.0;
  var wbG = 1.0;
  var wbB = 1.0;
  if (paperSamples > 40) {
    final avgR = sumPaperR / paperSamples;
    final avgG = sumPaperG / paperSamples;
    final avgB = sumPaperB / paperSamples;
    final avgMean = (avgR + avgG + avgB) / 3.0;
    if (avgR > 20 && avgG > 20 && avgB > 20) {
      wbR = (avgMean / avgR).clamp(0.88, 1.14);
      wbG = (avgMean / avgG).clamp(0.88, 1.14);
      wbB = (avgMean / avgB).clamp(0.88, 1.14);
    }
  }

  const gridMaxSide = 104;
  final int bgW;
  final int bgH;
  if (w >= h) {
    bgW = math.min(w, gridMaxSide);
    bgH = math.max(1, (h * bgW / w).round());
  } else {
    bgH = math.min(h, gridMaxSide);
    bgW = math.max(1, (w * bgH / h).round());
  }

  final rawBg = Float32List(bgW * bgH);
  var globalMaxBg = 0.0;
  final cellValues = <double>[];

  for (var by = 0; by < bgH; by++) {
    final y0 = (by * h / bgH).floor();
    final y1 = math.max(y0 + 1, ((by + 1) * h / bgH).floor());
    final stepY = math.max(1, (y1 - y0) ~/ 5);

    for (var bx = 0; bx < bgW; bx++) {
      final x0 = (bx * w / bgW).floor();
      final x1 = math.max(x0 + 1, ((bx + 1) * w / bgW).floor());
      final stepX = math.max(1, (x1 - x0) ~/ 5);

      cellValues.clear();
      for (var y = y0; y < y1; y += stepY) {
        final row = y * w;
        for (var x = x0; x < x1; x += stepX) {
          final idx = (row + x) * 3;
          final r = srcRgb[idx] * wbR;
          final g = srcRgb[idx + 1] * wbG;
          final b = srcRgb[idx + 2] * wbB;
          cellValues.add(math.max(r, math.max(g, b)));
        }
      }

      double bgEst = 180.0;
      if (cellValues.isNotEmpty) {
        cellValues.sort();
        final pIdx = ((cellValues.length - 1) * 0.92).round();
        bgEst = cellValues[pIdx];
      }
      rawBg[by * bgW + bx] = bgEst;
      if (bgEst > globalMaxBg) globalMaxBg = bgEst;
    }
  }

  var bgMap = _dilateScalarSeparable(rawBg, bgW, bgH, 1);
  bgMap = _boxBlurScalarSeparable(bgMap, bgW, bgH, 1);
  bgMap = _boxBlurScalarSeparable(bgMap, bgW, bgH, 1);

  final minAllowedBg = math.max(46.0, globalMaxBg * 0.28);
  for (var i = 0; i < bgMap.length; i++) {
    if (bgMap[i] < minAllowedBg) bgMap[i] = minAllowedBg;
  }

  final enhancedRgb = Uint8List(w * h * 3);
  final maxBgX = bgW - 1;
  final maxBgY = bgH - 1;
  final xRatio = w > 1 ? maxBgX / (w - 1) : 0.0;
  final yRatio = h > 1 ? maxBgY / (h - 1) : 0.0;

  for (var y = 0; y < h; y++) {
    final fy = y * yRatio;
    final y0 = fy.floor();
    final y1 = math.min(maxBgY, y0 + 1);
    final dy = fy - y0;
    final invDy = 1.0 - dy;
    final rowOffset = y * w;

    for (var x = 0; x < w; x++) {
      final fx = x * xRatio;
      final x0 = fx.floor();
      final x1 = math.min(maxBgX, x0 + 1);
      final dx = fx - x0;
      final invDx = 1.0 - dx;

      final bgVal = bgMap[y0 * bgW + x0] * (invDx * invDy) +
          bgMap[y0 * bgW + x1] * (dx * invDy) +
          bgMap[y1 * bgW + x0] * (invDx * dy) +
          bgMap[y1 * bgW + x1] * (dx * dy);

      final pIdx = (rowOffset + x) * 3;
      final gain = 260.0 / bgVal;
      var nr = (srcRgb[pIdx] * wbR * gain).clamp(0.0, 255.0);
      var ng = (srcRgb[pIdx + 1] * wbG * gain).clamp(0.0, 255.0);
      var nb = (srcRgb[pIdx + 2] * wbB * gain).clamp(0.0, 255.0);

      final maxC = math.max(nr, math.max(ng, nb));
      final minC = math.min(nr, math.min(ng, nb));
      final sat = maxC > 1.0 ? (maxC - minC) / maxC : 0.0;

      switch (filter) {
        case ScanFilter.magicColor:
          final colorWeight = ((sat - 0.14) / 0.18).clamp(0.0, 1.0);
          final paperWeight = 1.0 - colorWeight;

          final pR = _applyLevels(nr, 20.0, 239.0, 2.95);
          final pG = _applyLevels(ng, 20.0, 239.0, 2.95);
          final pB = _applyLevels(nb, 20.0, 239.0, 2.95);

          var cR = _applyLevels(nr, 16.0, 244.0, 1.30);
          var cG = _applyLevels(ng, 16.0, 244.0, 1.30);
          var cB = _applyLevels(nb, 16.0, 244.0, 1.30);
          final cLum = 0.299 * cR + 0.587 * cG + 0.114 * cB;
          cR = (cLum + (cR - cLum) * 1.18).clamp(0.0, 255.0);
          cG = (cLum + (cG - cLum) * 1.18).clamp(0.0, 255.0);
          cB = (cLum + (cB - cLum) * 1.18).clamp(0.0, 255.0);

          nr = pR * paperWeight + cR * colorWeight;
          ng = pG * paperWeight + cG * colorWeight;
          nb = pB * paperWeight + cB * colorWeight;
          break;
        case ScanFilter.noShadows:
          nr = _applyLevels(nr, 14.0, 244.0, 1.60);
          ng = _applyLevels(ng, 14.0, 244.0, 1.60);
          nb = _applyLevels(nb, 14.0, 244.0, 1.60);
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          nr = (lum + (nr - lum) * 1.08).clamp(0.0, 255.0);
          ng = (lum + (ng - lum) * 1.08).clamp(0.0, 255.0);
          nb = (lum + (nb - lum) * 1.08).clamp(0.0, 255.0);
          break;
        case ScanFilter.grayscalePro:
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          final v = _applyLevels(lum, 22.0, 238.0, 3.05);
          nr = v;
          ng = v;
          nb = v;
          break;
        case ScanFilter.blackAndWhite:
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          final v = _applyLevels(lum, 56.0, 228.0, 3.70);
          nr = v;
          ng = v;
          nb = v;
          break;
        case ScanFilter.original:
          break;
      }

      enhancedRgb[pIdx] = nr.round();
      enhancedRgb[pIdx + 1] = ng.round();
      enhancedRgb[pIdx + 2] = nb.round();
    }
  }

  _cleanBorderStains(enhancedRgb, w, h);

  final double sharpAmount = switch (filter) {
    ScanFilter.magicColor => 0.36,
    ScanFilter.noShadows => 0.22,
    ScanFilter.grayscalePro => 0.38,
    ScanFilter.blackAndWhite => 0.42,
    ScanFilter.original => 0.0,
  };
  const double sharpThreshold = 7.0;

  final result = img.Image(width: w, height: h);
  final stride = w * 3;

  for (var y = 0; y < h; y++) {
    final rowOffset = y * stride;
    final isEdgeY = y == 0 || y == h - 1;
    for (var x = 0; x < w; x++) {
      final idx = rowOffset + x * 3;
      if (sharpAmount == 0.0 || isEdgeY || x == 0 || x == w - 1) {
        result.setPixelRgb(
          x,
          y,
          enhancedRgb[idx],
          enhancedRgb[idx + 1],
          enhancedRgb[idx + 2],
        );
        continue;
      }

      final l = idx - 3;
      final r = idx + 3;
      final u = idx - stride;
      final d = idx + stride;
      final ul = u - 3;
      final ur = u + 3;
      final dl = d - 3;
      final dr = d + 3;

      final avgR = (enhancedRgb[l] * 2 +
              enhancedRgb[r] * 2 +
              enhancedRgb[u] * 2 +
              enhancedRgb[d] * 2 +
              enhancedRgb[ul] +
              enhancedRgb[ur] +
              enhancedRgb[dl] +
              enhancedRgb[dr]) /
          12.0;
      final avgG = (enhancedRgb[l + 1] * 2 +
              enhancedRgb[r + 1] * 2 +
              enhancedRgb[u + 1] * 2 +
              enhancedRgb[d + 1] * 2 +
              enhancedRgb[ul + 1] +
              enhancedRgb[ur + 1] +
              enhancedRgb[dl + 1] +
              enhancedRgb[dr + 1]) /
          12.0;
      final avgB = (enhancedRgb[l + 2] * 2 +
              enhancedRgb[r + 2] * 2 +
              enhancedRgb[u + 2] * 2 +
              enhancedRgb[d + 2] * 2 +
              enhancedRgb[ul + 2] +
              enhancedRgb[ur + 2] +
              enhancedRgb[dl + 2] +
              enhancedRgb[dr + 2]) /
          12.0;

      final cR = enhancedRgb[idx].toDouble();
      final cG = enhancedRgb[idx + 1].toDouble();
      final cB = enhancedRgb[idx + 2].toDouble();

      final diffR = cR - avgR;
      final diffG = cG - avgG;
      final diffB = cB - avgB;

      final outR = (diffR.abs() > sharpThreshold
              ? cR + diffR * sharpAmount
              : cR)
          .round()
          .clamp(0, 255);
      final outG = (diffG.abs() > sharpThreshold
              ? cG + diffG * sharpAmount
              : cG)
          .round()
          .clamp(0, 255);
      final outB = (diffB.abs() > sharpThreshold
              ? cB + diffB * sharpAmount
              : cB)
          .round()
          .clamp(0, 255);

      result.setPixelRgb(x, y, outR, outG, outB);
    }
  }

  return result;
}

Uint8List _cropPerspectiveIsolate(_CropPerspectiveTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null || task.corners.length != 8) return task.bytes;

  final srcW = decoded.width;
  final srcH = decoded.height;
  if (srcW < 4 || srcH < 4) return task.bytes;

  final scale = decoded.maxChannelValue > 0 ? 255.0 / decoded.maxChannelValue : 1.0;
  final srcRgb = Uint8List(srcW * srcH * 3);
  var pos = 0;
  for (var y = 0; y < srcH; y++) {
    for (var x = 0; x < srcW; x++) {
      final p = decoded.getPixel(x, y);
      srcRgb[pos++] = (p.r * scale).round().clamp(0, 255);
      srcRgb[pos++] = (p.g * scale).round().clamp(0, 255);
      srcRgb[pos++] = (p.b * scale).round().clamp(0, 255);
    }
  }

  final warped = _warpQuadWithRgb(
    srcRgb,
    srcW,
    srcH,
    task.corners,
    task.maxDimension,
  );
  return warped.isNotEmpty ? warped : task.bytes;
}

Uint8List _encodePngIsolate(_EncodePngTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null) return task.bytes;

  img.Image current = decoded;
  if (current.width > task.maxDimension || current.height > task.maxDimension) {
    if (current.width >= current.height) {
      current = img.copyResize(current, width: task.maxDimension);
    } else {
      current = img.copyResize(current, height: task.maxDimension);
    }
  }
  return Uint8List.fromList(img.encodePng(current, level: 6));
}

Uint8List _processImageIsolate(_ImageEditTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null) return task.bytes;

  img.Image current = decoded;

  if (current.width > task.maxDimension || current.height > task.maxDimension) {
    if (current.width >= current.height) {
      current = img.copyResize(current, width: task.maxDimension);
    } else {
      current = img.copyResize(current, height: task.maxDimension);
    }
  }

  final turns = task.quarterTurns % 4;
  if (turns != 0) {
    current = img.copyRotate(current, angle: turns * 90);
  }

  final filter = ScanFilter.values[task.filterIndex];
  if (filter != ScanFilter.original) {
    current = _applyDocumentScannerEnhancement(current, filter);
  }

  return Uint8List.fromList(img.encodeJpg(current, quality: task.quality));
}

class DocumentProcessor {
  static Future<List<double>?> detectDocumentCorners(Uint8List bytes) {
    return compute(_detectCornersIsolate, bytes);
  }

  static Future<StraightenResult> straightenAndTrim({
    required Uint8List bytes,
    required double skewAngleDeg,
    int maxDimension = 2200,
  }) {
    return compute(
      _straightenAndTrimIsolate,
      _StraightenTrimTask(
        bytes: bytes,
        skewAngleDeg: skewAngleDeg,
        maxDimension: maxDimension,
      ),
    );
  }

  static Future<Uint8List> processPage({
    required Uint8List originalBytes,
    required ScanFilter filter,
    required int quarterTurns,
    int quality = 94,
    int maxDimension = 2200,
  }) {
    return compute(
      _processImageIsolate,
      _ImageEditTask(
        bytes: originalBytes,
        filterIndex: filter.index,
        quarterTurns: quarterTurns,
        quality: quality,
        maxDimension: maxDimension,
      ),
    );
  }

  static Future<Uint8List> cropPerspective({
    required Uint8List bytes,
    required List<double> normalizedCorners,
    int maxDimension = 2200,
  }) {
    return compute(
      _cropPerspectiveIsolate,
      _CropPerspectiveTask(
        bytes: bytes,
        corners: normalizedCorners,
        maxDimension: maxDimension,
      ),
    );
  }

  static Future<Uint8List> _composePdf(
    List<Uint8List> pages, {
    required bool idCardSinglePage,
  }) async {
    final doc = pw.Document(
      title: 'AURA SCAN Document',
      creator: 'AURA SCAN',
    );

    if (idCardSinglePage && pages.isNotEmpty) {
      final front = pw.MemoryImage(pages.first);
      final back = pages.length > 1 ? pw.MemoryImage(pages[1]) : null;

      doc.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(36),
          build: (context) {
            return pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Container(
                  height: 250,
                  width: 400,
                  padding: const pw.EdgeInsets.all(6),
                  decoration: pw.BoxDecoration(
                    border: pw.Border.all(
                      color: PdfColors.grey300,
                      width: 0.5,
                    ),
                  ),
                  child: pw.Image(front, fit: pw.BoxFit.contain),
                ),
                if (back != null) ...[
                  pw.SizedBox(height: 36),
                  pw.Container(
                    height: 250,
                    width: 400,
                    padding: const pw.EdgeInsets.all(6),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(
                        color: PdfColors.grey300,
                        width: 0.5,
                      ),
                    ),
                    child: pw.Image(back, fit: pw.BoxFit.contain),
                  ),
                ],
              ],
            );
          },
        ),
      );

      for (var i = 2; i < pages.length; i++) {
        final extraImg = pw.MemoryImage(pages[i]);
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(16),
            build: (_) => pw.Center(
              child: pw.Image(extraImg, fit: pw.BoxFit.contain),
            ),
          ),
        );
      }
    } else {
      for (final pageBytes in pages) {
        final memImg = pw.MemoryImage(pageBytes);
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(16),
            build: (_) => pw.Center(
              child: pw.Image(memImg, fit: pw.BoxFit.contain),
            ),
          ),
        );
      }
    }

    return doc.save();
  }

  static Future<Uint8List> buildExportBytes({
    required List<Uint8List> processedPages,
    required ExportFormat format,
    required CompressionPreset compression,
  }) async {
    final maxBytes = compression.maxBytes;

    if (format == ExportFormat.png) {
      var pngBytes = await compute(
        _encodePngIsolate,
        _EncodePngTask(bytes: processedPages.first, maxDimension: 2000),
      );
      if (maxBytes == null || pngBytes.length <= maxBytes) {
        return pngBytes;
      }
      const dims = [1500, 1200, 960, 740];
      for (final dim in dims) {
        pngBytes = await compute(
          _encodePngIsolate,
          _EncodePngTask(bytes: processedPages.first, maxDimension: dim),
        );
        if (pngBytes.length <= maxBytes) break;
      }
      return pngBytes;
    }

    if (format == ExportFormat.jpg) {
      var jpgBytes = processedPages.first;
      if (maxBytes == null || jpgBytes.length <= maxBytes) {
        return jpgBytes;
      }

      const steps = [
        (74, 1600),
        (58, 1300),
        (44, 1050),
        (32, 840),
      ];
      for (final step in steps) {
        jpgBytes = await processPage(
          originalBytes: processedPages.first,
          filter: ScanFilter.original,
          quarterTurns: 0,
          quality: step.$1,
          maxDimension: step.$2,
        );
        if (jpgBytes.length <= maxBytes) break;
      }
      return jpgBytes;
    }

    final isIdSingle = format == ExportFormat.idCardSinglePagePdf;
    var pdfBytes = await _composePdf(
      processedPages,
      idCardSinglePage: isIdSingle,
    );

    if (maxBytes == null || pdfBytes.length <= maxBytes) {
      return pdfBytes;
    }

    const steps = [
      (72, 1550),
      (56, 1250),
      (42, 980),
      (30, 800),
    ];

    for (final step in steps) {
      final recompressed = <Uint8List>[];
      for (final page in processedPages) {
        recompressed.add(
          await processPage(
            originalBytes: page,
            filter: ScanFilter.original,
            quarterTurns: 0,
            quality: step.$1,
            maxDimension: step.$2,
          ),
        );
      }
      pdfBytes = await _composePdf(
        recompressed,
        idCardSinglePage: isIdSingle,
      );
      if (pdfBytes.length <= maxBytes) break;
    }

    return pdfBytes;
  }
}
