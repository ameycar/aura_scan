import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'services/document_processor.dart';

class PerspectiveCropScreen extends StatefulWidget {
  const PerspectiveCropScreen({
    super.key,
    required this.imageBytes,
  });

  final Uint8List imageBytes;

  @override
  State<PerspectiveCropScreen> createState() => _PerspectiveCropScreenState();
}

class _PerspectiveCropScreenState extends State<PerspectiveCropScreen> {
  ui.Image? _decodedImage;
  bool _applying = false;
  bool _detectingCorners = false;
  int? _activeHandle;

  // 4 esquinas normalizadas (0..1): TL, TR, BR, BL
  List<Offset> _corners = const [
    Offset(0.03, 0.03),
    Offset(0.97, 0.03),
    Offset(0.97, 0.97),
    Offset(0.03, 0.97),
  ];

  @override
  void initState() {
    super.initState();
    _decodeImage();
    _autoDetectCorners();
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

  Future<void> _autoDetectCorners({bool showFeedback = false}) async {
    if (_detectingCorners) return;
    setState(() => _detectingCorners = true);
    try {
      final detected = await DocumentProcessor.detectDocumentCorners(
        widget.imageBytes,
      );
      if (!mounted) return;
      if (detected != null && detected.length == 8) {
        setState(() {
          _corners = [
            Offset(detected[0], detected[1]),
            Offset(detected[2], detected[3]),
            Offset(detected[4], detected[5]),
            Offset(detected[6], detected[7]),
          ];
        });
      } else if (showFeedback) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'El documento ya ocupa casi todo el encuadre; ajusta las esquinas manualmente si deseas.',
            ),
            duration: Duration(seconds: 2),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _detectingCorners = false);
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

  Offset _toScreen(Offset norm, Rect imageRect) {
    return Offset(
      imageRect.left + norm.dx * imageRect.width,
      imageRect.top + norm.dy * imageRect.height,
    );
  }

  Offset _toNorm(Offset screen, Rect imageRect) {
    return Offset(
      ((screen.dx - imageRect.left) / imageRect.width).clamp(0.0, 1.0),
      ((screen.dy - imageRect.top) / imageRect.height).clamp(0.0, 1.0),
    );
  }

  void _onPanStart(DragStartDetails details, Rect imageRect) {
    final pos = details.localPosition;
    int? bestIdx;
    var bestDist = 52.0;
    for (var i = 0; i < 4; i++) {
      final cornerPx = _toScreen(_corners[i], imageRect);
      final dist = (cornerPx - pos).distance;
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    if (bestIdx != null) {
      setState(() => _activeHandle = bestIdx);
    }
  }

  void _onPanUpdate(DragUpdateDetails details, Rect imageRect) {
    final idx = _activeHandle;
    if (idx == null) return;
    final raw = _toNorm(details.localPosition, imageRect);
    final updated = List<Offset>.from(_corners);
    const minGap = 0.08;

    double x = raw.dx;
    double y = raw.dy;

    switch (idx) {
      case 0: // Top-Left
        x = x.clamp(0.0, updated[1].dx - minGap);
        y = y.clamp(0.0, updated[3].dy - minGap);
        break;
      case 1: // Top-Right
        x = x.clamp(updated[0].dx + minGap, 1.0);
        y = y.clamp(0.0, updated[2].dy - minGap);
        break;
      case 2: // Bottom-Right
        x = x.clamp(updated[3].dx + minGap, 1.0);
        y = y.clamp(updated[1].dy + minGap, 1.0);
        break;
      case 3: // Bottom-Left
        x = x.clamp(0.0, updated[2].dx - minGap);
        y = y.clamp(updated[0].dy + minGap, 1.0);
        break;
    }

    updated[idx] = Offset(x, y);
    setState(() => _corners = updated);
  }

  void _resetFull() {
    setState(() {
      _corners = const [
        Offset(0.0, 0.0),
        Offset(1.0, 0.0),
        Offset(1.0, 1.0),
        Offset(0.0, 1.0),
      ];
    });
  }

  Future<void> _applyCrop() async {
    if (_applying) return;
    setState(() => _applying = true);
    try {
      final cropped = await DocumentProcessor.cropPerspective(
        bytes: widget.imageBytes,
        normalizedCorners: [
          _corners[0].dx,
          _corners[0].dy,
          _corners[1].dx,
          _corners[1].dy,
          _corners[2].dx,
          _corners[2].dy,
          _corners[3].dx,
          _corners[3].dy,
        ],
      );
      if (!mounted) return;
      Navigator.pop(context, cropped);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo recortar: $e')),
      );
      setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final img = _decodedImage;

    return Scaffold(
      backgroundColor: const Color(0xFF070B12),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        foregroundColor: Colors.white,
        title: const Text('Recortar y enderezar'),
        actions: [
          TextButton(
            onPressed: (_applying || _detectingCorners)
                ? null
                : () => _autoDetectCorners(showFeedback: true),
            child: const Text('Auto'),
          ),
          TextButton(
            onPressed: _applying ? null : _resetFull,
            child: const Text('Todo'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Text(
              _detectingCorners
                  ? 'Detectando automáticamente las 4 esquinas de la hoja...'
                  : 'Arrastra los 4 círculos hasta las esquinas del documento para eliminar bordes y corregir perspectiva.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: Colors.white70,
                  ),
            ),
          ),
          Expanded(
            child: img == null
                ? const Center(child: CircularProgressIndicator())
                : Padding(
                    padding: const EdgeInsets.all(20),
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
                        final screenCorners = _corners
                            .map((c) => _toScreen(c, imageRect))
                            .toList();

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (d) => _onPanStart(d, imageRect),
                          onPanUpdate: (d) => _onPanUpdate(d, imageRect),
                          onPanEnd: (_) => setState(() => _activeHandle = null),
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
                                  painter: _CropOverlayPainter(
                                    corners: screenCorners,
                                    accentColor: colors.accent,
                                    activeHandle: _activeHandle,
                                  ),
                                ),
                              ),
                              if (_applying)
                                Positioned.fill(
                                  child: Container(
                                    color: Colors.black.withAlpha(150),
                                    child: const Center(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          CircularProgressIndicator(),
                                          SizedBox(height: 12),
                                          Text(
                                            'Corrigiendo perspectiva...',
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
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            color: const Color(0xFF0B1220),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white24),
                        minimumSize: const Size.fromHeight(46),
                      ),
                      onPressed: _applying ? null : () => Navigator.pop(context),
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
                      onPressed: _applying ? null : _applyCrop,
                      icon: const Icon(Icons.crop_rounded, size: 19),
                      label: Text(
                        _applying ? 'Recortando...' : 'Aplicar recorte',
                      ),
                    ),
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

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({
    required this.corners,
    required this.accentColor,
    required this.activeHandle,
  });

  final List<Offset> corners;
  final Color accentColor;
  final int? activeHandle;

  @override
  void paint(Canvas canvas, Size size) {
    if (corners.length != 4) return;

    final quadPath = Path()
      ..moveTo(corners[0].dx, corners[0].dy)
      ..lineTo(corners[1].dx, corners[1].dy)
      ..lineTo(corners[2].dx, corners[2].dy)
      ..lineTo(corners[3].dx, corners[3].dy)
      ..close();

    final outerPath = Path()..addRect(Offset.zero & size);
    final maskPath = Path.combine(PathOperation.difference, outerPath, quadPath);

    canvas.drawPath(
      maskPath,
      Paint()..color = Colors.black.withAlpha(140),
    );

    final gridPaint = Paint()
      ..color = Colors.white.withAlpha(75)
      ..strokeWidth = 0.8;

    for (final t in const [1 / 3, 2 / 3]) {
      final top = Offset.lerp(corners[0], corners[1], t)!;
      final bot = Offset.lerp(corners[3], corners[2], t)!;
      canvas.drawLine(top, bot, gridPaint);

      final left = Offset.lerp(corners[0], corners[3], t)!;
      final right = Offset.lerp(corners[1], corners[2], t)!;
      canvas.drawLine(left, right, gridPaint);
    }

    canvas.drawPath(
      quadPath,
      Paint()
        ..color = accentColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );

    for (var i = 0; i < 4; i++) {
      final isActive = activeHandle == i;
      final radius = isActive ? 16.0 : 12.5;
      canvas.drawCircle(
        corners[i],
        radius,
        Paint()..color = isActive ? accentColor : Colors.white,
      );
      canvas.drawCircle(
        corners[i],
        radius,
        Paint()
          ..color = isActive ? Colors.white : accentColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6,
      );
      canvas.drawCircle(
        corners[i],
        3.2,
        Paint()..color = isActive ? Colors.white : accentColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) {
    return oldDelegate.corners != corners ||
        oldDelegate.activeHandle != activeHandle ||
        oldDelegate.accentColor != accentColor;
  }
}
