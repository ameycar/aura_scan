import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../core/theme/app_theme.dart';
import '../inventory/services/pro_barcode_scanner.dart';

class LiveQrCameraScreen extends StatefulWidget {
  const LiveQrCameraScreen({super.key});

  @override
  State<LiveQrCameraScreen> createState() => _LiveQrCameraScreenState();
}

class _LiveQrCameraScreenState extends State<LiveQrCameraScreen>
    with SingleTickerProviderStateMixin {
  late final MobileScannerController _scannerController;
  late final AnimationController _laserController;

  bool _handled = false;
  bool _torchOn = false;
  bool _readingGallery = false;

  @override
  void initState() {
    super.initState();
    _scannerController = MobileScannerController(
      detectionSpeed: DetectionSpeed.noDuplicates,
      facing: CameraFacing.back,
    );
    _laserController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1850),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _laserController.dispose();
    _scannerController.dispose();
    super.dispose();
  }

  Future<void> _finishWithCode(String code) async {
    try {
      await _scannerController.stop();
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).pop(code);
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled || _readingGallery) return;
    for (final barcode in capture.barcodes) {
      final value = (barcode.rawValue ?? barcode.displayValue ?? '').trim();
      if (value.isNotEmpty) {
        _handled = true;
        HapticFeedback.heavyImpact();
        _finishWithCode(value);
        return;
      }
    }
  }

  Future<void> _toggleTorch() async {
    try {
      await _scannerController.toggleTorch();
      if (!mounted) return;
      setState(() => _torchOn = !_torchOn);
    } catch (_) {}
  }

  Future<void> _switchCamera() async {
    try {
      await _scannerController.switchCamera();
    } catch (_) {}
  }

  Future<void> _pickFromGallery() async {
    if (_readingGallery || _handled) return;
    setState(() => _readingGallery = true);
    try {
      await _scannerController.stop();
      final value = await ProBarcodeScanner.scanFromGallery();
      if (!mounted) return;
      if (value != null && value.isNotEmpty) {
        _handled = true;
        HapticFeedback.mediumImpact();
        Navigator.of(context).pop(value);
        return;
      }
      if (value != null && value.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se detectó ningún código QR o de barras en esa imagen.'),
          ),
        );
      }
      await _scannerController.start();
    } catch (_) {
      try {
        await _scannerController.start();
      } catch (_) {}
    } finally {
      if (mounted) setState(() => _readingGallery = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _scannerController,
            fit: BoxFit.cover,
            onDetect: _onDetect,
          ),
          AnimatedBuilder(
            animation: _laserController,
            builder: (_, __) => CustomPaint(
              size: Size.infinite,
              painter: _LaserScannerOverlayPainter(
                progress: _laserController.value,
                cornerColor: colors.accent,
                laserColor: const Color(0xFFFF3B30),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    _OverlayIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Volver',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Escáner QR / Barras',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    _OverlayIconButton(
                      icon: _torchOn
                          ? Icons.flash_on_rounded
                          : Icons.flash_off_rounded,
                      tooltip: 'Linterna',
                      active: _torchOn,
                      onTap: _toggleTorch,
                    ),
                    const SizedBox(width: 8),
                    _OverlayIconButton(
                      icon: Icons.cameraswitch_rounded,
                      tooltip: 'Cambiar cámara',
                      onTap: _switchCamera,
                    ),
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withAlpha(170),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: Colors.white.withAlpha(45)),
                      ),
                      child: const Text(
                        'Apunta al código QR o de barras • Lectura automática',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: Colors.black.withAlpha(150),
                        side: BorderSide(color: Colors.white.withAlpha(90)),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                      ),
                      onPressed: _readingGallery ? null : _pickFromGallery,
                      icon: _readingGallery
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.photo_library_outlined, size: 18),
                      label: const Text('Leer desde galería'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OverlayIconButton extends StatelessWidget {
  const _OverlayIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active
            ? const Color(0xFF0EA5E9).withAlpha(210)
            : Colors.black.withAlpha(145),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, color: Colors.white, size: 21),
          ),
        ),
      ),
    );
  }
}

class _LaserScannerOverlayPainter extends CustomPainter {
  const _LaserScannerOverlayPainter({
    required this.progress,
    required this.cornerColor,
    required this.laserColor,
  });

  final double progress;
  final Color cornerColor;
  final Color laserColor;

  @override
  void paint(Canvas canvas, Size size) {
    final boxSide = math.min(size.width * 0.72, 276.0);
    final left = (size.width - boxSide) / 2;
    final top = (size.height - boxSide) / 2 - 22;
    final scanRect = Rect.fromLTWH(left, top, boxSide, boxSide);
    final rRect = RRect.fromRectAndRadius(scanRect, const Radius.circular(18));

    final fullPath = Path()..addRect(Offset.zero & size);
    final holePath = Path()..addRRect(rRect);
    final maskPath = Path.combine(PathOperation.difference, fullPath, holePath);
    canvas.drawPath(maskPath, Paint()..color = Colors.black.withAlpha(155));

    canvas.drawRRect(
      rRect,
      Paint()
        ..color = Colors.white.withAlpha(55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    final cornerPaint = Paint()
      ..color = cornerColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.2
      ..strokeCap = StrokeCap.round;

    const cLen = 30.0;
    final r = scanRect;

    canvas.drawLine(Offset(r.left, r.top + cLen), Offset(r.left, r.top + 8), cornerPaint);
    canvas.drawLine(Offset(r.left + 8, r.top), Offset(r.left + cLen, r.top), cornerPaint);
    canvas.drawLine(Offset(r.right - cLen, r.top), Offset(r.right - 8, r.top), cornerPaint);
    canvas.drawLine(Offset(r.right, r.top + 8), Offset(r.right, r.top + cLen), cornerPaint);
    canvas.drawLine(Offset(r.left, r.bottom - cLen), Offset(r.left, r.bottom - 8), cornerPaint);
    canvas.drawLine(Offset(r.left + 8, r.bottom), Offset(r.left + cLen, r.bottom), cornerPaint);
    canvas.drawLine(Offset(r.right - cLen, r.bottom), Offset(r.right - 8, r.bottom), cornerPaint);
    canvas.drawLine(Offset(r.right, r.bottom - 8), Offset(r.right, r.bottom - cLen), cornerPaint);

    final laserY = r.top + 16 + ((r.height - 32) * progress);
    final glowRect = Rect.fromLTRB(r.left + 12, laserY - 14, r.right - 12, laserY + 14);
    final glowPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          laserColor.withAlpha(0),
          laserColor.withAlpha(110),
          laserColor.withAlpha(0),
        ],
      ).createShader(glowRect);
    canvas.drawRect(glowRect, glowPaint);

    final linePaint = Paint()
      ..shader = LinearGradient(
        colors: [
          laserColor.withAlpha(30),
          laserColor,
          const Color(0xFFFFB4A8),
          laserColor,
          laserColor.withAlpha(30),
        ],
      ).createShader(Rect.fromLTWH(r.left + 10, laserY, r.width - 20, 3))
      ..strokeWidth = 2.8
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(Offset(r.left + 12, laserY), Offset(r.right - 12, laserY), linePaint);
  }

  @override
  bool shouldRepaint(covariant _LaserScannerOverlayPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
