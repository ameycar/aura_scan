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

class _FittedEdgeLine {
  const _FittedEdgeLine({
    required this.slope,
    required this.intercept,
    required this.detected,
  });

  final double slope;
  final double intercept;
  final bool detected;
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
        if (maxC >= 125) {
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
    final r = (sumR / brightCount).round().clamp(165, 252);
    final g = (sumG / brightCount).round().clamp(165, 252);
    final b = (sumB / brightCount).round().clamp(165, 252);
    return (r, g, b, paperLum);
  }
  return (242, 242, 242, paperLum);
}

_FittedEdgeLine _fitRobustEdgeLine(
  List<(double, double)> points, {
  required double defaultIntercept,
  required bool pushHigher,
  required double minSpan,
  required double safetyInset,
}) {
  if (points.length < 5) {
    return _FittedEdgeLine(
      slope: 0.0,
      intercept: defaultIntercept,
      detected: false,
    );
  }

  final slopes = <double>[];
  for (var i = 0; i < points.length; i++) {
    for (var j = i + 1; j < points.length; j++) {
      final dt = points[j].$1 - points[i].$1;
      if (dt.abs() < minSpan) continue;
      final s = (points[j].$2 - points[i].$2) / dt;
      if (s.abs() <= 0.42) {
        slopes.add(s);
      }
    }
  }

  double slope = 0.0;
  if (slopes.isNotEmpty) {
    slopes.sort();
    slope = slopes[slopes.length ~/ 2].clamp(-0.36, 0.36);
  }

  final intercepts = <double>[
    for (final p in points) p.$2 - slope * p.$1,
  ]..sort();

  final pct = pushHigher ? 0.78 : 0.22;
  final rawIntercept = intercepts[((intercepts.length - 1) * pct).round()];
  final adjusted =
      pushHigher ? rawIntercept + safetyInset : rawIntercept - safetyInset;

  return _FittedEdgeLine(
    slope: slope,
    intercept: adjusted,
    detected: true,
  );
}

List<double>? _detectPaperQuadCorners(
  Uint8List rgb,
  int w,
  int h,
  int paperR,
  int paperG,
  int paperB,
  double paperLum,
) {
  if (w < 120 || h < 120 || paperLum < 125.0) return null;

  final darkCut = math.min(156.0, paperLum * 0.74);
  const slices = 34;

  bool isOutsidePaper(int x, int y) {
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
    if (satDiff > 44 && colorDist > 42 && lum < paperLum * 0.90) {
      return true;
    }
    return false;
  }

  final leftPts = <(double, double)>[];
  final rightPts = <(double, double)>[];
  final topPts = <(double, double)>[];
  final botPts = <(double, double)>[];

  final maxDepthX = (w * 0.22).floor();
  final maxDepthY = (h * 0.18).floor();
  const consecutivePaper = 5;

  // Escaneo de bordes izquierdo y derecho
  for (var i = 0; i < slices; i++) {
    final y = ((0.06 + 0.88 * (i / (slices - 1))) * (h - 1)).round();

    if (isOutsidePaper(0, y) || isOutsidePaper(1, y)) {
      var streak = 0;
      for (var x = 0; x < maxDepthX; x++) {
        if (!isOutsidePaper(x, y)) {
          streak++;
          if (streak >= consecutivePaper) {
            final edgeX = (x - consecutivePaper + 1).toDouble();
            if (edgeX >= 2.0) leftPts.add((y.toDouble(), edgeX));
            break;
          }
        } else {
          streak = 0;
        }
      }
    }

    if (isOutsidePaper(w - 1, y) || isOutsidePaper(w - 2, y)) {
      var streak = 0;
      for (var x = w - 1; x >= w - 1 - maxDepthX; x--) {
        if (!isOutsidePaper(x, y)) {
          streak++;
          if (streak >= consecutivePaper) {
            final edgeX = (x + consecutivePaper - 1).toDouble();
            if ((w - 1 - edgeX) >= 2.0) rightPts.add((y.toDouble(), edgeX));
            break;
          }
        } else {
          streak = 0;
        }
      }
    }
  }

  // Escaneo de bordes superior e inferior
  for (var i = 0; i < slices; i++) {
    final x = ((0.06 + 0.88 * (i / (slices - 1))) * (w - 1)).round();

    if (isOutsidePaper(x, 0) || isOutsidePaper(x, 1)) {
      var streak = 0;
      for (var y = 0; y < maxDepthY; y++) {
        if (!isOutsidePaper(x, y)) {
          streak++;
          if (streak >= consecutivePaper) {
            final edgeY = (y - consecutivePaper + 1).toDouble();
            if (edgeY >= 2.0) topPts.add((x.toDouble(), edgeY));
            break;
          }
        } else {
          streak = 0;
        }
      }
    }

    if (isOutsidePaper(x, h - 1) || isOutsidePaper(x, h - 2)) {
      var streak = 0;
      for (var y = h - 1; y >= h - 1 - maxDepthY; y--) {
        if (!isOutsidePaper(x, y)) {
          streak++;
          if (streak >= consecutivePaper) {
            final edgeY = (y + consecutivePaper - 1).toDouble();
            if ((h - 1 - edgeY) >= 2.0) botPts.add((x.toDouble(), edgeY));
            break;
          }
        } else {
          streak = 0;
        }
      }
    }
  }

  final insetX = math.max(2.5, w * 0.004);
  final insetY = math.max(2.5, h * 0.004);

  final leftLine = _fitRobustEdgeLine(
    leftPts,
    defaultIntercept: 0.0,
    pushHigher: true,
    minSpan: h * 0.10,
    safetyInset: insetX,
  );
  final rightLine = _fitRobustEdgeLine(
    rightPts,
    defaultIntercept: (w - 1).toDouble(),
    pushHigher: false,
    minSpan: h * 0.10,
    safetyInset: insetX,
  );
  final topLine = _fitRobustEdgeLine(
    topPts,
    defaultIntercept: 0.0,
    pushHigher: true,
    minSpan: w * 0.10,
    safetyInset: insetY,
  );
  final botLine = _fitRobustEdgeLine(
    botPts,
    defaultIntercept: (h - 1).toDouble(),
    pushHigher: false,
    minSpan: w * 0.10,
    safetyInset: insetY,
  );

  if (!leftLine.detected &&
      !rightLine.detected &&
      !topLine.detected &&
      !botLine.detected) {
    return null;
  }

  (double, double) intersect(_FittedEdgeLine vEdge, _FittedEdgeLine hEdge) {
    final denom = 1.0 - vEdge.slope * hEdge.slope;
    if (denom.abs() < 1e-6) {
      return (vEdge.intercept, hEdge.intercept);
    }
    final x = (vEdge.slope * hEdge.intercept + vEdge.intercept) / denom;
    final y = hEdge.slope * x + hEdge.intercept;
    return (
      x.clamp(0.0, (w - 1).toDouble()),
      y.clamp(0.0, (h - 1).toDouble()),
    );
  }

  final tl = intersect(leftLine, topLine);
  final tr = intersect(rightLine, topLine);
  final br = intersect(rightLine, botLine);
  final bl = intersect(leftLine, botLine);

  final topW = tr.$1 - tl.$1;
  final botW = br.$1 - bl.$1;
  final leftH = bl.$2 - tl.$2;
  final rightH = br.$2 - tr.$2;

  if (topW < w * 0.62 ||
      botW < w * 0.62 ||
      leftH < h * 0.62 ||
      rightH < h * 0.62) {
    return null;
  }

  final maxShift = [
    tl.$1,
    tl.$2,
    (w - 1) - tr.$1,
    tr.$2,
    (w - 1) - br.$1,
    (h - 1) - br.$2,
    bl.$1,
    (h - 1) - bl.$2,
  ].reduce(math.max);

  if (maxShift < 4.0) return null;

  return <double>[
    (tl.$1 / (w - 1)).clamp(0.0, 1.0),
    (tl.$2 / (h - 1)).clamp(0.0, 1.0),
    (tr.$1 / (w - 1)).clamp(0.0, 1.0),
    (tr.$2 / (h - 1)).clamp(0.0, 1.0),
    (br.$1 / (w - 1)).clamp(0.0, 1.0),
    (br.$2 / (h - 1)).clamp(0.0, 1.0),
    (bl.$1 / (w - 1)).clamp(0.0, 1.0),
    (bl.$2 / (h - 1)).clamp(0.0, 1.0),
  ];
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

  // 1. Rectificación real de 4 esquinas por regresión de contorno de papel
  final quad = _detectPaperQuadCorners(rgb, w, h, bgR, bgG, bgB, paperLum);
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

  // 2. Si los bordes externos ya eran limpios, rotar por inclinación de líneas
  //    y rellenar las cuñas con blanco de papel puro (nunca gris/negro).
  final angleDeg = task.skewAngleDeg;
  if (angleDeg.abs() >= 0.9 && angleDeg.abs() <= 24.0) {
    final theta = -angleDeg * (math.pi / 180.0);
    final cosT = math.cos(theta);
    final sinT = math.sin(theta);

    // Ligeramente más claro que el promedio del papel para evitar sombras al filtrar
    final fillR = math.min(255, bgR + 18);
    final fillG = math.min(255, bgG + 18);
    final fillB = math.min(255, bgB + 18);

    final outImg = img.Image(width: w, height: h);
    final cx = (w - 1) * 0.5;
    final cy = (h - 1) * 0.5;
    final maxX = w - 1.001;
    final maxY = h - 1.001;

    for (var v = 0; v < h; v++) {
      final dv = v - cy;
      final sinDv = dv * sinT;
      final cosDv = dv * cosT;

      for (var u = 0; u < w; u++) {
        final du = u - cx;
        final sx = cx + du * cosT + sinDv;
        final sy = cy - du * sinT + cosDv;

        if (sx < 0.0 || sx > maxX || sy < 0.0 || sy > maxY) {
          outImg.setPixelRgb(u, v, fillR, fillG, fillB);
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

        outImg.setPixelRgb(
          u,
          v,
          (rgb[i00] * w00 +
                  rgb[i10] * w10 +
                  rgb[i01] * w01 +
                  rgb[i11] * w11)
              .round()
              .clamp(0, 255),
          (rgb[i00 + 1] * w00 +
                  rgb[i10 + 1] * w10 +
                  rgb[i01 + 1] * w01 +
                  rgb[i11 + 1] * w11)
              .round()
              .clamp(0, 255),
          (rgb[i00 + 2] * w00 +
                  rgb[i10 + 2] * w10 +
                  rgb[i01 + 2] * w01 +
                  rgb[i11 + 2] * w11)
              .round()
              .clamp(0, 255),
        );
      }
    }

    return StraightenResult(
      bytes: Uint8List.fromList(img.encodeJpg(outImg, quality: 96)),
      didPerspectiveWarp: false,
      correctedSkewDeg: angleDeg,
    );
  }

  return StraightenResult(
    bytes: task.bytes,
    didPerspectiveWarp: false,
    correctedSkewDeg: 0.0,
  );
}

/// Limpia a blanco puro cualquier cuña, sombra o filo oscuro pegado al marco
/// exterior del documento (hasta 5.5% de profundidad), protegiendo texto y QR.
void _cleanBorderStains(Uint8List rgb, int w, int h) {
  if (w < 64 || h < 64) return;

  // Verificar que se trate de un documento de papel claro (no una tarjeta negra)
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

  final maxDepthX = math.min(95, (w * 0.055).round());
  final maxDepthY = math.min(95, (h * 0.055).round());
  final maxComponentSize = (w * h * 0.07).round();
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

  bool isNonWhite(int p) {
    final idx = p * 3;
    return rgb[idx] < 235 || rgb[idx + 1] < 235 || rgb[idx + 2] < 235;
  }

  final visited = Uint8List(w * h);

  void processSeed(int startX, int startY) {
    final startIdx = startY * w + startX;
    if (visited[startIdx] != 0 || !isNonWhite(startIdx)) return;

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
        if (visited[n] == 0 && inBand(nx, cy) && isNonWhite(n)) {
          visited[n] = 1;
          component.add(n);
        }
      }
      if (cx + 1 < w) {
        final nx = cx + 1;
        final n = curr + 1;
        if (visited[n] == 0 && inBand(nx, cy) && isNonWhite(n)) {
          visited[n] = 1;
          component.add(n);
        }
      }
      if (cy > 0) {
        final ny = cy - 1;
        final n = curr - w;
        if (visited[n] == 0 && inBand(cx, ny) && isNonWhite(n)) {
          visited[n] = 1;
          component.add(n);
        }
      }
      if (cy + 1 < h) {
        final ny = cy + 1;
        final n = curr + w;
        if (visited[n] == 0 && inBand(cx, ny) && isNonWhite(n)) {
          visited[n] = 1;
          component.add(n);
        }
      }
    }

    if (overflow) return;
    final avgLum = sumLum / component.length;
    final hitsWallHeavily =
        wallCount > (rimCount * 0.75) && maxDistFromEdge >= (maxDepthX - 2);
    if (hitsWallHeavily) return;

    // Solo blanquear si es una franja/cuña de borde, un filo delgado o sombra gris
    final shouldClean = rimCount >= minEdgeSpan ||
        maxDistFromEdge <= 7 ||
        avgLum >= 70.0;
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

  // Mapa de iluminación local más ceñido (radius 1 + percentil 92) para seguir
  // sombras en los bordes curvos del papel sin arrastrar blanco sobre ellas.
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

          final pR = _applyLevels(nr, 22.0, 236.0, 3.15);
          final pG = _applyLevels(ng, 22.0, 236.0, 3.15);
          final pB = _applyLevels(nb, 22.0, 236.0, 3.15);

          var cR = _applyLevels(nr, 16.0, 244.0, 1.32);
          var cG = _applyLevels(ng, 16.0, 244.0, 1.32);
          var cB = _applyLevels(nb, 16.0, 244.0, 1.32);
          final cLum = 0.299 * cR + 0.587 * cG + 0.114 * cB;
          cR = (cLum + (cR - cLum) * 1.20).clamp(0.0, 255.0);
          cG = (cLum + (cG - cLum) * 1.20).clamp(0.0, 255.0);
          cB = (cLum + (cB - cLum) * 1.20).clamp(0.0, 255.0);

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
          final v = _applyLevels(lum, 24.0, 236.0, 3.15);
          nr = v;
          ng = v;
          nb = v;
          break;
        case ScanFilter.blackAndWhite:
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          final v = _applyLevels(lum, 58.0, 228.0, 3.80);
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

  // Limpiar sombras/cuñas residuales conectadas al marco exterior
  _cleanBorderStains(enhancedRgb, w, h);

  // Enfoque con umbral para texto y QR nítidos sin ruido en el papel blanco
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
