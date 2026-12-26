import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

enum ComicPageSizeMode {
  original,
  a5,
  a4,
}

class ComicPdfResult {
  const ComicPdfResult({
    required this.bytes,
    required this.filename,
    required this.title,
    required this.pageCount,
    required this.elapsedMs,
    required this.pageModeLabel,
  });

  final Uint8List bytes;
  final String filename;
  final String title;
  final int pageCount;
  final int elapsedMs;
  final String pageModeLabel;
}

class ComicToPdfService {
  static const MethodChannel _cbrChannel =
      MethodChannel('com.aurascan.aura_scan/cbr');

  static bool _isRarSignature(Uint8List bytes) {
    // Firma RAR4/RAR5: "Rar!\x1A\x07"
    return bytes.length >= 6 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x61 &&
        bytes[2] == 0x72 &&
        bytes[3] == 0x21 &&
        bytes[4] == 0x1A &&
        bytes[5] == 0x07;
  }

  static bool _isRar5Signature(Uint8List bytes) {
    // Firma RAR5: "Rar!\x1A\x07\x01\x00"
    return bytes.length >= 8 &&
        _isRarSignature(bytes) &&
        bytes[6] == 0x01 &&
        bytes[7] == 0x00;
  }

  static Future<Uint8List> _convertRarBytesToZipAndroid(
    Uint8List rarBytes,
    void Function(String status)? onProgress,
  ) async {
    if (_isRar5Signature(rarBytes)) {
      throw Exception(
        'Este .cbr usa compresión RAR5. Reempaquétalo como .zip o .cbz desde WinRAR/RAR para convertirlo sin pérdida.',
      );
    }

    if (kIsWeb || !Platform.isAndroid) {
      throw Exception(
        'La descompresión nativa de .cbr (RAR) solo está disponible en la app Android. En Web usa .cbz o .zip.',
      );
    }

    onProgress?.call('Descomprimiendo archivo .cbr (RAR) en Android...');
    final ts = DateTime.now().millisecondsSinceEpoch;
    final tempDir = Directory.systemTemp;
    final inputFile = File('${tempDir.path}/aura_in_$ts.cbr');
    final outputFile = File('${tempDir.path}/aura_out_$ts.zip');

    try {
      await inputFile.writeAsBytes(rarBytes, flush: true);
      await _cbrChannel.invokeMethod<int>('extractRarToZip', {
        'inputPath': inputFile.path,
        'outputPath': outputFile.path,
      });

      if (!await outputFile.exists()) {
        throw Exception('No se pudo generar el paquete temporal del manga.');
      }
      return await outputFile.readAsBytes();
    } on PlatformException catch (e) {
      throw Exception(e.message ?? 'Error al descomprimir el archivo .cbr.');
    } finally {
      if (await inputFile.exists()) {
        await inputFile.delete();
      }
      if (await outputFile.exists()) {
        await outputFile.delete();
      }
    }
  }

  static bool _isSupportedImageName(String name) {
    final lower = name.toLowerCase();
    if (lower.startsWith('__macosx/') || lower.contains('/._')) return false;
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp');
  }

  static String _pdfSafe(String text) {
    final normalized = text
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('‘', "'")
        .replaceAll('’', "'")
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('…', '...');
    final buf = StringBuffer();
    for (final rune in normalized.runes) {
      if (rune == 9 || rune == 10 || (rune >= 32 && rune <= 255)) {
        buf.writeCharCode(rune);
      }
    }
    return buf.toString().trim();
  }

  static int _naturalCompare(String a, String b) {
    final reg = RegExp(r'(\d+|\D+)');
    final aParts = reg.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final bParts = reg.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final len = aParts.length < bParts.length ? aParts.length : bParts.length;
    for (var i = 0; i < len; i++) {
      final ap = aParts[i];
      final bp = bParts[i];
      final an = int.tryParse(ap);
      final bn = int.tryParse(bp);
      if (an != null && bn != null) {
        final cmp = an.compareTo(bn);
        if (cmp != 0) return cmp;
      } else {
        final cmp = ap.compareTo(bp);
        if (cmp != 0) return cmp;
      }
    }
    return aParts.length.compareTo(bParts.length);
  }

  static Uint8List _ensurePdfCompatibleBytes(String filename, Uint8List raw) {
    final lower = filename.toLowerCase();
    // JPG y PNG entran directo sin recomprimir (0% pérdida de calidad)
    if (lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png')) {
      return raw;
    }
    // Si viene en WEBP, lo convertimos a PNG sin pérdida
    final decoded = img.decodeImage(raw);
    if (decoded == null) return raw;
    return Uint8List.fromList(img.encodePng(decoded));
  }

  static PdfPageFormat _resolvePageFormat(
    Uint8List imageBytes,
    ComicPageSizeMode mode,
  ) {
    if (mode == ComicPageSizeMode.a5) return PdfPageFormat.a5;
    if (mode == ComicPageSizeMode.a4) return PdfPageFormat.a4;

    // Modo original: usa la relación de aspecto exacta de la imagen
    try {
      final decoded = img.decodeImage(imageBytes);
      if (decoded != null && decoded.width > 0 && decoded.height > 0) {
        const baseWidthPt = 420.0; // ~A5 ancho en puntos PDF
        final heightPt = baseWidthPt * (decoded.height / decoded.width);
        return PdfPageFormat(baseWidthPt, heightPt, marginAll: 0);
      }
    } catch (_) {}
    return PdfPageFormat.a5.copyWith(
      marginTop: 0,
      marginBottom: 0,
      marginLeft: 0,
      marginRight: 0,
    );
  }

  static Future<ComicPdfResult> convertArchiveToPdf({
    required Uint8List archiveBytes,
    required String originalName,
    required ComicPageSizeMode pageMode,
    Uint8List? customCoverBytes,
    String? dedicationTitle,
    String? dedicationText,
    String? dedicationFooter,
    void Function(String status)? onProgress,
  }) async {
    final sw = Stopwatch()..start();

    var zipBytes = archiveBytes;
    if (_isRarSignature(archiveBytes)) {
      zipBytes = await _convertRarBytesToZipAndroid(archiveBytes, onProgress);
    }

    onProgress?.call('Extrayendo páginas del manga...');
    late Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (_) {
      throw Exception(
        'No se pudo abrir el archivo. Asegúrate de que sea un .cbr, .cbz o .zip válido.',
      );
    }

    final imageEntries = archive.files
        .where((f) => f.isFile && _isSupportedImageName(f.name))
        .toList()
      ..sort((a, b) => _naturalCompare(a.name, b.name));

    if (imageEntries.isEmpty) {
      throw Exception(
        'No se encontraron imágenes (JPG/PNG/WEBP) dentro del archivo.',
      );
    }

    final doc = pw.Document(creator: 'AURA SCAN Manga PDF');
    var addedPages = 0;

    // 1. Portada personalizada opcional
    if (customCoverBytes != null && customCoverBytes.isNotEmpty) {
      onProgress?.call('Añadiendo portada personalizada...');
      final coverMem = pw.MemoryImage(customCoverBytes);
      final coverFmt = _resolvePageFormat(customCoverBytes, pageMode);
      doc.addPage(
        pw.Page(
          pageFormat: coverFmt,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Center(
            child: pw.Image(coverMem, fit: pw.BoxFit.contain),
          ),
        ),
      );
      addedPages++;
    }

    // 2. Hoja de dedicatoria opcional (antes de la página 1 del manga)
    final safeTitle = _pdfSafe(dedicationTitle ?? '');
    final safeBody = _pdfSafe(dedicationText ?? '');
    final safeFooter = _pdfSafe(dedicationFooter ?? '');
    if (safeTitle.isNotEmpty || safeBody.isNotEmpty || safeFooter.isNotEmpty) {
      onProgress?.call('Diseñando hoja de dedicatoria...');
      final firstRaw = Uint8List.fromList(imageEntries.first.content as List<int>);
      final dedFmt = _resolvePageFormat(firstRaw, pageMode);
      final isLarge = dedFmt.width >= 520;

      doc.addPage(
        pw.Page(
          pageFormat: dedFmt,
          margin: pw.EdgeInsets.all(isLarge ? 42 : 28),
          build: (_) => pw.Container(
            width: double.infinity,
            height: double.infinity,
            padding: pw.EdgeInsets.all(isLarge ? 30 : 20),
            decoration: pw.BoxDecoration(
              border: pw.Border.all(color: PdfColors.grey500, width: 1.0),
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
            ),
            child: pw.Column(
              mainAxisAlignment: pw.MainAxisAlignment.center,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                if (safeTitle.isNotEmpty) ...[
                  pw.Text(
                    safeTitle,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: isLarge ? 22 : 17,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.grey900,
                    ),
                  ),
                  pw.SizedBox(height: 12),
                  pw.Container(
                    width: 64,
                    height: 1.2,
                    color: PdfColors.grey600,
                  ),
                  pw.SizedBox(height: 18),
                ],
                if (safeBody.isNotEmpty)
                  pw.Text(
                    safeBody,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: isLarge ? 14 : 11.5,
                      fontStyle: pw.FontStyle.italic,
                      lineSpacing: 5,
                      color: PdfColors.grey800,
                    ),
                  ),
                if (safeFooter.isNotEmpty) ...[
                  pw.SizedBox(height: 26),
                  pw.Text(
                    safeFooter,
                    textAlign: pw.TextAlign.center,
                    style: pw.TextStyle(
                      fontSize: isLarge ? 12 : 10,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
      addedPages++;
    }

    // 3. Páginas del manga sin pérdida de calidad
    final total = imageEntries.length;
    for (var i = 0; i < total; i++) {
      final entry = imageEntries[i];
      if (i == 0 || (i + 1) % 10 == 0 || i == total - 1) {
        onProgress?.call('Armando PDF sin pérdida: página ${i + 1} de $total...');
        await Future<void>.delayed(Duration.zero);
      }

      final raw = Uint8List.fromList(entry.content as List<int>);
      if (raw.isEmpty) continue;

      final compatible = _ensurePdfCompatibleBytes(entry.name, raw);
      final memImage = pw.MemoryImage(compatible);
      final pageFmt = _resolvePageFormat(compatible, pageMode);

      doc.addPage(
        pw.Page(
          pageFormat: pageFmt,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Center(
            child: pw.Image(memImage, fit: pw.BoxFit.contain),
          ),
        ),
      );
      addedPages++;
    }

    onProgress?.call('Finalizando archivo PDF imprimible...');
    final pdfBytes = await doc.save();
    sw.stop();

    final baseName = originalName
        .replaceAll(RegExp(r'\.(cbz|cbr|zip|rar)$', caseSensitive: false), '')
        .trim();
    final safeName = baseName.isNotEmpty ? baseName : 'Manga_AURA';
    final modeLabel = switch (pageMode) {
      ComicPageSizeMode.original => 'Original (0 % pérdida)',
      ComicPageSizeMode.a5 => 'A5 Imprimible',
      ComicPageSizeMode.a4 => 'A4 Imprimible',
    };

    return ComicPdfResult(
      bytes: pdfBytes,
      filename: '$safeName.pdf',
      title: safeName,
      pageCount: addedPages,
      elapsedMs: sw.elapsedMilliseconds,
      pageModeLabel: modeLabel,
    );
  }
}
