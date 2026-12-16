import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/providers/documents_provider.dart';
import '../extract/services/extract_engine.dart';
import '../finance/providers/finance_provider.dart';
import '../inventory/providers/inventory_provider.dart';
import '../radar/models/radar_alert.dart';
import '../radar/providers/radar_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'services/business_report_service.dart';

class BusinessHubScreen extends ConsumerStatefulWidget {
  const BusinessHubScreen({super.key});

  @override
  ConsumerState<BusinessHubScreen> createState() => _BusinessHubScreenState();
}

class _BusinessHubScreenState extends ConsumerState<BusinessHubScreen> {
  bool _exportingPdf = false;
  bool _exportingExcel = false;

  Future<void> _editBusinessProfile() async {
    final prefs = ref.read(preferencesProvider);
    final nameCtrl = TextEditingController(text: prefs.businessName);
    final taxCtrl = TextEditingController(text: prefs.businessTaxId);

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Perfil AURA BUSINESS'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Estos datos aparecerán en tus reportes PDF y tablas Excel (.xlsx).',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Razón social / Nombre comercial',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: taxCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'RUC / NIT / ID Fiscal',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );

    if (saved == true && mounted) {
      await ref.read(preferencesProvider.notifier).setBusinessProfile(
            name: nameCtrl.text,
            taxId: taxCtrl.text,
          );
    }
    nameCtrl.dispose();
    taxCtrl.dispose();
  }

  Future<void> _exportExecutivePdf(BusinessSnapshot snapshot) async {
    if (_exportingPdf) return;
    setState(() => _exportingPdf = true);
    try {
      final prefs = ref.read(preferencesProvider);
      final bytes = await BusinessReportService.buildExecutivePdf(
        snapshot: snapshot,
        currencySymbol: prefs.currencySymbol,
        businessName: prefs.businessName,
        businessTaxId: prefs.businessTaxId,
      );
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'AURA_BUSINESS_Informe_$stamp.pdf',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo generar el PDF: $e')),
      );
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  Future<void> _exportQuickExcel(BusinessSnapshot snapshot) async {
    if (_exportingExcel) return;
    if (snapshot.rows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Aún no hay facturas o recibos para exportar a Excel.'),
        ),
      );
      return;
    }

    setState(() => _exportingExcel = true);
    try {
      final prefs = ref.read(preferencesProvider);
      final bytes = ExtractEngine.buildExcelBytes(
        rows: snapshot.rows,
        businessName: prefs.businessName,
        businessTaxId: prefs.businessTaxId,
      );
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType:
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            name: 'AURA_BUSINESS_Contable_$stamp.xlsx',
          ),
        ],
        text:
            'Reporte contable AURA BUSINESS (${snapshot.rows.length} comprobantes)',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo exportar Excel: $e')),
      );
    } finally {
      if (mounted) setState(() => _exportingExcel = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final prefs = ref.watch(preferencesProvider);
    final docs = ref.watch(documentsProvider);
    final txs = ref.watch(financeProvider);
    final alerts = ref.watch(radarProvider);
    final inventoryItems = ref.watch(inventoryProvider);

    final snapshot = BusinessReportService.buildSnapshot(
      documents: docs,
      transactions: txs,
      fallbackCurrency: prefs.currency,
    );
    final urgentAlerts = alerts
        .where((a) => !a.isCompleted && a.urgency == RadarUrgency.urgent)
        .length;
    final lowStockCount = inventoryItems.where((i) => i.isLowStock).length;

    final maxVendorTotal = snapshot.vendors.isNotEmpty
        ? snapshot.vendors.first.totalAmount
        : 0.0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AURA BUSINESS'),
        actions: [
          IconButton(
            tooltip: 'Configurar datos del negocio',
            onPressed: _editBusinessProfile,
            icon: const Icon(Icons.storefront_outlined),
          ),
          IconButton(
            tooltip: 'Exportar informe ejecutivo PDF',
            onPressed:
                _exportingPdf ? null : () => _exportExecutivePdf(snapshot),
            icon: _exportingPdf
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.picture_as_pdf_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          // Encabezado del negocio + estado híbrido
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.accent.withAlpha(110)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: colors.accent.withAlpha(26),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.business_center_rounded,
                        color: colors.accent,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            prefs.businessName.isNotEmpty
                                ? prefs.businessName
                                : 'Centro de Negocio',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleMedium?.copyWith(fontSize: 16),
                          ),
                          Text(
                            prefs.businessTaxId.isNotEmpty
                                ? 'RUC / ID: ${prefs.businessTaxId}'
                                : 'Toca el ícono de tienda para agregar razón social y RUC',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium,
                          ),
                        ],
                      ),
                    ),
                    InkWell(
                      onTap: () => context.go('/settings'),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: (prefs.onlineAiEnabled
                                  ? colors.accent
                                  : colors.success)
                              .withAlpha(24),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Text(
                          prefs.onlineAiEnabled ? 'Híbrido' : 'Offline',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: prefs.onlineAiEnabled
                                ? colors.accent
                                : colors.success,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _BusinessKpi(
                        label: 'Facturado OCR',
                        value: prefs.formatAmount(snapshot.totalInvoiced),
                        valueColor: colors.accent,
                      ),
                    ),
                    Container(width: 1, height: 30, color: colors.border),
                    Expanded(
                      child: _BusinessKpi(
                        label: 'IGV (18%)',
                        value: prefs.formatAmount(snapshot.totalIgv),
                        valueColor: colors.warning,
                      ),
                    ),
                    Container(width: 1, height: 30, color: colors.border),
                    Expanded(
                      child: _BusinessKpi(
                        label: 'Proveedores',
                        value: '${snapshot.vendors.length}',
                        valueColor: colors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          Text('Herramientas de negocio', style: textTheme.titleMedium),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 1.48,
            children: [
              _BusinessToolCard(
                icon: Icons.table_view_rounded,
                title: 'AURA EXTRACT',
                subtitle: 'Lote a Excel (.xlsx)',
                badge: '${snapshot.rows.length} docs',
                onTap: () => context.push('/extract'),
              ),
              _BusinessToolCard(
                icon: Icons.compare_arrows_rounded,
                title: 'AURA COMPARE',
                subtitle: 'Cotizaciones y contratos',
                badge: '2 docs',
                onTap: () => context.push('/compare'),
              ),
              _BusinessToolCard(
                icon: Icons.inventory_2_outlined,
                title: 'AURA INVENTORY',
                subtitle: 'Barras, QR y stock',
                badge: lowStockCount > 0
                    ? '$lowStockCount bajo'
                    : '${inventoryItems.length} ítems',
                badgeColor: lowStockCount > 0 ? colors.danger : colors.accent,
                onTap: () => context.push('/inventory'),
              ),
              _BusinessToolCard(
                icon: Icons.format_list_numbered_rtl_rounded,
                title: 'AURA COUNT',
                subtitle: 'Conteo visual asistido',
                badge: 'Foto / IA',
                onTap: () => context.push('/count'),
              ),
              _BusinessToolCard(
                icon: Icons.translate_rounded,
                title: 'AURA TRANSLATE',
                subtitle: 'Documentos e idiomas',
                badge: '12 idiomas',
                onTap: () => context.push('/translate'),
              ),
              _BusinessToolCard(
                icon: Icons.radar_rounded,
                title: 'AURA RADAR',
                subtitle: 'Pagos y vencimientos',
                badge: urgentAlerts > 0 ? '$urgentAlerts urgentes' : 'Al día',
                badgeColor: urgentAlerts > 0 ? colors.danger : colors.success,
                onTap: () => context.push('/radar'),
              ),
              _BusinessToolCard(
                icon: Icons.mic_none_rounded,
                title: 'AURA VOICE',
                subtitle: 'Dictado y asistente',
                badge: 'Local',
                onTap: () => context.push('/assistant'),
              ),
              _BusinessToolCard(
                icon: Icons.picture_as_pdf_outlined,
                title: 'Informe PDF',
                subtitle: 'Resumen ejecutivo',
                badge: _exportingPdf ? 'Creando...' : 'Exportar',
                onTap: () => _exportExecutivePdf(snapshot),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Botones de exportación rápida en 1 toque
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: _exportingExcel
                      ? null
                      : () => _exportQuickExcel(snapshot),
                  icon: _exportingExcel
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded, size: 18),
                  label: const Text(
                    'Excel rápido',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  onPressed: () => context.push('/scanner'),
                  icon: const Icon(Icons.document_scanner_rounded, size: 18),
                  label: const Text(
                    'Escanear factura',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Proveedores detectados', style: textTheme.titleMedium),
              TextButton(
                onPressed: () => context.push('/extract'),
                child: const Text('Ver tabla'),
              ),
            ],
          ),
          const SizedBox(height: 6),

          if (snapshot.vendors.isEmpty)
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  Icon(
                    Icons.receipt_long_outlined,
                    size: 38,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Aún no hay facturas indexadas',
                    style: textTheme.titleMedium?.copyWith(fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Escanea facturas o recibos con OCR local para agrupar gastos por proveedor, calcular IGV y exportar a Excel o PDF.',
                    textAlign: TextAlign.center,
                    style: textTheme.labelMedium,
                  ),
                ],
              ),
            )
          else
            Column(
              children: snapshot.vendors.take(10).map((vendor) {
                final ratio = maxVendorTotal > 0
                    ? (vendor.totalAmount / maxVendorTotal).clamp(0.06, 1.0)
                    : 0.0;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                vendor.vendor,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleMedium
                                    ?.copyWith(fontSize: 14),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              prefs.formatAmount(vendor.totalAmount),
                              style: GoogleFonts.robotoMono(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: colors.accent,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${vendor.docCount} ${vendor.docCount == 1 ? 'comprobante' : 'comprobantes'}'
                          '${vendor.taxId.isNotEmpty ? ' • ID ${vendor.taxId}' : ''}'
                          ' • IGV ${prefs.formatAmount(vendor.igv)}',
                          style: textTheme.labelMedium,
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: ratio,
                            minHeight: 5,
                            backgroundColor: colors.border.withAlpha(110),
                            valueColor:
                                AlwaysStoppedAnimation<Color>(colors.accent),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

class _BusinessKpi extends StatelessWidget {
  const _BusinessKpi({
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

class _BusinessToolCard extends StatelessWidget {
  const _BusinessToolCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.onTap,
    this.badgeColor,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String badge;
  final Color? badgeColor;
  final VoidCallback onTap;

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
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: pillColor.withAlpha(24),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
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
                    style: textTheme.titleMedium?.copyWith(fontSize: 13.5),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(fontSize: 11),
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
