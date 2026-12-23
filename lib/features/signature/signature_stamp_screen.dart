import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import '../../core/theme/app_theme.dart';
import 'providers/signature_provider.dart';
import 'signature_studio_screen.dart';

class _StampCompositeReq {
  const _StampCompositeReq({
    required this.pageBytes,
    required this.overlayBytes,
    required this.relX,
    required this.relY,
    required this.relWidth,
    required this.opacity,
  });

  final Uint8List pageBytes;
  final Uint8List overlayBytes;
  final double relX;
  final double relY;
  final double relWidth;
  final double opacity;
}

Uint8List _compositeStampIsolate(_StampCompositeReq req) {
  final baseDecoded = img.decodeImage(req.pageBytes);
  final overDecoded = img.decodeImage(req.overlayBytes);
  if (baseDecoded == null || overDecoded == null) return req.pageBytes;

  final base = img.bakeOrientation(baseDecoded);
  final targetW =
      (base.width * req.relWidth).round().clamp(20, base.width).toInt();
  final overlay = img.copyResize(overDecoded, width: targetW);

  final dstX = (base.width * req.relX)
      .round()
      .clamp(0, math.max(0, base.width - overlay.width))
      .toInt();
  final dstY = (base.height * req.relY)
      .round()
      .clamp(0, math.max(0, base.height - overlay.height))
      .toInt();

  for (var y = 0; y < overlay.height; y++) {
    final by = dstY + y;
    if (by < 0 || by >= base.height) continue;
    for (var x = 0; x < overlay.width; x++) {
      final bx = dstX + x;
      if (bx < 0 || bx >= base.width) continue;
      final sp = overlay.getPixel(x, y);
      final sa = (sp.a.toDouble() / 255.0) * req.opacity;
      if (sa <= 0.01) continue;
      final dp = base.getPixel(bx, by);
      final inv = 1.0 - sa;
      final r = (sp.r * sa + dp.r * inv).round().clamp(0, 255).toInt();
      final g = (sp.g * sa + dp.g * inv).round().clamp(0, 255).toInt();
      final b = (sp.b * sa + dp.b * inv).round().clamp(0, 255).toInt();
      base.setPixelRgb(bx, by, r, g, b);
    }
  }

  return Uint8List.fromList(img.encodeJpg(base, quality: 92));
}

class SignatureStampScreen extends ConsumerStatefulWidget {
  const SignatureStampScreen({super.key, required this.pageBytes});

  final Uint8List pageBytes;

  @override
  ConsumerState<SignatureStampScreen> createState() =>
      _SignatureStampScreenState();
}

class _SignatureStampScreenState extends ConsumerState<SignatureStampScreen> {
  double _pageAspect = 0.707;
  bool _useStamp = false;
  double _relX = 0.56;
  double _relY = 0.76;
  double _relWidth = 0.30;
  double _opacity = 0.95;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _resolvePageSize();
  }

  Future<void> _resolvePageSize() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.pageBytes);
      final frame = await codec.getNextFrame();
      final w = frame.image.width.toDouble();
      final h = frame.image.height.toDouble();
      if (mounted && h > 0) {
        setState(() => _pageAspect = w / h);
      }
    } catch (_) {}
  }

  Future<void> _applyAndReturn(Uint8List overlayBytes) async {
    if (_applying) return;
    setState(() => _applying = true);
    try {
      final stamped = await compute(
        _compositeStampIsolate,
        _StampCompositeReq(
          pageBytes: widget.pageBytes,
          overlayBytes: overlayBytes,
          relX: _relX,
          relY: _relY,
          relWidth: _relWidth,
          opacity: _opacity,
        ),
      );
      if (!mounted) return;
      Navigator.pop(context, stamped);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo estampar la firma: $e')),
      );
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final assets = ref.watch(signatureProvider);
    final activeBytes = _useStamp
        ? (assets.stampBytes ?? assets.signatureBytes)
        : (assets.signatureBytes ?? assets.stampBytes);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Firmar / Sellar hoja'),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const SignatureStudioScreen(),
                ),
              );
            },
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: const Text('Crear / Editar'),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: AspectRatio(
                  aspectRatio: _pageAspect,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final pw = constraints.maxWidth;
                      final ph = constraints.maxHeight;
                      final overlayW = pw * _relWidth;

                      return Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: colors.border),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withAlpha(60),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.memory(widget.pageBytes, fit: BoxFit.fill),
                            if (activeBytes != null)
                              Positioned(
                                left: (pw * _relX)
                                    .clamp(0.0, math.max(0.0, pw - overlayW)),
                                top: (ph * _relY)
                                    .clamp(0.0, math.max(0.0, ph - 40)),
                                child: GestureDetector(
                                  onPanUpdate: (details) {
                                    setState(() {
                                      _relX = (_relX + details.delta.dx / pw)
                                          .clamp(0.0, 1.0 - _relWidth)
                                          .toDouble();
                                      _relY = (_relY + details.delta.dy / ph)
                                          .clamp(0.0, 0.92)
                                          .toDouble();
                                    });
                                  },
                                  child: Container(
                                    width: overlayW,
                                    padding: const EdgeInsets.all(4),
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: colors.accent,
                                        width: 1.5,
                                      ),
                                      color: colors.accent.withAlpha(18),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Opacity(
                                      opacity: _opacity,
                                      child: Image.memory(
                                        activeBytes,
                                        fit: BoxFit.contain,
                                      ),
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
            ),
          ),

          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: SafeArea(
              top: false,
              child: activeBytes == null
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Aún no has guardado una firma o sello transparente.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => const SignatureStudioScreen(),
                                ),
                              );
                            },
                            icon: const Icon(Icons.draw_rounded),
                            label: const Text('Crear mi Firma o Sello ahora'),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            ChoiceChip(
                              label: const Text('Firma'),
                              selected: !_useStamp,
                              onSelected: assets.hasSignature
                                  ? (_) => setState(() => _useStamp = false)
                                  : null,
                            ),
                            const SizedBox(width: 8),
                            ChoiceChip(
                              label: const Text('Sello'),
                              selected: _useStamp,
                              onSelected: assets.hasStamp
                                  ? (_) => setState(() => _useStamp = true)
                                  : null,
                            ),
                            const Spacer(),
                            const Text(
                              'Arrastra sobre la hoja',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            const Text('Tamaño', style: TextStyle(fontSize: 12)),
                            Expanded(
                              child: Slider(
                                value: _relWidth,
                                min: 0.14,
                                max: 0.65,
                                onChanged: (v) => setState(() {
                                  _relWidth = v;
                                  _relX = _relX
                                      .clamp(0.0, math.max(0.0, 1.0 - _relWidth))
                                      .toDouble();
                                }),
                              ),
                            ),
                            const Text('Tinta', style: TextStyle(fontSize: 12)),
                            SizedBox(
                              width: 90,
                              child: Slider(
                                value: _opacity,
                                min: 0.55,
                                max: 1.0,
                                onChanged: (v) => setState(() => _opacity = v),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size.fromHeight(44),
                            ),
                            onPressed: _applying
                                ? null
                                : () => _applyAndReturn(activeBytes),
                            icon: _applying
                                ? SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: colors.onAccent,
                                    ),
                                  )
                                : const Icon(Icons.check_rounded),
                            label: Text(
                              _applying
                                  ? 'Aplicando sobre hoja...'
                                  : 'Estampar y continuar',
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
