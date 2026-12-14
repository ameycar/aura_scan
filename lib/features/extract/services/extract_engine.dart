import 'dart:convert';
import 'dart:typed_data';
import '../../documents/models/aura_document.dart';
import '../../intelligence/services/document_intelligence.dart';
import 'xlsx_builder.dart';

class ExtractedRow {
  const ExtractedRow({
    required this.document,
    required this.dateLabel,
    required this.vendor,
    required this.taxId,
    required this.category,
    required this.docType,
    required this.currency,
    required this.total,
    required this.subtotal,
    required this.igv,
    required this.hasOcr,
  });

  final AuraDocument document;
  final String dateLabel;
  final String vendor;
  final String taxId;
  final String category;
  final String docType;
  final String currency;
  final double total;
  final double subtotal;
  final double igv;
  final bool hasOcr;

  String get currencySymbol => switch (currency) {
        'USD' => r'US$',
        'EUR' => '€',
        _ => 'S/',
      };
}

class ExtractEngine {
  static ExtractedRow analyzeDocument(
    AuraDocument doc, {
    required bool splitIgv,
    double igvRate = 0.18,
    String fallbackCurrency = 'PEN',
  }) {
    final hasOcr = doc.ocrText.trim().isNotEmpty;
    final data = DocumentIntelligence.analyze(
      doc.ocrText,
      fallbackCategory: doc.category,
    );

    final dt = data.detectedDate ?? doc.createdAt;
    final dateLabel =
        '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';

    final total = data.totalAmount ?? 0.0;
    final double subtotal;
    final double igv;
    if (total > 0 && splitIgv && igvRate > 0) {
      subtotal = total / (1.0 + igvRate);
      igv = total - subtotal;
    } else {
      subtotal = total;
      igv = 0.0;
    }

    return ExtractedRow(
      document: doc,
      dateLabel: dateLabel,
      vendor: (data.vendor != null && data.vendor!.isNotEmpty)
          ? data.vendor!
          : doc.title,
      taxId: data.taxId ?? '',
      category: data.expenseCategory,
      docType: data.suggestedCategory,
      currency: hasOcr ? data.currency : fallbackCurrency,
      total: total,
      subtotal: subtotal,
      igv: igv,
      hasOcr: hasOcr,
    );
  }

  static Uint8List buildExcelBytes({
    required List<ExtractedRow> rows,
    String businessName = '',
    String businessTaxId = '',
  }) {
    final sheetRows = <List<XlsxCell>>[];

    if (businessName.trim().isNotEmpty || businessTaxId.trim().isNotEmpty) {
      final header = [
        if (businessName.trim().isNotEmpty) businessName.trim(),
        if (businessTaxId.trim().isNotEmpty) 'RUC: ${businessTaxId.trim()}',
      ].join(' • ');
      sheetRows.add([
        XlsxCell.text('AURA EXTRACT — $header', style: 3),
      ]);
      sheetRows.add([]);
    }

    sheetRows.add([
      const XlsxCell.text('Fecha', style: 1),
      const XlsxCell.text('Emisor / Proveedor', style: 1),
      const XlsxCell.text('RUC / ID', style: 1),
      const XlsxCell.text('Tipo', style: 1),
      const XlsxCell.text('Categoría', style: 1),
      const XlsxCell.text('Moneda', style: 1),
      const XlsxCell.text('Subtotal', style: 1),
      const XlsxCell.text('IGV (18%)', style: 1),
      const XlsxCell.text('Total', style: 1),
      const XlsxCell.text('Documento', style: 1),
    ]);

    var sumSubtotal = 0.0;
    var sumIgv = 0.0;
    var sumTotal = 0.0;

    for (final r in rows) {
      sumSubtotal += r.subtotal;
      sumIgv += r.igv;
      sumTotal += r.total;
      sheetRows.add([
        XlsxCell.text(r.dateLabel),
        XlsxCell.text(r.vendor),
        XlsxCell.text(r.taxId),
        XlsxCell.text(r.docType),
        XlsxCell.text(r.category),
        XlsxCell.text(r.currency),
        XlsxCell.number(r.subtotal),
        XlsxCell.number(r.igv),
        XlsxCell.number(r.total),
        XlsxCell.text(r.document.title),
      ]);
    }

    sheetRows.add([
      const XlsxCell.text('TOTALES', style: 3),
      XlsxCell.text('${rows.length} comprobante(s)', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      XlsxCell.number(sumSubtotal, style: 4),
      XlsxCell.number(sumIgv, style: 4),
      XlsxCell.number(sumTotal, style: 4),
      const XlsxCell.text('', style: 3),
    ]);

    return XlsxBuilder.buildSingleSheet(
      sheetName: 'AURA_Extract',
      rows: sheetRows,
      columnWidths: const [13, 28, 15, 13, 16, 10, 14, 14, 14, 26],
    );
  }

  static Uint8List buildCsvBytes(List<ExtractedRow> rows) {
    final buffer = StringBuffer('\uFEFF');
    buffer.writeln(
      'Fecha,Emisor,RUC_ID,Tipo,Categoria,Moneda,Subtotal,IGV,Total,Documento',
    );
    String esc(String v) => '"${v.replaceAll('"', '""')}"';

    for (final r in rows) {
      buffer.writeln(
        [
          esc(r.dateLabel),
          esc(r.vendor),
          esc(r.taxId),
          esc(r.docType),
          esc(r.category),
          esc(r.currency),
          r.subtotal.toStringAsFixed(2),
          r.igv.toStringAsFixed(2),
          r.total.toStringAsFixed(2),
          esc(r.document.title),
        ].join(','),
      );
    }
    return Uint8List.fromList(utf8.encode(buffer.toString()));
  }
}
