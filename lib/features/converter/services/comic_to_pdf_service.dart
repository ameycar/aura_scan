import 'dart:typed_data';
import 'package:archive/archive.dart';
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

  static bool _isSupportedImageName(String name) {
    final lower = name.toLowerCase();
    if (lower.startsWith('__macosx/') || lower.contains('/._')) return false;
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp');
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
    void Function(String status)? onProgress,
  }) async {
    final sw = Stopwatch()..start();

    if (_isRarSignature(archiveBytes)) {
      throw Exception(
        'Este archivo .cbr está comprimido en formato RAR propietario. '
        'Para convertirlo sin pérdida desde el celular, descomprímelo y guárdalo como .zip o .cbz (con WinRAR o 7-Zip).',
      );
    }

    onProgress?.call('Extrayendo páginas del manga...');
    late Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(archiveBytes);
    } catch (_) {
      throw Exception(
        'No se pudo abrir el archivo. Asegúrate de que sea un .cbz o .zip válido.',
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
        .replaceAll(RegExp(r'\.(cbz|cbr|zip)$', caseSensitive: false), '')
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
