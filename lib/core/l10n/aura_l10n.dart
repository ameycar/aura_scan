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
      'import_error': 'No se pudo importar',
      'status_hybrid': 'Híbrido',
      'status_backup': 'Respaldo',
      'status_local': 'Local',
      'home_title': 'Tu asistente documental',
      'home_subtitle':
          'Escanea, organiza y convierte tus documentos. Funciones esenciales disponibles sin conexión.',
      'search_hint': 'Buscar por nombre, tipo o texto...',
      'go_search': 'Ir a búsqueda',
      'scan_doc': 'Escanear documento',
      'scan_doc_sub': 'Factura, recibo o DNI',
      'import': 'Importar',
      'qr_title': 'Lector de código QR y Barras',
      'qr_sub': 'Abre links o exporta datos a PDF, Word y Excel',
      'id_mode': 'Modo DNI',
      'id_mode_sub': 'Doble cara en 1 hoja',
      'ai_badge': 'IA',
      'finance_sub': 'Gastos e informes',
      'vault_sub': 'Carpetas y OCR',
      'items': 'ítems',
      'low': 'bajo',
      'items_in_stock': 'ítems en almacén',
      'saved_counts': 'conteos guardados',
      'visual_count_ai': 'Conteo visual con IA',
      'radar_title': 'AURA RADAR • Vencimientos',
      'radar_sub': 'Alertas locales de recibos, DNI y contratos',
      'business_hub': 'AURA BUSINESS • Hub Pro',
      'business_sub': 'Excel contable, comparador, proveedores e informes PDF',
      'open': 'ABRIR',
      'month_expenses': 'Gastos mes',
      'income': 'Ingresos',
      'balance': 'Balance',
      'local_storage': 'Almacenamiento local',
      'used': 'utilizados',
      'doc_singular': 'documento',
      'doc_plural': 'documentos',
      'recent_docs': 'Documentos recientes',
      'see_all': 'Ver todos',
      'no_docs_title': 'Aún no tienes documentos',
      'no_docs_sub':
          'Tus escaneos se guardarán de forma privada únicamente en este dispositivo.',
      'page_short': 'pág',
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
      'import_error': 'Could not import',
      'status_hybrid': 'Hybrid',
      'status_backup': 'Backup',
      'status_local': 'Local',
      'home_title': 'Your document assistant',
      'home_subtitle':
          'Scan, organize, and convert your documents. Essential tools available offline.',
      'search_hint': 'Search by name, type, or text...',
      'go_search': 'Go to search',
      'scan_doc': 'Scan document',
      'scan_doc_sub': 'Invoice, receipt, or ID',
      'import': 'Import',
      'qr_title': 'QR & Barcode Reader',
      'qr_sub': 'Open links or export data to PDF, Word, and Excel',
      'id_mode': 'ID Mode',
      'id_mode_sub': 'Both sides on 1 page',
      'ai_badge': 'AI',
      'finance_sub': 'Expenses & reports',
      'vault_sub': 'Folders & OCR',
      'items': 'items',
      'low': 'low',
      'items_in_stock': 'items in stock',
      'saved_counts': 'saved counts',
      'visual_count_ai': 'Visual AI counting',
      'radar_title': 'AURA RADAR • Due dates',
      'radar_sub': 'Local alerts for bills, IDs, and contracts',
      'business_hub': 'AURA BUSINESS • Pro Hub',
      'business_sub': 'Accounting Excel, comparator, suppliers & PDF reports',
      'open': 'OPEN',
      'month_expenses': 'Monthly exp.',
      'income': 'Income',
      'balance': 'Balance',
      'local_storage': 'Local storage',
      'used': 'used',
      'doc_singular': 'document',
      'doc_plural': 'documents',
      'recent_docs': 'Recent documents',
      'see_all': 'See all',
      'no_docs_title': 'No documents yet',
      'no_docs_sub':
          'Your scans are stored privately on this device only.',
      'page_short': 'pg',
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
      'import_error': 'Não foi possível importar',
      'status_hybrid': 'Híbrido',
      'status_backup': 'Backup',
      'status_local': 'Local',
      'home_title': 'Seu assistente documental',
      'home_subtitle':
          'Digitalize, organize e converta seus documentos. Funções essenciais disponíveis offline.',
      'search_hint': 'Buscar por nome, tipo ou texto...',
      'go_search': 'Ir para busca',
      'scan_doc': 'Digitalizar documento',
      'scan_doc_sub': 'Fatura, recibo ou RG',
      'import': 'Importar',
      'qr_title': 'Leitor de QR e Código de Barras',
      'qr_sub': 'Abra links ou exporte dados para PDF, Word e Excel',
      'id_mode': 'Modo RG/DNI',
      'id_mode_sub': 'Frente e verso em 1 folha',
      'ai_badge': 'IA',
      'finance_sub': 'Gastos e relatórios',
      'vault_sub': 'Pastas e OCR',
      'items': 'itens',
      'low': 'baixo',
      'items_in_stock': 'itens em estoque',
      'saved_counts': 'contagens salvas',
      'visual_count_ai': 'Contagem visual com IA',
      'radar_title': 'AURA RADAR • Vencimentos',
      'radar_sub': 'Alertas locais de contas, documentos e contratos',
      'business_hub': 'AURA BUSINESS • Hub Pro',
      'business_sub': 'Excel contábil, comparador, fornecedores e relatórios PDF',
      'open': 'ABRIR',
      'month_expenses': 'Gastos mês',
      'income': 'Receitas',
      'balance': 'Saldo',
      'local_storage': 'Armazenamento local',
      'used': 'usados',
      'doc_singular': 'documento',
      'doc_plural': 'documentos',
      'recent_docs': 'Documentos recentes',
      'see_all': 'Ver todos',
      'no_docs_title': 'Ainda não há documentos',
      'no_docs_sub':
          'Suas digitalizações são salvas de forma privada apenas neste dispositivo.',
      'page_short': 'pág',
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