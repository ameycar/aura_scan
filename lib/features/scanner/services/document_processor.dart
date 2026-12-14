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
  // [x0, y0, x1, y1, x2, y2, x3, y3] normalizados 0..1 (TL, TR, BR, BL)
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
  final x0 = (w * 0.20).floor();
  final x1 = (w * 0.80).ceil();
  final y0 = (h * 0.20).floor();
  final y1 = (h * 0.80).ceil();

  var sumR = 0.0;
  var sumG = 0.0;
  var sumB = 0.0;
  var brightCount = 0;

  var totalLum = 0.0;
  var totalSamples = 0;

  for (var y = y0; y < y1; y += 4) {
    final row = y * w;
    for (var x = x0; x < x1; x += 4) {
      final idx = (row + x) * 3;
      final r = rgb[idx];
      final g = rgb[idx + 1];
      final b = rgb[idx + 2];
      final lum = 0.299 * r + 0.587 * g + 0.114 * b;
      totalLum += lum;
      totalSamples++;

      final maxC = math.max(r, math.max(g, b));
      final minC = math.min(r, math.min(g, b));
      if (maxC >= 120 && (maxC - minC) <= 36) {
        sumR += r;
        sumG += g;
        sumB += b;
        brightCount++;
      }
    }
  }

  final avgCenterLum = totalSamples > 0 ? totalLum / totalSamples : 128.0;
  if (brightCount > 25) {
    return (
      (sumR / brightCount).round().clamp(160, 250),
      (sumG / brightCount).round().clamp(160, 250),
      (sumB / brightCount).round().clamp(160, 250),
      avgCenterLum,
    );
  }
  return (240, 240, 240, avgCenterLum);
}

Uint8List _straightenAndTrimIsolate(_StraightenTrimTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null || decoded.width < 24 || decoded.height < 24) {
    return task.bytes;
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
  final centerLum = bgInfo.$4;

  var changed = false;

  // 1. Rotación precisa por ángulo detectado con relleno del color real del papel
  final angleDeg = task.skewAngleDeg;
  if (angleDeg.abs() >= 0.7 && angleDeg.abs() <= 24.0) {
    final theta = -angleDeg * (math.pi / 180.0);
    final cosT = math.cos(theta);
    final sinT = math.sin(theta);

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
          rotated[outIdx] = bgR;
          rotated[outIdx + 1] = bgG;
          rotated[outIdx + 2] = bgB;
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
  }

  // 2. Recorte inteligente de bordes oscuros de mesa/escáner tras enderezar
  var cropL = 0;
  var cropR = w - 1;
  var cropT = 0;
  var cropB = h - 1;

  if (centerLum > 110.0) {
    final darkThresh = math.min(92.0, centerLum * 0.54);
    final maxTrimX = (w * 0.14).floor();
    final maxTrimY = (h * 0.10).floor();

    bool isDarkCol(int x) {
      var dark = 0;
      var total = 0;
      final stepY = math.max(1, h ~/ 120);
      for (var y = 0; y < h; y += stepY) {
        final idx = (y * w + x) * 3;
        final maxC = math.max(rgb[idx], math.max(rgb[idx + 1], rgb[idx + 2]));
        if (maxC < darkThresh) dark++;
        total++;
      }
      return total > 0 && (dark / total) >= 0.42;
    }

    bool isDarkRow(int y) {
      var dark = 0;
      var total = 0;
      final stepX = math.max(1, w ~/ 120);
      for (var x = 0; x < w; x += stepX) {
        final idx = (y * w + x) * 3;
        final maxC = math.max(rgb[idx], math.max(rgb[idx + 1], rgb[idx + 2]));
        if (maxC < darkThresh) dark++;
        total++;
      }
      return total > 0 && (dark / total) >= 0.42;
    }

    while (cropL < maxTrimX && isDarkCol(cropL)) {
      cropL++;
    }
    while ((w - 1 - cropR) < maxTrimX && isDarkCol(cropR)) {
      cropR--;
    }
    while (cropT < maxTrimY && isDarkRow(cropT)) {
      cropT++;
    }
    while ((h - 1 - cropB) < maxTrimY && isDarkRow(cropB)) {
      cropB--;
    }

    if (cropL > 0 || cropR < w - 1 || cropT > 0 || cropB < h - 1) {
      final newW = cropR - cropL + 1;
      final newH = cropB - cropT + 1;
      if (newW >= (w * 0.70) && newH >= (h * 0.75)) {
        changed = true;
      } else {
        cropL = 0;
        cropR = w - 1;
        cropT = 0;
        cropB = h - 1;
      }
    }
  }

  if (!changed) return task.bytes;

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

  return Uint8List.fromList(img.encodeJpg(outImg, quality: 95));
}

img.Image _applyDocumentScannerEnhancement(
  img.Image source,
  ScanFilter filter,
) {
  final w = source.width;
  final h = source.height;
  final scale = source.maxChannelValue > 0 ? 255.0 / source.maxChannelValue : 1.0;

  // 1. Extraer píxeles RGB planos y estimar balance de blancos suave del papel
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
        if (maxC >= 120 && (maxC - minC) <= 34) {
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

  // 2. Mapa fino de iluminación local (por valor máximo de canal para no lavar colores)
  const gridMaxSide = 112;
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

  for (var by = 0; by < bgH; by++) {
    final y0 = (by * h / bgH).floor();
    final y1 = math.max(y0 + 1, ((by + 1) * h / bgH).floor());
    final stepY = math.max(1, (y1 - y0) ~/ 4);

    for (var bx = 0; bx < bgW; bx++) {
      final x0 = (bx * w / bgW).floor();
      final x1 = math.max(x0 + 1, ((bx + 1) * w / bgW).floor());
      final stepX = math.max(1, (x1 - x0) ~/ 4);

      var maxV = 0.0;
      for (var y = y0; y < y1; y += stepY) {
        final row = y * w;
        for (var x = x0; x < x1; x += stepX) {
          final idx = (row + x) * 3;
          final r = srcRgb[idx] * wbR;
          final g = srcRgb[idx + 1] * wbG;
          final b = srcRgb[idx + 2] * wbB;
          final v = math.max(r, math.max(g, b));
          if (v > maxV) maxV = v;
        }
      }
      rawBg[by * bgW + bx] = maxV;
      if (maxV > globalMaxBg) globalMaxBg = maxV;
    }
  }

  var bgMap = _dilateScalarSeparable(rawBg, bgW, bgH, 2);
  bgMap = _boxBlurScalarSeparable(bgMap, bgW, bgH, 2);
  bgMap = _boxBlurScalarSeparable(bgMap, bgW, bgH, 1);

  final minAllowedBg = math.max(46.0, globalMaxBg * 0.28);
  for (var i = 0; i < bgMap.length; i++) {
    if (bgMap[i] < minAllowedBg) bgMap[i] = minAllowedBg;
  }

  // 3. Normalización local + blanqueo selectivo de papel y refuerzo de tinta térmica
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
      final gain = 255.0 / bgVal;
      var nr = (srcRgb[pIdx] * wbR * gain).clamp(0.0, 255.0);
      var ng = (srcRgb[pIdx + 1] * wbG * gain).clamp(0.0, 255.0);
      var nb = (srcRgb[pIdx + 2] * wbB * gain).clamp(0.0, 255.0);

      final maxC = math.max(nr, math.max(ng, nb));
      final minC = math.min(nr, math.min(ng, nb));
      final sat = maxC > 1.0 ? (maxC - minC) / maxC : 0.0;

      switch (filter) {
        case ScanFilter.magicColor:
          // Papel/tinta neutra recibe blanqueo y refuerzo de tinta térmica;
          // logos y fotos a color preservan saturación natural.
          final colorWeight = ((sat - 0.10) / 0.16).clamp(0.0, 1.0);
          final paperWeight = 1.0 - colorWeight;

          final pR = _applyLevels(nr, 54.0, 208.0, 1.34);
          final pG = _applyLevels(ng, 54.0, 208.0, 1.34);
          final pB = _applyLevels(nb, 54.0, 208.0, 1.34);

          var cR = _applyLevels(nr, 16.0, 236.0, 1.06);
          var cG = _applyLevels(ng, 16.0, 236.0, 1.06);
          var cB = _applyLevels(nb, 16.0, 236.0, 1.06);
          final cLum = 0.299 * cR + 0.587 * cG + 0.114 * cB;
          cR = (cLum + (cR - cLum) * 1.22).clamp(0.0, 255.0);
          cG = (cLum + (cG - cLum) * 1.22).clamp(0.0, 255.0);
          cB = (cLum + (cB - cLum) * 1.22).clamp(0.0, 255.0);

          nr = pR * paperWeight + cR * colorWeight;
          ng = pG * paperWeight + cG * colorWeight;
          nb = pB * paperWeight + cB * colorWeight;
          break;
        case ScanFilter.noShadows:
          nr = _applyLevels(nr, 18.0, 228.0, 1.12);
          ng = _applyLevels(ng, 18.0, 228.0, 1.12);
          nb = _applyLevels(nb, 18.0, 228.0, 1.12);
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          nr = (lum + (nr - lum) * 1.08).clamp(0.0, 255.0);
          ng = (lum + (ng - lum) * 1.08).clamp(0.0, 255.0);
          nb = (lum + (nb - lum) * 1.08).clamp(0.0, 255.0);
          break;
        case ScanFilter.grayscalePro:
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          final v = _applyLevels(lum, 50.0, 212.0, 1.30);
          nr = v;
          ng = v;
          nb = v;
          break;
        case ScanFilter.blackAndWhite:
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          final v = _applyLevels(lum, 108.0, 204.0, 1.50);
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

  // 4. Enfoque de 8 vecinos (Unsharp Mask) para letra térmica fina y códigos QR
  final double sharpAmount = switch (filter) {
    ScanFilter.magicColor => 0.62,
    ScanFilter.noShadows => 0.34,
    ScanFilter.grayscalePro => 0.58,
    ScanFilter.blackAndWhite => 0.70,
    ScanFilter.original => 0.0,
  };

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

      final outR = (cR + (cR - avgR) * sharpAmount).round().clamp(0, 255);
      final outG = (cG + (cG - avgG) * sharpAmount).round().clamp(0, 255);
      final outB = (cB + (cB - avgB) * sharpAmount).round().clamp(0, 255);

      result.setPixelRgb(x, y, outR, outG, outB);
    }
  }

  return result;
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

Uint8List _cropPerspectiveIsolate(_CropPerspectiveTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null || task.corners.length != 8) return task.bytes;

  final srcW = decoded.width;
  final srcH = decoded.height;
  if (srcW < 4 || srcH < 4) return task.bytes;

  final x0 = task.corners[0].clamp(0.0, 1.0) * (srcW - 1);
  final y0 = task.corners[1].clamp(0.0, 1.0) * (srcH - 1);
  final x1 = task.corners[2].clamp(0.0, 1.0) * (srcW - 1);
  final y1 = task.corners[3].clamp(0.0, 1.0) * (srcH - 1);
  final x2 = task.corners[4].clamp(0.0, 1.0) * (srcW - 1);
  final y2 = task.corners[5].clamp(0.0, 1.0) * (srcH - 1);
  final x3 = task.corners[6].clamp(0.0, 1.0) * (srcW - 1);
  final y3 = task.corners[7].clamp(0.0, 1.0) * (srcH - 1);

  final topW = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
  final botW = math.sqrt((x2 - x3) * (x2 - x3) + (y2 - y3) * (y2 - y3));
  final leftH = math.sqrt((x3 - x0) * (x3 - x0) + (y3 - y0) * (y3 - y0));
  final rightH = math.sqrt((x2 - x1) * (x2 - x1) + (y2 - y1) * (y2 - y1));

  var outW = math.max(topW, botW).round().clamp(32, task.maxDimension);
  var outH = math.max(leftH, rightH).round().clamp(32, task.maxDimension);

  final rawW = math.max(topW, botW);
  final rawH = math.max(leftH, rightH);
  if (rawW > task.maxDimension || rawH > task.maxDimension) {
    final ratio = task.maxDimension / math.max(rawW, rawH);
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

  if (hMat == null) {
    final minX = [x0, x1, x2, x3].reduce(math.min).round().clamp(0, srcW - 2);
    final maxX =
        [x0, x1, x2, x3].reduce(math.max).round().clamp(minX + 1, srcW - 1);
    final minY = [y0, y1, y2, y3].reduce(math.min).round().clamp(0, srcH - 2);
    final maxY =
        [y0, y1, y2, y3].reduce(math.max).round().clamp(minY + 1, srcH - 1);
    final fallback = img.copyCrop(
      decoded,
      x: minX,
      y: minY,
      width: maxX - minX,
      height: maxY - minY,
    );
    return Uint8List.fromList(img.encodeJpg(fallback, quality: 94));
  }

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

      final r = (srcRgb[i00] * w00 +
              srcRgb[i10] * w10 +
              srcRgb[i01] * w01 +
              srcRgb[i11] * w11)
          .round()
          .clamp(0, 255);
      final g = (srcRgb[i00 + 1] * w00 +
              srcRgb[i10 + 1] * w10 +
              srcRgb[i01 + 1] * w01 +
              srcRgb[i11 + 1] * w11)
          .round()
          .clamp(0, 255);
      final b = (srcRgb[i00 + 2] * w00 +
              srcRgb[i10 + 2] * w10 +
              srcRgb[i01 + 2] * w01 +
              srcRgb[i11 + 2] * w11)
          .round()
          .clamp(0, 255);

      output.setPixelRgb(u, v, r, g, b);
    }
  }

  return Uint8List.fromList(img.encodeJpg(output, quality: 94));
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
  static Future<Uint8List> straightenAndTrim({
    required Uint8List bytes,
    required double skewAngleDeg,
    int maxDimension = 1800,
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
    int quality = 90,
    int maxDimension = 1650,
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
    int maxDimension = 1800,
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
        _EncodePngTask(bytes: processedPages.first, maxDimension: 1800),
      );
      if (maxBytes == null || pngBytes.length <= maxBytes) {
        return pngBytes;
      }
      const dims = [1400, 1150, 920, 720];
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
        (72, 1500),
        (56, 1250),
        (42, 1000),
        (30, 820),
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
      (70, 1450),
      (54, 1200),
      (40, 960),
      (28, 780),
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
