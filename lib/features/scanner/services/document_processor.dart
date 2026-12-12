import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

enum ScanFilter {
  original,
  enhanced,
  grayscale,
  blackAndWhite,
}

extension ScanFilterLabel on ScanFilter {
  String get label => switch (this) {
        ScanFilter.original => 'Original',
        ScanFilter.enhanced => 'Mejorado',
        ScanFilter.grayscale => 'Grises',
        ScanFilter.blackAndWhite => 'B/N Nítido',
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

  String get fileFormat =>
      this == ExportFormat.jpg ? 'JPG' : 'PDF';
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
  switch (filter) {
    case ScanFilter.original:
      break;
    case ScanFilter.enhanced:
      current = img.adjustColor(
        current,
        contrast: 1.24,
        brightness: 1.04,
        saturation: 1.06,
      );
      break;
    case ScanFilter.grayscale:
      current = img.grayscale(current);
      current = img.adjustColor(current, contrast: 1.22, brightness: 1.03);
      break;
    case ScanFilter.blackAndWhite:
      current = img.grayscale(current);
      current = img.adjustColor(current, contrast: 2.0, brightness: 1.12);
      break;
  }

  return Uint8List.fromList(img.encodeJpg(current, quality: task.quality));
}

class DocumentProcessor {
  static Future<Uint8List> processPage({
    required Uint8List originalBytes,
    required ScanFilter filter,
    required int quarterTurns,
    int quality = 88,
    int maxDimension = 1800,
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

      // Si el usuario añadió páginas extra además de anverso y reverso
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
