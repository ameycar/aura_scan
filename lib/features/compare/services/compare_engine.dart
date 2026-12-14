import '../../documents/models/aura_document.dart';
import '../../intelligence/models/extracted_document_data.dart';
import '../../intelligence/services/document_intelligence.dart';

class FieldComparison {
  const FieldComparison({
    required this.label,
    required this.valueA,
    required this.valueB,
    required this.isDifferent,
  });

  final String label;
  final String valueA;
  final String valueB;
  final bool isDifferent;
}

class DocumentComparisonResult {
  const DocumentComparisonResult({
    required this.docA,
    required this.docB,
    required this.dataA,
    required this.dataB,
    required this.fields,
    required this.onlyInA,
    required this.onlyInB,
    required this.commonLines,
    required this.similarityPercent,
    this.amountDelta,
    this.amountDeltaPercent,
  });

  final AuraDocument docA;
  final AuraDocument docB;
  final ExtractedDocumentData dataA;
  final ExtractedDocumentData dataB;
  final List<FieldComparison> fields;
  final List<String> onlyInA;
  final List<String> onlyInB;
  final List<String> commonLines;
  final double similarityPercent;
  final double? amountDelta;
  final double? amountDeltaPercent;

  String buildShareReport() {
    final buf = StringBuffer();
    buf.writeln('AURA COMPARE — Comparación Documental');
    buf.writeln('Doc A: ${docA.title}');
    buf.writeln('Doc B: ${docB.title}');
    buf.writeln('Coincidencia de texto: ${similarityPercent.toStringAsFixed(0)} %');
    if (amountDelta != null) {
      final sign = amountDelta! >= 0 ? '+' : '';
      final pct = amountDeltaPercent != null
          ? ' ($sign${amountDeltaPercent!.toStringAsFixed(1)}%)'
          : '';
      buf.writeln(
        'Diferencia de monto: $sign${dataB.currencySymbol} ${amountDelta!.toStringAsFixed(2)}$pct',
      );
    }
    buf.writeln();
    buf.writeln('--- Campos clave ---');
    for (final f in fields) {
      final mark = f.isDifferent ? '[DIFERENTE]' : '[IGUAL]';
      buf.writeln('${f.label} $mark: A="${f.valueA}" | B="${f.valueB}"');
    }
    if (onlyInA.isNotEmpty) {
      buf.writeln();
      buf.writeln('--- Solo en Doc A (${onlyInA.length}) ---');
      for (final l in onlyInA.take(15)) {
        buf.writeln('- $l');
      }
    }
    if (onlyInB.isNotEmpty) {
      buf.writeln();
      buf.writeln('--- Solo en Doc B (${onlyInB.length}) ---');
      for (final l in onlyInB.take(15)) {
        buf.writeln('+ $l');
      }
    }
    return buf.toString().trim();
  }
}

class CompareEngine {
  static String _normLine(String line) {
    return line
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static DocumentComparisonResult compare(
    AuraDocument docA,
    AuraDocument docB,
  ) {
    final dataA = DocumentIntelligence.analyze(
      docA.ocrText,
      fallbackCategory: docA.category,
    );
    final dataB = DocumentIntelligence.analyze(
      docB.ocrText,
      fallbackCategory: docB.category,
    );

    final aAmt = dataA.totalAmount;
    final bAmt = dataB.totalAmount;
    double? delta;
    double? deltaPct;
    if (aAmt != null && bAmt != null) {
      delta = bAmt - aAmt;
      if (aAmt.abs() > 0.001) {
        deltaPct = (delta / aAmt) * 100.0;
      }
    }

    String orDash(String? v) => (v == null || v.trim().isEmpty) ? '—' : v.trim();

    final fields = <FieldComparison>[
      FieldComparison(
        label: 'Monto total',
        valueA: orDash(dataA.formattedAmount),
        valueB: orDash(dataB.formattedAmount),
        isDifferent: dataA.formattedAmount != dataB.formattedAmount,
      ),
      FieldComparison(
        label: 'Emisor / Proveedor',
        valueA: orDash(dataA.vendor),
        valueB: orDash(dataB.vendor),
        isDifferent: (dataA.vendor ?? '').toLowerCase() !=
            (dataB.vendor ?? '').toLowerCase(),
      ),
      FieldComparison(
        label: 'RUC / ID',
        valueA: orDash(dataA.taxId),
        valueB: orDash(dataB.taxId),
        isDifferent: dataA.taxId != dataB.taxId,
      ),
      FieldComparison(
        label: 'Fecha detectada',
        valueA: orDash(dataA.formattedDate),
        valueB: orDash(dataB.formattedDate),
        isDifferent: dataA.formattedDate != dataB.formattedDate,
      ),
      FieldComparison(
        label: 'Vencimiento',
        valueA: orDash(dataA.formattedDueDate),
        valueB: orDash(dataB.formattedDueDate),
        isDifferent: dataA.formattedDueDate != dataB.formattedDueDate,
      ),
      FieldComparison(
        label: 'Categoría',
        valueA: docA.category,
        valueB: docB.category,
        isDifferent: docA.category != docB.category,
      ),
    ];

    final rawLinesA = docA.ocrText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    final rawLinesB = docB.ocrText
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final mapA = <String, String>{};
    for (final l in rawLinesA) {
      final k = _normLine(l);
      if (k.isNotEmpty) mapA.putIfAbsent(k, () => l);
    }

    final mapB = <String, String>{};
    for (final l in rawLinesB) {
      final k = _normLine(l);
      if (k.isNotEmpty) mapB.putIfAbsent(k, () => l);
    }

    final common = <String>[];
    final onlyA = <String>[];
    final onlyB = <String>[];

    for (final e in mapA.entries) {
      if (mapB.containsKey(e.key)) {
        common.add(e.value);
      } else {
        onlyA.add(e.value);
      }
    }
    for (final e in mapB.entries) {
      if (!mapA.containsKey(e.key)) {
        onlyB.add(e.value);
      }
    }

    final unionCount = common.length + onlyA.length + onlyB.length;
    final similarity = unionCount == 0
        ? 0.0
        : (common.length / unionCount) * 100.0;

    return DocumentComparisonResult(
      docA: docA,
      docB: docB,
      dataA: dataA,
      dataB: dataB,
      fields: fields,
      onlyInA: onlyA,
      onlyInB: onlyB,
      commonLines: common,
      similarityPercent: similarity,
      amountDelta: delta,
      amountDeltaPercent: deltaPct,
    );
  }
}
