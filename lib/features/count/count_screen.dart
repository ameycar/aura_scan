import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../inventory/models/inventory_item.dart';
import '../inventory/providers/inventory_provider.dart';
import 'services/object_counter_engine.dart';

enum _CountInteractionMode {
  auto,
  sample,
  manual,
}

class CountScreen extends ConsumerStatefulWidget {
  const CountScreen({super.key});

  @override
  ConsumerState<CountScreen> createState() => _CountScreenState();
}

class _CountScreenState extends ConsumerState<CountScreen> {
  final ImagePicker _picker = ImagePicker();
  final TransformationController _transformController =
      TransformationController();

  Uint8List? _imageBytes;
  ui.Image? _decodedImage;
  List<CountPin> _pins = const [];
  final List<List<CountPin>> _history = [];

  _CountInteractionMode _mode = _CountInteractionMode.auto;
  double _sensitivity = 0.55;
  Offset? _lastSampleNorm;
  bool _detecting = false;
  bool _exporting = false;

  @override
  void dispose() {
    _decodedImage?.dispose();
    _transformController.dispose();
    super.dispose();
  }

  void _pushHistory() {
    _history.add(List<CountPin>.from(_pins));
    if (_history.length > 25) {
      _history.removeAt(0);
    }
  }

  Future<void> _pickPhoto({required bool fromCamera}) async {
    try {
      final picked = await _picker.pickImage(
        source: fromCamera ? ImageSource.camera : ImageSource.gallery,
        imageQuality: 92,
        maxWidth: 2048,
        maxHeight: 2048,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;

      final completer = Completer<ui.Image>();
      ui.decodeImageFromList(bytes, completer.complete);
      final img = await completer.future;
      if (!mounted) {
        img.dispose();
        return;
      }

      _decodedImage?.dispose();
      _transformController.value = Matrix4.identity();
      setState(() {
        _imageBytes = bytes;
        _decodedImage = img;
        _pins = const [];
        _history.clear();
        _lastSampleNorm = null;
      });

      if (_mode == _CountInteractionMode.auto) {
        await _runAutoDetect();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo cargar la foto: $e')),
      );
    }
  }

  Future<void> _runAutoDetect() async {
    final bytes = _imageBytes;
    if (bytes == null || _detecting) return;
    setState(() => _detecting = true);
    try {
      final detected = await ObjectCounterEngine.autoDetect(
        bytes: bytes,
        sensitivity: _sensitivity,
      );
      if (!mounted) return;
      _pushHistory();
      HapticFeedback.lightImpact();
      setState(() => _pins = detected);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al detectar objetos: $e')),
      );
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  Future<void> _runSampleDetect(Offset sampleNorm) async {
    final bytes = _imageBytes;
    if (bytes == null || _detecting) return;
    setState(() {
      _detecting = true;
      _lastSampleNorm = sampleNorm;
    });
    try {
      final detected = await ObjectCounterEngine.detectSimilarToSample(
        bytes: bytes,
        sampleX: sampleNorm.dx,
        sampleY: sampleNorm.dy,
        sensitivity: _sensitivity,
      );
      if (!mounted) return;
      _pushHistory();
      HapticFeedback.mediumImpact();
      setState(() => _pins = detected);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al contar similares: $e')),
      );
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  void _handleImageTap(Offset localPos, Size boxSize) {
    if (_detecting || boxSize.width <= 0 || boxSize.height <= 0) return;

    final nx = (localPos.dx / boxSize.width).clamp(0.0, 1.0);
    final ny = (localPos.dy / boxSize.height).clamp(0.0, 1.0);

    // En modo "Por muestra", el primer toque (o cuando aún no hay muestra)
    // busca todos los objetos similares al tocado.
    if (_mode == _CountInteractionMode.sample && _lastSampleNorm == null) {
      _runSampleDetect(Offset(nx, ny));
      return;
    }

    // Revisar si el toque cayó sobre un pin existente para eliminarlo (-1)
    final zoom = math.max(1.0, _transformController.value.getMaxScaleOnAxis());
    final hitRadiusPx = 22.0 / zoom;
    int? hitIdx;
    var bestDist = hitRadiusPx;

    for (var i = 0; i < _pins.length; i++) {
      final px = _pins[i].x * boxSize.width;
      final py = _pins[i].y * boxSize.height;
      final d = (Offset(px, py) - localPos).distance;
      if (d < bestDist) {
        bestDist = d;
        hitIdx = i;
      }
    }

    _pushHistory();
    if (hitIdx != null) {
      HapticFeedback.lightImpact();
      final next = List<CountPin>.from(_pins)..removeAt(hitIdx);
      setState(() => _pins = next);
    } else {
      HapticFeedback.selectionClick();
      final next = List<CountPin>.from(_pins)
        ..add(CountPin(x: nx, y: ny, isAuto: false));
      setState(() => _pins = next);
    }
  }

  void _undo() {
    if (_history.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pins = _history.removeLast();
    });
  }

  void _clearPins() {
    if (_pins.isEmpty) return;
    _pushHistory();
    HapticFeedback.mediumImpact();
    setState(() {
      _pins = const [];
      _lastSampleNorm = null;
    });
  }

  Future<Uint8List?> _renderAnnotatedPng() async {
    final img = _decodedImage;
    if (img == null) return null;

    final imgW = img.width.toDouble();
    final imgH = img.height.toDouble();
    const maxOut = 1600.0;
    final scale = math.min(1.0, maxOut / math.max(imgW, imgH));
    final drawW = (imgW * scale).round();
    final drawH = (imgH * scale).round();
    final footerH = math.max(58, (drawW * 0.065).round());
    final totalH = drawH + footerH;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    // Imagen base
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, imgW, imgH),
      Rect.fromLTWH(0, 0, drawW.toDouble(), drawH.toDouble()),
      Paint()..filterQuality = FilterQuality.high,
    );

    // Pines numerados sobre la foto
    final radius = (math.min(drawW, drawH) * 0.022).clamp(13.0, 28.0);
    for (var i = 0; i < _pins.length; i++) {
      final pin = _pins[i];
      final center = Offset(pin.x * drawW, pin.y * drawH);
      final fillColor =
          pin.isAuto ? const Color(0xFF00A8FF) : const Color(0xFF10B981);

      canvas.drawCircle(
        center + const Offset(0, 2),
        radius + 1.5,
        Paint()..color = Colors.black.withAlpha(130),
      );
      canvas.drawCircle(center, radius, Paint()..color = fillColor);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2.0, radius * 0.14),
      );

      final tp = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            color: Colors.white,
            fontSize: radius * 0.95,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5),
      );
    }

    // Banda inferior de resumen AURA COUNT
    final footerRect = Rect.fromLTWH(
      0,
      drawH.toDouble(),
      drawW.toDouble(),
      footerH.toDouble(),
    );
    canvas.drawRect(footerRect, Paint()..color = const Color(0xFF0B1220));

    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final titlePainter = TextPainter(
      text: TextSpan(
        text: 'AURA COUNT  •  TOTAL: ${_pins.length} unidades',
        style: TextStyle(
          color: Colors.white,
          fontSize: footerH * 0.34,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    titlePainter.paint(
      canvas,
      Offset(20, drawH + (footerH - titlePainter.height) * 0.5),
    );

    final datePainter = TextPainter(
      text: TextSpan(
        text: stamp,
        style: TextStyle(
          color: Colors.white70,
          fontSize: footerH * 0.26,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    datePainter.paint(
      canvas,
      Offset(
        drawW - datePainter.width - 20,
        drawH + (footerH - datePainter.height) * 0.5,
      ),
    );

    final picture = recorder.endRecording();
    final rendered = await picture.toImage(drawW, totalH);
    try {
      final byteData = await rendered.toByteData(
        format: ui.ImageByteFormat.png,
      );
      return byteData?.buffer.asUint8List();
    } finally {
      rendered.dispose();
    }
  }

  Future<void> _exportEvidence({required bool asPdf}) async {
    if (_exporting || _decodedImage == null) return;
    setState(() => _exporting = true);
    try {
      final pngBytes = await _renderAnnotatedPng();
      if (pngBytes == null) return;

      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';

      if (asPdf) {
        final doc = pw.Document(
          title: 'AURA COUNT Evidencia',
          creator: 'AURA SCAN',
        );
        final memImg = pw.MemoryImage(pngBytes);
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(24),
            build: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'AURA COUNT — Evidencia de conteo visual',
                  style: pw.TextStyle(
                    fontSize: 15,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blue900,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  'Total contabilizado: ${_pins.length} unidades',
                  style: const pw.TextStyle(fontSize: 12),
                ),
                pw.SizedBox(height: 14),
                pw.Expanded(
                  child: pw.Center(
                    child: pw.Image(memImg, fit: pw.BoxFit.contain),
                  ),
                ),
              ],
            ),
          ),
        );
        final pdfBytes = await doc.save();
        await Printing.sharePdf(
          bytes: pdfBytes,
          filename: 'AURA_COUNT_$stamp.pdf',
        );
      } else {
        await Share.shareXFiles(
          [
            XFile.fromData(
              pngBytes,
              mimeType: 'image/png',
              name: 'AURA_COUNT_$stamp.png',
            ),
          ],
          text: 'Conteo AURA COUNT: ${_pins.length} unidades',
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al exportar evidencia: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _sendToInventory() async {
    final count = _pins.length;
    if (count == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Marca al menos 1 objeto antes de enviar al inventario.'),
        ),
      );
      return;
    }

    final items = ref.read(inventoryProvider);
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        final colors = sheetContext.auraColors;
        final textTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.inventory_2_outlined, color: colors.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Enviar $count unidades a AURA INVENTORY',
                        style: textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: colors.accent.withAlpha(26),
                    child: Icon(Icons.add_box_outlined, color: colors.accent),
                  ),
                  title: const Text('Crear nuevo producto con este conteo'),
                  subtitle: Text('Stock inicial: $count unidades'),
                  onTap: () => Navigator.pop(sheetContext, '__new__'),
                ),
                if (items.isNotEmpty) ...[
                  const Divider(height: 16),
                  Text(
                    'O actualizar un producto existente:',
                    style: textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: items.length,
                      itemBuilder: (_, index) {
                        final item = items[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.widgets_outlined),
                          title: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            'Stock actual: ${item.quantity} ${item.unit}',
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: colors.textSecondary,
                          ),
                          onTap: () => Navigator.pop(sheetContext, item.id),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );

    if (choice == null || !mounted) return;
    if (choice == '__new__') {
      await _createNewInventoryFromCount(count);
      return;
    }

    InventoryItem? target;
    for (final it in items) {
      if (it.id == choice) {
        target = it;
        break;
      }
    }
    if (target == null) return;

    final mode = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(target!.name),
        content: Text(
          'Stock actual: ${target.quantity} ${target.unit}.\n'
          'Conteo visual detectado: $count ${target.unit}.\n\n'
          '¿Cómo deseas aplicar este conteo?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'add'),
            child: Text('Sumar (+$count)'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, 'replace'),
            child: Text('Fijar en $count'),
          ),
        ],
      ),
    );

    if (mode == null || !mounted) return;
    if (mode == 'add') {
      await ref.read(inventoryProvider.notifier).adjustQuantity(target.id, count);
    } else if (mode == 'replace') {
      await ref.read(inventoryProvider.notifier).saveItem(
            existingId: target.id,
            code: target.code,
            name: target.name,
            category: target.category,
            quantity: count,
            minStock: target.minStock,
            unitPrice: target.unitPrice,
            unit: target.unit,
            notes: target.notes,
          );
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          mode == 'add'
              ? '+$count sumados a "${target.name}" en AURA INVENTORY.'
              : 'Stock de "${target.name}" actualizado a $count ${target.unit}.',
        ),
      ),
    );
  }

  Future<void> _createNewInventoryFromCount(int count) async {
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final priceCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Nuevo ítem desde AURA COUNT'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Nombre del producto / insumo *',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: codeCtrl,
              decoration: const InputDecoration(
                labelText: 'Código / SKU (opcional)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: priceCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Precio unitario (opcional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(dialogContext, true);
            },
            child: Text('Guardar ($count und)'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final price =
          double.tryParse(priceCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;
      await ref.read(inventoryProvider.notifier).saveItem(
            code: codeCtrl.text.trim(),
            name: nameCtrl.text.trim(),
            category: 'Productos',
            quantity: count,
            minStock: 5,
            unitPrice: price,
            unit: 'und',
            notes: 'Contabilizado con AURA COUNT',
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '"${nameCtrl.text.trim()}" registrado con $count unidades en AURA INVENTORY.',
          ),
        ),
      );
    }

    nameCtrl.dispose();
    codeCtrl.dispose();
    priceCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final accent =
        colors.isExecutiveGold ? colors.accent : const Color(0xFF00A8FF);
    final img = _decodedImage;

    final helperText = switch (_mode) {
      _CountInteractionMode.auto =>
        'Auto: toca la foto para sumar (+1) o sobre un número para quitar (-1).',
      _CountInteractionMode.sample => _lastSampleNorm == null
          ? 'Toca 1 objeto ejemplo en la foto para contar todos los iguales.'
          : 'Muestra activa • Toca para afinar (+1 / -1) o "Nueva muestra".',
      _CountInteractionMode.manual =>
        'Manual: toca cada objeto para numerarlo (+1) o sobre un pin para borrar.',
    };

    return Scaffold(
      backgroundColor: const Color(0xFF070B12),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        foregroundColor: Colors.white,
        title: const Text('AURA COUNT'),
        actions: [
          if (_imageBytes != null) ...[
            IconButton(
              tooltip: 'Deshacer',
              onPressed: _history.isEmpty ? null : _undo,
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              tooltip: 'Limpiar pines',
              onPressed: _pins.isEmpty ? null : _clearPins,
              icon: const Icon(Icons.cleaning_services_outlined),
            ),
            PopupMenuButton<String>(
              tooltip: 'Exportar evidencia',
              icon: _exporting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.share_outlined),
              onSelected: (value) {
                if (value == 'png') _exportEvidence(asPdf: false);
                if (value == 'pdf') _exportEvidence(asPdf: true);
                if (value == 'camera') _pickPhoto(fromCamera: true);
                if (value == 'gallery') _pickPhoto(fromCamera: false);
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'png',
                  child: Text('Compartir foto con números (PNG)'),
                ),
                const PopupMenuItem(
                  value: 'pdf',
                  child: Text('Exportar informe de conteo (PDF)'),
                ),
                const PopupMenuDivider(),
                if (!kIsWeb)
                  const PopupMenuItem(
                    value: 'camera',
                    child: Text('Tomar otra foto'),
                  ),
                const PopupMenuItem(
                  value: 'gallery',
                  child: Text('Cargar foto de galería'),
                ),
              ],
            ),
          ],
        ],
      ),
      body: img == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 78,
                      height: 78,
                      decoration: BoxDecoration(
                        color: accent.withAlpha(28),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: accent.withAlpha(110)),
                      ),
                      child: Icon(
                        Icons.format_list_numbered_rtl_rounded,
                        size: 40,
                        color: accent,
                      ),
                    ),
                    const SizedBox(height: 18),
                    const Text(
                      'Conteo visual asistido',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Toma una foto a frascos, cajas, insumos o paquetes. AURA COUNT los numera automáticamente, te permite afinar con 1 toque y enviar el total directo a tu Inventario.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 13.5,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (!kIsWeb) ...[
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          onPressed: () => _pickPhoto(fromCamera: true),
                          icon: const Icon(Icons.camera_alt_rounded),
                          label: const Text('Tomar foto para contar'),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white24),
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: () => _pickPhoto(fromCamera: false),
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Elegir foto desde galería'),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                // Cinta superior con contador gigante
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  color: const Color(0xFF0B1220),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withAlpha(32),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: accent),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${_pins.length}',
                              style: GoogleFonts.robotoMono(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _pins.length == 1 ? 'objeto' : 'objetos',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          helperText,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                            height: 1.25,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Lienzo interactivo con zoom hasta 5x
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: InteractiveViewer(
                          transformationController: _transformController,
                          minScale: 1.0,
                          maxScale: 5.0,
                          boundaryMargin: const EdgeInsets.all(24),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: AspectRatio(
                                aspectRatio: img.width / img.height,
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final size = Size(
                                      constraints.maxWidth,
                                      constraints.maxHeight,
                                    );
                                    return GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTapUp: (details) => _handleImageTap(
                                        details.localPosition,
                                        size,
                                      ),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Image.memory(
                                            _imageBytes!,
                                            fit: BoxFit.fill,
                                          ),
                                          CustomPaint(
                                            painter: _CountPinsPainter(
                                              pins: _pins,
                                              autoColor: accent,
                                              sampleNorm:
                                                  _mode ==
                                                          _CountInteractionMode
                                                              .sample
                                                      ? _lastSampleNorm
                                                      : null,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_detecting)
                        Positioned.fill(
                          child: Container(
                            color: Colors.black.withAlpha(140),
                            child: const Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircularProgressIndicator(),
                                  SizedBox(height: 12),
                                  Text(
                                    'Contando objetos...',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                // Panel inferior de controles
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0B1220),
                    border: Border(top: BorderSide(color: Color(0xFF1E293B))),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Selector de modo
                        Row(
                          children: [
                            _CountModePill(
                              label: 'Auto',
                              icon: Icons.auto_awesome_rounded,
                              selected: _mode == _CountInteractionMode.auto,
                              accent: accent,
                              onTap: () {
                                setState(
                                  () => _mode = _CountInteractionMode.auto,
                                );
                                _runAutoDetect();
                              },
                            ),
                            const SizedBox(width: 8),
                            _CountModePill(
                              label: _lastSampleNorm == null
                                  ? 'Por muestra'
                                  : 'Nueva muestra',
                              icon: Icons.touch_app_rounded,
                              selected: _mode == _CountInteractionMode.sample,
                              accent: accent,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() {
                                  _mode = _CountInteractionMode.sample;
                                  _lastSampleNorm = null;
                                });
                              },
                            ),
                            const SizedBox(width: 8),
                            _CountModePill(
                              label: 'Manual',
                              icon: Icons.add_circle_outline_rounded,
                              selected: _mode == _CountInteractionMode.manual,
                              accent: accent,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(
                                  () => _mode = _CountInteractionMode.manual,
                                );
                              },
                            ),
                          ],
                        ),

                        // Deslizador de sensibilidad (en Auto y Por muestra)
                        if (_mode != _CountInteractionMode.manual) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              const Text(
                                'Sensibilidad',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Expanded(
                                child: SliderTheme(
                                  data: SliderTheme.of(context).copyWith(
                                    trackHeight: 3,
                                    thumbShape: const RoundSliderThumbShape(
                                      enabledThumbRadius: 7,
                                    ),
                                  ),
                                  child: Slider(
                                    value: _sensitivity,
                                    min: 0.15,
                                    max: 0.95,
                                    activeColor: accent,
                                    inactiveColor: Colors.white24,
                                    onChanged: (v) =>
                                        setState(() => _sensitivity = v),
                                    onChangeEnd: (_) {
                                      if (_mode == _CountInteractionMode.auto) {
                                        _runAutoDetect();
                                      } else if (_lastSampleNorm != null) {
                                        _runSampleDetect(_lastSampleNorm!);
                                      }
                                    },
                                  ),
                                ),
                              ),
                              SizedBox(
                                width: 34,
                                child: Text(
                                  '${(_sensitivity * 100).round()}%',
                                  textAlign: TextAlign.right,
                                  style: GoogleFonts.robotoMono(
                                    color: accent,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ] else
                          const SizedBox(height: 10),

                        // Botones de acción principal
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(color: Colors.white24),
                                  minimumSize: const Size.fromHeight(44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: _exporting
                                    ? null
                                    : () => _exportEvidence(asPdf: false),
                                icon: const Icon(Icons.share_outlined, size: 18),
                                label: const Text(
                                  'Evidencia',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(44),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                onPressed: _sendToInventory,
                                icon: const Icon(
                                  Icons.inventory_2_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  'Enviar a Inventario (${_pins.length})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _CountModePill extends StatelessWidget {
  const _CountModePill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: selected ? accent.withAlpha(34) : const Color(0xFF162033),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? accent : const Color(0xFF283548),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? accent : Colors.white70,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? accent : Colors.white,
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CountPinsPainter extends CustomPainter {
  const _CountPinsPainter({
    required this.pins,
    required this.autoColor,
    this.sampleNorm,
  });

  final List<CountPin> pins;
  final Color autoColor;
  final Offset? sampleNorm;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (math.min(size.width, size.height) * 0.032).clamp(10.0, 16.0);

    // Anillo dorado alrededor de la muestra de referencia
    if (sampleNorm != null) {
      final sc = Offset(
        sampleNorm!.dx * size.width,
        sampleNorm!.dy * size.height,
      );
      canvas.drawCircle(
        sc,
        radius + 6,
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
    }

    for (var i = 0; i < pins.length; i++) {
      final pin = pins[i];
      final center = Offset(pin.x * size.width, pin.y * size.height);
      final fill = pin.isAuto ? autoColor : const Color(0xFF10B981);

      canvas.drawCircle(
        center + const Offset(0, 1.5),
        radius + 1,
        Paint()..color = Colors.black.withAlpha(140),
      );
      canvas.drawCircle(center, radius, Paint()..color = fill);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            color: Colors.white,
            fontSize: radius * 0.92,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CountPinsPainter oldDelegate) {
    return oldDelegate.pins != pins ||
        oldDelegate.autoColor != autoColor ||
        oldDelegate.sampleNorm != sampleNorm;
  }
}
