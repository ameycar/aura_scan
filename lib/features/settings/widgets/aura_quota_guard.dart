import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../providers/preferences_provider.dart';

Future<bool> checkAndConsumeCloudAiQuota(
  BuildContext context,
  WidgetRef ref, {
  required String featureName,
}) async {
  final prefs = ref.read(preferencesProvider);
  if (prefs.isAuraPlusUnlocked) return true;

  if (prefs.canUseCloudAi) {
    return ref.read(preferencesProvider.notifier).consumeCloudAiQuota();
  }

  final colors = context.auraColors;
  final textTheme = Theme.of(context).textTheme;

  final unlock = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: colors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (modalCtx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.workspace_premium_rounded,
                  color: AppColors.goldAccent,
                  size: 26,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Límite diario de IA alcanzado',
                    style: textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Usaste tus ${AppPreferences.dailyFreeAiLimit} consultas gratuitas de IA en la nube hoy para $featureName.\n\n'
              'Tus herramientas locales (Escáner, OCR, Inventario, QR, Firma PDF y AURA AI local) siguen 100 % ilimitadas y sin conexión.',
              style: textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.goldAccent,
                  foregroundColor: const Color(0xFF080C14),
                  minimumSize: const Size.fromHeight(46),
                ),
                onPressed: () => Navigator.pop(modalCtx, true),
                child: const Text('Activar AURA PLUS (IA Ilimitada)'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(modalCtx, false),
                child: const Text('Esperar a mañana'),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  if (unlock == true && context.mounted) {
    await ref.read(preferencesProvider.notifier).setAuraPlusUnlocked(true);
    return true;
  }
  return false;
}
