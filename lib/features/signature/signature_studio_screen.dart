import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import '../../core/theme/app_theme.dart';
import 'providers/signature_provider.dart';

class _Stroke {
  _Stroke({required this.color, required this.width, required this.points});

  final Color color;
  final double width;
  final List<Offset> points;
}

class _SignatureCanvasPainter extends CustomPainter {
  _SignatureCanvasPainter(this.strokes);

  final List<_Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      if (s.points.isEmpty) continue;
      final paint = Paint()
        ..color = s.color
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      if (s.points.length == 1) {
        canvas.drawCircle(s.points.first, s.width / 2, paint..style = PaintingStyle.fill);
        continue;
      }

      final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
      for (var i = 1; i < s.points.length; i++) {
        path.lineTo(s.points[i].dx, s.points[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignatureCanvasPainter oldDelegate) => true;
}

class SignatureStudioScreen extends ConsumerStatefulWidget {
  const SignatureStudioScreen({super.key});

  @override
  ConsumerState<SignatureStudioScreen> createState() =>
      _SignatureStudioScreenState();
}

class _SignatureStudioScreenState extends ConsumerState<SignatureStudioScreen> {
  final ImagePicker _picker = ImagePicker();
  final List<_Stroke> _strokes = [];
  Color _inkColor = const Color(0xFF0F172A);
  double _strokeWidth = 3.4;
  bool _busy = false;
  Size _canvasSize = const Size(320, 190);

  Future<Uint8List?> _renderDrawingToPng() async {
    if (_strokes.isEmpty) return null;

    var minX = double.infinity;
    var minY = double.infinity;
    var maxX = double.negativeInfinity;
    var maxY = double.negativeInfinity;

    for (final s in _strokes) {
      for (final p in s.points) {
        if (p.dx < minX) minX = p.dx;
        if (p.dy < minY) minY = p.dy;
        if (p.dx > maxX) maxX = p.dx;
        if (p.dy > maxY) maxY = p.dy;
      }
    }

    if (!minX.isFinite || !minY.isFinite) return null;
    const pad = 16.0;
    final cropLeft = math.max(0.0, minX - pad);
    final cropTop = math.max(0.0, minY - pad);
    final cropRight = math.min(_canvasSize.width, maxX + pad);
    final cropBottom = math.min(_canvasSize.height, maxY + pad);
    final w = math.max(24.0, cropRight - cropLeft);
    final h = math.max(24.0, cropBottom - cropTop);
    const scale = 2.5;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(scale, scale);
    canvas.translate(-cropLeft, -cropTop);
    _SignatureCanvasPainter(_strokes).paint(canvas, _canvasSize);

    final picture = recorder.endRecording();
    final image = await picture.toImage((w * scale).ceil(), (h * scale).ceil());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData?.buffer.asUint8List();
  }

  Future<void> _saveDrawing({required bool asStamp}) async {
    if (_strokes.isEmpty || _busy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dibuja tu firma en el recuadro primero.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final png = await _renderDrawingToPng();
      if (png == null || png.isEmpty) return;
      if (asStamp) {
        await ref.read(signatureProvider.notifier).saveStampBytes(png);
      } else {
        await ref.read(signatureProvider.notifier).saveSignatureBytes(png);
      }
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            asStamp
                ? 'Sello guardado con fondo transparente.'
                : 'Firma guardada con fondo transparente.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importFromPhoto({
    required ImageSource source,
    required bool asStamp,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await _picker.pickImage(
        source: source,
        imageQuality: 90,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (picked == null) return;
      final raw = await picked.readAsBytes();
      final cleanPng = await cleanInkPhotoToTransparentPng(raw);
      if (asStamp) {
        await ref.read(signatureProvider.notifier).saveStampBytes(cleanPng);
      } else {
        await ref.read(signatureProvider.notifier).saveSignatureBytes(cleanPng);
      }
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            asStamp
                ? 'Sello importado y fondo del papel eliminado.'
                : 'Firma importada y fondo del papel eliminado.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo importar imagen: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final assets = ref.watch(signatureProvider);
    final sigBytes = assets.signatureBytes;
    final stampBytes = assets.stampBytes;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mi Firma y Sello'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          Text(
            'Activos guardados (fondo transparente)',
            style: textTheme.titleMedium?.copyWith(fontSize: 15),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _SavedAssetBox(
                  title: 'Firma',
                  bytes: sigBytes,
                  onClear: sigBytes != null
                      ? () => ref.read(signatureProvider.notifier).clearSignature()
                      : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SavedAssetBox(
                  title: 'Sello',
                  bytes: stampBytes,
                  onClear: stampBytes != null
                      ? () => ref.read(signatureProvider.notifier).clearStamp()
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          Text(
            'Dibujar firma en pantalla',
            style: textTheme.titleMedium?.copyWith(fontSize: 15),
          ),
          const SizedBox(height: 8),
          Container(
            height: 200,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.accent.withAlpha(140), width: 1.4),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  _canvasSize = Size(constraints.maxWidth, constraints.maxHeight);
                  return GestureDetector(
                    onPanStart: (details) {
                      setState(() {
                        _strokes.add(
                          _Stroke(
                            color: _inkColor,
                            width: _strokeWidth,
                            points: [details.localPosition],
                          ),
                        );
                      });
                    },
                    onPanUpdate: (details) {
                      if (_strokes.isEmpty) return;
                      final p = details.localPosition;
                      if (p.dx >= 0 &&
                          p.dy >= 0 &&
                          p.dx <= _canvasSize.width &&
                          p.dy <= _canvasSize.height) {
                        setState(() => _strokes.last.points.add(p));
                      }
                    },
                    child: Stack(
                      children: [
                        if (_strokes.isEmpty)
                          const Center(
                            child: Text(
                              'Traza tu firma aquí con el dedo',
                              style: TextStyle(
                                color: Color(0xFF94A3B8),
                                fontSize: 13,
                              ),
                            ),
                          ),
                        CustomPaint(
                          size: Size.infinite,
                          painter: _SignatureCanvasPainter(_strokes),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 10),

          Row(
            children: [
              for (final item in const [
                (Color(0xFF0F172A), 'Negro'),
                (Color(0xFF1D4ED8), 'Azul'),
                (Color(0xFFDC2626), 'Rojo'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(item.$2),
                    selected: _inkColor == item.$1,
                    onSelected: (_) => setState(() => _inkColor = item.$1),
                  ),
                ),
              const Spacer(),
              IconButton(
                tooltip: 'Deshacer trazo',
                onPressed: _strokes.isEmpty
                    ? null
                    : () => setState(() => _strokes.removeLast()),
                icon: const Icon(Icons.undo_rounded),
              ),
              IconButton(
                tooltip: 'Limpiar lienzo',
                onPressed: _strokes.isEmpty
                    ? null
                    : () => setState(() => _strokes.clear()),
                icon: const Icon(Icons.cleaning_services_outlined),
              ),
            ],
          ),
          Row(
            children: [
              const Text('Grosor:', style: TextStyle(fontSize: 12)),
              Expanded(
                child: Slider(
                  value: _strokeWidth,
                  min: 1.8,
                  max: 7.0,
                  onChanged: (v) => setState(() => _strokeWidth = v),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _busy ? null : () => _saveDrawing(asStamp: false),
                  icon: const Icon(Icons.draw_rounded, size: 18),
                  label: const Text('Guardar como Firma'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy ? null : () => _saveDrawing(asStamp: true),
                  icon: const Icon(Icons.verified_outlined, size: 18),
                  label: const Text('Guardar como Sello'),
                ),
              ),
            ],
          ),

          const SizedBox(height: 22),
          Text(
            'Extraer desde foto (quita el fondo blanco)',
            style: textTheme.titleMedium?.copyWith(fontSize: 15),
          ),
          const SizedBox(height: 4),
          Text(
            'Toma foto a tu firma o sello en hoja blanca y AURA SCAN elimina el fondo automáticamente.',
            style: textTheme.labelMedium,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (!kIsWeb) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _importFromPhoto(
                              source: ImageSource.camera,
                              asStamp: false,
                            ),
                    icon: const Icon(Icons.camera_alt_outlined, size: 17),
                    label: const Text('Foto Firma'),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _importFromPhoto(
                            source: ImageSource.gallery,
                            asStamp: false,
                          ),
                  icon: const Icon(Icons.photo_library_outlined, size: 17),
                  label: const Text('Galería Firma'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (!kIsWeb) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _importFromPhoto(
                              source: ImageSource.camera,
                              asStamp: true,
                            ),
                    icon: const Icon(Icons.camera_alt_outlined, size: 17),
                    label: const Text('Foto Sello'),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _importFromPhoto(
                            source: ImageSource.gallery,
                            asStamp: true,
                          ),
                  icon: const Icon(Icons.approval_outlined, size: 17),
                  label: const Text('Galería Sello'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SavedAssetBox extends StatelessWidget {
  const _SavedAssetBox({
    required this.title,
    required this.bytes,
    this.onClear,
  });

  final String title;
  final Uint8List? bytes;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                title,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              if (onClear != null)
                InkWell(
                  onTap: onClear,
                  child: Icon(Icons.delete_outline_rounded, size: 17, color: colors.danger),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            height: 70,
            width: double.infinity,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: colors.border),
            ),
            child: bytes != null
                ? Image.memory(bytes!, fit: BoxFit.contain)
                : const Center(
                    child: Text(
                      'Sin guardar',
                      style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
