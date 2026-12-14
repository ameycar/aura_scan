import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'models/redaction_box.dart';
import 'services/privacy_detector.dart';
import 'services/privacy_redactor.dart';

class PrivacyRedactionScreen extends StatefulWidget {
  const PrivacyRedactionScreen({
    super.key,
    required this.imageBytes,
  });

  final Uint8List imageBytes;

  @override
  State<PrivacyRedactionScreen> createState() => _PrivacyRedactionScreenState();
}

class _PrivacyRedactionScreenState extends State<PrivacyRedactionScreen> {
  ui.Image? _decodedImage;
  final List<RedactionBox> _boxes = [];
  RedactionStyle _style = RedactionStyle.blackBar;
  bool _detecting = false;
  bool _applying = false;
  int _manualCounter = 0;

  // Arrastre manual para dibujar una censura nueva
  Offset? _dragStartNorm;
  Offset? _dragCurrentNorm;

  @override
  void initState() {
    super.initState();
    _initScreen();
  }

  Future<void> _initScreen() async {
    await _decodeImage();
    if (PrivacyDetector.supportsAutoDetection && mounted) {
      await _runAutoDetect();
    }
  }

  Future<void> _decodeImage() async {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(widget.imageBytes, completer.complete);
    final img = await completer.future;
    if (!mounted) {
      img.dispose();
      return;
    }
    setState(() => _decodedImage = img);
  }

  Future<void> _runAutoDetect() async {
    if (_detecting) return;
    setState(() => _detecting = true);
    try {
      final found =
          await PrivacyDetector.detectSensitiveRegions(widget.imageBytes);
      if (!mounted) return;
      setState(() {
        _boxes.removeWhere((b) => b.category != RedactionCategory.manual);
        _boxes.insertAll(0, found);
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  @override
  void dispose() {
    _decodedImage?.dispose();
    super.dispose();
  }

  Rect _computeImageRect(Size boxSize, Size imgSize) {
    final scale = math.min(
      boxSize.width / imgSize.width,
      boxSize.height / imgSize.height,
    );
    final drawW = imgSize.width * scale;
    final drawH = imgSize.height * scale;
    final left = (boxSize.width - drawW) / 2.0;
    final top = (boxSize.height - drawH) / 2.0;
    return Rect.fromLTWH(left, top, drawW, drawH);
  }

  Offset _toNorm(Offset screen, Rect imageRect) {
    return Offset(
      ((screen.dx - imageRect.left) / imageRect.width).clamp(0.0, 1.0),
      ((screen.dy - imageRect.top) / imageRect.height).clamp(0.0, 1.0),
    );
  }

  void _onTapUp(TapUpDetails details, Rect imageRect) {
    if (!imageRect.contains(details.localPosition)) return;
    final norm = _toNorm(details.localPosition, imageRect);
    for (var i = _boxes.length - 1; i >= 0; i--) {
      final b = _boxes[i];
      if (norm.dx >= b.left &&
          norm.dx <= b.right &&
          norm.dy >= b.top &&
          norm.dy <= b.bottom) {
        setState(() {
          _boxes[i] = b.copyWith(enabled: !b.enabled);
        });
        return;
      }
    }
  }

  void _onPanStart(DragStartDetails details, Rect imageRect) {
    if (!imageRect.contains(details.localPosition)) return;
    final start = _toNorm(details.localPosition, imageRect);
    setState(() {
      _dragStartNorm = start;
      _dragCurrentNorm = start;
    });
  }

  void _onPanUpdate(DragUpdateDetails details, Rect imageRect) {
    if (_dragStartNorm == null) return;
    setState(() {
      _dragCurrentNorm = _toNorm(details.localPosition, imageRect);
    });
  }

  void _onPanEnd() {
    final start = _dragStartNorm;
    final end = _dragCurrentNorm;
    setState(() {
      _dragStartNorm = null;
      _dragCurrentNorm = null;
    });
    if (start == null || end == null) return;

    final left = math.min(start.dx, end.dx);
    final right = math.max(start.dx, end.dx);
    final top = math.min(start.dy, end.dy);
    final bottom = math.max(start.dy, end.dy);

    if ((right - left) < 0.025 || (bottom - top) < 0.015) return;

    setState(() {
      _manualCounter++;
      _boxes.add(
        RedactionBox(
          id: 'manual_${DateTime.now().microsecondsSinceEpoch}',
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          category: RedactionCategory.manual,
          detectedText: 'Zona #$_manualCounter',
          enabled: true,
        ),
      );
    });
  }

  void _undoLastManual() {
    final idx =
        _boxes.lastIndexWhere((b) => b.category == RedactionCategory.manual);
    if (idx == -1) return;
    setState(() => _boxes.removeAt(idx));
  }

  Future<void> _applyAndReturn() async {
    final activeCount = _boxes.where((b) => b.enabled).length;
    if (activeCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Activa una detección o dibuja una zona con el dedo para censurar.',
          ),
        ),
      );
      return;
    }

    setState(() => _applying = true);
    try {
      final redacted = await PrivacyRedactor.applyRedactions(
        imageBytes: widget.imageBytes,
        boxes: _boxes,
        style: _style,
      );
      if (!mounted) return;
      Navigator.pop(context, redacted);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo aplicar la censura: $e')),
      );
      setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final img = _decodedImage;
    final activeCount = _boxes.where((b) => b.enabled).length;
    final hasManual = _boxes.any((b) => b.category == RedactionCategory.manual);

    return Scaffold(
      backgroundColor: const Color(0xFF070B12),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        foregroundColor: Colors.white,
        title: const Text('AURA PRIVACY'),
        actions: [
          if (PrivacyDetector.supportsAutoDetection)
            IconButton(
              tooltip: 'Volver a detectar datos sensibles',
              onPressed: (_detecting || _applying) ? null : _runAutoDetect,
              icon: const Icon(Icons.auto_fix_high_rounded),
            ),
          if (hasManual)
            IconButton(
              tooltip: 'Deshacer última zona manual',
              onPressed: _applying ? null : _undoLastManual,
              icon: const Icon(Icons.undo_rounded),
            ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: const Color(0xFF0F172A),
            child: Row(
              children: [
                if (_detecting)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  Icon(
                    Icons.privacy_tip_outlined,
                    size: 16,
                    color: colors.accent,
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _detecting
                        ? 'Buscando DNI, RUC, teléfonos, correos y cuentas...'
                        : ($activeText(activeCount)),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Lienzo interactivo de censura
          Expanded(
            child: img == null
                ? const Center(child: CircularProgressIndicator())
                : Padding(
                    padding: const EdgeInsets.all(14),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final boxSize = Size(
                          constraints.maxWidth,
                          constraints.maxHeight,
                        );
                        final imgSize = Size(
                          img.width.toDouble(),
                          img.height.toDouble(),
                        );
                        final imageRect = _computeImageRect(boxSize, imgSize);

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) => _onTapUp(d, imageRect),
                          onPanStart: (d) => _onPanStart(d, imageRect),
                          onPanUpdate: (d) => _onPanUpdate(d, imageRect),
                          onPanEnd: (_) => _onPanEnd(),
                          child: Stack(
                            children: [
                              Positioned.fromRect(
                                rect: imageRect,
                                child: Image.memory(
                                  widget.imageBytes,
                                  fit: BoxFit.fill,
                                ),
                              ),
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: _RedactionOverlayPainter(
                                    imageRect: imageRect,
                                    boxes: _boxes,
                                    style: _style,
                                    accentColor: colors.accent,
                                    dragStartNorm: _dragStartNorm,
                                    dragCurrentNorm: _dragCurrentNorm,
                                  ),
                                ),
                              ),
                              if (_applying)
                                Positioned.fill(
                                  child: Container(
                                    color: Colors.black.withAlpha(160),
                                    child: const Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          CircularProgressIndicator(),
                                          SizedBox(height: 12),
                                          Text(
                                            'Ocultando datos sensibles...',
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
                        );
                      },
                    ),
                  ),
          ),

          // Chips de elementos detectados y manuales
          if (_boxes.isNotEmpty)
            Container(
              height: 46,
              color: const Color(0xFF0B1220),
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                scrollDirection: Axis.horizontal,
                itemCount: _boxes.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final box = _boxes[index];
                  return InputChip(
                    label: Text(box.chipLabel),
                    selected: box.enabled,
                    onSelected: (v) {
                      setState(() {
                        _boxes[index] = box.copyWith(enabled: v);
                      });
                    },
                    onDeleted: () {
                      setState(() => _boxes.removeAt(index));
                    },
                    deleteIconColor: Colors.white70,
                    selectedColor: colors.accent,
                    backgroundColor: const Color(0xFF1E293B),
                    labelStyle: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                    showCheckmark: false,
                    side: BorderSide(
                      color: box.enabled ? colors.accent : Colors.white24,
                    ),
                  );
                },
              ),
            ),

          // Selector de estilo + acciones
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            color: const Color(0xFF0B1220),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: RedactionStyle.values.map((st) {
                      final selected = _style == st;
                      return Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            right: st == RedactionStyle.blackBar ? 8 : 0,
                          ),
                          child: ChoiceChip(
                            label: Center(child: Text(st.label)),
                            selected: selected,
                            onSelected: (_) => setState(() => _style = st),
                            selectedColor: colors.accent,
                            backgroundColor: const Color(0xFF1E293B),
                            labelStyle: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                            side: BorderSide(
                              color: selected ? colors.accent : Colors.white24,
                            ),
                            showCheckmark: false,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white24),
                            minimumSize: const Size.fromHeight(46),
                          ),
                          onPressed:
                              _applying ? null : () => Navigator.pop(context),
                          child: const Text('Cancelar'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                          ),
                          onPressed: _applying ? null : _applyAndReturn,
                          icon: const Icon(Icons.shield_rounded, size: 19),
                          label: Text(
                            _applying
                                ? 'Aplicando...'
                                : 'Aplicar censura ($activeCount)',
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

  String $activeText(int activeCount) {
    if (_boxes.isEmpty) {
      return 'Arrastra el dedo sobre el documento para censurar cualquier zona privada.';
    }
    return '$activeCount zona(s) activas • Toca una caja para activar/desactivar o dibuja con el dedo.';
  }
}

class _RedactionOverlayPainter extends CustomPainter {
  const _RedactionOverlayPainter({
    required this.imageRect,
    required this.boxes,
    required this.style,
    required this.accentColor,
    required this.dragStartNorm,
    required this.dragCurrentNorm,
  });

  final Rect imageRect;
  final List<RedactionBox> boxes;
  final RedactionStyle style;
  final Color accentColor;
  final Offset? dragStartNorm;
  final Offset? dragCurrentNorm;

  Rect _boxToScreen(double l, double t, double r, double b) {
    return Rect.fromLTRB(
      imageRect.left + l * imageRect.width,
      imageRect.top + t * imageRect.height,
      imageRect.left + r * imageRect.width,
      imageRect.top + b * imageRect.height,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final b in boxes) {
      final rect = _boxToScreen(b.left, b.top, b.right, b.bottom);
      if (b.enabled) {
        if (style == RedactionStyle.blackBar) {
          canvas.drawRect(
            rect,
            Paint()..color = const Color(0xFF0A0E16).withAlpha(242),
          );
        } else {
          canvas.drawRect(
            rect,
            Paint()..color = const Color(0xFF1E293B).withAlpha(215),
          );
          final cell = math.max(6.0, math.min(rect.width, rect.height) / 4.0);
          final gridPaint = Paint()
            ..color = Colors.white.withAlpha(70)
            ..strokeWidth = 0.8;
          for (var x = rect.left + cell; x < rect.right; x += cell) {
            canvas.drawLine(
              Offset(x, rect.top),
              Offset(x, rect.bottom),
              gridPaint,
            );
          }
          for (var y = rect.top + cell; y < rect.bottom; y += cell) {
            canvas.drawLine(
              Offset(rect.left, y),
              Offset(rect.right, y),
              gridPaint,
            );
          }
        }
        canvas.drawRect(
          rect,
          Paint()
            ..color = accentColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      } else {
        canvas.drawRect(
          rect,
          Paint()
            ..color = Colors.amberAccent.withAlpha(180)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      }
    }

    if (dragStartNorm != null && dragCurrentNorm != null) {
      final l = math.min(dragStartNorm!.dx, dragCurrentNorm!.dx);
      final r = math.max(dragStartNorm!.dx, dragCurrentNorm!.dx);
      final t = math.min(dragStartNorm!.dy, dragCurrentNorm!.dy);
      final b = math.max(dragStartNorm!.dy, dragCurrentNorm!.dy);
      final dragRect = _boxToScreen(l, t, r, b);
      canvas.drawRect(
        dragRect,
        Paint()..color = accentColor.withAlpha(90),
      );
      canvas.drawRect(
        dragRect,
        Paint()
          ..color = accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RedactionOverlayPainter oldDelegate) {
    return true;
  }
}
