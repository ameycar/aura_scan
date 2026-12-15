import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import 'services/document_processor.dart';

enum _CropToolMode {
  corners,
  straighten,
  vertical,
  horizontal,
}

enum _AspectPreset {
  free,
  a4,
  idCard,
  receipt,
  square,
}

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

  _CropToolMode _mode = _CropToolMode.corners;
  _AspectPreset _aspectPreset = _AspectPreset.free;

  // 4 esquinas normalizadas (0..1): TL, TR, BR, BL
  List<Offset> _corners = const [
    Offset(0.03, 0.03),
    Offset(0.97, 0.03),
    Offset(0.97, 0.97),
    Offset(0.03, 0.97),
  ];

  // Ajustes milimétricos de estudio
  double _fineAngleDeg = 0.0; // -20.0 .. +20.0
  double _vTiltDeg = 0.0; // -20.0 .. +20.0
  double _hTiltDeg = 0.0; // -20.0 .. +20.0
  int _quarterTurns = 0; // 0..3 (90° horario)
  bool _flipH = false;
  bool _isDialDragging = false;

  bool get _hasStudioAdjustments =>
      _fineAngleDeg.abs() > 0.05 ||
      _vTiltDeg.abs() > 0.05 ||
      _hTiltDeg.abs() > 0.05 ||
      _quarterTurns != 0 ||
      _flipH;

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
        HapticFeedback.lightImpact();
        setState(() {
          _aspectPreset = _AspectPreset.free;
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
              'El documento ya ocupa casi todo el encuadre; ajusta manualmente si deseas.',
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
    var bestDist = 54.0;
    for (var i = 0; i < 4; i++) {
      final cornerPx = _toScreen(_corners[i], imageRect);
      final dist = (cornerPx - pos).distance;
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    if (bestIdx != null) {
      HapticFeedback.selectionClick();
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
    setState(() {
      _aspectPreset = _AspectPreset.free;
      _corners = updated;
    });
  }

  void _applyAspectPreset(_AspectPreset preset) {
    final img = _decodedImage;
    if (img == null) return;
    HapticFeedback.selectionClick();

    if (preset == _AspectPreset.free) {
      setState(() => _aspectPreset = preset);
      return;
    }

    final imgW = img.width.toDouble();
    final imgH = img.height.toDouble();
    final isLandscape = imgW > imgH;

    final double targetRatio = switch (preset) {
      _AspectPreset.a4 => isLandscape ? 1.4142 : (1.0 / 1.4142),
      _AspectPreset.idCard => isLandscape ? 1.586 : (1.0 / 1.586),
      _AspectPreset.receipt => 0.46,
      _AspectPreset.square => 1.0,
      _AspectPreset.free => imgW / imgH,
    };

    const margin = 0.04;
    final availW = imgW * (1.0 - margin * 2);
    final availH = imgH * (1.0 - margin * 2);

    double boxW;
    double boxH;
    if (availW / availH > targetRatio) {
      boxH = availH;
      boxW = boxH * targetRatio;
    } else {
      boxW = availW;
      boxH = boxW / targetRatio;
    }

    final nx = (boxW / imgW).clamp(0.16, 1.0);
    final ny = (boxH / imgH).clamp(0.16, 1.0);
    final left = (1.0 - nx) * 0.5;
    final top = (1.0 - ny) * 0.5;

    setState(() {
      _aspectPreset = preset;
      _corners = [
        Offset(left, top),
        Offset(left + nx, top),
        Offset(left + nx, top + ny),
        Offset(left, top + ny),
      ];
    });
  }

  void _resetFull() {
    HapticFeedback.lightImpact();
    setState(() {
      _aspectPreset = _AspectPreset.free;
      _corners = const [
        Offset(0.0, 0.0),
        Offset(1.0, 0.0),
        Offset(1.0, 1.0),
        Offset(0.0, 1.0),
      ];
    });
  }

  void _resetAll() {
    HapticFeedback.mediumImpact();
    setState(() {
      _fineAngleDeg = 0.0;
      _vTiltDeg = 0.0;
      _hTiltDeg = 0.0;
      _quarterTurns = 0;
      _flipH = false;
      _aspectPreset = _AspectPreset.free;
      _corners = const [
        Offset(0.0, 0.0),
        Offset(1.0, 0.0),
        Offset(1.0, 1.0),
        Offset(0.0, 1.0),
      ];
    });
  }

  void _rotate90(int delta) {
    HapticFeedback.mediumImpact();
    setState(() {
      _quarterTurns = (_quarterTurns + delta) % 4;
      if (_quarterTurns < 0) _quarterTurns += 4;
    });
  }

  void _toggleFlipH() {
    HapticFeedback.mediumImpact();
    setState(() => _flipH = !_flipH);
  }

  double get _activeDialValue => switch (_mode) {
        _CropToolMode.straighten => _fineAngleDeg,
        _CropToolMode.vertical => _vTiltDeg,
        _CropToolMode.horizontal => _hTiltDeg,
        _CropToolMode.corners => 0.0,
      };

  void _updateActiveDial(double val) {
    setState(() {
      switch (_mode) {
        case _CropToolMode.straighten:
          _fineAngleDeg = val;
          break;
        case _CropToolMode.vertical:
          _vTiltDeg = val;
          break;
        case _CropToolMode.horizontal:
          _hTiltDeg = val;
          break;
        case _CropToolMode.corners:
          break;
      }
    });
  }

  String _formatDeg(double deg) {
    if (deg.abs() < 0.05) return '0.0°';
    final sign = deg > 0 ? '+' : '';
    return '$sign${deg.toStringAsFixed(1)}°';
  }

  /// Compone las 4 esquinas base + rotaciones de 90° + espejo + perspectiva V/H +
  /// inclinación fina en 4 esquinas exactas para una sola pasada de homografía.
  List<double> _computeFinalNormalizedCorners() {
    final img = _decodedImage;
    final imgW = img?.width.toDouble() ?? 1000.0;
    final imgH = img?.height.toDouble() ?? 1000.0;

    // 1. Esquinas base (TL, TR, BR, BL)
    var oriented = List<Offset>.from(_corners);

    // 2. Rotaciones horarias de 90°: [TL, TR, BR, BL] -> [BL, TL, TR, BR]
    for (var i = 0; i < (_quarterTurns % 4); i++) {
      oriented = [oriented[3], oriented[0], oriented[1], oriented[2]];
    }

    // 3. Espejo horizontal: intercambiar TL<->TR y BL<->BR
    if (_flipH) {
      oriented = [oriented[1], oriented[0], oriented[3], oriented[2]];
    }

    // 4. Coordenadas locales [-1, 1] x [-1, 1] para perspectiva V/H + ángulo fino
    var u0 = -1.0;
    var v0 = -1.0; // TL
    var u1 = 1.0;
    var v1 = -1.0; // TR
    var u2 = 1.0;
    var v2 = 1.0; // BR
    var u3 = -1.0;
    var v3 = 1.0; // BL

    // Perspectiva vertical (efecto trapecio arriba/abajo)
    final insetV = (_vTiltDeg.abs() / 20.0) * 0.28;
    if (_vTiltDeg > 0.05) {
      u0 += insetV;
      u1 -= insetV;
    } else if (_vTiltDeg < -0.05) {
      u3 += insetV;
      u2 -= insetV;
    }

    // Perspectiva horizontal (efecto trapecio izquierda/derecha)
    final insetH = (_hTiltDeg.abs() / 20.0) * 0.28;
    if (_hTiltDeg > 0.05) {
      v0 += insetH;
      v3 -= insetH;
    } else if (_hTiltDeg < -0.05) {
      v1 += insetH;
      v2 -= insetH;
    }

    final localPts = <Offset>[
      Offset(u0, v0),
      Offset(u1, v1),
      Offset(u2, v2),
      Offset(u3, v3),
    ];

    // Rotación fina inscrita en el cuadrilátero (cero esquinas negras)
    if (_fineAngleDeg.abs() > 0.05) {
      double distPx(Offset a, Offset b) {
        final dx = (b.dx - a.dx) * imgW;
        final dy = (b.dy - a.dy) * imgH;
        return math.sqrt(dx * dx + dy * dy);
      }

      final qW = math.max(
        10.0,
        (distPx(oriented[0], oriented[1]) + distPx(oriented[3], oriented[2])) *
            0.5,
      );
      final qH = math.max(
        10.0,
        (distPx(oriented[0], oriented[3]) + distPx(oriented[1], oriented[2])) *
            0.5,
      );

      final rad = _fineAngleDeg * (math.pi / 180.0);
      final cosR = math.cos(rad);
      final sinR = math.sin(rad);

      var maxExtent = 1.0;
      final rotated = <Offset>[];
      for (final p in localPts) {
        final mx = p.dx * (qW * 0.5);
        final my = p.dy * (qH * 0.5);
        final rx = mx * cosR + my * sinR;
        final ry = -mx * sinR + my * cosR;
        final ru = rx / (qW * 0.5);
        final rv = ry / (qH * 0.5);
        maxExtent = math.max(maxExtent, math.max(ru.abs(), rv.abs()));
        rotated.add(Offset(ru, rv));
      }

      for (var i = 0; i < 4; i++) {
        localPts[i] = Offset(
          rotated[i].dx / maxExtent,
          rotated[i].dy / maxExtent,
        );
      }
    }

    // 5. Mapeo bilineal desde [-1, 1]^2 hacia oriented [TL, TR, BR, BL]
    Offset mapLocal(Offset p) {
      final s = ((p.dx + 1.0) * 0.5).clamp(0.0, 1.0);
      final t = ((p.dy + 1.0) * 0.5).clamp(0.0, 1.0);
      final top = Offset.lerp(oriented[0], oriented[1], s)!;
      final bot = Offset.lerp(oriented[3], oriented[2], s)!;
      final out = Offset.lerp(top, bot, t)!;
      return Offset(out.dx.clamp(0.0, 1.0), out.dy.clamp(0.0, 1.0));
    }

    final finalCorners = localPts.map(mapLocal).toList();
    return <double>[
      finalCorners[0].dx,
      finalCorners[0].dy,
      finalCorners[1].dx,
      finalCorners[1].dy,
      finalCorners[2].dx,
      finalCorners[2].dy,
      finalCorners[3].dx,
      finalCorners[3].dy,
    ];
  }

  Future<void> _applyCrop() async {
    if (_applying) return;
    setState(() => _applying = true);
    try {
      final corners = _computeFinalNormalizedCorners();
      final cropped = await DocumentProcessor.cropPerspective(
        bytes: widget.imageBytes,
        normalizedCorners: corners,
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

  Matrix4 _buildStudioPreviewMatrix(Size previewSize) {
    final w = math.max(1.0, previewSize.width);
    final h = math.max(1.0, previewSize.height);

    final rad = _fineAngleDeg * (math.pi / 180.0);
    final absSin = math.sin(rad).abs();
    final cosR = math.cos(rad);
    final rotZoom = math.max(
      cosR + (h / w) * absSin,
      cosR + (w / h) * absSin,
    );

    final kv = (_vTiltDeg / 20.0) * 0.28;
    final kh = (_hTiltDeg / 20.0) * 0.28;
    final cv = kv / (2.0 - kv.abs());
    final ch = kh / (2.0 - kh.abs());

    final perspZoom = 1.0 / (1.0 - (cv.abs() + ch.abs()).clamp(0.0, 0.34));
    final totalScale = rotZoom * perspZoom;

    final persp = Matrix4.identity()
      ..setEntry(3, 0, (2.0 * ch) / w)
      ..setEntry(3, 1, (2.0 * cv) / h);

    final scaleMat = Matrix4.diagonal3Values(
      _flipH ? -totalScale : totalScale,
      totalScale,
      1.0,
    );

    final rotMat = Matrix4.rotationZ(rad);

    return persp
      ..multiply(rotMat)
      ..multiply(scaleMat);
  }

  Widget _buildViewport(ui.Image img, Color accentColor) {
    if (_mode == _CropToolMode.corners) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 8),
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
            final screenCorners =
                _corners.map((c) => _toScreen(c, imageRect)).toList();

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
                        normCorners: _corners,
                        accentColor: accentColor,
                        activeHandle: _activeHandle,
                        sourceImage: img,
                      ),
                    ),
                  ),
                  if (_hasStudioAdjustments && _activeHandle == null)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(195),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: accentColor.withAlpha(150)),
                        ),
                        child: Text(
                          _buildActiveSummaryBadge(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      );
    }

    // Vista previa en tiempo real GPU (60 FPS) para Enderezar / Vertical / Horizontal
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final boxSize = Size(constraints.maxWidth, constraints.maxHeight);
          final isOddTurn = (_quarterTurns % 2) == 1;
          final imgSize = isOddTurn
              ? Size(img.height.toDouble(), img.width.toDouble())
              : Size(img.width.toDouble(), img.height.toDouble());
          final previewRect = _computeImageRect(boxSize, imgSize);
          final matrix = _buildStudioPreviewMatrix(previewRect.size);

          return Stack(
            children: [
              Positioned.fromRect(
                rect: previewRect,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Transform(
                        alignment: Alignment.center,
                        transform: matrix,
                        child: RotatedBox(
                          quarterTurns: _quarterTurns,
                          child: Image.memory(
                            widget.imageBytes,
                            fit: BoxFit.fill,
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _PrecisionGridPainter(
                            fineMode: _isDialDragging,
                            accentColor: accentColor,
                            isLeveled: _activeDialValue.abs() < 0.05,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  String _buildActiveSummaryBadge() {
    final parts = <String>[];
    if (_quarterTurns != 0) parts.add('${_quarterTurns * 90}°');
    if (_flipH) parts.add('Espejo');
    if (_fineAngleDeg.abs() > 0.05) {
      parts.add('Giro ${_formatDeg(_fineAngleDeg)}');
    }
    if (_vTiltDeg.abs() > 0.05) parts.add('V ${_formatDeg(_vTiltDeg)}');
    if (_hTiltDeg.abs() > 0.05) parts.add('H ${_formatDeg(_hTiltDeg)}');
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final img = _decodedImage;
    final accent =
        colors.isExecutiveGold ? colors.accent : const Color(0xFF00A8FF);

    final activeDeg = _activeDialValue;
    final isLeveled = activeDeg.abs() < 0.05;

    final modeLabel = switch (_mode) {
      _CropToolMode.corners => _detectingCorners
          ? 'Detectando bordes de la hoja...'
          : 'Arrastra esquinas (con lupa 2.6×)',
      _CropToolMode.straighten => 'Enderezar',
      _CropToolMode.vertical => 'Perspectiva vertical',
      _CropToolMode.horizontal => 'Perspectiva horizontal',
    };

    return Scaffold(
      backgroundColor: const Color(0xFF070B12),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        foregroundColor: Colors.white,
        title: const Text(
          'Estudio de recorte',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
        actions: [
          if (_hasStudioAdjustments)
            TextButton(
              onPressed: _applying ? null : _resetAll,
              child: const Text(
                'Reiniciar',
                style: TextStyle(color: Color(0xFFF59E0B)),
              ),
            ),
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
          // Barra superior de estado / nivel en tiempo real
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: _mode == _CropToolMode.corners
                ? Text(
                    modeLabel,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                    ),
                  )
                : GestureDetector(
                    onTap: () {
                      if (!isLeveled) {
                        HapticFeedback.lightImpact();
                        _updateActiveDial(0.0);
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: isLeveled
                            ? const Color(0xFF10B981).withAlpha(36)
                            : accent.withAlpha(36),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isLeveled
                              ? const Color(0xFF10B981)
                              : accent,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isLeveled
                                ? Icons.check_circle_outline_rounded
                                : Icons.tune_rounded,
                            size: 14,
                            color: isLeveled
                                ? const Color(0xFF34D399)
                                : accent,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '$modeLabel: ${_formatDeg(activeDeg)}',
                            style: TextStyle(
                              color: isLeveled
                                  ? const Color(0xFF34D399)
                                  : Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          if (!isLeveled) ...[
                            const SizedBox(width: 6),
                            const Icon(
                              Icons.refresh_rounded,
                              size: 13,
                              color: Colors.white70,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
          ),

          // Lienzo principal
          Expanded(
            child: Stack(
              children: [
                if (img == null)
                  const Center(child: CircularProgressIndicator())
                else
                  Positioned.fill(child: _buildViewport(img, accent)),
                if (_applying)
                  Positioned.fill(
                    child: Container(
                      color: Colors.black.withAlpha(165),
                      child: const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: 12),
                            Text(
                              'Aplicando geometría y perspectiva...',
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

          // Panel inferior profesional
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            decoration: const BoxDecoration(
              color: Color(0xFF0B1220),
              border: Border(top: BorderSide(color: Color(0xFF1E293B))),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Control contextual según el modo activo
                  if (_mode == _CropToolMode.corners)
                    SizedBox(
                      height: 44,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _PresetPill(
                            label: 'Libre',
                            selected: _aspectPreset == _AspectPreset.free,
                            accent: accent,
                            onTap: () => _applyAspectPreset(_AspectPreset.free),
                          ),
                          const SizedBox(width: 6),
                          _PresetPill(
                            label: 'A4',
                            selected: _aspectPreset == _AspectPreset.a4,
                            accent: accent,
                            onTap: () => _applyAspectPreset(_AspectPreset.a4),
                          ),
                          const SizedBox(width: 6),
                          _PresetPill(
                            label: 'DNI',
                            selected: _aspectPreset == _AspectPreset.idCard,
                            accent: accent,
                            onTap: () =>
                                _applyAspectPreset(_AspectPreset.idCard),
                          ),
                          const SizedBox(width: 6),
                          _PresetPill(
                            label: 'Ticket',
                            selected: _aspectPreset == _AspectPreset.receipt,
                            accent: accent,
                            onTap: () =>
                                _applyAspectPreset(_AspectPreset.receipt),
                          ),
                          const SizedBox(width: 6),
                          _PresetPill(
                            label: '1:1',
                            selected: _aspectPreset == _AspectPreset.square,
                            accent: accent,
                            onTap: () =>
                                _applyAspectPreset(_AspectPreset.square),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    _PrecisionDialWheel(
                      value: activeDeg,
                      minValue: -20.0,
                      maxValue: 20.0,
                      accentColor: accent,
                      onChanged: _updateActiveDial,
                      onDragStateChanged: (dragging) {
                        if (_isDialDragging != dragging) {
                          setState(() => _isDialDragging = dragging);
                        }
                      },
                    ),
                    if (_mode == _CropToolMode.straighten) ...[
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _QuickActionChip(
                            icon: Icons.rotate_left_rounded,
                            label: '-90°',
                            onTap: () => _rotate90(-1),
                          ),
                          const SizedBox(width: 8),
                          _QuickActionChip(
                            icon: Icons.rotate_right_rounded,
                            label: '+90°',
                            onTap: () => _rotate90(1),
                          ),
                          const SizedBox(width: 8),
                          _QuickActionChip(
                            icon: Icons.flip_rounded,
                            label: 'Espejo',
                            active: _flipH,
                            accent: accent,
                            onTap: _toggleFlipH,
                          ),
                        ],
                      ),
                    ],
                  ],

                  const SizedBox(height: 10),

                  // 4 pestañas del estudio
                  Row(
                    children: [
                      _ModeTabButton(
                        icon: Icons.crop_free_rounded,
                        label: 'Esquinas',
                        selected: _mode == _CropToolMode.corners,
                        hasDot: false,
                        accent: accent,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _mode = _CropToolMode.corners);
                        },
                      ),
                      _ModeTabButton(
                        icon: Icons.straighten_rounded,
                        label: 'Enderezar',
                        selected: _mode == _CropToolMode.straighten,
                        hasDot: _fineAngleDeg.abs() > 0.05 ||
                            _quarterTurns != 0 ||
                            _flipH,
                        accent: accent,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _mode = _CropToolMode.straighten);
                        },
                      ),
                      _ModeTabButton(
                        icon: Icons.unfold_more_rounded,
                        label: 'Vertical',
                        selected: _mode == _CropToolMode.vertical,
                        hasDot: _vTiltDeg.abs() > 0.05,
                        accent: accent,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _mode = _CropToolMode.vertical);
                        },
                      ),
                      _ModeTabButton(
                        icon: Icons.unfold_less_rounded,
                        label: 'Horizontal',
                        selected: _mode == _CropToolMode.horizontal,
                        hasDot: _hTiltDeg.abs() > 0.05,
                        accent: accent,
                        rotateIcon90: true,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() => _mode = _CropToolMode.horizontal);
                        },
                      ),
                    ],
                  ),

                  const SizedBox(height: 10),

                  // Botones de confirmar / cancelar
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white24),
                            minimumSize: const Size.fromHeight(44),
                          ),
                          onPressed:
                              _applying ? null : () => Navigator.pop(context),
                          child: const Text('Cancelar'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(44),
                          ),
                          onPressed: _applying ? null : _applyCrop,
                          icon: const Icon(Icons.check_rounded, size: 19),
                          label: Text(
                            _applying ? 'Aplicando...' : 'Aplicar recorte',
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

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.hasDot,
    required this.accent,
    required this.onTap,
    this.rotateIcon90 = false,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool hasDot;
  final Color accent;
  final VoidCallback onTap;
  final bool rotateIcon90;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? accent : Colors.white70;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected ? accent.withAlpha(28) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? accent.withAlpha(130) : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  RotatedBox(
                    quarterTurns: rotateIcon90 ? 1 : 0,
                    child: Icon(icon, size: 19, color: fg),
                  ),
                  if (hasDot)
                    Positioned(
                      right: -5,
                      top: -2,
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fg,
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PresetPill extends StatelessWidget {
  const _PresetPill({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? accent : const Color(0xFF162033),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? accent : const Color(0xFF283548),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? Colors.black : Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _QuickActionChip extends StatelessWidget {
  const _QuickActionChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.accent = const Color(0xFF00A8FF),
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? accent.withAlpha(42) : const Color(0xFF162033),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: active ? accent : const Color(0xFF283548),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? accent : Colors.white),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: active ? accent : Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rueda milimétrica táctil tipo rosca cilíndrica con marcas de 1° y 5°,
/// vibración háptica por grado e imán magnético en 0.0°.
class _PrecisionDialWheel extends StatefulWidget {
  const _PrecisionDialWheel({
    required this.value,
    required this.minValue,
    required this.maxValue,
    required this.accentColor,
    required this.onChanged,
    required this.onDragStateChanged,
  });

  final double value;
  final double minValue;
  final double maxValue;
  final Color accentColor;
  final ValueChanged<double> onChanged;
  final ValueChanged<bool> onDragStateChanged;

  @override
  State<_PrecisionDialWheel> createState() => _PrecisionDialWheelState();
}

class _PrecisionDialWheelState extends State<_PrecisionDialWheel> {
  static const double _pxPerDegree = 14.0;
  double _rawValue = 0.0;
  int _lastHapticDeg = 0;
  bool _wasAtZero = true;

  @override
  void initState() {
    super.initState();
    _rawValue = widget.value;
    _lastHapticDeg = widget.value.round();
    _wasAtZero = widget.value.abs() < 0.05;
  }

  @override
  void didUpdateWidget(covariant _PrecisionDialWheel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.value - _rawValue).abs() > 0.35) {
      _rawValue = widget.value;
      _lastHapticDeg = widget.value.round();
      _wasAtZero = widget.value.abs() < 0.05;
    }
  }

  void _onDragStart(DragStartDetails details) {
    _rawValue = widget.value;
    _lastHapticDeg = widget.value.round();
    _wasAtZero = widget.value.abs() < 0.05;
    widget.onDragStateChanged(true);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    _rawValue = (_rawValue - details.delta.dx / _pxPerDegree).clamp(
      widget.minValue,
      widget.maxValue,
    );

    // Imán magnético suave al pasar por 0.0°
    double nextVal = (_rawValue * 10.0).round() / 10.0;
    if (nextVal.abs() <= 0.2) {
      nextVal = 0.0;
    }

    final isZeroNow = nextVal == 0.0;
    final wholeDeg = nextVal.round();

    if (isZeroNow && !_wasAtZero) {
      HapticFeedback.mediumImpact();
    } else if (!isZeroNow && wholeDeg != _lastHapticDeg) {
      HapticFeedback.selectionClick();
    }

    _wasAtZero = isZeroNow;
    _lastHapticDeg = wholeDeg;

    if ((nextVal - widget.value).abs() >= 0.05 || (isZeroNow && widget.value != 0.0)) {
      widget.onChanged(nextVal);
    }
  }

  void _onDragEnd(_) {
    widget.onDragStateChanged(false);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: () => widget.onDragStateChanged(false),
      onDoubleTap: () {
        HapticFeedback.mediumImpact();
        _rawValue = 0.0;
        _wasAtZero = true;
        _lastHapticDeg = 0;
        widget.onChanged(0.0);
      },
      child: Container(
        height: 58,
        width: double.infinity,
        decoration: BoxDecoration(
          color: const Color(0xFF070B12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF1E293B)),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: ShaderMask(
                shaderCallback: (rect) {
                  return const LinearGradient(
                    colors: [
                      Colors.transparent,
                      Colors.white,
                      Colors.white,
                      Colors.transparent,
                    ],
                    stops: [0.0, 0.16, 0.84, 1.0],
                  ).createShader(rect);
                },
                blendMode: BlendMode.dstIn,
                child: CustomPaint(
                  painter: _DialRulerPainter(
                    value: widget.value,
                    minValue: widget.minValue,
                    maxValue: widget.maxValue,
                    pxPerDegree: _pxPerDegree,
                    accentColor: widget.accentColor,
                  ),
                ),
              ),
            ),
            // Aguja central fija
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _DialCenterPointerPainter(
                    accentColor: widget.value.abs() < 0.05
                        ? const Color(0xFF10B981)
                        : widget.accentColor,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DialRulerPainter extends CustomPainter {
  const _DialRulerPainter({
    required this.value,
    required this.minValue,
    required this.maxValue,
    required this.pxPerDegree,
    required this.accentColor,
  });

  final double value;
  final double minValue;
  final double maxValue;
  final double pxPerDegree;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final centerX = size.width * 0.5;
    final baselineY = size.height - 10.0;

    final minTick = minValue.round();
    final maxTick = maxValue.round();

    for (var deg = minTick; deg <= maxTick; deg++) {
      final x = centerX + (deg - value) * pxPerDegree;
      if (x < -20 || x > size.width + 20) continue;

      final isZero = deg == 0;
      final isMajor = deg % 5 == 0;

      final tickHeight = isZero ? 22.0 : (isMajor ? 17.0 : 10.0);
      final paint = Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = isZero ? 2.2 : (isMajor ? 1.5 : 1.0)
        ..color = isZero
            ? const Color(0xFF10B981)
            : (isMajor ? Colors.white.withAlpha(200) : Colors.white38);

      canvas.drawLine(
        Offset(x, baselineY - tickHeight),
        Offset(x, baselineY),
        paint,
      );

      if (isMajor) {
        final tp = TextPainter(
          text: TextSpan(
            text: deg > 0 ? '+$deg' : '$deg',
            style: TextStyle(
              color: isZero ? const Color(0xFF34D399) : Colors.white60,
              fontSize: 9.5,
              fontWeight: isZero ? FontWeight.w700 : FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width * 0.5, 6.0));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DialRulerPainter oldDelegate) {
    return oldDelegate.value != value || oldDelegate.accentColor != accentColor;
  }
}

class _DialCenterPointerPainter extends CustomPainter {
  const _DialCenterPointerPainter({required this.accentColor});

  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5;

    final glowPaint = Paint()
      ..color = accentColor.withAlpha(70)
      ..strokeWidth = 6.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx, 18), Offset(cx, size.height - 6), glowPaint);

    final linePaint = Paint()
      ..color = accentColor
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(cx, 18), Offset(cx, size.height - 6), linePaint);

    final tri = Path()
      ..moveTo(cx, size.height - 1)
      ..lineTo(cx - 5, size.height - 7)
      ..lineTo(cx + 5, size.height - 7)
      ..close();
    canvas.drawPath(tri, Paint()..color = accentColor);
  }

  @override
  bool shouldRepaint(covariant _DialCenterPointerPainter oldDelegate) {
    return oldDelegate.accentColor != accentColor;
  }
}

class _PrecisionGridPainter extends CustomPainter {
  const _PrecisionGridPainter({
    required this.fineMode,
    required this.accentColor,
    required this.isLeveled,
  });

  final bool fineMode;
  final Color accentColor;
  final bool isLeveled;

  @override
  void paint(Canvas canvas, Size size) {
    final divisions = fineMode ? 9 : 3;
    final subPaint = Paint()
      ..color = Colors.white.withAlpha(fineMode ? 70 : 90)
      ..strokeWidth = fineMode ? 0.65 : 0.9;

    for (var i = 1; i < divisions; i++) {
      final t = i / divisions;
      canvas.drawLine(
        Offset(size.width * t, 0),
        Offset(size.width * t, size.height),
        subPaint,
      );
      canvas.drawLine(
        Offset(0, size.height * t),
        Offset(size.width, size.height * t),
        subPaint,
      );
    }

    // Ejes centrales de nivelación
    if (fineMode) {
      final axisPaint = Paint()
        ..color = (isLeveled ? const Color(0xFF10B981) : accentColor)
            .withAlpha(180)
        ..strokeWidth = 1.2;
      canvas.drawLine(
        Offset(size.width * 0.5, 0),
        Offset(size.width * 0.5, size.height),
        axisPaint,
      );
      canvas.drawLine(
        Offset(0, size.height * 0.5),
        Offset(size.width, size.height * 0.5),
        axisPaint,
      );
    }

    // Marco exterior limpio
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = isLeveled ? const Color(0xFF10B981) : accentColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _PrecisionGridPainter oldDelegate) {
    return oldDelegate.fineMode != fineMode ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.isLeveled != isLeveled;
  }
}

class _CropOverlayPainter extends CustomPainter {
  const _CropOverlayPainter({
    required this.corners,
    required this.normCorners,
    required this.accentColor,
    required this.activeHandle,
    required this.sourceImage,
  });

  final List<Offset> corners;
  final List<Offset> normCorners;
  final Color accentColor;
  final int? activeHandle;
  final ui.Image sourceImage;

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
      Paint()..color = Colors.black.withAlpha(145),
    );

    final gridPaint = Paint()
      ..color = Colors.white.withAlpha(80)
      ..strokeWidth = 0.85;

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
      final radius = isActive ? 16.5 : 12.5;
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

    // Lupa circular de precisión 2.6x cuando el usuario arrastra una esquina
    final idx = activeHandle;
    if (idx != null) {
      _paintMagnifierLoupe(canvas, size, normCorners[idx], corners[idx]);
    }
  }

  void _paintMagnifierLoupe(
    Canvas canvas,
    Size canvasSize,
    Offset normPt,
    Offset screenPt,
  ) {
    const double loupeRadius = 56.0;
    const double margin = 12.0;

    // Ubicar la lupa en la esquina superior opuesta al dedo
    final placeOnRight = screenPt.dx < canvasSize.width * 0.5;
    final center = Offset(
      placeOnRight
          ? canvasSize.width - loupeRadius - margin
          : loupeRadius + margin,
      loupeRadius + margin,
    );

    final loupeRect = Rect.fromCircle(center: center, radius: loupeRadius);
    final clipPath = Path()..addOval(loupeRect);

    // Sombra suave detrás de la lupa
    canvas.drawCircle(
      center + const Offset(0, 3),
      loupeRadius + 2,
      Paint()..color = Colors.black.withAlpha(140),
    );

    canvas.save();
    canvas.clipPath(clipPath);
    canvas.drawRect(loupeRect, Paint()..color = const Color(0xFF070B12));

    final imgW = sourceImage.width.toDouble();
    final imgH = sourceImage.height.toDouble();
    final srcHalf = math.min(imgW, imgH) * 0.085;
    final px = normPt.dx * imgW;
    final py = normPt.dy * imgH;

    final rawSrc = Rect.fromLTRB(
      px - srcHalf,
      py - srcHalf,
      px + srcHalf,
      py + srcHalf,
    );
    final clippedSrc = Rect.fromLTRB(
      rawSrc.left.clamp(0.0, imgW),
      rawSrc.top.clamp(0.0, imgH),
      rawSrc.right.clamp(0.0, imgW),
      rawSrc.bottom.clamp(0.0, imgH),
    );

    if (clippedSrc.width > 1 && clippedSrc.height > 1) {
      final scaleX = loupeRect.width / rawSrc.width;
      final scaleY = loupeRect.height / rawSrc.height;
      final dstRect = Rect.fromLTRB(
        loupeRect.left + (clippedSrc.left - rawSrc.left) * scaleX,
        loupeRect.top + (clippedSrc.top - rawSrc.top) * scaleY,
        loupeRect.left + (clippedSrc.right - rawSrc.left) * scaleX,
        loupeRect.top + (clippedSrc.bottom - rawSrc.top) * scaleY,
      );
      canvas.drawImageRect(
        sourceImage,
        clippedSrc,
        dstRect,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }

    // Mira en cruz de precisión en el centro de la lupa
    final crossPaint = Paint()
      ..color = accentColor
      ..strokeWidth = 1.6;
    canvas.drawLine(
      Offset(center.dx - 16, center.dy),
      Offset(center.dx - 4, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx + 4, center.dy),
      Offset(center.dx + 16, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - 16),
      Offset(center.dx, center.dy - 4),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy + 4),
      Offset(center.dx, center.dy + 16),
      crossPaint,
    );
    canvas.drawCircle(center, 2.4, Paint()..color = accentColor);

    canvas.restore();

    // Doble anillo exterior de la lupa
    canvas.drawCircle(
      center,
      loupeRadius,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0,
    );
    canvas.drawCircle(
      center,
      loupeRadius - 2.0,
      Paint()
        ..color = accentColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(covariant _CropOverlayPainter oldDelegate) {
    return oldDelegate.corners != corners ||
        oldDelegate.activeHandle != activeHandle ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.sourceImage != sourceImage;
  }
}
