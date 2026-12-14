import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import 'scan_review_screen.dart';
import 'services/document_processor.dart';
import 'services/scanner_engine.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    this.initialMode = 0,
  });

  final int initialMode;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with SingleTickerProviderStateMixin {
  final List<String> _modes = const [
    'Documento',
    'Factura',
    'DNI / Cédula',
    'Multipágina',
  ];

  late int _selectedMode;
  late final AnimationController _beamController;
  bool _flashOn = false;
  bool _isLaunching = false;

  @override
  void initState() {
    super.initState();
    _selectedMode = widget.initialMode.clamp(0, _modes.length - 1);
    _beamController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _beamController.dispose();
    super.dispose();
  }

  String _categoryForMode(int mode) {
    return switch (mode) {
      1 => 'Facturas',
      2 => 'Identidad',
      _ => 'Otros',
    };
  }

  ExportFormat _formatForMode(int mode) {
    return mode == 2 ? ExportFormat.idCardSinglePagePdf : ExportFormat.pdf;
  }

  int _pageLimitForMode(int mode) {
    return switch (mode) {
      0 => 1,
      1 => 3,
      2 => 2,
      _ => 20,
    };
  }

  Future<void> _startCapture({required bool fromGallery}) async {
    if (_isLaunching) return;
    setState(() => _isLaunching = true);

    try {
      final pages = fromGallery
          ? await ScannerEngine.importFromGallery()
          : await ScannerEngine.scanWithCamera(
              pageLimit: _pageLimitForMode(_selectedMode),
            );

      if (!mounted) return;
      if (pages.isEmpty) return;

      context.push(
        '/scanner/review',
        extra: ScanReviewArgs(
          initialPages: pages,
          initialCategory: _categoryForMode(_selectedMode),
          initialFormat: _formatForMode(_selectedMode),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No se pudo iniciar la captura: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isLaunching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final frameAccent =
        colors.isExecutiveGold ? AppColors.goldAccent : AppColors.primaryBlue;
    final isNative = ScannerEngine.supportsNativeScanner;

    return Scaffold(
      backgroundColor: const Color(0xFF05080F),
      body: SafeArea(
        child: Column(
          children: [
            // Barra superior del visor
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Cerrar escáner',
                    onPressed: () => context.pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withAlpha(20),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      isNative
                          ? 'Auto-enderezado + ML Kit listos'
                          : 'Vista previa Web (Importar)',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Flash',
                    onPressed: () {
                      setState(() => _flashOn = !_flashOn);
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Control de flash disponible también dentro de la cámara activa.',
                          ),
                          duration: Duration(seconds: 2),
                        ),
                      );
                    },
                    icon: Icon(
                      _flashOn
                          ? Icons.flash_on_rounded
                          : Icons.flash_off_rounded,
                      color: _flashOn ? frameAccent : Colors.white,
                    ),
                  ),
                ],
              ),
            ),

            // Área interactiva del visor con barrido láser animado
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Material(
                  color: const Color(0xFF0E1624),
                  borderRadius: BorderRadius.circular(16),
                  child: InkWell(
                    onTap: () => _startCapture(fromGallery: false),
                    borderRadius: BorderRadius.circular(16),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          AnimatedBuilder(
                            animation: _beamController,
                            builder: (_, __) => CustomPaint(
                              painter: _ViewfinderBeamPainter(
                                progress: _beamController.value,
                                accentColor: frameAccent,
                              ),
                            ),
                          ),
                          Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: frameAccent.withAlpha(180),
                                width: 2,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (_isLaunching)
                                  CircularProgressIndicator(color: frameAccent)
                                else
                                  Icon(
                                    Icons.center_focus_strong_outlined,
                                    size: 56,
                                    color: frameAccent,
                                  ),
                                const SizedBox(height: 14),
                                Text(
                                  'Modo: ${_modes[_selectedMode]}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 28,
                                  ),
                                  child: Text(
                                    isNative
                                        ? 'Toca para abrir la cámara. Al capturar, AURA endereza la hoja, recorta bordes oscuros y limpia sombras automáticamente.'
                                        : 'En navegador web, toca para seleccionar imágenes y probar el auto-enderezado, filtros y exportación.',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Color(0xFF94A3B8),
                                      fontSize: 13,
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: frameAccent.withAlpha(32),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: frameAccent.withAlpha(120),
                                    ),
                                  ),
                                  child: Text(
                                    _selectedMode == 2
                                        ? 'Anverso + Reverso en 1 hoja A4'
                                        : 'Hasta ${_pageLimitForMode(_selectedMode)} ${_pageLimitForMode(_selectedMode) == 1 ? 'página' : 'páginas'} por captura',
                                    style: TextStyle(
                                      color: frameAccent,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Selector de modo de captura
            SizedBox(
              height: 40,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                scrollDirection: Axis.horizontal,
                itemCount: _modes.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (context, index) {
                  final selected = index == _selectedMode;
                  return GestureDetector(
                    onTap: () => setState(() => _selectedMode = index),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? frameAccent
                            : Colors.white.withAlpha(16),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _modes[index],
                        style: TextStyle(
                          color: selected
                              ? (colors.isExecutiveGold
                                  ? const Color(0xFF080C14)
                                  : Colors.white)
                              : Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 20),

            // Controles de disparo e importación real
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 0, 32, 24),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    tooltip: 'Importar desde galería',
                    onPressed: () => _startCapture(fromGallery: true),
                    icon: const Icon(
                      Icons.photo_library_outlined,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                  GestureDetector(
                    onTap: () => _startCapture(fromGallery: false),
                    child: Container(
                      width: 72,
                      height: 72,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: frameAccent,
                        ),
                        child: Icon(
                          Icons.camera_alt_rounded,
                          color: colors.isExecutiveGold
                              ? const Color(0xFF080C14)
                              : Colors.white,
                          size: 28,
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Modo multipágina',
                    onPressed: () => setState(() => _selectedMode = 3),
                    icon: Icon(
                      Icons.layers_outlined,
                      color: _selectedMode == 3 ? frameAccent : Colors.white,
                      size: 28,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ViewfinderBeamPainter extends CustomPainter {
  const _ViewfinderBeamPainter({
    required this.progress,
    required this.accentColor,
  });

  final double progress;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * (0.12 + progress * 0.76);
    final band = Rect.fromLTWH(0, y - 28, size.width, 56);
    final gradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        accentColor.withAlpha(0),
        accentColor.withAlpha(42),
        accentColor.withAlpha(0),
      ],
    );
    canvas.drawRect(band, Paint()..shader = gradient.createShader(band));
    canvas.drawLine(
      Offset(12, y),
      Offset(size.width - 12, y),
      Paint()
        ..color = accentColor.withAlpha(140)
        ..strokeWidth = 1.5,
    );
  }

  @override
  bool shouldRepaint(covariant _ViewfinderBeamPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.accentColor != accentColor;
  }
}
