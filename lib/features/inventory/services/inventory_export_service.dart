import 'dart:typed_data' show BytesBuilder;
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../extract/services/xlsx_builder.dart';
import '../models/inventory_item.dart';

class _ZipItem {
  const _ZipItem({
    required this.name,
    required this.data,
    required this.crc32,
    required this.offset,
  });

  final String name;
  final Uint8List data;
  final int crc32;
  final int offset;
}

String _buildThumbnailIsolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return '';
  var work = img.bakeOrientation(decoded);
  const maxSide = 240;
  if (work.width > maxSide || work.height > maxSide) {
    if (work.width >= work.height) {
      work = img.copyResize(work, width: maxSide);
    } else {
      work = img.copyResize(work, height: maxSide);
    }
  }
  return base64Encode(img.encodeJpg(work, quality: 72));
}

class InventoryExportService {
  static Future<String> buildThumbnailBase64(Uint8List bytes) {
    return compute(_buildThumbnailIsolate, bytes);
  }

  static String _pdfSafe(String input) {
    final norm = input
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('‘', "'")
        .replaceAll('’', "'")
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('…', '...')
        .replaceAll('•', '-');
    final buf = StringBuffer();
    for (final rune in norm.runes) {
      if (rune == 9 || rune == 10 || (rune >= 32 && rune <= 255)) {
        buf.writeCharCode(rune);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString();
  }

  static String _asciiBarcodeSafe(String raw, String fallbackId) {
    final cleaned = raw.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    if (cleaned.isNotEmpty) return cleaned;
    final idTail =
        fallbackId.length > 10 ? fallbackId.substring(fallbackId.length - 10) : fallbackId;
    return 'AURA-$idTail';
  }

  static String _escapeXml(String input) {
    final cleaned = input.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
    return cleaned
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static String _colLetter(int index) {
    var n = index;
    var result = '';
    while (n >= 0) {
      result = String.fromCharCode((n % 26) + 65) + result;
      n = (n ~/ 26) - 1;
    }
    return result;
  }

  static int _crc32(Uint8List bytes) {
    var crc = 0xFFFFFFFF;
    for (var i = 0; i < bytes.length; i++) {
      crc ^= bytes[i];
      for (var bit = 0; bit < 8; bit++) {
        if ((crc & 1) != 0) {
          crc = (crc >>> 1) ^ 0xEDB88320;
        } else {
          crc = crc >>> 1;
        }
      }
    }
    return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  static void _u16(BytesBuilder b, int v) {
    b.addByte(v & 0xFF);
    b.addByte((v >> 8) & 0xFF);
  }

  static void _u32(BytesBuilder b, int v) {
    b.addByte(v & 0xFF);
    b.addByte((v >> 8) & 0xFF);
    b.addByte((v >> 16) & 0xFF);
    b.addByte((v >> 24) & 0xFF);
  }

  static Uint8List _zipStore(Map<String, String> files) {
    final out = BytesBuilder(copy: false);
    final entries = <_ZipItem>[];

    for (final entry in files.entries) {
      final nameBytes = utf8.encode(entry.key);
      final data = Uint8List.fromList(utf8.encode(entry.value));
      final crc = _crc32(data);
      final offset = out.length;

      _u32(out, 0x04034B50);
      _u16(out, 20);
      _u16(out, 0x0800);
      _u16(out, 0);
      _u16(out, 0);
      _u16(out, 0);
      _u32(out, crc);
      _u32(out, data.length);
      _u32(out, data.length);
      _u16(out, nameBytes.length);
      _u16(out, 0);
      out.add(nameBytes);
      out.add(data);

      entries.add(_ZipItem(name: entry.key, data: data, crc32: crc, offset: offset));
    }

    final cdOffset = out.length;
    for (final e in entries) {
      final nameBytes = utf8.encode(e.name);
      _u32(out, 0x02014B50);
      _u16(out, 20);
      _u16(out, 20);
      _u16(out, 0x0800);
      _u16(out, 0);
      _u16(out, 0);
      _u16(out, 0);
      _u32(out, e.crc32);
      _u32(out, e.data.length);
      _u32(out, e.data.length);
      _u16(out, nameBytes.length);
      _u16(out, 0);
      _u16(out, 0);
      _u16(out, 0);
      _u16(out, 0);
      _u32(out, 0);
      _u32(out, e.offset);
      out.add(nameBytes);
    }

    final cdSize = out.length - cdOffset;
    _u32(out, 0x06054B50);
    _u16(out, 0);
    _u16(out, 0);
    _u16(out, entries.length);
    _u16(out, entries.length);
    _u32(out, cdSize);
    _u32(out, cdOffset);
    _u16(out, 0);

    return out.toBytes();
  }

  static String _buildSheetXml(List<List<XlsxCell>> rows, List<double> widths) {
    final sb = StringBuffer();
    sb.write(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><cols>',
    );
    for (var i = 0; i < widths.length; i++) {
      final idx = i + 1;
      sb.write(
        '<col min="$idx" max="$idx" width="${widths[i].toStringAsFixed(1)}" customWidth="1"/>',
      );
    }
    sb.write('</cols><sheetData>');
    for (var r = 0; r < rows.length; r++) {
      final rowNum = r + 1;
      sb.write('<row r="$rowNum">');
      final row = rows[r];
      for (var c = 0; c < row.length; c++) {
        final cell = row[c];
        final ref = '${_colLetter(c)}$rowNum';
        if (cell.numValue != null) {
          sb.write(
            '<c r="$ref" s="${cell.style}"><v>${cell.numValue!.toStringAsFixed(2)}</v></c>',
          );
        } else {
          sb.write(
            '<c r="$ref" s="${cell.style}" t="inlineStr"><is><t xml:space="preserve">${_escapeXml(cell.textValue ?? '')}</t></is></c>',
          );
        }
      }
      sb.write('</row>');
    }
    sb.write('</sheetData></worksheet>');
    return sb.toString();
  }

  /// Excel Pro (.xlsx) con 2 hojas: Stock Valorizado + Kardex de Movimientos
  static Uint8List buildProExcel({
    required List<InventoryItem> items,
    required List<InventoryMovement> movements,
  }) {
    final stockRows = <List<XlsxCell>>[
      const [
        XlsxCell.text('Código / SKU', style: 1),
        XlsxCell.text('Producto', style: 1),
        XlsxCell.text('Categoría', style: 1),
        XlsxCell.text('Ubicación', style: 1),
        XlsxCell.text('Proveedor', style: 1),
        XlsxCell.text('Lote', style: 1),
        XlsxCell.text('Vencimiento', style: 1),
        XlsxCell.text('Stock', style: 1),
        XlsxCell.text('Mín.', style: 1),
        XlsxCell.text('Und', style: 1),
        XlsxCell.text('Costo Unit.', style: 1),
        XlsxCell.text('Precio Venta', style: 1),
        XlsxCell.text('Capital Inv.', style: 1),
        XlsxCell.text('Valor Venta', style: 1),
        XlsxCell.text('Ganancia Est.', style: 1),
        XlsxCell.text('Margen %', style: 1),
        XlsxCell.text('Estado', style: 1),
      ],
    ];

    var sumUnits = 0.0;
    var sumCost = 0.0;
    var sumSale = 0.0;
    var sumProfit = 0.0;

    for (final it in items) {
      sumUnits += it.quantity;
      sumCost += it.totalCost;
      sumSale += it.totalValue;
      sumProfit += it.totalProfit;
      final status = it.isExpired
          ? 'VENCIDO'
          : (it.isLowStock
              ? 'STOCK BAJO'
              : (it.isExpiringSoon ? 'POR VENCER' : 'OK'));

      stockRows.add([
        XlsxCell.text(it.code),
        XlsxCell.text(it.name),
        XlsxCell.text(it.category),
        XlsxCell.text(it.location),
        XlsxCell.text(it.supplier),
        XlsxCell.text(it.batchCode),
        XlsxCell.text(it.formattedExpiry),
        XlsxCell.number(it.quantity.toDouble(), style: 2),
        XlsxCell.number(it.minStock.toDouble(), style: 2),
        XlsxCell.text(it.unit),
        XlsxCell.number(it.costPrice, style: 2),
        XlsxCell.number(it.unitPrice, style: 2),
        XlsxCell.number(it.totalCost, style: 2),
        XlsxCell.number(it.totalValue, style: 2),
        XlsxCell.number(it.totalProfit, style: 2),
        XlsxCell.number(it.marginPercent, style: 2),
        XlsxCell.text(status),
      ]);
    }

    stockRows.add([
      const XlsxCell.text('TOTALES', style: 3),
      XlsxCell.text('${items.length} productos', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      XlsxCell.number(sumUnits, style: 4),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
      XlsxCell.number(sumCost, style: 4),
      XlsxCell.number(sumSale, style: 4),
      XlsxCell.number(sumProfit, style: 4),
      const XlsxCell.text('', style: 3),
      const XlsxCell.text('', style: 3),
    ]);

    final kardexRows = <List<XlsxCell>>[
      const [
        XlsxCell.text('Fecha y Hora', style: 1),
        XlsxCell.text('Código', style: 1),
        XlsxCell.text('Producto', style: 1),
        XlsxCell.text('Tipo Movimiento', style: 1),
        XlsxCell.text('Variación', style: 1),
        XlsxCell.text('Stock Anterior', style: 1),
        XlsxCell.text('Stock Nuevo', style: 1),
        XlsxCell.text('Nota / Motivo', style: 1),
      ],
    ];

    for (final m in movements) {
      kardexRows.add([
        XlsxCell.text(m.formattedDate),
        XlsxCell.text(m.itemCode),
        XlsxCell.text(m.itemName),
        XlsxCell.text(m.type.label),
        XlsxCell.number(m.delta.toDouble(), style: 2),
        XlsxCell.number(m.previousQty.toDouble(), style: 2),
        XlsxCell.number(m.newQty.toDouble(), style: 2),
        XlsxCell.text(m.note),
      ]);
    }

    if (movements.isEmpty) {
      kardexRows.add(const [XlsxCell.text('Sin movimientos registrados aún')]);
    }

    final sheet1Xml = _buildSheetXml(
      stockRows,
      const [16, 28, 15, 18, 18, 13, 14, 10, 10, 8, 13, 13, 14, 14, 14, 11, 13],
    );
    final sheet2Xml = _buildSheetXml(
      kardexRows,
      const [19, 15, 28, 20, 12, 14, 14, 34],
    );

    const contentTypesXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
        '</Types>';

    const rootRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>';

    const workbookXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets>'
        '<sheet name="Stock_Valorizado" sheetId="1" r:id="rId1"/>'
        '<sheet name="Kardex_Movimientos" sheetId="2" r:id="rId2"/>'
        '</sheets></workbook>';

    const workbookRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet2.xml"/>'
        '<Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '</Relationships>';

    const stylesXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
        '<fonts count="3">'
        '<font><sz val="11"/><name val="Calibri"/></font>'
        '<font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>'
        '<font><b/><sz val="11"/><color rgb="FF0F172A"/><name val="Calibri"/></font>'
        '</fonts>'
        '<fills count="4">'
        '<fill><patternFill patternType="none"/></fill>'
        '<fill><patternFill patternType="gray125"/></fill>'
        '<fill><patternFill patternType="solid"><fgColor rgb="FF1D4ED8"/><bgColor indexed="64"/></patternFill></fill>'
        '<fill><patternFill patternFill patternType="solid"><fgColor rgb="FFE2E8F0"/><bgColor indexed="64"/></patternFill></fill>'
        '</fills>'
        '<borders count="2">'
        '<border><left/><right/><top/><bottom/><diagonal/></border>'
        '<border><left style="thin"/><right style="thin"/><top style="thin"/><bottom style="thin"/><diagonal/></border>'
        '</borders>'
        '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
        '<cellXfs count="5">'
        '<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
        '<xf numFmtId="0" fontId="1" fillId="2" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/>'
        '<xf numFmtId="4" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>'
        '<xf numFmtId="0" fontId="2" fillId="3" borderId="1" xfId="0" applyFont="1" applyFill="1" applyBorder="1"/>'
        '<xf numFmtId="4" fontId="2" fillId="3" borderId="1" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1" applyBorder="1"/>'
        '</cellXfs></styleSheet>';

    return _zipStore({
      '[Content_Types].xml': contentTypesXml,
      '_rels/.rels': rootRelsXml,
      'xl/workbook.xml': workbookXml,
      'xl/_rels/workbook.xml.rels': workbookRelsXml,
      'xl/styles.xml': stylesXml,
      'xl/worksheets/sheet1.xml': sheet1Xml,
      'xl/worksheets/sheet2.xml': sheet2Xml,
    });
  }

  /// Catálogo comercial en PDF listo para WhatsApp o clientes
  static Future<Uint8List> buildCatalogPdf({
    required List<InventoryItem> items,
    required String businessTitle,
    required String Function(double) formatAmount,
  }) async {
    final doc = pw.Document(
      title: 'Catálogo AURA INVENTORY',
      creator: 'AURA SCAN',
    );
    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
    final totalSale = items.fold<double>(0.0, (s, i) => s + i.totalValue);

    final cards = <pw.Widget>[];
    for (final item in items) {
      pw.MemoryImage? thumb;
      if (item.photoBase64.isNotEmpty) {
        try {
          thumb = pw.MemoryImage(base64Decode(item.photoBase64));
        } catch (_) {}
      }

      cards.add(
        pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 10),
          padding: const pw.EdgeInsets.all(10),
          decoration: pw.BoxDecoration(
            border: pw.Border.all(color: PdfColors.grey300, width: 0.7),
            borderRadius: const pw.BorderRadius.all(pw.Radius.circular(8)),
          ),
          child: pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              if (thumb != null)
                pw.Container(
                  width: 54,
                  height: 54,
                  margin: const pw.EdgeInsets.only(right: 12),
                  child: pw.ClipRRect(
                    horizontalRadius: 6,
                    verticalRadius: 6,
                    child: pw.Image(thumb, fit: pw.BoxFit.cover),
                  ),
                )
              else
                pw.Container(
                  width: 54,
                  height: 54,
                  margin: const pw.EdgeInsets.only(right: 12),
                  alignment: pw.Alignment.center,
                  decoration: const pw.BoxDecoration(
                    color: PdfColors.blue50,
                    borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
                  ),
                  child: pw.Text(
                    _pdfSafe(
                      item.name.isNotEmpty ? item.name[0].toUpperCase() : 'P',
                    ),
                    style: pw.TextStyle(
                      fontSize: 18,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.blue800,
                    ),
                  ),
                ),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      _pdfSafe(item.name),
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.grey900,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      _pdfSafe(
                        '${item.category}'
                        '${item.code.isNotEmpty ? ' | SKU: ${item.code}' : ''}'
                        '${item.location.isNotEmpty ? ' | ${item.location}' : ''}',
                      ),
                      style: const pw.TextStyle(
                        fontSize: 9,
                        color: PdfColors.grey700,
                      ),
                    ),
                    if (item.notes.isNotEmpty) ...[
                      pw.SizedBox(height: 2),
                      pw.Text(
                        _pdfSafe(item.notes),
                        maxLines: 2,
                        style: const pw.TextStyle(
                          fontSize: 8.5,
                          color: PdfColors.grey600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              pw.SizedBox(width: 10),
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.end,
                children: [
                  pw.Text(
                    _pdfSafe(formatAmount(item.unitPrice)),
                    style: pw.TextStyle(
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.blue900,
                    ),
                  ),
                  pw.SizedBox(height: 2),
                  pw.Text(
                    _pdfSafe('Disp.: ${item.quantity} ${item.unit}'),
                    style: pw.TextStyle(
                      fontSize: 9,
                      color: item.isLowStock
                          ? PdfColors.red700
                          : PdfColors.green800,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (_) => pw.Container(
          padding: const pw.EdgeInsets.only(bottom: 10),
          margin: const pw.EdgeInsets.only(bottom: 12),
          decoration: const pw.BoxDecoration(
            border: pw.Border(
              bottom: pw.BorderSide(color: PdfColors.blue800, width: 1.4),
            ),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    _pdfSafe(
                      businessTitle.trim().isNotEmpty
                          ? 'CATALOGO - $businessTitle'
                          : 'CATALOGO DE INVENTARIO',
                    ),
                    style: pw.TextStyle(
                      fontSize: 15,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.blue900,
                    ),
                  ),
                  pw.Text(
                    _pdfSafe(
                      '${items.length} productos | Valorizado: ${formatAmount(totalSale)}',
                    ),
                    style: const pw.TextStyle(
                      fontSize: 9.5,
                      color: PdfColors.grey700,
                    ),
                  ),
                ],
              ),
              pw.Text(
                stamp,
                style: const pw.TextStyle(
                  fontSize: 9.5,
                  color: PdfColors.grey600,
                ),
              ),
            ],
          ),
        ),
        build: (_) => cards.isEmpty
            ? [pw.Text('No hay productos registrados en el inventario.')]
            : cards,
      ),
    );

    return doc.save();
  }

  /// Etiquetas QR + Código de Barras listas para imprimir (1 ítem o lote completo)
  static Future<Uint8List> buildLabelsPdf({
    required List<InventoryItem> items,
    required String Function(double) formatAmount,
  }) async {
    final doc = pw.Document(
      title: 'Etiquetas QR AURA INVENTORY',
      creator: 'AURA SCAN',
    );

    final labelWidgets = items.map((item) {
      final codeData = _asciiBarcodeSafe(item.code, item.id);
      return pw.Container(
        width: 248,
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: PdfColors.grey500, width: 0.8),
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        _pdfSafe(item.name),
                        maxLines: 2,
                        style: pw.TextStyle(
                          fontSize: 11,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        _pdfSafe(
                          '${item.category}${item.location.isNotEmpty ? ' | ${item.location}' : ''}',
                        ),
                        maxLines: 1,
                        style: const pw.TextStyle(
                          fontSize: 8,
                          color: PdfColors.grey700,
                        ),
                      ),
                      if (item.batchCode.isNotEmpty || item.expiryDate != null)
                        pw.Text(
                          _pdfSafe(
                            '${item.batchCode.isNotEmpty ? 'Lote: ${item.batchCode} ' : ''}'
                            '${item.expiryDate != null ? 'Vto: ${item.formattedExpiry}' : ''}',
                          ),
                          style: const pw.TextStyle(
                            fontSize: 8,
                            color: PdfColors.grey700,
                          ),
                        ),
                      pw.SizedBox(height: 5),
                      if (item.unitPrice > 0)
                        pw.Text(
                          _pdfSafe(formatAmount(item.unitPrice)),
                          style: pw.TextStyle(
                            fontSize: 13,
                            fontWeight: pw.FontWeight.bold,
                            color: PdfColors.blue900,
                          ),
                        ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 8),
                pw.BarcodeWidget(
                  barcode: pw.Barcode.qrCode(),
                  data: codeData,
                  width: 58,
                  height: 58,
                ),
              ],
            ),
            pw.SizedBox(height: 6),
            pw.BarcodeWidget(
              barcode: pw.Barcode.code128(),
              data: codeData,
              width: 226,
              height: 32,
              drawText: true,
              textStyle: const pw.TextStyle(fontSize: 8),
            ),
          ],
        ),
      );
    }).toList();

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => [
          pw.Wrap(
            spacing: 14,
            runSpacing: 14,
            children: labelWidgets,
          ),
        ],
      ),
    );

    return doc.save();
  }

  /// Nota de Venta o Cotización comercial en PDF lista para WhatsApp o impresión
  static Future<Uint8List> buildSalesNotePdf({
    required bool isQuote,
    required String clientName,
    required String businessName,
    required String businessTaxId,
    required List<({InventoryItem item, int qty, double unitPrice})> lines,
    required String notes,
    required String Function(double) formatAmount,
  }) async {
    final doc = pw.Document(
      title: isQuote ? 'Cotización AURA' : 'Nota de Venta AURA',
      creator: 'AURA SCAN',
    );
    final now = DateTime.now();
    final docNum =
        '${isQuote ? 'COT' : 'NV'}-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
    final total = lines.fold<double>(0.0, (s, l) => s + (l.qty * l.unitPrice));

    final tableRows = <pw.TableRow>[
      pw.TableRow(
        decoration: const pw.BoxDecoration(color: PdfColors.blue900),
        children: [
          for (final h in ['Cant.', 'Descripción', 'P. Unit.', 'Subtotal'])
            pw.Padding(
              padding: const pw.EdgeInsets.all(7),
              child: pw.Text(
                h,
                style: pw.TextStyle(
                  fontSize: 9.5,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.white,
                ),
              ),
            ),
        ],
      ),
    ];

    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      final sub = l.qty * l.unitPrice;
      tableRows.add(
        pw.TableRow(
          decoration: i.isOdd
              ? const pw.BoxDecoration(color: PdfColors.grey100)
              : null,
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.all(6),
              child: pw.Text(
                _pdfSafe('${l.qty} ${l.item.unit}'),
                style: const pw.TextStyle(fontSize: 9.5),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.all(6),
              child: pw.Text(
                _pdfSafe(
                  l.item.code.isNotEmpty
                      ? '${l.item.name} (${l.item.code})'
                      : l.item.name,
                ),
                style: const pw.TextStyle(fontSize: 9.5),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.all(6),
              child: pw.Text(
                _pdfSafe(formatAmount(l.unitPrice)),
                style: const pw.TextStyle(fontSize: 9.5),
              ),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.all(6),
              child: pw.Text(
                _pdfSafe(formatAmount(sub)),
                style: pw.TextStyle(
                  fontSize: 9.5,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      );
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (_) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    _pdfSafe(
                      businessName.trim().isNotEmpty
                          ? businessName.trim()
                          : 'AURA BUSINESS',
                    ),
                    style: pw.TextStyle(
                      fontSize: 16,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.blue900,
                    ),
                  ),
                  if (businessTaxId.trim().isNotEmpty)
                    pw.Text(
                      _pdfSafe('RUC / ID: ${businessTaxId.trim()}'),
                      style: const pw.TextStyle(
                        fontSize: 9.5,
                        color: PdfColors.grey700,
                      ),
                    ),
                ],
              ),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: pw.BoxDecoration(
                  border: pw.Border.all(color: PdfColors.blue800, width: 1),
                  borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
                ),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      isQuote ? 'COTIZACION' : 'NOTA DE VENTA',
                      style: pw.TextStyle(
                        fontSize: 12,
                        fontWeight: pw.FontWeight.bold,
                        color: PdfColors.blue900,
                      ),
                    ),
                    pw.Text(docNum, style: const pw.TextStyle(fontSize: 9)),
                    pw.Text('Fecha: $dateStr', style: const pw.TextStyle(fontSize: 9)),
                  ],
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(10),
            decoration: const pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
            ),
            child: pw.Text(
              _pdfSafe(
                'Cliente: ${clientName.trim().isNotEmpty ? clientName.trim() : 'Cliente General'}',
              ),
              style: pw.TextStyle(fontSize: 10.5, fontWeight: pw.FontWeight.bold),
            ),
          ),
          pw.SizedBox(height: 14),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey300, width: 0.6),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.2),
              1: pw.FlexColumnWidth(3.4),
              2: pw.FlexColumnWidth(1.5),
              3: pw.FlexColumnWidth(1.6),
            },
            children: tableRows,
          ),
          pw.SizedBox(height: 14),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Container(
              padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              decoration: const pw.BoxDecoration(
                color: PdfColors.blue50,
                borderRadius: pw.BorderRadius.all(pw.Radius.circular(6)),
              ),
              child: pw.Text(
                _pdfSafe('TOTAL: ${formatAmount(total)}'),
                style: pw.TextStyle(
                  fontSize: 14,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColors.blue900,
                ),
              ),
            ),
          ),
          if (notes.trim().isNotEmpty) ...[
            pw.SizedBox(height: 14),
            pw.Text(
              _pdfSafe('Observaciones: ${notes.trim()}'),
              style: const pw.TextStyle(fontSize: 9.5, color: PdfColors.grey700),
            ),
          ],
          pw.SizedBox(height: 22),
          pw.Text(
            'Generado con AURA SCAN',
            style: const pw.TextStyle(fontSize: 8.5, color: PdfColors.grey500),
          ),
        ],
      ),
    );
    return doc.save();
  }
}
