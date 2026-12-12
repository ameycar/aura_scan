import '../../documents/models/aura_document.dart';
import '../../documents/providers/documents_provider.dart';
import '../../finance/models/finance_transaction.dart';
import '../../finance/providers/finance_provider.dart';

class AssistantMessage {
  const AssistantMessage({
    required this.isUser,
    required this.text,
    required this.timestamp,
    this.sources = const [],
  });

  final bool isUser;
  final String text;
  final DateTime timestamp;
  final List<AuraDocument> sources;
}

class AuraAssistantEngine {
  static const List<String> quickPrompts = [
    '¿Cuánto gasté este mes?',
    '¿En qué categoría gasto más?',
    'Resumen de mi bóveda',
    'Buscar facturas',
  ];

  static AssistantMessage answer({
    required String query,
    required List<AuraDocument> documents,
    required List<FinanceTransaction> transactions,
  }) {
    final clean = query.trim();
    final lower = clean.toLowerCase();
    final now = DateTime.now();

    // 1. Consultas financieras
    if (_matchesAny(lower, [
      'gast',
      'ingres',
      'balance',
      'dinero',
      'cuanto',
      'cuánto',
      'finanz',
      'mes',
      'categor',
    ])) {
      final summary = computeFinanceSummary(transactions, FinancePeriod.month);
      if (summary.filteredTransactions.isEmpty) {
        return AssistantMessage(
          isUser: false,
          timestamp: now,
          text:
              'Aún no tienes movimientos confirmados este mes.\n\nCuando escanees una factura o recibo, activa la opción "Registrar en Finanzas" en la pantalla de revisión (o agrega un movimiento manual en la pestaña Finanzas).',
        );
      }

      final topCategory = summary.categoryExpenses.isNotEmpty
          ? summary.categoryExpenses.entries.first
          : null;

      final linkedDocs = <AuraDocument>[];
      for (final tx in summary.filteredTransactions) {
        if (tx.documentId == null) continue;
        for (final doc in documents) {
          if (doc.id == tx.documentId && !linkedDocs.any((d) => d.id == doc.id)) {
            linkedDocs.add(doc);
          }
        }
      }

      final buffer = StringBuffer()
        ..writeln('Resumen financiero de este mes (100 % local):')
        ..writeln('• Gastos: S/ ${summary.totalExpenses.toStringAsFixed(2)}')
        ..writeln('• Ingresos: S/ ${summary.totalIncome.toStringAsFixed(2)}')
        ..writeln('• Balance: S/ ${summary.balance.toStringAsFixed(2)}')
        ..writeln('• Movimientos: ${summary.filteredTransactions.length}');

      if (topCategory != null) {
        buffer.writeln(
          '\nMayor gasto por categoría: ${topCategory.key} (S/ ${topCategory.value.toStringAsFixed(2)}).',
        );
      }

      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text: buffer.toString().trim(),
        sources: linkedDocs.take(4).toList(),
      );
    }

    // 2. Resumen general de la bóveda
    if (_matchesAny(lower, [
      'resumen',
      'bóveda',
      'boveda',
      'espacio',
      'cuantos documentos',
      'cuántos documentos',
      'almacenamiento',
    ])) {
      final totalStorage = formatTotalStorage(documents);
      final ocrCount =
          documents.where((d) => d.ocrText.trim().isNotEmpty).length;

      final byCat = <String, int>{};
      for (final doc in documents) {
        byCat[doc.category] = (byCat[doc.category] ?? 0) + 1;
      }

      final catSummary = byCat.isEmpty
          ? 'Ninguna todavía.'
          : byCat.entries.map((e) => '${e.key}: ${e.value}').join(' • ');

      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text: 'Estado actual de tu bóveda local:\n'
            '• Documentos guardados: ${documents.length}\n'
            '• Indexados con OCR: $ocrCount\n'
            '• Espacio ocupado: $totalStorage\n'
            '• Por carpeta: $catSummary',
        sources: documents.take(3).toList(),
      );
    }

    // 3. Búsqueda inteligente en títulos, categorías, fechas y texto OCR
    final stopWords = {
      'busca',
      'buscar',
      'encuentra',
      'encontrar',
      'donde',
      'dónde',
      'esta',
      'está',
      'mis',
      'mi',
      'los',
      'las',
      'del',
      'de',
      'el',
      'la',
      'un',
      'una',
      'por',
      'con',
      'sobre',
      'documento',
      'documentos',
      'archivo',
      'archivos',
    };

    final tokens = lower
        .replaceAll(RegExp(r'[^\w\sáéíóúñ]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2 && !stopWords.contains(w))
        .toList();

    if (documents.isEmpty) {
      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text:
            'Tu bóveda aún no tiene documentos guardados. Escanea o importa tu primer archivo y podré buscar datos dentro de su texto automáticamente.',
      );
    }

    final scored = <(AuraDocument, int, String?)>[];
    for (final doc in documents) {
      var score = 0;
      String? snippet;

      final titleLow = doc.title.toLowerCase();
      final catLow = doc.category.toLowerCase();
      final ocrLow = doc.ocrText.toLowerCase();
      final dateLow = doc.formattedDate.toLowerCase();

      if (tokens.isEmpty) {
        score = 1;
      } else {
        for (final token in tokens) {
          if (titleLow.contains(token)) score += 4;
          if (catLow.contains(token)) score += 3;
          if (dateLow.contains(token)) score += 2;
          if (ocrLow.contains(token)) {
            score += 5;
            snippet ??= _extractSnippet(doc.ocrText, token);
          }
        }
      }

      if (score > 0) {
        scored.add((doc, score, snippet));
      }
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));

    if (scored.isEmpty) {
      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text:
            'No encontré coincidencias para "$clean" en tus ${documents.length} documentos locales.\n\nPrueba con el nombre de un comercio, una fecha (ej. 12/12/2026), una carpeta ("Facturas", "Identidad") o una palabra que aparezca dentro del papel.',
      );
    }

    final top = scored.take(4).toList();
    final buffer = StringBuffer()
      ..writeln(
        'Encontré ${scored.length} ${scored.length == 1 ? 'documento relacionado' : 'documentos relacionados'} con "$clean":',
      );

    for (final item in top) {
      final doc = item.$1;
      final snip = item.$3;
      buffer.writeln('\n• ${doc.title} (${doc.category} • ${doc.formattedDate})');
      if (snip != null && snip.isNotEmpty) {
        buffer.writeln('  "$snip"');
      }
    }

    buffer.writeln('\nToca cualquiera de las fuentes de abajo para abrir el archivo original.');

    return AssistantMessage(
      isUser: false,
      timestamp: now,
      text: buffer.toString().trim(),
      sources: top.map((e) => e.$1).toList(),
    );
  }

  static bool _matchesAny(String text, List<String> keywords) {
    return keywords.any(text.contains);
  }

  static String _extractSnippet(String fullText, String token) {
    final lower = fullText.toLowerCase();
    final idx = lower.indexOf(token);
    if (idx < 0) return '';
    final start = (idx - 35).clamp(0, fullText.length);
    final end = (idx + token.length + 55).clamp(0, fullText.length);
    final raw = fullText.substring(start, end).replaceAll(RegExp(r'\s+'), ' ').trim();
    return '${start > 0 ? '...' : ''}$raw${end < fullText.length ? '...' : ''}';
  }
}
