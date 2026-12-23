import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/theme/app_theme.dart';
import '../count/providers/count_history_provider.dart';
import '../documents/models/aura_document.dart';
import '../documents/providers/documents_provider.dart';
import '../finance/providers/finance_provider.dart';
import '../inventory/providers/inventory_provider.dart';
import '../radar/models/radar_alert.dart';
import '../radar/providers/radar_provider.dart';
import '../scanner/scan_review_screen.dart';
import '../scanner/services/scanner_engine.dart';
import '../settings/providers/preferences_provider.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _quickImport() async {
    try {
      final pages = await ScannerEngine.importFromGallery();
      if (!mounted || pages.isEmpty) return;
      context.push(
        '/scanner/review',
        extra: ScanReviewArgs(initialPages: pages),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo importar: $e')),
      );
    }
  }

  Future<void> _openBusinessHub() async {
    final prefs = ref.read(preferencesProvider);
    if (!prefs.businessModeEnabled) {
      await ref
          .read(preferencesProvider.notifier)
          .setBusinessModeEnabled(true);
    }
    if (!mounted) return;
    context.push('/business');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final prefs = ref.watch(preferencesProvider);
    final documents = ref.watch(documentsProvider);
    final transactions = ref.watch(financeProvider);
    final radarAlerts = ref.watch(radarProvider);
    final inventoryItems = ref.watch(inventoryProvider);
    final countHistory = ref.watch(countHistoryProvider);
    final monthFinance =
        computeFinanceSummary(transactions, FinancePeriod.month);
    final recentDocs = documents.take(4).toList();
    final totalStorage = formatTotalStorage(documents);

    final activeAlerts = radarAlerts.where((a) => !a.isCompleted).toList();
    final urgentAlerts =
        activeAlerts.where((a) => a.urgency == RadarUrgency.urgent).length;
    final upcomingAlerts =
        activeAlerts.where((a) => a.urgency == RadarUrgency.upcoming).length;
    final nextAlert = activeAlerts.isNotEmpty ? activeAlerts.first : null;
    final lowStockCount = inventoryItems.where((i) => i.isLowStock).length;

    final statusLabel = prefs.onlineAiEnabled
        ? 'Híbrido'
        : (prefs.cloudSyncEnabled ? 'Respaldo' : 'Local');
    final statusIcon = prefs.onlineAiEnabled
        ? Icons.cloud_sync_outlined
        : (prefs.cloudSyncEnabled
            ? Icons.cloud_done_outlined
            : Icons.shield_outlined);

    final heroGradient = colors.isExecutiveGold
        ? const LinearGradient(
            colors: [Color(0xFFC9A24D), Color(0xFFE0BC6A)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          )
        : const LinearGradient(
            colors: [Color(0xFF1D4ED8), Color(0xFF2563EB), Color(0xFF0EA5E9)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          );

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          children: [
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/images/app_icon.png',
                    width: 36,
                    height: 36,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: colors.accent.withAlpha(28),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: colors.accent.withAlpha(90),
                        ),
                      ),
                      child: Icon(
                        Icons.crop_free_rounded,
                        size: 20,
                        color: colors.accent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                RichText(
                  text: TextSpan(
                    style: textTheme.titleMedium?.copyWith(
                      fontSize: 18,
                      letterSpacing: 0.4,
                    ),
                    children: [
                      TextSpan(
                        text: 'AURA ',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      TextSpan(
                        text: 'SCAN',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: colors.accent,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: () => context.push('/assistant'),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: colors.accent.withAlpha(26),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: colors.accent.withAlpha(95)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 14,
                          color: colors.accent,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'AURA AI',
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  onTap: () => context.go('/settings'),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          statusIcon,
                          size: 14,
                          color: prefs.onlineAiEnabled
                              ? colors.accent
                              : colors.success,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          statusLabel,
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            Text(
              'Tu asistente documental',
              style: textTheme.headlineMedium?.copyWith(fontSize: 24),
            ),
            const SizedBox(height: 4),
            Text(
              'Escanea, organiza y convierte tus documentos. Funciones esenciales disponibles sin conexión.',
              style: textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),

            TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: (value) {
                ref
                    .read(documentsSearchQueryProvider.notifier)
                    .setQuery(value.trim());
                context.go('/documents');
              },
              decoration: InputDecoration(
                hintText: 'Buscar por nombre, tipo o texto...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Ir a búsqueda',
                  onPressed: () {
                    ref
                        .read(documentsSearchQueryProvider.notifier)
                        .setQuery(_searchController.text.trim());
                    context.go('/documents');
                  },
                  icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                ),
              ),
            ),
            const SizedBox(height: 16),

            Row(
              children: [
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: heroGradient,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: colors.accent.withAlpha(64),
                          blurRadius: 14,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        onTap: () => context.push('/scanner'),
                        borderRadius: BorderRadius.circular(14),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 16,
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: colors.onAccent.withAlpha(42),
                                  borderRadius: BorderRadius.circular(11),
                                ),
                                child: Icon(
                                  Icons.document_scanner_rounded,
                                  color: colors.onAccent,
                                  size: 22,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Escanear documento',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.titleMedium?.copyWith(
                                        fontSize: 15,
                                        color: colors.onAccent,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Factura, recibo o DNI',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.bodyMedium?.copyWith(
                                        fontSize: 12,
                                        color: colors.onAccent.withAlpha(230),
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
                const SizedBox(width: 10),
                Material(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    onTap: _quickImport,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 78,
                      height: 76,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: colors.accent.withAlpha(90),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.upload_file_outlined,
                            color: colors.accent,
                            size: 23,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Importar',
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Material(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: () => context.push('/qr'),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.accent.withAlpha(85)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: colors.accent.withAlpha(24),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.qr_code_scanner_rounded,
                          size: 17,
                          color: colors.accent,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Lector de código QR y Barras',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(fontSize: 13),
                            ),
                            Text(
                              'Abre links o exporta datos a PDF, Word y Excel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelMedium?.copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        margin: const EdgeInsets.only(right: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colors.accent.withAlpha(22),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'QR',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: colors.accent,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 19,
                        color: colors.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),

            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.55,
              children: [
                _QuickModuleCard(
                  icon: Icons.badge_outlined,
                  title: 'Modo DNI',
                  subtitle: 'Doble cara en 1 hoja',
                  onTap: () => context.push('/scanner?mode=2'),
                ),
                _QuickModuleCard(
                  icon: Icons.transform_rounded,
                  title: 'Conversor Pro',
                  subtitle: 'Word, Excel, PPTX, PDF',
                  badge: 'IA',
                  badgeColor: colors.accent,
                  onTap: () => context.push('/converter'),
                ),
                _QuickModuleCard(
                  icon: Icons.receipt_long_outlined,
                  title: 'Finanzas',
                  subtitle: 'Gastos e informes',
                  onTap: () => context.go('/finance'),
                ),
                _QuickModuleCard(
                  icon: Icons.folder_copy_outlined,
                  title: 'Bóveda',
                  subtitle: 'Carpetas y OCR',
                  onTap: () => context.go('/documents'),
                ),
                _QuickModuleCard(
                  icon: Icons.inventory_2_outlined,
                  title: 'Inventario',
                  subtitle: lowStockCount > 0
                      ? '${inventoryItems.length} ítems • $lowStockCount bajo'
                      : '${inventoryItems.length} ítems en almacén',
                  badge: lowStockCount > 0 ? '$lowStockCount bajo' : null,
                  badgeColor: colors.danger,
                  onTap: () => context.push('/inventory'),
                ),
                _QuickModuleCard(
                  icon: Icons.format_list_numbered_rtl_rounded,
                  title: 'AURA COUNT',
                  subtitle: countHistory.isNotEmpty
                      ? '${countHistory.length} conteos guardados'
                      : 'Conteo visual con IA',
                  badge: prefs.hasGeminiApiKey ? 'IA' : null,
                  badgeColor: colors.success,
                  onTap: () => context.push('/count'),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Tarjeta de AURA RADAR (vencimientos y alertas locales)
            Material(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: () => context.push('/radar'),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: urgentAlerts > 0
                          ? colors.danger.withAlpha(140)
                          : colors.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: (urgentAlerts > 0
                                  ? colors.danger
                                  : colors.accent)
                              .withAlpha(26),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.radar_rounded,
                          color: urgentAlerts > 0
                              ? colors.danger
                              : colors.accent,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'AURA RADAR • Vencimientos',
                              style: textTheme.titleMedium?.copyWith(
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              nextAlert != null
                                  ? '${nextAlert.title} (${nextAlert.statusLabel})'
                                  : 'Alertas locales de recibos, DNI y contratos',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelMedium,
                            ),
                          ],
                        ),
                      ),
                      if (urgentAlerts > 0 || upcomingAlerts > 0)
                        Container(
                          margin: const EdgeInsets.only(right: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: (urgentAlerts > 0
                                    ? colors.danger
                                    : colors.warning)
                                .withAlpha(28),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${urgentAlerts + upcomingAlerts}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: urgentAlerts > 0
                                  ? colors.danger
                                  : colors.warning,
                            ),
                          ),
                        ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: colors.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),

            // Hub único AURA BUSINESS (Extract, Compare, Proveedores e Informes)
            Material(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: _openBusinessHub,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: prefs.businessModeEnabled
                          ? colors.accent.withAlpha(140)
                          : colors.border,
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: colors.accent.withAlpha(26),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.business_center_outlined,
                          color: colors.accent,
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              prefs.businessModeEnabled &&
                                      prefs.businessName.isNotEmpty
                                  ? 'AURA BUSINESS • ${prefs.businessName}'
                                  : 'AURA BUSINESS • Hub Pro',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.titleMedium?.copyWith(
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Excel contable, comparador, proveedores e informes PDF',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelMedium,
                            ),
                          ],
                        ),
                      ),
                      Container(
                        margin: const EdgeInsets.only(right: 4),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: colors.accent.withAlpha(24),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          prefs.businessModeEnabled ? 'PRO' : 'ABRIR',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: colors.accent,
                          ),
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: colors.textSecondary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),

            Material(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                onTap: () => context.go('/finance'),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _MiniMetric(
                              label: 'Gastos mes',
                              value: prefs.formatAmount(
                                monthFinance.totalExpenses,
                              ),
                              valueColor: colors.textPrimary,
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 28,
                            color: colors.border,
                          ),
                          Expanded(
                            child: _MiniMetric(
                              label: 'Ingresos',
                              value: prefs.formatAmount(
                                monthFinance.totalIncome,
                              ),
                              valueColor: colors.success,
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 28,
                            color: colors.border,
                          ),
                          Expanded(
                            child: _MiniMetric(
                              label: 'Balance',
                              value: prefs.formatAmount(monthFinance.balance),
                              valueColor: monthFinance.balance >= 0
                                  ? colors.accent
                                  : colors.danger,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Divider(),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Icon(
                            Icons.storage_rounded,
                            size: 16,
                            color: colors.accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Almacenamiento local: $totalStorage utilizados • ${documents.length} ${documents.length == 1 ? 'documento' : 'documentos'}',
                              style: textTheme.labelMedium,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),

            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Documentos recientes', style: textTheme.titleMedium),
                TextButton(
                  onPressed: () => context.go('/documents'),
                  child: const Text('Ver todos'),
                ),
              ],
            ),
            const SizedBox(height: 6),

            if (recentDocs.isEmpty)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.inventory_2_outlined,
                      size: 36,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Aún no tienes documentos',
                      style: textTheme.titleMedium?.copyWith(fontSize: 15),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Tus escaneos se guardarán de forma privada únicamente en este dispositivo.',
                      textAlign: TextAlign.center,
                      style: textTheme.labelMedium?.copyWith(fontSize: 13),
                    ),
                  ],
                ),
              )
            else
              Column(
                children: recentDocs
                    .map(
                      (doc) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _RecentDocumentTile(
                          document: doc,
                          onTap: () =>
                              context.push('/documents/view', extra: doc),
                        ),
                      ),
                    )
                    .toList(),
              ),
          ],
        ),
      ),
    );
  }
}

class _QuickModuleCard extends StatelessWidget {
  const _QuickModuleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge,
    this.badgeColor,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? badge;
  final Color? badgeColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final pillColor = badgeColor ?? colors.accent;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.accent.withAlpha(24),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(icon, size: 19, color: colors.accent),
                  ),
                  if (badge != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: pillColor.withAlpha(26),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        badge!,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: pillColor,
                        ),
                      ),
                    ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(label, style: textTheme.labelMedium),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.robotoMono(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

class _RecentDocumentTile extends StatelessWidget {
  const _RecentDocumentTile({
    required this.document,
    required this.onTap,
  });

  final AuraDocument document;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final hasOcr = document.ocrText.trim().isNotEmpty;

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
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.accent.withAlpha(24),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: Text(
                    document.format,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: colors.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            document.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleMedium?.copyWith(fontSize: 14),
                          ),
                        ),
                        if (hasOcr)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.accent.withAlpha(22),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              'OCR',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                                color: colors.accent,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${document.category} • ${document.pageCount} pág • ${document.formattedSize}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
