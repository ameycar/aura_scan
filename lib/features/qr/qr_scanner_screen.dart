import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/theme/app_theme.dart';
import '../converter/models/converted_document.dart';
import '../converter/services/office_document_builders.dart';
import '../documents/providers/documents_provider.dart';
import '../inventory/models/inventory_item.dart';
import '../inventory/providers/inventory_provider.dart';
import '../inventory/services/pro_barcode_scanner.dart';
import 'live_qr_camera_screen.dart';

enum _QrPayloadKind {
  link,
  invoice,
  wifi,
  vcard,
  structured,
  text,
}

class _ParsedQrPayload {
  const _ParsedQrPayload({
    required this.raw,
    required this.kind,
    required this.title,
    required this.rows,
    this.launchUrl,
  });

  final String raw;
  final _QrPayloadKind kind;
  final String title;
  final List<List<String>> rows;
  final String? launchUrl;

  String get kindLabel => switch (kind) {
        _QrPayloadKind.link => 'Enlace Web',
        _QrPayloadKind.invoice => 'Comprobante / Factura',
        _QrPayloadKind.wifi => 'Red Wi-Fi',
        _QrPayloadKind.vcard => 'Contacto vCard',
        _QrPayloadKind.structured => 'Datos Estructurados',
        _QrPayloadKind.text => 'Código / Texto',
      };
}

class _QrExportArtifact {
  const _QrExportArtifact({
    required this.bytes,
    required this.filename,
    required this.formatCode,
    required this.mimeType,
    required this.title,
  });

  final Uint8List bytes;
  final String filename;
  final String formatCode;
  final String mimeType;
  final String title;
}

class QrScannerScreen extends ConsumerStatefulWidget {
  const QrScannerScreen({super.key});

  @override
  ConsumerState<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends ConsumerState<QrScannerScreen> {
  final TextEditingController _manualCtrl = TextEditingController();
  bool _scanning = false;
  bool _exporting = false;
  bool _savingPhone = false;
  bool _savingVault = false;
  bool _savedVault = false;
  _ParsedQrPayload? _parsed;
  _QrExportArtifact? _artifact;
  final List<String> _sessionHistory = [];

  @override
  void dispose() {
    _manualCtrl.dispose();
    super.dispose();
  }

  _ParsedQrPayload _parseContent(String input) {
    final raw = input.trim();

    // 1. Enlace web
    if (RegExp(r'^(https?://|www\.)', caseSensitive: false).hasMatch(raw)) {
      final normalized =
          raw.toLowerCase().startsWith('http') ? raw : 'https://$raw';
      return _ParsedQrPayload(
        raw: raw,
        kind: _QrPayloadKind.link,
        title: 'Enlace escaneado',
        launchUrl: normalized,
        rows: [
          ['Campo', 'Valor'],
          ['Tipo', 'Enlace Web'],
          ['URL', normalized],
        ],
      );
    }

    // 2. Comprobante electrónico (formato SUNAT / Latinoamérica separado por "|")
    if (raw.contains('|') && raw.split('|').length >= 6) {
      final parts = raw.split('|').map((e) => e.trim()).toList();
      final labels = [
        'RUC / ID Emisor',
        'Tipo Comprobante',
        'Serie',
        'Número',
        'IGV / Impuesto',
        'Importe Total',
        'Fecha Emisión',
        'Tipo Doc. Cliente',
        'Nro. Doc. Cliente',
        'Hash / Código',
      ];
      final rows = <List<String>>[
        ['Campo', 'Valor'],
      ];
      for (var i = 0; i < parts.length; i++) {
        if (parts[i].isEmpty) continue;
        final label = i < labels.length ? labels[i] : 'Dato ${i + 1}';
        rows.add([label, parts[i]]);
      }
      return _ParsedQrPayload(
        raw: raw,
        kind: _QrPayloadKind.invoice,
        title: 'Comprobante ${parts.length > 3 ? '${parts[2]}-${parts[3]}' : ''}'.trim(),
        rows: rows,
      );
    }

    // 3. Wi-Fi QR
    if (raw.toUpperCase().startsWith('WIFI:')) {
      String grab(String key) {
        final m = RegExp('$key:([^;]*)', caseSensitive: false).firstMatch(raw);
        return (m?.group(1) ?? '').trim();
      }

      return _ParsedQrPayload(
        raw: raw,
        kind: _QrPayloadKind.wifi,
        title: 'Wi-Fi ${grab('S')}',
        rows: [
          ['Campo', 'Valor'],
          ['Red (SSID)', grab('S')],
          ['Contraseña', grab('P')],
          ['Seguridad', grab('T')],
        ],
      );
    }

    // 4. Contacto vCard
    if (raw.toUpperCase().contains('BEGIN:VCARD')) {
      final rows = <List<String>>[
        ['Campo', 'Valor'],
      ];
      for (final line in raw.split(RegExp(r'\r?\n'))) {
        final idx = line.indexOf(':');
        if (idx <= 0) continue;
        final k = line.substring(0, idx).toUpperCase();
        final v = line.substring(idx + 1).trim();
        if (v.isEmpty || k == 'BEGIN' || k == 'END' || k == 'VERSION') continue;
        final nice = k.startsWith('FN')
            ? 'Nombre'
            : (k.startsWith('TEL')
                ? 'Teléfono'
                : (k.startsWith('EMAIL')
                    ? 'Correo'
                    : (k.startsWith('ORG') ? 'Empresa' : k)));
        rows.add([nice, v]);
      }
      return _ParsedQrPayload(
        raw: raw,
        kind: _QrPayloadKind.vcard,
        title: 'Contacto QR',
        rows: rows,
      );
    }

    // 5. JSON
    if ((raw.startsWith('{') && raw.endsWith('}')) ||
        (raw.startsWith('[') && raw.endsWith(']'))) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final rows = <List<String>>[
            ['Campo', 'Valor'],
            ...decoded.entries.map((e) => [e.key, e.value?.toString() ?? '']),
          ];
          return _ParsedQrPayload(
            raw: raw,
            kind: _QrPayloadKind.structured,
            title: 'Datos JSON QR',
            rows: rows,
          );
        }
        if (decoded is List && decoded.isNotEmpty) {
          if (decoded.first is Map) {
            final keys = (decoded.first as Map).keys.map((e) => '$e').toList();
            final rows = <List<String>>[keys];
            for (final item in decoded) {
              if (item is Map) {
                rows.add(keys.map((k) => '${item[k] ?? ''}').toList());
              }
            }
            return _ParsedQrPayload(
              raw: raw,
              kind: _QrPayloadKind.structured,
              title: 'Tabla JSON QR',
              rows: rows,
            );
          }
        }
      } catch (_) {}
    }

    // 6. Líneas / CSV / Clave:Valor
    final lines = raw
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (lines.length >= 2 && lines.every((l) => l.contains(',') || l.contains(';'))) {
      final sep = lines.first.contains(';') ? ';' : ',';
      final rows = lines
          .map((l) => l.split(sep).map((c) => c.trim()).toList())
          .toList();
      return _ParsedQrPayload(
        raw: raw,
        kind: _QrPayloadKind.structured,
        title: 'Tabla escaneada QR',
        rows: rows,
      );
    }

    if (lines.length >= 2 && lines.where((l) => l.contains(':')).length >= 2) {
      final rows = <List<String>>[
        ['Campo', 'Valor'],
      ];
      for (final line in lines) {
        final idx = line.indexOf(':');
        if (idx > 0) {
          rows.add([
            line.substring(0, idx).trim(),
            line.substring(idx + 1).trim(),
          ]);
        } else {
          rows.add(['Dato', line]);
        }
      }
      return _ParsedQrPayload(
        raw: raw,
        kind: _QrPayloadKind.structured,
        title: 'Datos escaneados QR',
        rows: rows,
      );
    }

    return _ParsedQrPayload(
      raw: raw,
      kind: _QrPayloadKind.text,
      title: 'Lectura QR / Barras',
      rows: [
        ['Campo', 'Contenido'],
        ['Valor leído', raw],
      ],
    );
  }

  void _setScannedValue(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _parsed = _parseContent(clean);
      _artifact = null;
      _savedVault = false;
      _sessionHistory.remove(clean);
      _sessionHistory.insert(0, clean);
      if (_sessionHistory.length > 10) _sessionHistory.removeLast();
    });
  }

  Future<void> _scan({required bool fromCamera}) async {
    if (_scanning) return;
    if (!ProBarcodeScanner.isSupported) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'El escáner de cámara está disponible en Android/iOS. Puedes pegar el contenido abajo.',
          ),
        ),
      );
      return;
    }

    setState(() => _scanning = true);
    try {
      final value = fromCamera
          ? await Navigator.of(context).push<String>(
              MaterialPageRoute(builder: (_) => const LiveQrCameraScreen()),
            )
          : await ProBarcodeScanner.scanFromGallery();
      if (!mounted || value == null) return;
      if (value.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se detectó ningún código QR o de barras en la imagen.'),
          ),
        );
        return;
      }
      _setScannedValue(value);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al leer código: $e')),
      );
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _openExternalLink(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null) return;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo abrir el navegador automáticamente.'),
        ),
      );
    }
  }

  List<ConvertedPage> _toConvertedPages(_ParsedQrPayload payload) {
    return [
      ConvertedPage(
        title: payload.title,
        orientation: 'portrait',
        blocks: [
          DocBlock(
            type: DocBlockType.heading,
            level: 1,
            align: 'left',
            bold: true,
            text: payload.title,
          ),
          DocBlock(
            type: DocBlockType.paragraph,
            text: 'Tipo detectado: ${payload.kindLabel}',
          ),
          DocBlock(
            type: DocBlockType.table,
            rows: payload.rows,
          ),
          const DocBlock(
            type: DocBlockType.heading,
            level: 2,
            bold: true,
            text: 'Contenido original',
          ),
          DocBlock(
            type: DocBlockType.paragraph,
            text: payload.raw,
          ),
        ],
      ),
    ];
  }

  Future<Uint8List> _buildQrPdf(_ParsedQrPayload payload) async {
    String safe(String s) {
      final buf = StringBuffer();
      for (final c in s.runes) {
        if (c == 9 || c == 10 || (c >= 32 && c <= 255)) {
          buf.writeCharCode(c);
        } else {
          buf.write(' ');
        }
      }
      return buf.toString();
    }

    final doc = pw.Document(creator: 'AURA SCAN QR');
    final tableRows = <pw.TableRow>[];
    for (var i = 0; i < payload.rows.length; i++) {
      final row = payload.rows[i];
      tableRows.add(
        pw.TableRow(
          decoration:
              i == 0 ? const pw.BoxDecoration(color: PdfColors.blue50) : null,
          children: row
              .map(
                (cell) => pw.Padding(
                  padding: const pw.EdgeInsets.all(6),
                  child: pw.Text(
                    safe(cell),
                    style: pw.TextStyle(
                      fontSize: 10,
                      fontWeight:
                          i == 0 ? pw.FontWeight.bold : pw.FontWeight.normal,
                    ),
                  ),
                ),
              )
              .toList(),
        ),
      );
    }

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (_) => [
          pw.Text(
            safe(payload.title),
            style: pw.TextStyle(
              fontSize: 17,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.blue900,
            ),
          ),
          pw.SizedBox(height: 4),
          pw.Text(
            safe('Origen: AURA SCAN Lector QR (${payload.kindLabel})'),
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 14),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.6),
            children: tableRows,
          ),
          pw.SizedBox(height: 16),
          pw.Text(
            'Contenido completo:',
            style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 4),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(10),
            decoration: pw.BoxDecoration(
              color: PdfColors.grey100,
              borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
            ),
            child: pw.Text(
              safe(payload.raw),
              style: const pw.TextStyle(fontSize: 9.5),
            ),
          ),
        ],
      ),
    );
    return doc.save();
  }

  Future<void> _generateExport(String formatCode) async {
    final payload = _parsed;
    if (payload == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
      final slug = payload.title
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final baseName = slug.isEmpty ? 'AURA_QR_$stamp' : '${slug}_$stamp';
      final pages = _toConvertedPages(payload);

      late Uint8List bytes;
      late String ext;
      late String mime;

      if (formatCode == 'PDF') {
        bytes = await _buildQrPdf(payload);
        ext = 'pdf';
        mime = 'application/pdf';
      } else if (formatCode == 'DOCX') {
        bytes = DocxBuilder.build(pages);
        ext = 'docx';
        mime =
            'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      } else if (formatCode == 'XLSX') {
        bytes = ExcelFromPagesBuilder.build(pages, sheetName: 'AURA_QR');
        ext = 'xlsx';
        mime =
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      } else {
        bytes = PptxBuilder.build(pages);
        ext = 'pptx';
        mime =
            'application/vnd.openxmlformats-officedocument.presentationml.presentation';
      }

      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() {
        _artifact = _QrExportArtifact(
          bytes: bytes,
          filename: '$baseName.$ext',
          formatCode: formatCode,
          mimeType: mime,
          title: payload.title,
        );
        _savedVault = false;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo exportar a $formatCode: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _saveArtifactToPhone() async {
    final art = _artifact;
    if (art == null || _savingPhone) return;
    setState(() => _savingPhone = true);
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Guardar en el teléfono',
        fileName: art.filename,
        bytes: art.bytes,
      );
      if (!mounted) return;
      if (kIsWeb || (path != null && path.isNotEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Guardado: ${art.filename}')),
        );
      }
    } finally {
      if (mounted) setState(() => _savingPhone = false);
    }
  }

  Future<void> _saveArtifactToVault() async {
    final art = _artifact;
    if (art == null || _savingVault || _savedVault) return;
    setState(() => _savingVault = true);
    try {
      final saved = await ref.read(documentsProvider.notifier).saveNewDocument(
            title: art.title,
            category: 'Documentos',
            format: art.formatCode,
            pageCount: 1,
            fileBytes: art.bytes,
            ocrText: _parsed?.raw ?? '',
          );
      if (!mounted) return;
      setState(() => _savedVault = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Guardado en tu Bóveda (${art.formatCode}).'),
          action: SnackBarAction(
            label: 'Ver',
            onPressed: () {
              if (!mounted) return;
              context.push('/documents/view', extra: saved);
            },
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _savingVault = false);
    }
  }

  Future<void> _shareArtifact() async {
    final art = _artifact;
    if (art == null) return;
    if (art.formatCode == 'PDF') {
      await Printing.sharePdf(bytes: art.bytes, filename: art.filename);
    } else {
      await Share.shareXFiles(
        [XFile.fromData(art.bytes, mimeType: art.mimeType, name: art.filename)],
        text: 'Datos escaneados con AURA SCAN (${art.formatCode})',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final parsed = _parsed;
    final artifact = _artifact;
    final InventoryItem? matchedItem = parsed != null
        ? ref.watch(inventoryProvider.notifier).findByCode(parsed.raw)
        : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Lector QR y Barras'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
        children: [
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _scanning ? null : () => _scan(fromCamera: true),
                  icon: _scanning
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onAccent,
                          ),
                        )
                      : const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('Escanear cámara'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                  onPressed: _scanning ? null : () => _scan(fromCamera: false),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Desde galería'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          TextField(
            controller: _manualCtrl,
            textInputAction: TextInputAction.done,
            onSubmitted: (v) {
              if (v.trim().isNotEmpty) _setScannedValue(v);
            },
            decoration: InputDecoration(
              hintText: 'O pega aquí un enlace, código o texto QR...',
              prefixIcon: const Icon(Icons.qr_code_2_rounded),
              suffixIcon: IconButton(
                tooltip: 'Analizar',
                onPressed: () {
                  if (_manualCtrl.text.trim().isNotEmpty) {
                    _setScannedValue(_manualCtrl.text);
                  }
                },
                icon: const Icon(Icons.arrow_forward_rounded),
              ),
            ),
          ),
          const SizedBox(height: 16),

          if (parsed == null)
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  Icon(
                    Icons.qr_code_scanner_rounded,
                    size: 42,
                    color: colors.accent,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Lector Inteligente AURA',
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Abre enlaces en tu navegador favorito, lee códigos de boletas/facturas, Wi-Fi o inventario y exporta los datos directo a PDF, Word, Excel o PowerPoint.',
                    textAlign: TextAlign.center,
                    style: textTheme.labelMedium,
                  ),
                ],
              ),
            )
          else ...[
            // Resultado detectado
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.accent.withAlpha(130)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: colors.accent.withAlpha(26),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          parsed.kindLabel,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: colors.accent,
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'Copiar contenido',
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: parsed.raw));
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Copiado al portapapeles.')),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 19),
                      ),
                    ],
                  ),
                  Text(
                    parsed.title,
                    style: textTheme.titleMedium?.copyWith(fontSize: 16),
                  ),
                  const SizedBox(height: 8),

                  if (parsed.launchUrl != null) ...[
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(44),
                        ),
                        onPressed: () => _openExternalLink(parsed.launchUrl!),
                        icon: const Icon(Icons.open_in_browser_rounded),
                        label: const Text('Abrir en navegador favorito'),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],

                  if (matchedItem != null) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: colors.success.withAlpha(22),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: colors.success.withAlpha(110)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.inventory_2_outlined, color: colors.success),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'En Inventario: ${matchedItem.name}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  'Stock: ${matchedItem.quantity} ${matchedItem.unit}',
                                  style: textTheme.labelMedium,
                                ),
                              ],
                            ),
                          ),
                          TextButton(
                            onPressed: () => context.push('/inventory'),
                            child: const Text('Abrir'),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Vista estructurada de datos
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.background,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: colors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final row in parsed.rows.skip(1))
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (row.length >= 2) ...[
                                  SizedBox(
                                    width: 112,
                                    child: Text(
                                      row[0],
                                      style: textTheme.labelMedium?.copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: SelectableText(
                                      row.sublist(1).join(' · '),
                                      style: textTheme.bodyMedium?.copyWith(
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ),
                                ] else
                                  Expanded(
                                    child: SelectableText(
                                      row.first,
                                      style: textTheme.bodyMedium?.copyWith(
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 14),
                  Text(
                    'Exportar datos como prefieras (100 % Offline)',
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final fmt in const [
                        ('PDF', Color(0xFFEF4444), Icons.picture_as_pdf_outlined),
                        ('DOCX', Color(0xFF2563EB), Icons.description_outlined),
                        ('XLSX', Color(0xFF10B981), Icons.table_chart_outlined),
                        ('PPTX', Color(0xFF8B5CF6), Icons.slideshow_rounded),
                      ])
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: fmt.$1 == 'PPTX' ? 0 : 6,
                            ),
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(vertical: 10),
                                side: BorderSide(color: fmt.$2.withAlpha(150)),
                              ),
                              onPressed: _exporting
                                  ? null
                                  : () => _generateExport(fmt.$1),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(fmt.$3, size: 18, color: fmt.$2),
                                  const SizedBox(height: 3),
                                  Text(
                                    fmt.$1 == 'DOCX'
                                        ? 'Word'
                                        : (fmt.$1 == 'XLSX'
                                            ? 'Excel'
                                            : (fmt.$1 == 'PPTX'
                                                ? 'PPTX'
                                                : 'PDF')),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: fmt.$2,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),

                  if (artifact != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: colors.success.withAlpha(18),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: colors.success.withAlpha(130)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${artifact.formatCode} listo: ${artifact.filename}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: colors.success,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    minimumSize: const Size.fromHeight(38),
                                  ),
                                  onPressed:
                                      _savingPhone ? null : _saveArtifactToPhone,
                                  icon: const Icon(Icons.download_rounded, size: 16),
                                  label: const Text(
                                    'Teléfono',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    minimumSize: const Size.fromHeight(38),
                                  ),
                                  onPressed: (_savingVault || _savedVault)
                                      ? null
                                      : _saveArtifactToVault,
                                  icon: Icon(
                                    _savedVault
                                        ? Icons.check_rounded
                                        : Icons.folder_special_outlined,
                                    size: 16,
                                  ),
                                  label: Text(
                                    _savedVault ? 'Bóveda ✓' : 'Bóveda',
                                    style: const TextStyle(fontSize: 11.5),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    minimumSize: const Size.fromHeight(38),
                                  ),
                                  onPressed: _shareArtifact,
                                  icon: const Icon(Icons.ios_share_rounded, size: 16),
                                  label: const Text(
                                    'Enviar',
                                    style: TextStyle(fontSize: 11.5),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],

          if (_sessionHistory.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text(
              'Lecturas recientes',
              style: textTheme.titleMedium?.copyWith(fontSize: 14),
            ),
            const SizedBox(height: 8),
            for (final h in _sessionHistory)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  dense: true,
                  tileColor: colors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(color: colors.border),
                  ),
                  leading: Icon(Icons.history_rounded, size: 18, color: colors.accent),
                  title: Text(
                    h,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  onTap: () => _setScannedValue(h),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
