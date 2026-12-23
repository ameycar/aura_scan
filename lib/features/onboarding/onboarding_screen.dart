import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_theme.dart';
import '../settings/providers/preferences_provider.dart';

class _OnboardingSlide {
  const _OnboardingSlide({
    required this.icon,
    required this.badge,
    required this.title,
    required this.description,
    required this.highlights,
  });

  final IconData icon;
  final String badge;
  final String title;
  final String description;
  final List<String> highlights;
}

const List<_OnboardingSlide> _slides = [
  _OnboardingSlide(
    icon: Icons.document_scanner_rounded,
    badge: 'BÓVEDA PRIVADA',
    title: 'Escanea, organiza y firma sin imprimir',
    description:
        'Digitaliza facturas, contratos o DNI doble cara en segundos con búsqueda OCR 100 % local en tu dispositivo.',
    highlights: [
      'Modo DNI doble cara en una sola hoja',
      'Firma y sello con fondo transparente en PDF',
      'Bloqueo con PIN y huella digital',
    ],
  ),
  _OnboardingSlide(
    icon: Icons.inventory_2_outlined,
    badge: 'PRODUCTIVIDAD PRO',
    title: 'Conversor, QR e Inventario en una sola app',
    description:
        'Convierte fotos a Word, Excel o PowerPoint/Canva, lee códigos QR y controla tu almacén con Kardex y Finanzas.',
    highlights: [
      'Lector QR láser con exportación a PDF, Word y Excel',
      'Inventario Pro con Kardex, costos y Nota de Venta PDF',
      'AURA COUNT: conteo visual rápido con IA',
    ],
  ),
  _OnboardingSlide(
    icon: Icons.auto_awesome_rounded,
    badge: 'PRIVACIDAD PRIMERO',
    title: 'AURA AI conectado a tus datos reales',
    description:
        'Pregunta por voz o texto qué falta reponer, qué vence en AURA RADAR o cuánto vendiste hoy.',
    highlights: [
      'Tus archivos viven en tu teléfono, nunca vendemos datos',
      'Respaldo integral (.aurabackup) bajo tu control',
      'Plan gratis diario + AURA PLUS sin límites',
    ],
  ),
];

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _pageIndex = 0;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    await ref.read(preferencesProvider.notifier).markOnboardingCompleted();
    if (!mounted) return;
    context.go('/home');
  }

  void _next() {
    if (_pageIndex < _slides.length - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _finish();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final isLast = _pageIndex == _slides.length - 1;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 6),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: Image.asset(
                      'assets/images/app_icon.png',
                      width: 32,
                      height: 32,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Icon(
                        Icons.crop_free_rounded,
                        color: colors.accent,
                        size: 26,
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    'AURA SCAN',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _finish,
                    child: const Text('Saltar'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: PageView.builder(
                controller: _pageController,
                itemCount: _slides.length,
                onPageChanged: (idx) => setState(() => _pageIndex = idx),
                itemBuilder: (context, index) {
                  final slide = _slides[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            color: colors.accent.withAlpha(26),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: colors.accent.withAlpha(110),
                            ),
                          ),
                          child: Icon(
                            slide.icon,
                            size: 34,
                            color: colors.accent,
                          ),
                        ),
                        const SizedBox(height: 22),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accent.withAlpha(22),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            slide.badge,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: colors.accent,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          slide.title,
                          style: textTheme.headlineMedium?.copyWith(
                            fontSize: 24,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          slide.description,
                          style: textTheme.bodyMedium?.copyWith(
                            color: colors.textSecondary,
                            height: 1.45,
                          ),
                        ),
                        const SizedBox(height: 22),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: colors.border),
                          ),
                          child: Column(
                            children: slide.highlights.map((h) {
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 5),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.check_circle_rounded,
                                      size: 17,
                                      color: colors.success,
                                    ),
                                    const SizedBox(width: 9),
                                    Expanded(
                                      child: Text(
                                        h,
                                        style: textTheme.bodyMedium?.copyWith(
                                          fontSize: 13.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_slides.length, (i) {
                      final active = i == _pageIndex;
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        height: 7,
                        width: active ? 24 : 7,
                        decoration: BoxDecoration(
                          color: active ? colors.accent : colors.border,
                          borderRadius: BorderRadius.circular(10),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                      ),
                      onPressed: _next,
                      icon: Icon(
                        isLast
                            ? Icons.rocket_launch_rounded
                            : Icons.arrow_forward_rounded,
                      ),
                      label: Text(
                        isLast ? 'Comenzar con AURA SCAN' : 'Siguiente',
                      ),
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
