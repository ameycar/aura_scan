import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../billing/aura_plus_paywall.dart';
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

  return showAuraPlusPaywall(
    context,
    reason:
        'Usaste tus ${AppPreferences.dailyFreeAiLimit} consultas gratuitas de IA hoy para $featureName. '
        'Tus herramientas locales siguen 100 % ilimitadas.',
  );
}
