import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/converted_document.dart';
import 'office_document_builders.dart';

const String _defaultConvertUrl =
    'https://aurascanoficial.netlify.app/.netlify/functions/aura-convert';

class _CropRequest {
  const _CropRequest({
    required this.sourceBytes,
    required this.ymin,
    required this.xmin,
    required this.ymax,
    required this.xmax,
    required this.cleanPaperBg,
  });

  final Uint8List sourceBytes;
  final double ymin;
  final double xmin;
  final double ymax;
  final double xmax;
  final bool cleanPaperBg;
}

class _CroppedAsset {
  const _CroppedAsset({
    required this.pngBytes,
    required this.width,
    required this.height,
  });

  final Uint8List pngBytes;
  final int width;
  final int height;
}

Uint8List _preparePageForAiIsolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return bytes;
  var work = img.bakeOrientation(decoded);
  const maxSide = 1200;
  if (work.width > maxSide || work.height > maxSide) {
    if (work.width >= work.height) {
      work = img.copyResize(work, width: maxSide);
    } else {
      work = img.copyResize(work, height: maxSide);
    }
  }
  return Uint8List.fromList(img.encodeJpg(work, quality: 78));
}

Uint8List _encodeJpgIsolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return bytes;
  return Uint8List.fromList(img.encodeJpg(img.bakeOrientation(decoded), quality: 88));
}

_CroppedAsset? _cropVisualIsolate(_CropRequest req) {
  final decoded = img.decodeImage(req.sourceBytes);
  if (decoded == null) return null;
  final full = img.bakeOrientation(decoded);
  final fw = full.width;
  final fh = full.height;

  final x0 = (req.xmin.clamp(0.0, 0.98) * fw).round().clamp(0, fw - 2);
  final y0 = (req.ymin.clamp(0.0, 0.98) * fh).round().clamp(0, fh - 2);
  final x1 = (req.xmax.clamp(0.02, 1.0) * fw).round().clamp(x0 + 2, fw);
  final y1 = (req.ymax.clamp(0.02, 1.0) * fh).round().clamp(y0 + 2, fh);

  var cropped = img.copyCrop(
    full,
    x: x0,
    y: y0,
    width: math.max(2, x1 - x0),
    height: math.max(2, y1 - y0),
  );

  const maxCrop = 680;
  if (cropped.width > maxCrop || cropped.height > maxCrop) {
    if (cropped.width >= cropped.height) {
      cropped = img.copyResize(cropped, width: maxCrop);
    } else {
      cropped = img.copyResize(cropped, height: maxCrop);
    }
  }

  if (!req.cleanPaperBg) {
    return _CroppedAsset(
      pngBytes: Uint8List.fromList(img.encodePng(cropped)),
      width: cropped.width,
      height: cropped.height,
    );
  }

  // Limpia fondo claro del papel en firmas y sellos para dejarlos nítidos y transparentes
  final rgba = img.Image(
    width: cropped.width,
    height: cropped.height,
    numChannels: 4,
  );

  var lumSum = 0;
  var borderCount = 0;
  for (var x = 0; x < cropped.width; x++) {
    final pTop = cropped.getPixel(x, 0);
    final pBot = cropped.getPixel(x, cropped.height - 1);
    lumSum += ((pTop.r + pTop.g + pTop.b) ~/ 3) + ((pBot.r + pBot.g + pBot.b) ~/ 3);
    borderCount += 2;
  }
  final avgBg = borderCount > 0 ? (lumSum / borderCount) : 230.0;
  final highCut = (avgBg - 22).clamp(155.0, 232.0);
  final lowCut = (highCut - 48).clamp(90.0, highCut - 12);

  for (var y = 0; y < cropped.height; y++) {
    for (var x = 0; x < cropped.width; x++) {
      final p = cropped.getPixel(x, y);
      final r = p.r.toInt();
      final g = p.g.toInt();
      final b = p.b.toInt();
      final lum = 0.299 * r + 0.587 * g + 0.114 * b;
      final sat = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));

      int alpha;
      if (lum >= highCut && sat < 28) {
        alpha = 0;
      } else if (lum <= lowCut || sat >= 42) {
        alpha = 255;
      } else {
        alpha = (((highCut - lum) / (highCut - lowCut)) * 255)
            .round()
            .clamp(0, 255);
      }
      rgba.setPixelRgba(x, y, r, g, b, alpha);
    }
  }

  return _CroppedAsset(
    pngBytes: Uint8List.fromList(img.encodePng(rgba)),
    width: rgba.width,
    height: rgba.height,
  );
}

class AuraConverterService {
  static String deriveConvertUrl(String configuredCountUrl) {
    final clean = configuredCountUrl.trim();
    if (clean.isEmpty) return _defaultConvertUrl;
    if (clean.contains('/aura-count')) {
      return clean.replaceFirst('/aura-count', '/aura-convert');
    }
    return _defaultConvertUrl;
  }

  static String _stamp() {
    final now = DateTime.now();
    return '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
  }

  static String _safeSlug(String raw) {
    final clean = raw
        .replaceAll(RegExp(r'[^a-zA-Z0-9áéíóúÁÉÍÓÚñÑ _-]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    if (clean.isEmpty) return 'AURA_Doc_${_stamp()}';
    return clean.length > 36 ? clean.substring(0, 36) : clean;
  }

  static Future<List<Uint8List>> rasterizePdfPages(
    Uint8List pdfBytes, {
    int maxPages = 5,
    double dpi = 145,
  }) async {
    final pages = <Uint8List>[];
    await for (final raster in Printing.raster(pdfBytes, dpi: dpi)) {
      pages.add(await raster.toPng());
      if (pages.length >= maxPages) break;
    }
    if (pages.isEmpty) {
      throw Exception('No se pudieron leer páginas del archivo PDF.');
    }
    return pages;
  }

  static Future<ConversionJobResult> convertImagesWithAi({
    required List<Uint8List> pageImages,
    required String targetFormat, // 'docx' | 'xlsx' | 'pptx'
    required String convertUrl,
    required String cloudToken,
    required String preferredModel,
    void Function(String status)? onProgress,
  }) async {
    final sw = Stopwatch()..start();
    final uri = Uri.parse(convertUrl);
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (cloudToken.trim().isNotEmpty) 'X-Aura-App-Token': cloudToken.trim(),
    };

    final convertedPages = <ConvertedPage>[];
    final visualPreviews = <Uint8List>[];
    final visualLabels = <String>[];
    var engineUsed = 'AURA Cloud';
    var tablesCount = 0;
    var blocksCount = 0;

    for (var i = 0; i < pageImages.length; i++) {
      final rawBytes = pageImages[i];
      onProgress?.call(
        pageImages.length > 1
            ? 'Analizando página ${i + 1} de ${pageImages.length} con IA...'
            : 'Analizando texto, tablas, logos y firmas con IA...',
      );

      final prepared = await compute(_preparePageForAiIsolate, rawBytes);
      final resp = await http
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              'imageBase64': base64Encode(prepared),
              'targetFormat': targetFormat,
              if (preferredModel.trim().isNotEmpty &&
                  !preferredModel.contains('2.5-pro'))
                'preferredModel': preferredModel.trim(),
            }),
          )
          .timeout(const Duration(seconds: 32));

      if (resp.statusCode != 200) {
        var msg = 'Error del servidor (${resp.statusCode})';
        try {
          final parsedErr = jsonDecode(resp.body);
          if (parsedErr is Map<String, dynamic> && parsedErr['error'] != null) {
            msg = parsedErr['error'].toString();
          }
        } catch (_) {}
        throw Exception(msg);
      }

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      if (data['ok'] != true) {
        throw Exception(
          (data['error'] as String?) ?? 'La IA no pudo reconstruir el documento.',
        );
      }

      final eng = ((data['engineUsed'] as String?) ?? '').trim();
      if (eng.isNotEmpty) engineUsed = eng;

      final title = ((data['title'] as String?) ?? 'Documento AURA').trim();
      final orientation =
          data['orientation'] == 'landscape' ? 'landscape' : 'portrait';
      final rawBlocks = (data['blocks'] as List<dynamic>?) ?? const [];

      final pageBlocks = <DocBlock>[];
      for (final item in rawBlocks) {
        if (item is! Map<String, dynamic>) continue;
        final typeStr = (item['type'] as String?) ?? 'paragraph';
        final align = (item['align'] as String?) ?? 'left';

        if (typeStr == 'table') {
          final rawRows = (item['rows'] as List<dynamic>?) ?? const [];
          final rows = rawRows
              .whereType<List<dynamic>>()
              .map((r) => r.map((c) => c.toString()).toList())
              .where((r) => r.isNotEmpty)
              .toList();
          if (rows.isNotEmpty) {
            tablesCount++;
            pageBlocks.add(DocBlock(type: DocBlockType.table, rows: rows));
          }
          continue;
        }

        if (typeStr == 'visual' && targetFormat != 'xlsx') {
          final boxRaw = item['box_2d'];
          if (boxRaw is List && boxRaw.length == 4) {
            final y1 = (boxRaw[0] as num?)?.toDouble();
            final x1 = (boxRaw[1] as num?)?.toDouble();
            final y2 = (boxRaw[2] as num?)?.toDouble();
            final x2 = (boxRaw[3] as num?)?.toDouble();
            if (y1 != null && x1 != null && y2 != null && x2 != null) {
              final scale =
                  (y1 <= 1 && x1 <= 1 && y2 <= 1 && x2 <= 1) ? 1.0 : 1000.0;
              final box = ExtractedVisualBox(
                ymin: (math.min(y1, y2) / scale).clamp(0.0, 1.0),
                xmin: (math.min(x1, x2) / scale).clamp(0.0, 1.0),
                ymax: (math.max(y1, y2) / scale).clamp(0.0, 1.0),
                xmax: (math.max(x1, x2) / scale).clamp(0.0, 1.0),
              );
              if (box.width >= 0.03 && box.height >= 0.02) {
                final kindStr = (item['visualKind'] as String?) ?? 'photo';
                final kind = switch (kindStr) {
                  'logo' => VisualAssetKind.logo,
                  'signature' => VisualAssetKind.signature,
                  'stamp' => VisualAssetKind.stamp,
                  _ => VisualAssetKind.photo,
                };
                onProgress?.call('Recortando ${kindStr == 'signature' ? 'firma' : (kindStr == 'stamp' ? 'sello' : 'logo')} en alta resolución...');
                final cropped = await compute(
                  _cropVisualIsolate,
                  _CropRequest(
                    sourceBytes: rawBytes,
                    ymin: box.ymin,
                    xmin: box.xmin,
                    ymax: box.ymax,
                    xmax: box.xmax,
                    cleanPaperBg: kind == VisualAssetKind.signature ||
                        kind == VisualAssetKind.stamp,
                  ),
                );
                if (cropped != null) {
                  final block = DocBlock(
                    type: DocBlockType.visual,
                    visualKind: kind,
                    align: align,
                    box: box,
                    croppedPngBytes: cropped.pngBytes,
                    croppedWidthPx: cropped.width,
                    croppedHeightPx: cropped.height,
                  );
                  pageBlocks.add(block);
                  visualPreviews.add(cropped.pngBytes);
                  visualLabels.add(block.visualKindLabel);
                }
              }
            }
          }
          continue;
        }

        final txt = ((item['text'] as String?) ?? '').trim();
        if (txt.isEmpty) continue;
        final type = switch (typeStr) {
          'heading' => DocBlockType.heading,
          'list_item' => DocBlockType.listItem,
          _ => DocBlockType.paragraph,
        };
        pageBlocks.add(
          DocBlock(
            type: type,
            text: txt,
            level: (item['level'] as num?)?.toInt() ?? 1,
            align: align,
            bold: item['bold'] == true,
          ),
        );
      }

      blocksCount += pageBlocks.length;
      convertedPages.add(
        ConvertedPage(
          title: title,
          orientation: orientation,
          blocks: pageBlocks,
        ),
      );
    }

    final docTitle = convertedPages.isNotEmpty
        ? convertedPages.first.title
        : 'Documento_AURA';
    final slug = _safeSlug(docTitle);

    onProgress?.call('Generando archivo editable...');
    if (targetFormat == 'xlsx') {
      final bytes = ExcelFromPagesBuilder.build(
        convertedPages,
        sheetName: slug,
      );
      return ConversionJobResult(
        files: [
          ConvertedOutputFile(
            bytes: bytes,
            filename: '${slug}_${_stamp()}.xlsx',
            mimeType:
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          ),
        ],
        title: docTitle,
        formatLabel: 'Excel (.xlsx)',
        engineUsed: engineUsed,
        elapsedMs: sw.elapsedMilliseconds,
        tablesCount: tablesCount,
        blocksCount: blocksCount,
      );
    }

    if (targetFormat == 'pptx') {
      final bytes = PptxBuilder.build(convertedPages);
      return ConversionJobResult(
        files: [
          ConvertedOutputFile(
            bytes: bytes,
            filename: '${slug}_${_stamp()}.pptx',
            mimeType:
                'application/vnd.openxmlformats-officedocument.presentationml.presentation',
          ),
        ],
        title: docTitle,
        formatLabel: 'PowerPoint / Canva (.pptx)',
        engineUsed: engineUsed,
        elapsedMs: sw.elapsedMilliseconds,
        visualPreviews: visualPreviews,
        visualLabels: visualLabels,
        tablesCount: tablesCount,
        blocksCount: blocksCount,
        canOpenInCanva: true,
      );
    }

    final bytes = DocxBuilder.build(convertedPages);
    return ConversionJobResult(
      files: [
        ConvertedOutputFile(
          bytes: bytes,
          filename: '${slug}_${_stamp()}.docx',
          mimeType:
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        ),
      ],
      title: docTitle,
      formatLabel: 'Word Editable (.docx)',
      engineUsed: engineUsed,
      elapsedMs: sw.elapsedMilliseconds,
      visualPreviews: visualPreviews,
      visualLabels: visualLabels,
      tablesCount: tablesCount,
      blocksCount: blocksCount,
    );
  }

  static Future<ConversionJobResult> convertDocxToPdf({
    required Uint8List docxBytes,
    required String originalName,
  }) async {
    final sw = Stopwatch()..start();
    final pdfBytes = await DocxToPdfConverter.convert(docxBytes);
    final base = _safeSlug(originalName.replaceAll(RegExp(r'\.docx$', caseSensitive: false), ''));
    return ConversionJobResult(
      files: [
        ConvertedOutputFile(
          bytes: pdfBytes,
          filename: '${base}_${_stamp()}.pdf',
          mimeType: 'application/pdf',
        ),
      ],
      title: base,
      formatLabel: 'PDF desde Word',
      engineUsed: 'Motor local (100 % Offline)',
      elapsedMs: sw.elapsedMilliseconds,
      isPdf: true,
    );
  }

  static Future<ConversionJobResult> convertImagesToPdf({
    required List<Uint8List> images,
  }) async {
    final sw = Stopwatch()..start();
    final pdf = pw.Document(creator: 'AURA SCAN Conversor Pro');
    for (final raw in images) {
      final jpg = await compute(_encodeJpgIsolate, raw);
      final mem = pw.MemoryImage(jpg);
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(16),
          build: (_) => pw.Center(
            child: pw.Image(mem, fit: pw.BoxFit.contain),
          ),
        ),
      );
    }
    final pdfBytes = await pdf.save();
    return ConversionJobResult(
      files: [
        ConvertedOutputFile(
          bytes: pdfBytes,
          filename: 'AURA_Imagenes_${_stamp()}.pdf',
          mimeType: 'application/pdf',
        ),
      ],
      title: '${images.length} ${images.length == 1 ? 'imagen' : 'imágenes'} a PDF',
      formatLabel: 'PDF (${images.length} pág.)',
      engineUsed: 'Motor local (100 % Offline)',
      elapsedMs: sw.elapsedMilliseconds,
      blocksCount: images.length,
      isPdf: true,
    );
  }

  static Future<ConversionJobResult> convertPdfToImages({
    required Uint8List pdfBytes,
    required String originalName,
    required bool asJpg,
  }) async {
    final sw = Stopwatch()..start();
    final pngPages = await rasterizePdfPages(pdfBytes, maxPages: 12, dpi: 150);
    final base = _safeSlug(originalName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), ''));
    final outputs = <ConvertedOutputFile>[];
    final previews = <Uint8List>[];
    final labels = <String>[];

    for (var i = 0; i < pngPages.length; i++) {
      final outBytes =
          asJpg ? await compute(_encodeJpgIsolate, pngPages[i]) : pngPages[i];
      outputs.add(
        ConvertedOutputFile(
          bytes: outBytes,
          filename: '${base}_pag${i + 1}.${asJpg ? 'jpg' : 'png'}',
          mimeType: asJpg ? 'image/jpeg' : 'image/png',
        ),
      );
      if (previews.length < 6) {
        previews.add(outBytes);
        labels.add('Pág. ${i + 1}');
      }
    }

    return ConversionJobResult(
      files: outputs,
      title: base,
      formatLabel: asJpg
          ? 'JPG (${outputs.length} pág.)'
          : 'PNG (${outputs.length} pág.)',
      engineUsed: 'Motor local (100 % Offline)',
      elapsedMs: sw.elapsedMilliseconds,
      visualPreviews: previews,
      visualLabels: labels,
      blocksCount: outputs.length,
    );
  }
}
