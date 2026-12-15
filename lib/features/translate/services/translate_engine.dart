import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'translate_engine_stub.dart'
    if (dart.library.io) 'translate_engine_io.dart' as platform;

class AuraLanguage {
  const AuraLanguage({
    required this.code,
    required this.label,
    required this.shortTag,
  });

  final String code;
  final String label;
  final String shortTag;
}

class TranslationResult {
  const TranslationResult({
    required this.translatedText,
    required this.usedOffline,
    required this.engineLabel,
  });

  final String translatedText;
  final bool usedOffline;
  final String engineLabel;
}

class TranslateEngine {
  static const List<AuraLanguage> languages = [
    AuraLanguage(code: 'es', label: 'Español', shortTag: 'ES'),
    AuraLanguage(code: 'en', label: 'Inglés', shortTag: 'EN'),
    AuraLanguage(code: 'pt', label: 'Portugués', shortTag: 'PT'),
    AuraLanguage(code: 'fr', label: 'Francés', shortTag: 'FR'),
    AuraLanguage(code: 'it', label: 'Italiano', shortTag: 'IT'),
    AuraLanguage(code: 'de', label: 'Alemán', shortTag: 'DE'),
    AuraLanguage(code: 'zh', label: 'Chino', shortTag: 'ZH'),
    AuraLanguage(code: 'ja', label: 'Japonés', shortTag: 'JA'),
    AuraLanguage(code: 'ko', label: 'Coreano', shortTag: 'KO'),
    AuraLanguage(code: 'ru', label: 'Ruso', shortTag: 'RU'),
    AuraLanguage(code: 'ar', label: 'Árabe', shortTag: 'AR'),
    AuraLanguage(code: 'nl', label: 'Neerlandés', shortTag: 'NL'),
  ];

  static AuraLanguage byCode(String code) {
    return languages.firstWhere(
      (l) => l.code == code,
      orElse: () => languages.first,
    );
  }

  static bool get supportsOffline => platform.isOfflineTranslationSupported;

  static Future<bool> isModelDownloaded(String code) =>
      platform.isOfflineModelDownloaded(code);

  static Future<bool> downloadModel(String code) =>
      platform.downloadOfflineModel(code);

  static Future<bool> deleteModel(String code) =>
      platform.deleteOfflineModel(code);

  static String guessLanguageCode(String text) {
    final lower = ' ${text.toLowerCase()} ';
    if (RegExp(r'[\u4e00-\u9fff]').hasMatch(text)) return 'zh';
    if (RegExp(r'[\u3040-\u30ff]').hasMatch(text)) return 'ja';
    if (RegExp(r'[\uac00-\ud7af]').hasMatch(text)) return 'ko';
    if (RegExp(r'[\u0400-\u04ff]').hasMatch(text)) return 'ru';
    if (RegExp(r'[\u0600-\u06ff]').hasMatch(text)) return 'ar';

    var esScore = 0;
    var enScore = 0;
    var ptScore = 0;
    var frScore = 0;

    for (final w in const [
      ' de ',
      ' la ',
      ' el ',
      ' los ',
      ' para ',
      ' factura ',
      ' boleta ',
      ' soles ',
      ' fecha ',
      ' importe ',
    ]) {
      if (lower.contains(w)) esScore++;
    }
    for (final w in const [
      ' the ',
      ' and ',
      ' for ',
      ' with ',
      ' invoice ',
      ' total ',
      ' date ',
      ' amount ',
      ' payment ',
      ' receipt ',
    ]) {
      if (lower.contains(w)) enScore++;
    }
    for (final w in const [
      ' não ',
      ' para ',
      ' com ',
      ' nota ',
      ' valor ',
      ' pagamento ',
      'ção ',
    ]) {
      if (lower.contains(w)) ptScore++;
    }
    for (final w in const [
      ' le ',
      ' les ',
      ' des ',
      ' pour ',
      ' facture ',
      ' montant ',
      ' avec ',
    ]) {
      if (lower.contains(w)) frScore++;
    }

    final best = [
      ('es', esScore),
      ('en', enScore),
      ('pt', ptScore),
      ('fr', frScore),
    ]..sort((a, b) => b.$2.compareTo(a.$2));

    return best.first.$2 > 0 ? best.first.$1 : 'es';
  }

  static Future<TranslationResult> translate({
    required String text,
    required String sourceCode,
    required String targetCode,
    required bool preferOffline,
    required bool allowOnlineFallback,
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return const TranslationResult(
        translatedText: '',
        usedOffline: true,
        engineLabel: 'Sin texto',
      );
    }
    if (sourceCode == targetCode) {
      return TranslationResult(
        translatedText: trimmed,
        usedOffline: true,
        engineLabel: 'Mismo idioma',
      );
    }

    if (preferOffline && supportsOffline) {
      try {
        final offlineText = await platform.translateOfflinePlatform(
          text: trimmed,
          sourceCode: sourceCode,
          targetCode: targetCode,
        );
        return TranslationResult(
          translatedText: offlineText,
          usedOffline: true,
          engineLabel: 'ML Kit Offline (Local)',
        );
      } catch (e) {
        if (!allowOnlineFallback) rethrow;
      }
    }

    if (!allowOnlineFallback) {
      throw Exception(
        'Activa el puente online o usa Android/iOS para traducir sin conexión.',
      );
    }

    final onlineText = await _translateOnlineChunked(
      text: trimmed,
      sourceCode: sourceCode,
      targetCode: targetCode,
    );
    return TranslationResult(
      translatedText: onlineText,
      usedOffline: false,
      engineLabel: 'Puente Online AURA',
    );
  }

  static Future<String> _translateOnlineChunked({
    required String text,
    required String sourceCode,
    required String targetCode,
  }) async {
    final chunks = _splitIntoChunks(text, maxChars: 420);
    final out = <String>[];

    for (final chunk in chunks) {
      if (chunk.trim().isEmpty) {
        out.add('');
        continue;
      }
      final uri = Uri.https(
        'api.mymemory.translated.net',
        '/get',
        {
          'q': chunk,
          'langpair': '$sourceCode|$targetCode',
        },
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) {
        throw Exception('Error de red en traducción online (${resp.statusCode}).');
      }
      final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
      final data = decoded['responseData'] as Map<String, dynamic>?;
      final translated = (data?['translatedText'] as String?) ?? chunk;
      out.add(translated);
    }

    return out.join('\n').trim();
  }

  static List<String> _splitIntoChunks(String text, {required int maxChars}) {
    final lines = text.split('\n');
    final chunks = <String>[];
    final current = StringBuffer();

    for (final line in lines) {
      if (line.length > maxChars) {
        if (current.isNotEmpty) {
          chunks.add(current.toString());
          current.clear();
        }
        for (var i = 0; i < line.length; i += maxChars) {
          final end = (i + maxChars < line.length) ? i + maxChars : line.length;
          chunks.add(line.substring(i, end));
        }
        continue;
      }

      if (current.length + line.length + 1 > maxChars && current.isNotEmpty) {
        chunks.add(current.toString());
        current.clear();
      }
      if (current.isNotEmpty) current.writeln();
      current.write(line);
    }

    if (current.isNotEmpty) {
      chunks.add(current.toString());
    }
    return chunks;
  }

  static Future<Uint8List> buildTranslatedPdf({
    required String title,
    required String sourceLangLabel,
    required String targetLangLabel,
    required String originalText,
    required String translatedText,
    required bool includeOriginal,
  }) async {
    final doc = pw.Document(
      title: title.isEmpty ? 'Traducción AURA SCAN' : title,
      creator: 'AURA SCAN - AURA TRANSLATE',
    );

    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    'AURA TRANSLATE',
                    style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.blue800,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    title.isEmpty ? 'Documento traducido' : title,
                    style: const pw.TextStyle(fontSize: 11),
                  ),
                ],
              ),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    '$sourceLangLabel -> $targetLangLabel',
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.Text(
                    dateStr,
                    style: const pw.TextStyle(
                      fontSize: 9,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.Divider(color: PdfColors.grey400, height: 20),
          pw.Text(
            'Traducción ($targetLangLabel)',
            style: pw.TextStyle(
              fontSize: 12,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.blue900,
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            translatedText,
            style: const pw.TextStyle(fontSize: 11, lineSpacing: 4),
          ),
          if (includeOriginal && originalText.trim().isNotEmpty) ...[
            pw.SizedBox(height: 20),
            pw.Divider(color: PdfColors.grey300),
            pw.SizedBox(height: 8),
            pw.Text(
              'Texto original ($sourceLangLabel)',
              style: pw.TextStyle(
                fontSize: 11,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.grey700,
              ),
            ),
            pw.SizedBox(height: 6),
            pw.Text(
              originalText,
              style: const pw.TextStyle(
                fontSize: 9.5,
                color: PdfColors.grey800,
                lineSpacing: 3,
              ),
            ),
          ],
        ],
      ),
    );

    return doc.save();
  }
}
