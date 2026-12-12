import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentMode = ref.watch(themeControllerProvider);
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ajustes'),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        children: [
          Text(
            'APARIENCIA Y TEMAS',
            style: textTheme.labelMedium?.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          _ThemeOptionCard(
            title: 'Modern Light',
            subtitle: 'Claro, nítido y óptimo para leer recibos de día',
            previewBackground: AppColors.lightBackground,
            previewAccent: AppColors.primaryBlue,
            badgeText: 'Gratis',
            isSelected: currentMode == AuraThemeMode.modernLight,
            onTap: () => ref
                .read(themeControllerProvider.notifier)
                .setTheme(AuraThemeMode.modernLight),
          ),
          const SizedBox(height: 10),
          _ThemeOptionCard(
            title: 'Modern Dark',
            subtitle: 'Azul noche elegante con acentos tecnológicos',
            previewBackground: AppColors.darkBackground,
            previewAccent: AppColors.primaryBlue,
            badgeText: 'Gratis',
            isSelected: currentMode == AuraThemeMode.modernDark,
            onTap: () => ref
                .read(themeControllerProvider.notifier)
                .setTheme(AuraThemeMode.modernDark),
          ),
          const SizedBox(height: 10),
          _ThemeOptionCard(
            title: 'Executive Gold',
            subtitle: 'Obsidiana y oro champán minimalista',
            previewBackground: AppColors.goldBackground,
            previewAccent: AppColors.goldAccent,
            badgeText: 'AURA PLUS',
            isGoldBadge: true,
            isSelected: currentMode == AuraThemeMode.executiveGold,
            onTap: () => ref
                .read(themeControllerProvider.notifier)
                .setTheme(AuraThemeMode.executiveGold),
          ),
          const SizedBox(height: 24),
          Text(
            'PRIVACIDAD Y PREFERENCIAS',
            style: textTheme.labelMedium?.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.lock_outline_rounded, color: colors.accent),
                  title: const Text('Bóveda biométrica'),
                  subtitle: const Text('Huella o Face ID (Sprint 3)'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {},
                ),
                const Divider(),
                ListTile(
                  leading: Icon(Icons.public_rounded, color: colors.accent),
                  title: const Text('Idioma y moneda'),
                  subtitle: const Text('Español • PEN (S/)'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () {},
                ),
                const Divider(),
                ListTile(
                  leading: Icon(Icons.cloud_off_rounded, color: colors.success),
                  title: const Text('Modo 100 % Local'),
                  subtitle: const Text('Tus documentos no salen del dispositivo'),
                  onTap: () {},
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeOptionCard extends StatelessWidget {
  const _ThemeOptionCard({
    required this.title,
    required this.subtitle,
    required this.previewBackground,
    required this.previewAccent,
    required this.badgeText,
    required this.isSelected,
    required this.onTap,
    this.isGoldBadge = false,
  });

  final String title;
  final String subtitle;
  final Color previewBackground;
  final Color previewAccent;
  final String badgeText;
  final bool isSelected;
  final bool isGoldBadge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? colors.accent : colors.border,
              width: isSelected ? 1.6 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: previewBackground,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.border),
                ),
                child: Center(
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: previewAccent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          title,
                          style: textTheme.titleMedium?.copyWith(fontSize: 15),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isGoldBadge
                                ? AppColors.goldAccent.withAlpha(36)
                                : colors.border.withAlpha(140),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badgeText,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: isGoldBadge
                                  ? AppColors.goldAccent
                                  : colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
              Icon(
                isSelected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: isSelected ? colors.accent : colors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
