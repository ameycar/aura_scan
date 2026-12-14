import 'dart:typed_data';
import 'package:flutter/material.dart';

class ScanSweepPreview extends StatefulWidget {
  const ScanSweepPreview({
    super.key,
    required this.beforeBytes,
    required this.afterBytes,
    required this.isProcessing,
    required this.sweepTrigger,
    required this.comparingOriginal,
    required this.accentColor,
    this.statusLabel = 'Enderezando y enfocando...',
  });

  final Uint8List beforeBytes;
  final Uint8List afterBytes;
  final bool isProcessing;
  final int sweepTrigger;
  final bool comparingOriginal;
  final Color accentColor;
  final String statusLabel;

  @override
  State<ScanSweepPreview> createState() => _ScanSweepPreviewState();
}

class _ScanSweepPreviewState extends State<ScanSweepPreview>
    with TickerProviderStateMixin {
  late final AnimationController _scanLoopCtrl;
  late final AnimationController _revealCtrl;
  late final Animation<double> _revealCurve;
  bool _revealing = false;

  @override
  void initState() {
    super.initState();
    _scanLoopCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    _revealCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 920),
    );
    _revealCurve = CurvedAnimation(
      parent: _revealCtrl,
      curve: Curves.easeInOutCubic,
    );
    _revealCtrl.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() => _revealing = false);
      }
    });

    if (widget.isProcessing) {
      _scanLoopCtrl.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant ScanSweepPreview oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.isProcessing && !oldWidget.isProcessing) {
      _revealing = false;
      _revealCtrl.stop();
      _scanLoopCtrl.repeat(reverse: true);
    } else if (!widget.isProcessing && oldWidget.isProcessing) {
      _scanLoopCtrl.stop();
    }

    if (!widget.isProcessing &&
        widget.sweepTrigger != oldWidget.sweepTrigger &&
        widget.sweepTrigger > 0) {
      setState(() => _revealing = true);
      _revealCtrl.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _scanLoopCtrl.dispose();
    _revealCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.comparingOriginal) {
      return InteractiveViewer(
        minScale: 0.8,
        maxScale: 4.0,
        child: Center(
          child: Image.memory(
            widget.beforeBytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
          ),
        ),
      );
    }

    if (widget.isProcessing) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Image.memory(
              widget.beforeBytes,
              fit: BoxFit.contain,
              gaplessPlayback: true,
            ),
          ),
          AnimatedBuilder(
            animation: _scanLoopCtrl,
            builder: (_, __) => CustomPaint(
              painter: _LaserSweepPainter(
                progress: _scanLoopCtrl.value,
                accentColor: widget.accentColor,
                showGrid: true,
                goingDown: _scanLoopCtrl.status != AnimationStatus.reverse,
              ),
            ),
          ),
          Positioned(
            top: 12,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withAlpha(195),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: widget.accentColor.withAlpha(160),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: widget.accentColor,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      widget.statusLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    if (_revealing) {
      return AnimatedBuilder(
        animation: _revealCurve,
        builder: (_, __) {
          final p = _revealCurve.value;
          return Stack(
            fit: StackFit.expand,
            children: [
              // Foto anterior debajo del barrido
              Center(
                child: Image.memory(
                  widget.beforeBytes,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                ),
              ),
              // Documento enderezado y optimizado revelándose detrás del haz de luz
              ClipRect(
                clipper: _TopSweepClipper(p),
                child: Center(
                  child: Image.memory(
                    widget.afterBytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              CustomPaint(
                painter: _LaserSweepPainter(
                  progress: p,
                  accentColor: widget.accentColor,
                  showGrid: false,
                  goingDown: true,
                ),
              ),
            ],
          );
        },
      );
    }

    return InteractiveViewer(
      minScale: 0.8,
      maxScale: 4.0,
      child: Center(
        child: Image.memory(
          widget.afterBytes,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      ),
    );
  }
}

class _TopSweepClipper extends CustomClipper<Rect> {
  const _TopSweepClipper(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) {
    return Rect.fromLTWH(
      0,
      0,
      size.width,
      (size.height * fraction).clamp(0.0, size.height),
    );
  }

  @override
  bool shouldReclip(covariant _TopSweepClipper oldClipper) {
    return oldClipper.fraction != fraction;
  }
}

class _LaserSweepPainter extends CustomPainter {
  const _LaserSweepPainter({
    required this.progress,
    required this.accentColor,
    required this.showGrid,
    required this.goingDown,
  });

  final double progress;
  final Color accentColor;
  final bool showGrid;
  final bool goingDown;

  @override
  void paint(Canvas canvas, Size size) {
    final y = (size.height * progress).clamp(0.0, size.height);

    // Rejilla tecnológica sutil durante el análisis
    if (showGrid) {
      final gridPaint = Paint()
        ..color = accentColor.withAlpha(32)
        ..strokeWidth = 0.7;
      const cols = 6;
      const rows = 8;
      for (var i = 1; i < cols; i++) {
        final x = size.width * (i / cols);
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      }
      for (var j = 1; j < rows; j++) {
        final gy = size.height * (j / rows);
        canvas.drawLine(Offset(0, gy), Offset(size.width, gy), gridPaint);
      }
    }

    // Estela de luz detrás del barrido
    const trailHeight = 62.0;
    final trailRect = goingDown
        ? Rect.fromLTWH(0, (y - trailHeight).clamp(0.0, size.height), size.width, trailHeight)
        : Rect.fromLTWH(0, y, size.width, trailHeight);

    final trailGradient = LinearGradient(
      begin: goingDown ? Alignment.topCenter : Alignment.bottomCenter,
      end: goingDown ? Alignment.bottomCenter : Alignment.topCenter,
      colors: [
        accentColor.withAlpha(0),
        accentColor.withAlpha(45),
        accentColor.withAlpha(130),
      ],
    );

    canvas.drawRect(
      trailRect,
      Paint()..shader = trailGradient.createShader(trailRect),
    );

    // Halo suave delante de la línea
    const spillHeight = 16.0;
    final spillRect = goingDown
        ? Rect.fromLTWH(0, y, size.width, spillHeight)
        : Rect.fromLTWH(0, (y - spillHeight).clamp(0.0, size.height), size.width, spillHeight);
    final spillGradient = LinearGradient(
      begin: goingDown ? Alignment.topCenter : Alignment.bottomCenter,
      end: goingDown ? Alignment.bottomCenter : Alignment.topCenter,
      colors: [
        accentColor.withAlpha(95),
        accentColor.withAlpha(0),
      ],
    );
    canvas.drawRect(
      spillRect,
      Paint()..shader = spillGradient.createShader(spillRect),
    );

    // Núcleo luminoso del haz láser
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = accentColor.withAlpha(220)
        ..strokeWidth = 4.0,
    );
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = Colors.white.withAlpha(245)
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(covariant _LaserSweepPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.showGrid != showGrid ||
        oldDelegate.goingDown != goingDown;
  }
}
