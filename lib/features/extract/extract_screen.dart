import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/providers/documents_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'services/extract_engine.dart';

class ExtractScreen extends ConsumerStatefulWidget {
  const ExtractScreen({super.key});

  @override
  ConsumerState<ExtractScreen> createState() => _ExtractScreenState();
}

class _ExtractScreenState extends ConsumerState<ExtractScreen> {
  final Set<String> _selectedIds = {};
  bool _initializedSelection = false;
  bool _onlyFinancial = true;
  bool _splitIgv = true;
  bool _exporting = false;

  Future<void> _export({required bool asExcel}) async {
    final docs = ref.read(documentsProvider);
    final prefs = ref.read(preferencesProvider);
    final selectedDocs =
        docs.where((d) => _selectedIds.contains(d.id)).toList();

    if (selectedDocs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Selecciona al menos un documento para exportar.'),
        ),
      );
      return;
    }

    setState(() => _exporting = true);
    try {
      final rows = selectedDocs
          .map(
            (d) => ExtractEngine.analyzeDocument(
              d,
              splitIgv: _splitIgv,
              fallbackCurrency: prefs.currency,
            ),
          )
          .toList();

      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';

      if (asExcel) {
        final bytes = ExtractEngine.buildExcelBytes(
          rows: rows,
          businessName: prefs.businessName,
          businessTaxId: prefs.businessTaxId,
        );
        await Share.shareXFiles(
          [
            XFile.fromData(
              bytes,
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
              name: 'AURA_Extract_$stamp.xlsx',
            ),
          ],
          text: 'Tabla contable generada con AURA EXTRACT (${rows.length} docs)',
        );
      } else {
        final bytes = ExtractEngine.buildCsvBytes(rows);
        await Share.shareXFiles(
          [
            XFile.fromData(
              bytes,
              mimeType: 'text/csv',
              name: 'AURA_Extract_$stamp.csv',
            ),
          ],
          text: 'Exportación CSV generada con AURA EXTRACT',
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo exportar: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final docs = ref.watch(documentsProvider);
    final prefs = ref.watch(preferencesProvider);

    final allRows = docs
        .map(
          (d) => ExtractEngine.analyzeDocument(
            d,
            splitIgv: _splitIgv,
            fallbackCurrency: prefs.currency,
          ),
        )
        .toList();

    final visibleRows = _onlyFinancial
        ? allRows
            .where(
              (r) =>
                  r.document.category == 'Facturas' ||
                  r.document.category == 'Recibos' ||
                  r.total > 0,
            )
            .toList()
        : allRows;

    if (!_initializedSelection && visibleRows.isNotEmpty) {
      _initializedSelection = true;
      for (final r in visibleRows) {
        _selectedIds.add(r.document.id);
      }
    }

    final selectedRows = visibleRows
        .where((r) => _selectedIds.contains(r.document.id))
        .toList();
    final sumSubtotal =
        selectedRows.fold<double>(0.0, (acc, r) => acc + r.subtotal);
    final sumIgv = selectedRows.fold<double>(0.0, (acc, r) => acc + r.igv);
    final sumTotal = selectedRows.fold<double>(0.0, (acc, r) => acc + r.total);

    return Scaffold(
      appBar: AppBar(
        title: const Text('AURA EXTRACT'),
        actions: [
          if (visibleRows.isNotEmpty)
            TextButton(
              onPressed: () {
                setState(() {
                  final allSelected = visibleRows
                      .every((r) => _selectedIds.contains(r.document.id));
                  if (allSelected) {
                    for (final r in visibleRows) {
                      _selectedIds.remove(r.document.id);
                    }
                  } else {
                    for (final r in visibleRows) {
                      _selectedIds.add(r.document.id);
                    }
                  }
                });
              },
              child: Text(
                visibleRows.every((r) => _selectedIds.contains(r.document.id))
                    ? 'Ninguno'
                    : 'Todos',
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Convierte lotes de facturas y recibos de tu Bóveda en una hoja Excel (.xlsx) lista para contabilidad.',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Facturas y Recibos'),
                      selected: _onlyFinancial,
                      onSelected: (_) => setState(() => _onlyFinancial = true),
                      selectedColor: colors.accent,
                      backgroundColor: colors.surface,
                      labelStyle: TextStyle(
                        color: _onlyFinancial
                            ? colors.onAccent
                            : colors.textPrimary,
                        fontSize: 12,
                      ),
                      showCheckmark: false,
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('Todos'),
                      selected: !_onlyFinancial,
                      onSelected: (_) => setState(() => _onlyFinancial = false),
                      selectedColor: colors.accent,
                      backgroundColor: colors.surface,
                      labelStyle: TextStyle(
                        color: !_onlyFinancial
                            ? colors.onAccent
                            : colors.textPrimary,
                        fontSize: 12,
                      ),
                      showCheckmark: false,
                    ),
                    const Spacer(),
                    FilterChip(
                      label: const Text('IGV 18%'),
                      selected: _splitIgv,
                      onSelected: (v) => setState(() => _splitIgv = v),
                      selectedColor: colors.accent.withAlpha(34),
                      backgroundColor: colors.surface,
                      labelStyle: TextStyle(
                        color: _splitIgv ? colors.accent : colors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      showCheckmark: false,
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Tarjeta de resumen contable
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _ExtractMetric(
                      label: 'Subtotal',
                      value: prefs.formatAmount(sumSubtotal),
                      color: colors.textPrimary,
                    ),
                  ),
                  Container(width: 1, height: 28, color: colors.border),
                  Expanded(
                    child: _ExtractMetric(
                      label: 'IGV (18%)',
                      value: prefs.formatAmount(sumIgv),
                      color: colors.warning,
                    ),
                  ),
                  Container(width: 1, height: 28, color: colors.border),
                  Expanded(
                    child: _ExtractMetric(
                      label: 'Total (${selectedRows.length})',
                      value: prefs.formatAmount(sumTotal),
                      color: colors.accent,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          Expanded(
            child: visibleRows.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.table_chart_outlined,
                            size: 44,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'No hay comprobantes en esta vista',
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Escanea facturas o recibos con OCR local, o cambia el filtro a "Todos".',
                            textAlign: TextAlign.center,
                            style: textTheme.labelMedium,
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    itemCount: visibleRows.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final row = visibleRows[index];
                      final checked = _selectedIds.contains(row.document.id);
                      return Material(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            setState(() {
                              if (checked) {
                                _selectedIds.remove(row.document.id);
                              } else {
                                _selectedIds.add(row.document.id);
                              }
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: checked ? colors.accent : colors.border,
                              ),
                            ),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: checked,
                                  activeColor: colors.accent,
                                  onChanged: (v) {
                                    setState(() {
                                      if (v == true) {
                                        _selectedIds.add(row.document.id);
                                      } else {
                                        _selectedIds.remove(row.document.id);
                                      }
                                    });
                                  },
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        row.vendor,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.titleMedium
                                            ?.copyWith(fontSize: 14),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${row.dateLabel}${row.taxId.isNotEmpty ? ' • ID ${row.taxId}' : ''} • ${row.category}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.labelMedium,
                                      ),
                                      if (!row.hasOcr)
                                        Text(
                                          'Sin texto OCR (abre el doc para extraer monto)',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: colors.warning,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      row.total > 0
                                          ? '${row.currencySymbol} ${row.total.toStringAsFixed(2)}'
                                          : '—',
                                      style: GoogleFonts.robotoMono(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: row.total > 0
                                            ? colors.textPrimary
                                            : colors.textSecondary,
                                      ),
                                    ),
                                    if (row.total > 0 && _splitIgv)
                                      Text(
                                        'IGV ${row.igv.toStringAsFixed(2)}',
                                        style: textTheme.labelMedium
                                            ?.copyWith(fontSize: 10),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),

          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                      ),
                      onPressed: (_exporting || selectedRows.isEmpty)
                          ? null
                          : () => _export(asExcel: false),
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: const Text('CSV'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                      ),
                      onPressed: (_exporting || selectedRows.isEmpty)
                          ? null
                          : () => _export(asExcel: true),
                      icon: _exporting
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: colors.onAccent,
                              ),
                            )
                          : const Icon(Icons.table_view_rounded, size: 19),
                      label: Text(
                        _exporting
                            ? 'Generando...'
                            : 'Exportar Excel (.xlsx)',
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

class _ExtractMetric extends StatelessWidget {
  const _ExtractMetric({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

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
            color: color,
          ),
        ),
      ],
    );
  }
}
