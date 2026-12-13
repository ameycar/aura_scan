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
}

extension ExportFormatInfo on ExportFormat {
  String get label => switch (this) {
        ExportFormat.pdf => 'PDF',
        ExportFormat.idCardSinglePagePdf => 'DNI 1 hoja',
        ExportFormat.jpg => 'JPG',
      };

  String get fileFormat => this == ExportFormat.jpg ? 'JPG' : 'PDF';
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

Float32List _dilateSeparable(
  Float32List src,
  int w,
  int h,
  int radius,
) {
  final temp = Float32List(w * h * 3);
  final dst = Float32List(w * h * 3);

  // Pasada horizontal
  for (var y = 0; y < h; y++) {
    final rowOffset = y * w;
    for (var x = 0; x < w; x++) {
      var maxR = 0.0;
      var maxG = 0.0;
      var maxB = 0.0;
      final xStart = math.max(0, x - radius);
      final xEnd = math.min(w - 1, x + radius);
      for (var k = xStart; k <= xEnd; k++) {
        final idx = (rowOffset + k) * 3;
        if (src[idx] > maxR) maxR = src[idx];
        if (src[idx + 1] > maxG) maxG = src[idx + 1];
        if (src[idx + 2] > maxB) maxB = src[idx + 2];
      }
      final outIdx = (rowOffset + x) * 3;
      temp[outIdx] = maxR;
      temp[outIdx + 1] = maxG;
      temp[outIdx + 2] = maxB;
    }
  }

  // Pasada vertical
  for (var y = 0; y < h; y++) {
    final yStart = math.max(0, y - radius);
    final yEnd = math.min(h - 1, y + radius);
    for (var x = 0; x < w; x++) {
      var maxR = 0.0;
      var maxG = 0.0;
      var maxB = 0.0;
      for (var k = yStart; k <= yEnd; k++) {
        final idx = (k * w + x) * 3;
        if (temp[idx] > maxR) maxR = temp[idx];
        if (temp[idx + 1] > maxG) maxG = temp[idx + 1];
        if (temp[idx + 2] > maxB) maxB = temp[idx + 2];
      }
      final outIdx = (y * w + x) * 3;
      dst[outIdx] = maxR;
      dst[outIdx + 1] = maxG;
      dst[outIdx + 2] = maxB;
    }
  }

  return dst;
}

Float32List _boxBlurSeparable(
  Float32List src,
  int w,
  int h,
  int radius,
) {
  final temp = Float32List(w * h * 3);
  final dst = Float32List(w * h * 3);

  for (var y = 0; y < h; y++) {
    final rowOffset = y * w;
    for (var x = 0; x < w; x++) {
      final xStart = math.max(0, x - radius);
      final xEnd = math.min(w - 1, x + radius);
      final count = (xEnd - xStart + 1).toDouble();
      var sumR = 0.0;
      var sumG = 0.0;
      var sumB = 0.0;
      for (var k = xStart; k <= xEnd; k++) {
        final idx = (rowOffset + k) * 3;
        sumR += src[idx];
        sumG += src[idx + 1];
        sumB += src[idx + 2];
      }
      final outIdx = (rowOffset + x) * 3;
      temp[outIdx] = sumR / count;
      temp[outIdx + 1] = sumG / count;
      temp[outIdx + 2] = sumB / count;
    }
  }

  for (var y = 0; y < h; y++) {
    final yStart = math.max(0, y - radius);
    final yEnd = math.min(h - 1, y + radius);
    final count = (yEnd - yStart + 1).toDouble();
    for (var x = 0; x < w; x++) {
      var sumR = 0.0;
      var sumG = 0.0;
      var sumB = 0.0;
      for (var k = yStart; k <= yEnd; k++) {
        final idx = (k * w + x) * 3;
        sumR += temp[idx];
        sumG += temp[idx + 1];
        sumB += temp[idx + 2];
      }
      final outIdx = (y * w + x) * 3;
      dst[outIdx] = sumR / count;
      dst[outIdx + 1] = sumG / count;
      dst[outIdx + 2] = sumB / count;
    }
  }

  return dst;
}

img.Image _applyDocumentScannerEnhancement(
  img.Image source,
  ScanFilter filter,
) {
  final w = source.width;
  final h = source.height;
  final scale = source.maxChannelValue > 0 ? 255.0 / source.maxChannelValue : 1.0;

  // 1. Extraer píxeles RGB a un buffer plano para máxima velocidad
  final srcRgb = Uint8List(w * h * 3);
  var writePos = 0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final p = source.getPixel(x, y);
      srcRgb[writePos++] = (p.r * scale).round().clamp(0, 255);
      srcRgb[writePos++] = (p.g * scale).round().clamp(0, 255);
      srcRgb[writePos++] = (p.b * scale).round().clamp(0, 255);
    }
  }

  // 2. Estimar mapa de iluminación local del papel (elimina sombras irregulares)
  const gridMaxSide = 72;
  final int bgW;
  final int bgH;
  if (w >= h) {
    bgW = math.min(w, gridMaxSide);
    bgH = math.max(1, (h * bgW / w).round());
  } else {
    bgH = math.min(h, gridMaxSide);
    bgW = math.max(1, (w * bgH / h).round());
  }

  final rawBg = Float32List(bgW * bgH * 3);
  for (var by = 0; by < bgH; by++) {
    final y0 = (by * h / bgH).floor();
    final y1 = math.max(y0 + 1, ((by + 1) * h / bgH).floor());
    final stepY = math.max(1, (y1 - y0) ~/ 4);

    for (var bx = 0; bx < bgW; bx++) {
      final x0 = (bx * w / bgW).floor();
      final x1 = math.max(x0 + 1, ((bx + 1) * w / bgW).floor());
      final stepX = math.max(1, (x1 - x0) ~/ 4);

      var maxR = 0.0;
      var maxG = 0.0;
      var maxB = 0.0;
      for (var y = y0; y < y1; y += stepY) {
        final row = y * w;
        for (var x = x0; x < x1; x += stepX) {
          final idx = (row + x) * 3;
          final r = srcRgb[idx].toDouble();
          final g = srcRgb[idx + 1].toDouble();
          final b = srcRgb[idx + 2].toDouble();
          if (r > maxR) maxR = r;
          if (g > maxG) maxG = g;
          if (b > maxB) maxB = b;
        }
      }
      final bgIdx = (by * bgW + bx) * 3;
      rawBg[bgIdx] = maxR;
      rawBg[bgIdx + 1] = maxG;
      rawBg[bgIdx + 2] = maxB;
    }
  }

  // Dilatación morfológica para saltar sobre texto/recuadros + doble suavizado
  var bgMap = _dilateSeparable(rawBg, bgW, bgH, 4);
  bgMap = _boxBlurSeparable(bgMap, bgW, bgH, 3);
  bgMap = _boxBlurSeparable(bgMap, bgW, bgH, 2);

  for (var i = 0; i < bgMap.length; i++) {
    if (bgMap[i] < 48.0) bgMap[i] = 48.0;
  }

  // 3. Normalizar cada píxel contra su fondo local + curva de contraste y color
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

      final i00 = (y0 * bgW + x0) * 3;
      final i10 = (y0 * bgW + x1) * 3;
      final i01 = (y1 * bgW + x0) * 3;
      final i11 = (y1 * bgW + x1) * 3;

      final w00 = invDx * invDy;
      final w10 = dx * invDy;
      final w01 = invDx * dy;
      final w11 = dx * dy;

      final br = bgMap[i00] * w00 + bgMap[i10] * w10 + bgMap[i01] * w01 + bgMap[i11] * w11;
      final bg = bgMap[i00 + 1] * w00 + bgMap[i10 + 1] * w10 + bgMap[i01 + 1] * w01 + bgMap[i11 + 1] * w11;
      final bb = bgMap[i00 + 2] * w00 + bgMap[i10 + 2] * w10 + bgMap[i01 + 2] * w01 + bgMap[i11 + 2] * w11;

      final pIdx = (rowOffset + x) * 3;
      var nr = (srcRgb[pIdx] * 255.0 / br).clamp(0.0, 255.0);
      var ng = (srcRgb[pIdx + 1] * 255.0 / bg).clamp(0.0, 255.0);
      var nb = (srcRgb[pIdx + 2] * 255.0 / bb).clamp(0.0, 255.0);

      switch (filter) {
        case ScanFilter.magicColor:
          nr = _applyLevels(nr, 26.0, 228.0, 1.12);
          ng = _applyLevels(ng, 26.0, 228.0, 1.12);
          nb = _applyLevels(nb, 26.0, 228.0, 1.12);
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          nr = (lum + (nr - lum) * 1.24).clamp(0.0, 255.0);
          ng = (lum + (ng - lum) * 1.24).clamp(0.0, 255.0);
          nb = (lum + (nb - lum) * 1.24).clamp(0.0, 255.0);
          break;
        case ScanFilter.noShadows:
          nr = _applyLevels(nr, 10.0, 238.0, 1.04);
          ng = _applyLevels(ng, 10.0, 238.0, 1.04);
          nb = _applyLevels(nb, 10.0, 238.0, 1.04);
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          nr = (lum + (nr - lum) * 1.06).clamp(0.0, 255.0);
          ng = (lum + (ng - lum) * 1.06).clamp(0.0, 255.0);
          nb = (lum + (nb - lum) * 1.06).clamp(0.0, 255.0);
          break;
        case ScanFilter.grayscalePro:
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          final v = _applyLevels(lum, 30.0, 226.0, 1.18);
          nr = v;
          ng = v;
          nb = v;
          break;
        case ScanFilter.blackAndWhite:
          final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
          final v = _applyLevels(lum, 92.0, 208.0, 1.38);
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

  // 4. Enfoque (Unsharp Mask ligero) para texto pequeño, tablas y códigos QR
  final double sharpAmount = switch (filter) {
    ScanFilter.magicColor => 0.38,
    ScanFilter.noShadows => 0.22,
    ScanFilter.grayscalePro => 0.35,
    ScanFilter.blackAndWhite => 0.45,
    ScanFilter.original => 0.0,
  };

  final result = img.Image(width: w, height: h);
  for (var y = 0; y < h; y++) {
    final rowOffset = y * w;
    final isEdgeY = y == 0 || y == h - 1;
    for (var x = 0; x < w; x++) {
      final idx = (rowOffset + x) * 3;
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

      final left = idx - 3;
      final right = idx + 3;
      final up = idx - w * 3;
      final down = idx + w * 3;

      final avgR = (enhancedRgb[left] +
              enhancedRgb[right] +
              enhancedRgb[up] +
              enhancedRgb[down]) *
          0.25;
      final avgG = (enhancedRgb[left + 1] +
              enhancedRgb[right + 1] +
              enhancedRgb[up + 1] +
              enhancedRgb[down + 1]) *
          0.25;
      final avgB = (enhancedRgb[left + 2] +
              enhancedRgb[right + 2] +
              enhancedRgb[up + 2] +
              enhancedRgb[down + 2]) *
          0.25;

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

Uint8List _processImageIsolate(_ImageEditTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null) return task.bytes;

  img.Image current = decoded;

  // Limitar resolución extrema para mantener fluidez y peso razonable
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
  static Future<Uint8List> processPage({
    required Uint8List originalBytes,
    required ScanFilter filter,
    required int quarterTurns,
    int quality = 88,
    int maxDimension = 1600,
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
