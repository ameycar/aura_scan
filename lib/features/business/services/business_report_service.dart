import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../documents/models/aura_document.dart';
import '../../extract/services/extract_engine.dart';
import '../../finance/models/finance_transaction.dart';
import '../../finance/providers/finance_provider.dart';

class VendorSummary {
  const VendorSummary({
    required this.vendor,
    required this.taxId,
    required this.docCount,
    required this.totalAmount,
    required this.subtotal,
    required this.igv,
  });

  final String vendor;
  final String taxId;
  final int docCount;
  final double totalAmount;
  final double subtotal;
  final double igv;
}

class BusinessSnapshot {
  const BusinessSnapshot({
    required this.rows,
    required this.vendors,
    required this.totalInvoiced,
    required this.totalSubtotal,
    required this.totalIgv,
    required this.monthExpenses,
    required this.monthIncome,
    required this.monthBalance,
  });

  final List<ExtractedRow> rows;
  final List<VendorSummary> vendors;
  final double totalInvoiced;
  final double totalSubtotal;
  final double totalIgv;
  final double monthExpenses;
  final double monthIncome;
  final double monthBalance;
}

class BusinessReportService {
  static BusinessSnapshot buildSnapshot({
    required List<AuraDocument> documents,
    required List<FinanceTransaction> transactions,
    required String fallbackCurrency,
  }) {
    final rows = documents
        .map(
          (doc) => ExtractEngine.analyzeDocument(
            doc,
            splitIgv: true,
            fallbackCurrency: fallbackCurrency,
          ),
        )
        .where(
          (row) =>
              row.document.category == 'Facturas' ||
              row.document.category == 'Recibos' ||
              row.total > 0,
        )
        .toList();

    var totalInvoiced = 0.0;
    var totalSubtotal = 0.0;
    var totalIgv = 0.0;

    final grouped = <String, _VendorAccumulator>{};
    for (final row in rows) {
      totalInvoiced += row.total;
      totalSubtotal += row.subtotal;
      totalIgv += row.igv;

      final key = row.taxId.isNotEmpty
          ? 'id:${row.taxId}'
          : 'name:${row.vendor.trim().toLowerCase()}';
      final acc = grouped.putIfAbsent(
        key,
        () => _VendorAccumulator(
          vendor: row.vendor.trim().isEmpty ? row.document.title : row.vendor,
          taxId: row.taxId,
        ),
      );
      acc.docCount++;
      acc.totalAmount += row.total;
      acc.subtotal += row.subtotal;
      acc.igv += row.igv;
      if (acc.taxId.isEmpty && row.taxId.isNotEmpty) {
        acc.taxId = row.taxId;
      }
    }

    final vendors = grouped.values
        .map(
          (a) => VendorSummary(
            vendor: a.vendor,
            taxId: a.taxId,
            docCount: a.docCount,
            totalAmount: a.totalAmount,
            subtotal: a.subtotal,
            igv: a.igv,
          ),
        )
        .toList()
      ..sort((a, b) => b.totalAmount.compareTo(a.totalAmount));

    final monthFinance =
        computeFinanceSummary(transactions, FinancePeriod.month);

    return BusinessSnapshot(
      rows: rows,
      vendors: vendors,
      totalInvoiced: totalInvoiced,
      totalSubtotal: totalSubtotal,
      totalIgv: totalIgv,
      monthExpenses: monthFinance.totalExpenses,
      monthIncome: monthFinance.totalIncome,
      monthBalance: monthFinance.balance,
    );
  }

  static String _pdfSafeText(String input) {
    return input
        .replaceAll('€', 'EUR ')
        .replaceAll('•', '-')
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('…', '...')
        .replaceAll(RegExp(r'[^\x20-\x7E\xA0-\xFF]'), '');
  }

  static Future<Uint8List> buildExecutivePdf({
    required BusinessSnapshot snapshot,
    required String currencySymbol,
    String businessName = '',
    String businessTaxId = '',
  }) async {
    final doc = pw.Document(
      title: 'AURA BUSINESS - Informe Ejecutivo',
      creator: 'AURA SCAN',
    );

    final safeCurrency = _pdfSafeText(currencySymbol).trim();
    String fmt(double v) => '$safeCurrency ${v.toStringAsFixed(2)}';

    final now = DateTime.now();
    final generatedStamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} '
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final headerTitle = businessName.trim().isNotEmpty
        ? _pdfSafeText(businessName.trim())
        : 'AURA BUSINESS';
    final headerSub = businessTaxId.trim().isNotEmpty
        ? 'RUC / ID: ${_pdfSafeText(businessTaxId.trim())} | Generado: $generatedStamp'
        : 'Informe Ejecutivo Contable | Generado: $generatedStamp';

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(14),
            decoration: const pw.BoxDecoration(
              color: PdfColor.fromInt(0xFF0F172A),
              borderRadius: pw.BorderRadius.all(pw.Radius.circular(8)),
            ),
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      headerTitle,
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontSize: 16,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 4),
                    pw.Text(
                      headerSub,
                      style: const pw.TextStyle(
                        color: PdfColors.grey300,
                        fontSize: 9,
                      ),
                    ),
                  ],
                ),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: const pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFF2563EB),
                    borderRadius: pw.BorderRadius.all(pw.Radius.circular(4)),
                  ),
                  child: pw.Text(
                    'AURA SCAN',
                    style: pw.TextStyle(
                      color: PdfColors.white,
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),

          // Bloque de indicadores principales
          pw.Row(
            children: [
              _pdfMetricCard(
                'Comprobantes',
                '${snapshot.rows.length}',
              ),
              pw.SizedBox(width: 8),
              _pdfMetricCard(
                'Subtotal (Base)',
                fmt(snapshot.totalSubtotal),
              ),
              pw.SizedBox(width: 8),
              _pdfMetricCard(
                'IGV estimado (18%)',
                fmt(snapshot.totalIgv),
              ),
              pw.SizedBox(width: 8),
              _pdfMetricCard(
                'Total Facturado',
                fmt(snapshot.totalInvoiced),
                highlight: true,
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Row(
            children: [
              _pdfMetricCard(
                'Gastos mes (Finanzas)',
                fmt(snapshot.monthExpenses),
              ),
              pw.SizedBox(width: 8),
              _pdfMetricCard(
                'Ingresos mes',
                fmt(snapshot.monthIncome),
              ),
              pw.SizedBox(width: 8),
              _pdfMetricCard(
                'Balance mes',
                fmt(snapshot.monthBalance),
              ),
            ],
          ),
          pw.SizedBox(height: 18),

          // Ranking de proveedores
          pw.Text(
            'Ranking de Proveedores (${snapshot.vendors.length})',
            style: pw.TextStyle(
              fontSize: 12,
              fontWeight: pw.FontWeight.bold,
              color: const PdfColor.fromInt(0xFF0F172A),
            ),
          ),
          pw.SizedBox(height: 6),
          if (snapshot.vendors.isEmpty)
            pw.Text(
              'Sin comprobantes indexados con OCR todavia.',
              style: const pw.TextStyle(
                fontSize: 10,
                color: PdfColors.grey600,
              ),
            )
          else
            pw.Table(
              border: pw.TableBorder.all(
                color: PdfColors.grey300,
                width: 0.6,
              ),
              columnWidths: {
                0: const pw.FlexColumnWidth(3.2),
                1: const pw.FlexColumnWidth(1.6),
                2: const pw.FlexColumnWidth(0.9),
                3: const pw.FlexColumnWidth(1.5),
                4: const pw.FlexColumnWidth(1.6),
              },
              children: [
                pw.TableRow(
                  decoration: const pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFE2E8F0),
                  ),
                  children: [
                    _cell('Proveedor', bold: true),
                    _cell('RUC / ID', bold: true),
                    _cell('Docs', bold: true, alignRight: true),
                    _cell('IGV 18%', bold: true, alignRight: true),
                    _cell('Total', bold: true, alignRight: true),
                  ],
                ),
                for (final v in snapshot.vendors.take(15))
                  pw.TableRow(
                    children: [
                      _cell(_pdfSafeText(v.vendor)),
                      _cell(v.taxId.isEmpty ? '-' : _pdfSafeText(v.taxId)),
                      _cell('${v.docCount}', alignRight: true),
                      _cell(fmt(v.igv), alignRight: true),
                      _cell(fmt(v.totalAmount), bold: true, alignRight: true),
                    ],
                  ),
              ],
            ),

          pw.SizedBox(height: 18),
          pw.Text(
            'Detalle de Comprobantes (${snapshot.rows.length})',
            style: pw.TextStyle(
              fontSize: 12,
              fontWeight: pw.FontWeight.bold,
              color: const PdfColor.fromInt(0xFF0F172A),
            ),
          ),
          pw.SizedBox(height: 6),
          if (snapshot.rows.isEmpty)
            pw.Text(
              'No se encontraron facturas ni recibos para detallar.',
              style: const pw.TextStyle(
                fontSize: 10,
                color: PdfColors.grey600,
              ),
            )
          else
            pw.Table(
              border: pw.TableBorder.all(
                color: PdfColors.grey300,
                width: 0.6,
              ),
              columnWidths: {
                0: const pw.FlexColumnWidth(1.3),
                1: const pw.FlexColumnWidth(3.0),
                2: const pw.FlexColumnWidth(1.5),
                3: const pw.FlexColumnWidth(1.3),
                4: const pw.FlexColumnWidth(1.5),
              },
              children: [
                pw.TableRow(
                  decoration: const pw.BoxDecoration(
                    color: PdfColor.fromInt(0xFFE2E8F0),
                  ),
                  children: [
                    _cell('Fecha', bold: true),
                    _cell('Emisor', bold: true),
                    _cell('RUC / ID', bold: true),
                    _cell('Categoria', bold: true),
                    _cell('Total', bold: true, alignRight: true),
                  ],
                ),
                for (final r in snapshot.rows.take(40))
                  pw.TableRow(
                    children: [
                      _cell(_pdfSafeText(r.dateLabel)),
                      _cell(_pdfSafeText(r.vendor)),
                      _cell(r.taxId.isEmpty ? '-' : _pdfSafeText(r.taxId)),
                      _cell(_pdfSafeText(r.category)),
                      _cell(
                        r.total > 0 ? fmt(r.total) : '-',
                        alignRight: true,
                      ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );

    return doc.save();
  }

  static pw.Widget _pdfMetricCard(
    String label,
    String value, {
    bool highlight = false,
  }) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(
          color: highlight
              ? const PdfColor.fromInt(0xFFEFF6FF)
              : const PdfColor.fromInt(0xFFF8FAFC),
          border: pw.Border.all(
            color: highlight
                ? const PdfColor.fromInt(0xFF2563EB)
                : PdfColors.grey300,
            width: 0.7,
          ),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              label,
              style: const pw.TextStyle(
                fontSize: 8,
                color: PdfColors.grey700,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: 10,
                fontWeight: pw.FontWeight.bold,
                color: highlight
                    ? const PdfColor.fromInt(0xFF1D4ED8)
                    : const PdfColor.fromInt(0xFF0F172A),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _cell(
    String text, {
    bool bold = false,
    bool alignRight = false,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      child: pw.Text(
        text,
        textAlign: alignRight ? pw.TextAlign.right : pw.TextAlign.left,
        style: pw.TextStyle(
          fontSize: 8.5,
          fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        ),
      ),
    );
  }
}

class _VendorAccumulator {
  _VendorAccumulator({
    required this.vendor,
    required this.taxId,
  });

  final String vendor;
  String taxId;
  int docCount = 0;
  double totalAmount = 0.0;
  double subtotal = 0.0;
  double igv = 0.0;
}
