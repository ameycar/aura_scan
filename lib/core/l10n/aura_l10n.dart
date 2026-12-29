import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../features/settings/providers/preferences_provider.dart';

class AuraL10n {
  static const Map<String, Map<String, String>> _strings = {
    'es': {
      'language': 'Idioma',
      'select_language': 'Seleccionar idioma',
      'home': 'Inicio',
      'documents': 'Documentos',
      'finance': 'Finanzas',
      'scanner': 'Escáner',
      'vault': 'Bóveda',
      'converter': 'Conversor Pro',
      'inventory': 'Inventario',
      'settings': 'Ajustes',
      'aura_ai': 'AURA AI',
      'aura_plus': 'AURA PLUS',
      'save': 'Guardar',
      'cancel': 'Cancelar',
    },
    'en': {
      'language': 'Language',
      'select_language': 'Select language',
      'home': 'Home',
      'documents': 'Documents',
      'finance': 'Finance',
      'scanner': 'Scanner',
      'vault': 'Vault',
      'converter': 'Pro Converter',
      'inventory': 'Inventory',
      'settings': 'Settings',
      'aura_ai': 'AURA AI',
      'aura_plus': 'AURA PLUS',
      'save': 'Save',
      'cancel': 'Cancel',
    },
    'pt': {
      'language': 'Idioma',
      'select_language': 'Selecionar idioma',
      'home': 'Início',
      'documents': 'Documentos',
      'finance': 'Finanças',
      'scanner': 'Scanner',
      'vault': 'Cofre',
      'converter': 'Conversor Pro',
      'inventory': 'Inventário',
      'settings': 'Ajustes',
      'aura_ai': 'AURA AI',
      'aura_plus': 'AURA PLUS',
      'save': 'Salvar',
      'cancel': 'Cancelar',
    },
  };

  static String t(String langCode, String key) {
    final map = _strings[langCode] ?? _strings['es']!;
    return map[key] ?? _strings['es']![key] ?? key;
  }
}

Future<void> showAuraLanguageSelector(
  BuildContext context,
  WidgetRef ref,
) async {
  final current = ref.read(preferencesProvider).languageCode;
  final options = const [
    ('es', 'Español', '🇪🇸 / 🇵🇪'),
    ('en', 'English', '🇺🇸 / 🇬🇧'),
    ('pt', 'Português', '🇧🇷 / 🇵🇹'),
  ];

  await showModalBottomSheet<void>(
    context: context,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AuraL10n.t(current, 'select_language'),
              style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 12),
            for (final (code, label, flag) in options)
              ListTile(
                leading: Text(flag, style: const TextStyle(fontSize: 20)),
                title: Text(label),
                trailing: current == code
                    ? const Icon(Icons.check_circle_rounded, color: Colors.green)
                    : null,
                onTap: () async {
                  await ref
                      .read(preferencesProvider.notifier)
                      .setLanguage(code);
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
          ],
        ),
      ),
    ),
  );
}