import 'dart:convert';
import 'dart:typed_data';

class XlsxCell {
  const XlsxCell.text(this.textValue, {this.style = 0}) : numValue = null;
  const XlsxCell.number(this.numValue, {this.style = 2}) : textValue = null;

  final String? textValue;
  final double? numValue;
  final int style;
}

class _ZipFileEntry {
  const _ZipFileEntry({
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

/// Generador OpenXML (.xlsx) 100 % Dart puro, sin dependencias nativas.
/// Compatible con Microsoft Excel, Google Sheets, LibreOffice y Apple Numbers.
class XlsxBuilder {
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

  static int _computeCrc32(Uint8List bytes) {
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

  static void _writeU16(BytesBuilder b, int value) {
    b.addByte(value & 0xFF);
    b.addByte((value >> 8) & 0xFF);
  }

  static void _writeU32(BytesBuilder b, int value) {
    b.addByte(value & 0xFF);
    b.addByte((value >> 8) & 0xFF);
    b.addByte((value >> 16) & 0xFF);
    b.addByte((value >> 24) & 0xFF);
  }

  static Uint8List _buildZipStore(Map<String, String> files) {
    final out = BytesBuilder(copy: false);
    final entries = <_ZipFileEntry>[];

    for (final entry in files.entries) {
      final nameBytes = utf8.encode(entry.key);
      final dataBytes = Uint8List.fromList(utf8.encode(entry.value));
      final crc = _computeCrc32(dataBytes);
      final offset = out.length;

      // Local File Header
      _writeU32(out, 0x04034B50);
      _writeU16(out, 20); // version needed
      _writeU16(out, 0x0800); // UTF-8 flag
      _writeU16(out, 0); // STORE (sin compresión)
      _writeU16(out, 0); // mod time
      _writeU16(out, 0); // mod date
      _writeU32(out, crc);
      _writeU32(out, dataBytes.length);
      _writeU32(out, dataBytes.length);
      _writeU16(out, nameBytes.length);
      _writeU16(out, 0); // extra length
      out.add(nameBytes);
      out.add(dataBytes);

      entries.add(
        _ZipFileEntry(
          name: entry.key,
          data: dataBytes,
          crc32: crc,
          offset: offset,
        ),
      );
    }

    final cdOffset = out.length;
    for (final e in entries) {
      final nameBytes = utf8.encode(e.name);
      // Central Directory Header
      _writeU32(out, 0x02014B50);
      _writeU16(out, 20); // version made by
      _writeU16(out, 20); // version needed
      _writeU16(out, 0x0800); // UTF-8
      _writeU16(out, 0); // STORE
      _writeU16(out, 0);
      _writeU16(out, 0);
      _writeU32(out, e.crc32);
      _writeU32(out, e.data.length);
      _writeU32(out, e.data.length);
      _writeU16(out, nameBytes.length);
      _writeU16(out, 0); // extra
      _writeU16(out, 0); // comment
      _writeU16(out, 0); // disk start
      _writeU16(out, 0); // internal attr
      _writeU32(out, 0); // external attr
      _writeU32(out, e.offset);
      out.add(nameBytes);
    }

    final cdSize = out.length - cdOffset;
    // End of Central Directory Record
    _writeU32(out, 0x06054B50);
    _writeU16(out, 0);
    _writeU16(out, 0);
    _writeU16(out, entries.length);
    _writeU16(out, entries.length);
    _writeU32(out, cdSize);
    _writeU32(out, cdOffset);
    _writeU16(out, 0);

    return out.toBytes();
  }

  static Uint8List buildSingleSheet({
    required String sheetName,
    required List<List<XlsxCell>> rows,
    List<double>? columnWidths,
  }) {
    final safeSheetName = _escapeXml(
      sheetName.replaceAll(RegExp(r'[:\\/?*\[\]]'), '').trim().isEmpty
          ? 'AURA_Extract'
          : sheetName.replaceAll(RegExp(r'[:\\/?*\[\]]'), '').trim(),
    );

    final sheetXml = StringBuffer();
    sheetXml.write(
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">',
    );

    if (columnWidths != null && columnWidths.isNotEmpty) {
      sheetXml.write('<cols>');
      for (var i = 0; i < columnWidths.length; i++) {
        final idx = i + 1;
        sheetXml.write(
          '<col min="$idx" max="$idx" width="${columnWidths[i].toStringAsFixed(1)}" customWidth="1"/>',
        );
      }
      sheetXml.write('</cols>');
    }

    sheetXml.write('<sheetData>');
    for (var r = 0; r < rows.length; r++) {
      final rowNum = r + 1;
      sheetXml.write('<row r="$rowNum">');
      final row = rows[r];
      for (var c = 0; c < row.length; c++) {
        final cell = row[c];
        final ref = '${_colLetter(c)}$rowNum';
        if (cell.numValue != null) {
          sheetXml.write(
            '<c r="$ref" s="${cell.style}"><v>${cell.numValue!.toStringAsFixed(2)}</v></c>',
          );
        } else {
          final escaped = _escapeXml(cell.textValue ?? '');
          sheetXml.write(
            '<c r="$ref" s="${cell.style}" t="inlineStr"><is><t xml:space="preserve">$escaped</t></is></c>',
          );
        }
      }
      sheetXml.write('</row>');
    }
    sheetXml.write('</sheetData></worksheet>');

    const contentTypesXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
        '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
        '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
        '</Types>';

    const rootRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
        '</Relationships>';

    final workbookXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
        '<sheets><sheet name="$safeSheetName" sheetId="1" r:id="rId1"/></sheets>'
        '</workbook>';

    const workbookRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
        '</Relationships>';

    // Estilos:
    // 0: texto normal
    // 1: encabezado azul oscuro con texto blanco negrita
    // 2: número con 2 decimales (#,##0.00)
    // 3: texto negrita (totales / subtítulos)
    // 4: número negrita con fondo gris suave (#,##0.00)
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
        '<fill><patternFill patternType="solid"><fgColor rgb="FFE2E8F0"/><bgColor indexed="64"/></patternFill></fill>'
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
        '</cellXfs>'
        '</styleSheet>';

    return _buildZipStore({
      '[Content_Types].xml': contentTypesXml,
      '_rels/.rels': rootRelsXml,
      'xl/workbook.xml': workbookXml,
      'xl/_rels/workbook.xml.rels': workbookRelsXml,
      'xl/styles.xml': stylesXml,
      'xl/worksheets/sheet1.xml': sheetXml.toString(),
    });
  }
}
