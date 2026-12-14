import 'dart:typed_data';
import '../../intelligence/models/extracted_document_data.dart';
import '../../intelligence/services/document_intelligence.dart';
import '../models/aura_document.dart';

class DuplicateMatch {
  const DuplicateMatch({
    required this.existingDocument,
    required this.reason,
  });

  final AuraDocument existingDocument;
  final String reason;
}

class DuplicateDetector {
  /// Huella rápida y determinista compatible con Android, iOS y Web JS
  static String computeContentHash(Uint8List bytes) {
    var h1 = 0x811c9dc5;
    var h2 = 0x01000193;
    final step = bytes.length > 65536 ? bytes.length ~/ 32768 : 1;
    for (var i = 0; i < bytes.length; i += step) {
      final b = bytes[i];
      h1 = ((h1 ^ b) * 0x01000193) & 0xFFFFFFFF;
      h2 = ((h2 + b + (i & 0xFF)) * 0x85ebca6b) & 0xFFFFFFFF;
    }
    return '${bytes.length}_${h1.toRadixString(16)}_${h2.toRadixString(16)}';
  }

  static Set<String> _tokenize(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^\w\sáéíóúñ]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 3)
        .toSet();
  }

  static double _jaccardSimilarity(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    final inter = a.intersection(b).length;
    final union = a.union(b).length;
    if (union == 0) return 0.0;
    return inter / union;
  }

  static bool _sameDay(DateTime? a, DateTime? b) {
    if (a == null || b == null) return false;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  static DuplicateMatch? findCandidate({
    required List<AuraDocument> existingDocs,
    String? contentHash,
    String ocrText = '',
    ExtractedDocumentData? extracted,
    String? excludeDocId,
  }) {
    final incomingTokens = _tokenize(ocrText);

    for (final doc in existingDocs) {
      if (excludeDocId != null && doc.id == excludeDocId) continue;

      // 1. Coincidencia exacta por huella de archivo
      if (contentHash != null &&
          contentHash.isNotEmpty &&
          doc.contentHash.isNotEmpty &&
          doc.contentHash == contentHash) {
        return DuplicateMatch(
          existingDocument: doc,
          reason: 'Archivo idéntico ya guardado en tu bóveda.',
        );
      }

      // 2. Coincidencia financiera (mismo RUC/emisor + monto + fecha)
      if (doc.ocrText.trim().isNotEmpty && extracted != null) {
        final other = DocumentIntelligence.analyze(
          doc.ocrText,
          fallbackCategory: doc.category,
        );
        final sameAmount = extracted.totalAmount != null &&
            other.totalAmount != null &&
            (extracted.totalAmount! - other.totalAmount!).abs() < 0.01;
        final sameTax = extracted.taxId != null &&
            other.taxId != null &&
            extracted.taxId == other.taxId;
        final sameVendor = extracted.vendor != null &&
            other.vendor != null &&
            extracted.vendor!.toLowerCase() == other.vendor!.toLowerCase();
        final sameDate = _sameDay(extracted.detectedDate, other.detectedDate);

        if (sameAmount && (sameTax || sameVendor) && sameDate) {
          return DuplicateMatch(
            existingDocument: doc,
            reason:
                'Comprobante repetido (${extracted.formattedAmount}, misma fecha y emisor).',
          );
        }

        // 3. Similitud alta de texto OCR (> 82 %)
        if (incomingTokens.length >= 12) {
          final otherTokens = _tokenize(doc.ocrText);
          if (otherTokens.length >= 12 &&
              _jaccardSimilarity(incomingTokens, otherTokens) >= 0.82) {
            return DuplicateMatch(
              existingDocument: doc,
              reason: 'El texto OCR coincide en más de 82 % con este archivo.',
            );
          }
        }
      }
    }

    return null;
  }

  static List<DuplicateMatch> scanVaultForDuplicates(List<AuraDocument> docs) {
    final found = <DuplicateMatch>[];
    final seenIds = <String>{};

    for (var i = 0; i < docs.length; i++) {
      final current = docs[i];
      if (seenIds.contains(current.id)) continue;

      final previous = docs.sublist(0, i);
      final extracted = current.ocrText.trim().isNotEmpty
          ? DocumentIntelligence.analyze(
              current.ocrText,
              fallbackCategory: current.category,
            )
          : null;

      final match = findCandidate(
        existingDocs: previous,
        contentHash: current.contentHash,
        ocrText: current.ocrText,
        extracted: extracted,
        excludeDocId: current.id,
      );

      if (match != null) {
        seenIds.add(current.id);
        found.add(
          DuplicateMatch(
            existingDocument: current,
            reason: 'Duplicado de "${match.existingDocument.title}" (${match.reason})',
          ),
        );
      }
    }

    return found;
  }
}
