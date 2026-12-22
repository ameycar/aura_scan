import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../extract/services/xlsx_builder.dart';
import '../models/converted_document.dart';

class _ZipEntry {
  const _ZipEntry({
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

class _ZipStoreWriter {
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

  static Uint8List build(Map<String, Uint8List> files) {
    final out = BytesBuilder(copy: false);
    final entries = <_ZipEntry>[];

    for (final item in files.entries) {
      final nameBytes = utf8.encode(item.key);
      final data = item.value;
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

      entries.add(
        _ZipEntry(name: item.key, data: data, crc32: crc, offset: offset),
      );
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
}

String _xmlEsc(String input) {
  final cleaned = input.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');
  return cleaned
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

String _xmlUnesc(String input) {
  return input
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');
}

Uint8List _utf8Bytes(String s) => Uint8List.fromList(utf8.encode(s));

/// Construye un archivo Microsoft Word (.docx) real con texto, tablas y
/// recortes incrustados de logos, sellos, firmas y fotos.
class DocxBuilder {
  static Uint8List build(List<ConvertedPage> pages) {
    final files = <String, Uint8List>{};
    final mediaRels = StringBuffer();
    final bodyXml = StringBuffer();
    var imageCounter = 0;

    for (var pIdx = 0; pIdx < pages.length; pIdx++) {
      final page = pages[pIdx];
      if (pIdx > 0) {
        bodyXml.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      }

      for (final block in page.blocks) {
        final jc = block.align == 'center'
            ? 'center'
            : (block.align == 'right' ? 'right' : 'left');

        if (block.type == DocBlockType.visual &&
            block.croppedPngBytes != null &&
            block.croppedPngBytes!.isNotEmpty) {
          imageCounter++;
          final relId = 'rIdImg$imageCounter';
          final mediaPath = 'word/media/image$imageCounter.png';
          files[mediaPath] = block.croppedPngBytes!;
          mediaRels.write(
            '<Relationship  Target="media/image$imageCounter.png" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Id="$relId"/>',
          );

          final aspect = (block.croppedWidthPx > 0 && block.croppedHeightPx > 0)
              ? block.croppedWidthPx / block.croppedHeightPx
              : 1.8;
          final double maxWidthIn = switch (block.visualKind) {
            VisualAssetKind.logo => 2.1,
            VisualAssetKind.signature => 2.2,
            VisualAssetKind.stamp => 1.55,
            VisualAssetKind.photo => 4.8,
          };
          final double maxHeightIn = switch (block.visualKind) {
            VisualAssetKind.logo => 1.25,
            VisualAssetKind.signature => 1.15,
            VisualAssetKind.stamp => 1.55,
            VisualAssetKind.photo => 3.5,
          };

          var wIn = maxWidthIn;
          var hIn = wIn / math.max(0.25, aspect);
          if (hIn > maxHeightIn) {
            hIn = maxHeightIn;
            wIn = hIn * math.max(0.25, aspect);
          }
          final cx = (wIn * 914400).round();
          final cy = (hIn * 914400).round();

          bodyXml.write(
            '<w:p>'
            '<w:pPr><w:jc w:val="$jc"/><w:spacing w:before="80" w:after="100"/></w:pPr>'
            '<w:r>'
            '<w:drawing>'
            '<wp:inline distT="0" distB="0" distL="0" distR="0">'
            '<wp:extent cx="$cx" cy="$cy"/>'
            '<wp:docPr id="$imageCounter" name="AuraVisual$imageCounter"/>'
            '<wp:cNvGraphicFramePr>'
            '<a:graphicFrameLocks xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" noChangeAspect="1"/>'
            '</wp:cNvGraphicFramePr>'
            '<a:graphic xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">'
            '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture">'
            '<pic:pic xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture">'
            '<pic:nvPicPr>'
            '<pic:cNvPr id="${imageCounter + 100}" name="image$imageCounter.png"/>'
            '<pic:cNvPicPr/>'
            '</pic:nvPicPr>'
            '<pic:blipFill>'
            '<a:blip r:embed="$relId"/>'
            '<a:stretch><a:fillRect/></a:stretch>'
            '</pic:blipFill>'
            '<pic:spPr>'
            '<a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm>'
            '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
            '</pic:spPr>'
            '</pic:pic>'
            '</a:graphicData>'
            '</a:graphic>'
            '</wp:inline>'
            '</w:drawing>'
            '</w:r>'
            '</w:p>',
          );
          continue;
        }

        if (block.type == DocBlockType.table && block.rows.isNotEmpty) {
          final colCount = block.rows.fold<int>(
            1,
            (prev, r) => math.max(prev, r.length),
          );
          final colWidthDxa = (9600 / colCount).round();
          bodyXml.write(
            '<w:tbl>'
            '<w:tblPr>'
            '<w:tblW w:w="9600" w:type="dxa"/>'
            '<w:tblBorders>'
            '<w:top w:val="single" w:sz="4" w:space="0" w:color="CBD5E1"/>'
            '<w:left w:val="single" w:sz="4" w:space="0" w:color="CBD5E1"/>'
            '<w:bottom w:val="single" w:sz="4" w:space="0" w:color="CBD5E1"/>'
            '<w:right w:val="single" w:sz="4" w:space="0" w:color="CBD5E1"/>'
            '<w:insideH w:val="single" w:sz="4" w:space="0" w:color="E2E8F0"/>'
            '<w:insideV w:val="single" w:sz="4" w:space="0" w:color="E2E8F0"/>'
            '</w:tblBorders>'
            '</w:tblPr>',
          );

          for (var rIdx = 0; rIdx < block.rows.length; rIdx++) {
            final row = block.rows[rIdx];
            final isHeader = rIdx == 0;
            bodyXml.write('<w:tr>');
            for (var cIdx = 0; cIdx < colCount; cIdx++) {
              final cellText = cIdx < row.length ? row[cIdx] : '';
              final shading = isHeader
                  ? '<w:shd w:val="clear" w:color="auto" w:fill="EFF6FF"/>'
                  : '';
              final rPr = isHeader
                  ? '<w:rPr><w:b/><w:color w:val="0F172A"/><w:sz w:val="20"/></w:rPr>'
                  : '<w:rPr><w:sz w:val="20"/></w:rPr>';
              bodyXml.write(
                '<w:tc>'
                '<w:tcPr><w:tcW w:w="$colWidthDxa" w:type="dxa"/>$shading</w:tcPr>'
                '<w:p><w:pPr><w:spacing w:before="40" w:after="40"/></w:pPr>'
                '<w:r>$rPr<w:t xml:space="preserve">${_xmlEsc(cellText)}</w:t></w:r>'
                '</w:p></w:tc>',
              );
            }
            bodyXml.write('</w:tr>');
          }
          bodyXml.write('</w:tbl><w:p/>');
          continue;
        }

        if (block.type == DocBlockType.heading) {
          final styleId = block.level == 2 ? 'Heading2' : 'Heading1';
          final sz = block.level == 2 ? '26' : '32';
          bodyXml.write(
            '<w:p>'
            '<w:pPr><w:pStyle w:val="$styleId"/><w:jc w:val="$jc"/><w:spacing w:before="140" w:after="80"/></w:pPr>'
            '<w:r><w:rPr><w:b/><w:color w:val="0F172A"/><w:sz w:val="$sz"/></w:rPr>'
            '<w:t xml:space="preserve">${_xmlEsc(block.text)}</w:t></w:r>'
            '</w:p>',
          );
          continue;
        }

        final displayText =
            block.type == DocBlockType.listItem ? '• ${block.text}' : block.text;
        final boldTag = block.bold ? '<w:b/>' : '';
        final indentTag =
            block.type == DocBlockType.listItem ? '<w:ind w:left="360"/>' : '';
        bodyXml.write(
          '<w:p>'
          '<w:pPr><w:jc w:val="$jc"/>$indentTag<w:spacing w:before="40" w:after="80"/></w:pPr>'
          '<w:r><w:rPr>$boldTag<w:sz w:val="22"/></w:rPr>'
          '<w:t xml:space="preserve">${_xmlEsc(displayText)}</w:t></w:r>'
          '</w:p>',
        );
      }
    }

    final isLandscape =
        pages.isNotEmpty && pages.first.orientation == 'landscape';
    final sectPr = isLandscape
        ? '<w:sectPr><w:pgSz w:w="16838" w:h="11906" w:orient="landscape"/><w:pgMar w:top="1000" w:right="1000" w:bottom="1000" w:left="1000"/></w:sectPr>'
        : '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1080" w:right="1080" w:bottom="1080" w:left="1080"/></w:sectPr>';

    final documentXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing">'
        '<w:body>${bodyXml.toString()}$sectPr</w:body></w:document>';

    const contentTypesXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default ContentType="application/vnd.openxmlformats-package.relationships+xml" Extension="rels"/>'
        '<Default ContentType="application/xml" Extension="xml"/>'
        '<Default ContentType="image/png" Extension="png"/>'
        '<Default ContentType="image/jpeg" Extension="jpeg"/>'
        '<Override ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml" PartName="/word/document.xml"/>'
        '<Override ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml" PartName="/word/styles.xml"/>'
        '</Types>';

    const rootRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Target="word/document.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"/>'
        '</Relationships>';

    final docRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Target="styles.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles"/>'
        '${mediaRels.toString()}'
        '</Relationships>';

    const stylesXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
        '<w:docDefaults><w:rPrDefault><w:rPr>'
        '<w:rFonts w:ascii="Calibri" w:hAnsi="Calibri"/>'
        '<w:sz w:val="22"/><w:color w:val="1E293B"/>'
        '</w:rPr></w:rPrDefault></w:docDefaults>'
        '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>'
        '<w:style w:type="paragraph" w:styleId="Heading1"><w:name w:val="heading 1"/><w:rPr><w:b/><w:sz w:val="32"/></w:rPr></w:style>'
        '<w:style w:type="paragraph" w:styleId="Heading2"><w:name w:val="heading 2"/><w:rPr><w:b/><w:sz w:val="26"/></w:rPr></w:style>'
        '</w:styles>';

    files['[Content_Types].xml'] = _utf8Bytes(contentTypesXml);
    files['_rels/.rels'] = _utf8Bytes(rootRelsXml);
    files['word/document.xml'] = _utf8Bytes(documentXml);
    files['word/_rels/document.xml.rels'] = _utf8Bytes(docRelsXml);
    files['word/styles.xml'] = _utf8Bytes(stylesXml);

    return _ZipStoreWriter.build(files);
  }
}

/// Construye un archivo PowerPoint (.pptx) real con cajas de texto e imágenes
/// independientes — ideal tanto para PowerPoint como para importar editable en Canva.
class PptxBuilder {
  static Uint8List build(List<ConvertedPage> pages) {
    final files = <String, Uint8List>{};
    final isLandscape =
        pages.isNotEmpty && pages.first.orientation == 'landscape';
    // Tamaño de lienzo en EMUs (vertical tipo hoja A4 o 16:9 horizontal)
    final slideW = isLandscape ? 12192000 : 7560000;
    final slideH = isLandscape ? 6858000 : 10692000;
    final marginX = 450000;
    final contentW = slideW - (marginX * 2);

    final contentTypesOverrides = StringBuffer();
    final presSlideList = StringBuffer();
    final presRels = StringBuffer();
    var mediaCounter = 0;

    for (var sIdx = 0; sIdx < pages.length; sIdx++) {
      final slideNum = sIdx + 1;
      final page = pages[sIdx];
      contentTypesOverrides.write(
        '<Override  ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml" PartName="/ppt/slides/slide$slideNum.xml"/>',
      );
      presSlideList.write(
        '<p:sldId id="${255 + slideNum}" r:id="rIdSlide$slideNum"/>',
      );
      presRels.write(
        '<Relationship  Target="slides/slide$slideNum.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Id="rIdSlide$slideNum"/>',
      );

      final slideRels = StringBuffer(
        '<Relationship  Target="../slideLayouts/slideLayout1.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Id="rIdLayout"/>',
      );
      final shapesXml = StringBuffer();
      var shapeId = 2;
      var cursorY = 380000;

      for (final block in page.blocks) {
        if (cursorY > slideH - 550000) break;

        if (block.type == DocBlockType.visual &&
            block.croppedPngBytes != null &&
            block.croppedPngBytes!.isNotEmpty) {
          mediaCounter++;
          final relId = 'rIdImg$mediaCounter';
          files['ppt/media/image$mediaCounter.png'] = block.croppedPngBytes!;
          slideRels.write(
            '<Relationship  Target="../media/image$mediaCounter.png" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Id="$relId"/>',
          );

          final aspect = (block.croppedWidthPx > 0 && block.croppedHeightPx > 0)
              ? block.croppedWidthPx / block.croppedHeightPx
              : 1.8;
          final targetW = switch (block.visualKind) {
            VisualAssetKind.logo => 1850000,
            VisualAssetKind.signature => 2000000,
            VisualAssetKind.stamp => 1350000,
            VisualAssetKind.photo => math.min(contentW, 4200000),
          };
          var w = targetW;
          var h = (w / math.max(0.25, aspect)).round();
          const maxH = 1900000;
          if (h > maxH) {
            h = maxH;
            w = (h * math.max(0.25, aspect)).round();
          }

          int xPos;
          if (block.box != null) {
            xPos = (block.box!.xmin * slideW)
                .round()
                .clamp(marginX, math.max(marginX, slideW - marginX - w));
          } else if (block.align == 'center') {
            xPos = ((slideW - w) / 2).round();
          } else if (block.align == 'right') {
            xPos = slideW - marginX - w;
          } else {
            xPos = marginX;
          }

          shapesXml.write(
            '<p:pic>'
            '<p:nvPicPr>'
            '<p:cNvPr id="${shapeId++}" name="${block.visualKindLabel}$mediaCounter"/>'
            '<p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr>'
            '<p:nvPr/>'
            '</p:nvPicPr>'
            '<p:blipFill>'
            '<a:blip r:embed="$relId"/>'
            '<a:stretch><a:fillRect/></a:stretch>'
            '</p:blipFill>'
            '<p:spPr>'
            '<a:xfrm><a:off x="$xPos" y="$cursorY"/><a:ext cx="$w" cy="$h"/></a:xfrm>'
            '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
            '</p:spPr>'
            '</p:pic>',
          );
          cursorY += h + 150000;
          continue;
        }

        if (block.type == DocBlockType.table && block.rows.isNotEmpty) {
          final colCount = block.rows.fold<int>(
            1,
            (prev, r) => math.max(prev, r.length),
          );
          final colW = (contentW / colCount).round();
          final rowH = 310000;
          final tblH = math.min(
            block.rows.length * rowH,
            math.max(400000, slideH - cursorY - 350000),
          );

          final gridCols = List.generate(
            colCount,
            (_) => '<a:gridCol w="$colW"/>',
          ).join();
          final rowsXml = StringBuffer();
          for (var rIdx = 0; rIdx < block.rows.length; rIdx++) {
            final row = block.rows[rIdx];
            final isHeader = rIdx == 0;
            rowsXml.write('<a:tr h="$rowH">');
            for (var cIdx = 0; cIdx < colCount; cIdx++) {
              final cellText = cIdx < row.length ? row[cIdx] : '';
              final fill = isHeader
                  ? '<a:solidFill><a:srgbClr val="1D4ED8"/></a:solidFill>'
                  : '<a:solidFill><a:srgbClr val="${rIdx.isEven ? 'F8FAFC' : 'FFFFFF'}"/></a:solidFill>';
              final color = isHeader ? 'FFFFFF' : '0F172A';
              final boldAttr = isHeader ? ' b="1"' : '';
              rowsXml.write(
                '<a:tc>'
                '<a:txBody><a:bodyPr/><a:lstStyle/>'
                '<a:p><a:r><a:rPr lang="es-ES" sz="1100"$boldAttr><a:solidFill><a:srgbClr val="$color"/></a:solidFill></a:rPr>'
                '<a:t>${_xmlEsc(cellText)}</a:t></a:r></a:p></a:txBody>'
                '<a:tcPr>$fill</a:tcPr>'
                '</a:tc>',
              );
            }
            rowsXml.write('</a:tr>');
          }

          shapesXml.write(
            '<p:graphicFrame>'
            '<p:nvGraphicFramePr>'
            '<p:cNvPr id="${shapeId++}" name="Tabla$shapeId"/>'
            '<p:cNvGraphicFramePr/>'
            '<p:nvPr/>'
            '</p:nvGraphicFramePr>'
            '<p:xfrm><a:off x="$marginX" y="$cursorY"/><a:ext cx="$contentW" cy="$tblH"/></p:xfrm>'
            '<a:graphic>'
            '<a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/table">'
            '<a:tbl><a:tblPr firstRow="1" bandRow="1"/>'
            '<a:tblGrid>$gridCols</a:tblGrid>'
            '${rowsXml.toString()}'
            '</a:tbl></a:graphicData></a:graphic></p:graphicFrame>',
          );
          cursorY += tblH + 180000;
          continue;
        }

        final txt =
            block.type == DocBlockType.listItem ? '• ${block.text}' : block.text;
        final isHeading = block.type == DocBlockType.heading;
        final fontSz = isHeading ? (block.level == 2 ? 1800 : 2200) : 1300;
        final boldAttr = (isHeading || block.bold) ? ' b="1"' : '';
        final algn = block.align == 'center'
            ? 'ctr'
            : (block.align == 'right' ? 'r' : 'l');
        final charsPerLine = isLandscape ? 88 : 56;
        final estLines = math.max(1, (txt.length / charsPerLine).ceil());
        final boxH = (estLines * (isHeading ? 360000 : 250000)) + 120000;

        shapesXml.write(
          '<p:sp>'
          '<p:nvSpPr>'
          '<p:cNvPr id="${shapeId++}" name="Texto$shapeId"/>'
          '<p:cNvSpPr txBox="1"/>'
          '<p:nvPr/>'
          '</p:nvSpPr>'
          '<p:spPr>'
          '<a:xfrm><a:off x="$marginX" y="$cursorY"/><a:ext cx="$contentW" cy="$boxH"/></a:xfrm>'
          '<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>'
          '<a:noFill/>'
          '</p:spPr>'
          '<p:txBody>'
          '<a:bodyPr wrap="square" lIns="45720" tIns="22860" rIns="45720" bIns="22860"/>'
          '<a:lstStyle/>'
          '<a:p><a:pPr algn="$algn"/>'
          '<a:r><a:rPr lang="es-ES" sz="$fontSz"$boldAttr>'
          '<a:solidFill><a:srgbClr val="${isHeading ? '0F172A' : '1E293B'}"/></a:solidFill>'
          '</a:rPr><a:t>${_xmlEsc(txt)}</a:t></a:r></a:p>'
          '</p:txBody>'
          '</p:sp>',
        );
        cursorY += boxH + 70000;
      }

      final slideXml =
          '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
          '<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
          'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
          'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
          '<p:cSld>'
          '<p:bg><p:bgPr><a:solidFill><a:srgbClr val="FFFFFF"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>'
          '<p:spTree>'
          '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
          '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>'
          '${shapesXml.toString()}'
          '</p:spTree></p:cSld>'
          '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>';

      files['ppt/slides/slide$slideNum.xml'] = _utf8Bytes(slideXml);
      files['ppt/slides/_rels/slide$slideNum.xml.rels'] = _utf8Bytes(
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '${slideRels.toString()}</Relationships>',
      );
    }

    final contentTypesXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default ContentType="application/vnd.openxmlformats-package.relationships+xml" Extension="rels"/>'
        '<Default ContentType="application/xml" Extension="xml"/>'
        '<Default ContentType="image/png" Extension="png"/>'
        '<Default ContentType="image/jpeg" Extension="jpeg"/>'
        '<Override ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml" PartName="/ppt/presentation.xml"/>'
        '<Override ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml" PartName="/ppt/slideMasters/slideMaster1.xml"/>'
        '<Override ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml" PartName="/ppt/slideLayouts/slideLayout1.xml"/>'
        '<Override ContentType="application/vnd.openxmlformats-officedocument.theme+xml" PartName="/ppt/theme/theme1.xml"/>'
        '${contentTypesOverrides.toString()}'
        '</Types>';

    const rootRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Target="ppt/presentation.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"/>'
        '</Relationships>';

    final presentationXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
        '<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rIdMaster"/></p:sldMasterIdLst>'
        '<p:sldIdLst>${presSlideList.toString()}</p:sldIdLst>'
        '<p:sldSz cx="$slideW" cy="$slideH"/>'
        '<p:notesSz cx="6858000" cy="9144000"/>'
        '</p:presentation>';

    final presentationRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rIdMaster" Target="slideMasters/slideMaster1.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster"/>'
        '${presRels.toString()}'
        '</Relationships>';

    const slideMasterXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<p:sldMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">'
        '<p:cSld><p:spTree>'
        '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
        '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>'
        '</p:spTree></p:cSld>'
        '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
        '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>'
        '</p:sldMaster>';

    const slideMasterRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Target="../slideLayouts/slideLayout1.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout"/>'
        '<Relationship Id="rId2" Target="../theme/theme1.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme"/>'
        '</Relationships>';

    const slideLayoutXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<p:sldLayout xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" '
        'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" '
        'xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" type="blank" preserve="1">'
        '<p:cSld name="Blank"><p:spTree>'
        '<p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>'
        '<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>'
        '</p:spTree></p:cSld>'
        '<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>';

    const slideLayoutRelsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Target="../slideMasters/slideMaster1.xml" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster"/>'
        '</Relationships>';

    const themeXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="AuraTheme">'
        '<a:themeElements>'
        '<a:clrScheme name="Aura"><a:dk1><a:srgbClr val="0F172A"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>'
        '<a:dk2><a:srgbClr val="1E293B"/></a:dk2><a:lt2><a:srgbClr val="F8FAFC"/></a:lt2>'
        '<a:accent1><a:srgbClr val="1D4ED8"/></a:accent1><a:accent2><a:srgbClr val="0EA5E9"/></a:accent2>'
        '<a:accent3><a:srgbClr val="10B981"/></a:accent3><a:accent4><a:srgbClr val="F59E0B"/></a:accent4>'
        '<a:accent5><a:srgbClr val="6366F1"/></a:accent5><a:accent6><a:srgbClr val="EC4899"/></a:accent6>'
        '<a:hlink><a:srgbClr val="2563EB"/></a:hlink><a:folHlink><a:srgbClr val="7C3AED"/></a:folHlink>'
        '</a:clrScheme>'
        '<a:fontScheme name="AuraFont"><a:majorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>'
        '<a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme>'
        '<a:fmtScheme name="AuraFmt"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>'
        '<a:lnStyleLst><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>'
        '<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>'
        '<a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst>'
        '</a:fmtScheme></a:themeElements></a:theme>';

    files['[Content_Types].xml'] = _utf8Bytes(contentTypesXml);
    files['_rels/.rels'] = _utf8Bytes(rootRelsXml);
    files['ppt/presentation.xml'] = _utf8Bytes(presentationXml);
    files['ppt/_rels/presentation.xml.rels'] = _utf8Bytes(presentationRelsXml);
    files['ppt/slideMasters/slideMaster1.xml'] = _utf8Bytes(slideMasterXml);
    files['ppt/slideMasters/_rels/slideMaster1.xml.rels'] =
        _utf8Bytes(slideMasterRelsXml);
    files['ppt/slideLayouts/slideLayout1.xml'] = _utf8Bytes(slideLayoutXml);
    files['ppt/slideLayouts/_rels/slideLayout1.xml.rels'] =
        _utf8Bytes(slideLayoutRelsXml);
    files['ppt/theme/theme1.xml'] = _utf8Bytes(themeXml);

    return _ZipStoreWriter.build(files);
  }
}

/// Convierte tablas/bloques extraídos en un Excel (.xlsx) real con totales.
class ExcelFromPagesBuilder {
  static double? _tryParseAmount(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'S/|USD|PEN|\$|€|\s'), '')
        .replaceAll(',', '.');
    if (cleaned.isEmpty) return null;
    if (!RegExp(r'^-?\d+(\.\d+)?$').hasMatch(cleaned)) return null;
    return double.tryParse(cleaned);
  }

  static Uint8List build(List<ConvertedPage> pages, {String sheetName = 'AURA_Excel'}) {
    final rows = <List<XlsxCell>>[];
    var maxCols = 2;

    for (final page in pages) {
      final tableBlocks =
          page.blocks.where((b) => b.type == DocBlockType.table && b.rows.isNotEmpty).toList();

      if (tableBlocks.isNotEmpty) {
        for (final tbl in tableBlocks) {
          final cols = tbl.rows.fold<int>(1, (p, r) => math.max(p, r.length));
          maxCols = math.max(maxCols, cols);
          final numericSums = List<double>.filled(cols, 0.0);
          final numericHits = List<int>.filled(cols, 0);

          for (var rIdx = 0; rIdx < tbl.rows.length; rIdx++) {
            final srcRow = tbl.rows[rIdx];
            final isHeader = rIdx == 0;
            final outRow = <XlsxCell>[];
            for (var cIdx = 0; cIdx < cols; cIdx++) {
              final text = cIdx < srcRow.length ? srcRow[cIdx] : '';
              if (isHeader) {
                outRow.add(XlsxCell.text(text, style: 1));
              } else {
                final numVal = _tryParseAmount(text);
                if (numVal != null) {
                  numericSums[cIdx] += numVal;
                  numericHits[cIdx]++;
                  outRow.add(XlsxCell.number(numVal, style: 2));
                } else {
                  outRow.add(XlsxCell.text(text, style: 0));
                }
              }
            }
            rows.add(outRow);
          }

          if (tbl.rows.length >= 3 && numericHits.any((h) => h >= 2)) {
            final totalRow = <XlsxCell>[
              const XlsxCell.text('TOTAL', style: 3),
            ];
            for (var cIdx = 1; cIdx < cols; cIdx++) {
              if (numericHits[cIdx] >= 2) {
                totalRow.add(XlsxCell.number(numericSums[cIdx], style: 4));
              } else {
                totalRow.add(const XlsxCell.text('', style: 3));
              }
            }
            rows.add(totalRow);
          }
          rows.add(const [XlsxCell.text('')]);
        }
      } else {
        rows.add(const [
          XlsxCell.text('Sección', style: 1),
          XlsxCell.text('Contenido', style: 1),
        ]);
        for (final b in page.blocks) {
          if (b.text.trim().isEmpty) continue;
          final kind = b.type == DocBlockType.heading ? 'Título' : 'Texto';
          rows.add([
            XlsxCell.text(kind, style: 0),
            XlsxCell.text(b.text.trim(), style: 0),
          ]);
        }
      }
    }

    if (rows.isEmpty) {
      rows.add(const [XlsxCell.text('Sin datos extraídos', style: 1)]);
    }

    final widths = List<double>.generate(
      maxCols,
      (i) => i == 0 ? 28.0 : 18.0,
    );

    return XlsxBuilder.buildSingleSheet(
      sheetName: sheetName,
      rows: rows,
      columnWidths: widths,
    );
  }
}

/// Conversor offline de Word (.docx) a PDF (lee textos, encabezados, tablas e imágenes).
class DocxToPdfConverter {
  static String _pdfSafe(String s) {
    final normalized = s
        .replaceAll('“', '"')
        .replaceAll('”', '"')
        .replaceAll('‘', "'")
        .replaceAll('’', "'")
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('…', '...')
        .replaceAll('•', '*');
    final buf = StringBuffer();
    for (final code in normalized.runes) {
      if (code == 9 || code == 10 || (code >= 32 && code <= 255)) {
        buf.writeCharCode(code);
      } else {
        buf.write(' ');
      }
    }
    return buf.toString();
  }

  static String _extractTexts(String xmlFragment) {
    final matches = RegExp(r'<w:t[^>]*>([\s\S]*?)</w:t>').allMatches(xmlFragment);
    final sb = StringBuffer();
    for (final m in matches) {
      sb.write(_xmlUnesc(m.group(1) ?? ''));
    }
    return sb.toString().trim();
  }

  static Future<Uint8List> convert(Uint8List docxBytes) async {
    final archive = ZipDecoder().decodeBytes(docxBytes);
    String? docXml;
    String? relsXml;
    final mediaFiles = <String, Uint8List>{};

    for (final f in archive.files) {
      if (!f.isFile) continue;
      final dynamic raw = f.content;
      if (raw is! List<int>) continue;
      final bytes = Uint8List.fromList(raw);
      if (f.name == 'word/document.xml') {
        docXml = utf8.decode(bytes, allowMalformed: true);
      } else if (f.name == 'word/_rels/document.xml.rels') {
        relsXml = utf8.decode(bytes, allowMalformed: true);
      } else if (f.name.startsWith('word/media/')) {
        mediaFiles[f.name.replaceFirst('word/', '')] = bytes;
      }
    }

    if (docXml == null || docXml.isEmpty) {
      throw Exception('El archivo .docx no contiene un documento válido.');
    }

    final relMap = <String, String>{};
    if (relsXml != null) {
      for (final m in RegExp(
        r'Id="([^"]+)"[^>]*Target="([^"]+)"',
      ).allMatches(relsXml)) {
        final id = m.group(1);
        final target = m.group(2);
        if (id != null && target != null) {
          relMap[id] = target.replaceFirst(RegExp(r'^/'), '');
        }
      }
    }

    final bodyMatch = RegExp(r'<w:body[^>]*>([\s\S]*?)</w:body>').firstMatch(docXml);
    final body = bodyMatch?.group(1) ?? docXml;

    final widgets = <pw.Widget>[];
    final tokenRegex = RegExp(r'<w:tbl\b[\s\S]*?</w:tbl>|<w:p\b[\s\S]*?</w:p>');

    for (final m in tokenRegex.allMatches(body)) {
      final chunk = m.group(0) ?? '';

      if (chunk.startsWith('<w:tbl')) {
        final tableRows = <pw.TableRow>[];
        final trMatches = RegExp(r'<w:tr\b[\s\S]*?</w:tr>').allMatches(chunk);
        var rowIndex = 0;
        for (final tr in trMatches) {
          final cells = <pw.Widget>[];
          final tcMatches =
              RegExp(r'<w:tc\b[\s\S]*?</w:tc>').allMatches(tr.group(0) ?? '');
          for (final tc in tcMatches) {
            final cellTxt = _pdfSafe(_extractTexts(tc.group(0) ?? ''));
            cells.add(
              pw.Padding(
                padding: const pw.EdgeInsets.all(5),
                child: pw.Text(
                  cellTxt,
                  style: pw.TextStyle(
                    fontSize: 9.5,
                    fontWeight:
                        rowIndex == 0 ? pw.FontWeight.bold : pw.FontWeight.normal,
                  ),
                ),
              ),
            );
          }
          if (cells.isNotEmpty) {
            tableRows.add(
              pw.TableRow(
                decoration: rowIndex == 0
                    ? const pw.BoxDecoration(color: PdfColors.blue50)
                    : null,
                children: cells,
              ),
            );
            rowIndex++;
          }
        }
        if (tableRows.isNotEmpty) {
          widgets.add(
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 10),
              child: pw.Table(
                border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.6),
                children: tableRows,
              ),
            ),
          );
        }
        continue;
      }

      // Imágenes incrustadas en el párrafo
      for (final imgMatch in RegExp(r'r:embed="([^"]+)"').allMatches(chunk)) {
        final relId = imgMatch.group(1);
        final target = relId != null ? relMap[relId] : null;
        final imgBytes = target != null ? mediaFiles[target] : null;
        if (imgBytes != null && imgBytes.isNotEmpty) {
          try {
            widgets.add(
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(vertical: 6),
                child: pw.Center(
                  child: pw.ConstrainedBox(
                    constraints: const pw.BoxConstraints(
                      maxWidth: 380,
                      maxHeight: 240,
                    ),
                    child: pw.Image(
                      pw.MemoryImage(imgBytes),
                      fit: pw.BoxFit.contain,
                    ),
                  ),
                ),
              ),
            );
          } catch (_) {}
        }
      }

      final text = _pdfSafe(_extractTexts(chunk));
      if (text.isEmpty) continue;

      final isHeading1 = chunk.contains('Heading1') || chunk.contains('Ttulo1');
      final isHeading2 = chunk.contains('Heading2') || chunk.contains('Ttulo2');
      final isBold = isHeading1 || isHeading2 || chunk.contains('<w:b/>') || chunk.contains('<w:b ');
      final align = chunk.contains('w:val="center"')
          ? pw.TextAlign.center
          : (chunk.contains('w:val="right"')
              ? pw.TextAlign.right
              : pw.TextAlign.left);

      widgets.add(
        pw.Padding(
          padding: pw.EdgeInsets.only(bottom: isHeading1 ? 8 : 5),
          child: pw.Text(
            text,
            textAlign: align,
            style: pw.TextStyle(
              fontSize: isHeading1 ? 16 : (isHeading2 ? 13 : 10.5),
              fontWeight: isBold ? pw.FontWeight.bold : pw.FontWeight.normal,
              color: PdfColors.grey900,
              lineSpacing: 2.2,
            ),
          ),
        ),
      );
    }

    if (widgets.isEmpty) {
      widgets.add(
        pw.Text('Documento sin contenido textual legible.'),
      );
    }

    final pdf = pw.Document(creator: 'AURA SCAN Conversor Pro');
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (_) => widgets,
      ),
    );
    return pdf.save();
  }
}
