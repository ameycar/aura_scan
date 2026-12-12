import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/providers/documents_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'models/finance_transaction.dart';
import 'providers/finance_provider.dart';

class FinanceScreen extends ConsumerStatefulWidget {
  const FinanceScreen({super.key});

  @override
  ConsumerState<FinanceScreen> createState() => _FinanceScreenState();
}

class _FinanceScreenState extends ConsumerState<FinanceScreen> {
  static const List<String> _periods = ['Mes', 'Trimestre', 'Año'];
  static const List<String> _categories = [
    'Alimentación',
    'Salud',
    'Servicios',
    'Transporte',
    'Compras',
    'Trabajo',
    'Otros',
  ];

  int _selectedPeriod = 0;

  FinancePeriod get _currentPeriod => FinancePeriod.values[_selectedPeriod];

  Future<void> _pickCurrency() async {
    final prefs = ref.read(preferencesProvider);
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Text(
              'Moneda principal',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final item in const [
              ('PEN', 'Sol peruano — S/'),
              ('USD', 'Dólar estadounidense — US\$'),
              ('EUR', 'Euro — €'),
            ])
              ListTile(
                title: Text(item.$2),
                trailing: prefs.currency == item.$1
                    ? Icon(Icons.check_rounded, color: context.auraColors.accent)
                    : null,
                onTap: () => Navigator.pop(context, item.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected != null) {
      await ref.read(preferencesProvider.notifier).setCurrency(selected);
    }
  }

  Future<void> _exportCsv(List<FinanceTransaction> items) async {
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No hay movimientos en este periodo para exportar.'),
        ),
      );
      return;
    }

    try {
      final csv = buildFinanceCsvReport(items);
      final bytes = Uint8List.fromList(utf8.encode(csv));
      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType: 'text/csv',
            name: 'AURA_SCAN_Finanzas.csv',
          ),
        ],
        text: 'Reporte financiero AURA SCAN',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo exportar CSV: $e')),
      );
    }
  }

  Future<void> _openNewTransactionModal() async {
    final prefs = ref.read(preferencesProvider);
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final vendorCtrl = TextEditingController();
    var selectedType = TransactionType.expense;
    var selectedCat = _categories.first;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (modalContext) {
        return StatefulBuilder(
          builder: (modalContext, setModalState) {
            final colors = modalContext.auraColors;
            final bottomInset = MediaQuery.of(modalContext).viewInsets.bottom;
            return Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Registrar movimiento manual',
                    style: Theme.of(modalContext).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('Gasto'),
                          selected: selectedType == TransactionType.expense,
                          onSelected: (_) => setModalState(
                            () => selectedType = TransactionType.expense,
                          ),
                          selectedColor: colors.accent,
                          backgroundColor: colors.background,
                          labelStyle: TextStyle(
                            color: selectedType == TransactionType.expense
                                ? colors.onAccent
                                : colors.textPrimary,
                          ),
                          showCheckmark: false,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ChoiceChip(
                          label: const Text('Ingreso'),
                          selected: selectedType == TransactionType.income,
                          onSelected: (_) => setModalState(
                            () => selectedType = TransactionType.income,
                          ),
                          selectedColor: colors.success,
                          backgroundColor: colors.background,
                          labelStyle: TextStyle(
                            color: selectedType == TransactionType.income
                                ? Colors.white
                                : colors.textPrimary,
                          ),
                          showCheckmark: false,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Concepto (ej. Pago de luz, Honorarios)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: amountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Monto (${prefs.currencySymbol})',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: selectedCat,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Categoría',
                          ),
                          items: _categories
                              .map(
                                (c) => DropdownMenuItem(
                                  value: c,
                                  child: Text(c, overflow: TextOverflow.ellipsis),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) {
                              setModalState(() => selectedCat = v);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: vendorCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Comercio o persona (opcional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final amount = double.tryParse(
                        amountCtrl.text.trim().replaceAll(',', '.'),
                      );
                      if (amount == null || amount <= 0) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('Ingresa un monto mayor a 0.'),
                          ),
                        );
                        return;
                      }
                      await ref.read(financeProvider.notifier).addTransaction(
                            title: titleCtrl.text.trim().isEmpty
                                ? selectedCat
                                : titleCtrl.text.trim(),
                            amount: amount,
                            type: selectedType,
                            category: selectedCat,
                            currency: prefs.currency,
                            vendor: vendorCtrl.text.trim(),
                          );
                      if (!modalContext.mounted) return;
                      Navigator.pop(modalContext);
                    },
                    icon: const Icon(Icons.check_rounded),
                    label: const Text('Guardar movimiento'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    titleCtrl.dispose();
    amountCtrl.dispose();
    vendorCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final prefs = ref.watch(preferencesProvider);
    final allTransactions = ref.watch(financeProvider);
    final allDocs = ref.watch(documentsProvider);
    final summary = computeFinanceSummary(allTransactions, _currentPeriod);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Finanzas'),
        actions: [
          IconButton(
            tooltip: 'Registrar movimiento',
            onPressed: _openNewTransactionModal,
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: InkWell(
                onTap: _pickCurrency,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colors.border),
                  ),
                  child: Text(
                    prefs.currency,
                    style: GoogleFonts.robotoMono(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        children: [
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: List.generate(_periods.length, (index) {
                final selected = index == _selectedPeriod;
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedPeriod = index),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: selected ? colors.accent : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _periods[index],
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: selected
                              ? colors.onAccent
                              : colors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Gastos registrados (${_periods[_selectedPeriod]})',
                  style: textTheme.labelMedium?.copyWith(fontSize: 13),
                ),
                const SizedBox(height: 6),
                Text(
                  prefs.formatAmount(summary.totalExpenses),
                  style: GoogleFonts.robotoMono(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Ingresos', style: textTheme.labelMedium),
                          const SizedBox(height: 2),
                          Text(
                            prefs.formatAmount(summary.totalIncome),
                            style: GoogleFonts.robotoMono(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: colors.success,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Balance', style: textTheme.labelMedium),
                          const SizedBox(height: 2),
                          Text(
                            prefs.formatAmount(summary.balance),
                            style: GoogleFonts.robotoMono(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: summary.balance >= 0
                                  ? colors.accent
                                  : colors.danger,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: colors.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Solo se suman facturas confirmadas por ti o movimientos manuales.',
                        style: textTheme.labelMedium,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _openNewTransactionModal,
                  icon: const Icon(Icons.add_rounded, size: 19),
                  label: const Text(
                    'Agregar',
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _exportCsv(summary.filteredTransactions),
                  icon: const Icon(Icons.table_view_outlined, size: 19),
                  label: const Text(
                    'Exportar CSV',
                    maxLines: 1,
                    softWrap: false,
                  ),
                ),
              ),
            ],
          ),
          if (summary.categoryExpenses.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('Gastos por categoría', style: textTheme.titleMedium),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: summary.categoryExpenses.entries.map((entry) {
                  final ratio = summary.totalExpenses > 0
                      ? (entry.value / summary.totalExpenses).clamp(0.0, 1.0)
                      : 0.0;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              entry.key,
                              style: textTheme.bodyMedium?.copyWith(fontSize: 13),
                            ),
                            Text(
                              '${prefs.formatAmount(entry.value)} (${(ratio * 100).toStringAsFixed(0)}%)',
                              style: GoogleFonts.robotoMono(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: colors.textPrimary,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: ratio,
                            minHeight: 7,
                            backgroundColor: colors.border.withAlpha(140),
                            color: colors.accent,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
          const SizedBox(height: 20),
          Text(
            'Movimientos (${summary.filteredTransactions.length})',
            style: textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          if (summary.filteredTransactions.isEmpty)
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
                    Icons.receipt_long_outlined,
                    size: 36,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Sin movimientos en este periodo',
                    style: textTheme.titleMedium?.copyWith(fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Escanea una boleta o factura y actívala en Finanzas, o toca "Agregar".',
                    textAlign: TextAlign.center,
                    style: textTheme.labelMedium,
                  ),
                ],
              ),
            )
          else
            Column(
              children: summary.filteredTransactions.map((tx) {
                final linked = tx.documentId == null
                    ? null
                    : allDocs.where((d) => d.id == tx.documentId).firstOrNull;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: (tx.isExpense ? colors.accent : colors.success)
                                .withAlpha(26),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            tx.isExpense
                                ? Icons.arrow_upward_rounded
                                : Icons.arrow_downward_rounded,
                            size: 20,
                            color: tx.isExpense ? colors.accent : colors.success,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                tx.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    textTheme.titleMedium?.copyWith(fontSize: 14),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${tx.category} • ${tx.formattedDate}',
                                style: textTheme.labelMedium,
                              ),
                              if (linked != null)
                                GestureDetector(
                                  onTap: () => context.push(
                                    '/documents/view',
                                    extra: linked,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text(
                                      'Ver comprobante adjunto →',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: colors.accent,
                                      ),
                                    ),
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
                              tx.formattedAmount,
                              style: GoogleFonts.robotoMono(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: tx.isExpense
                                    ? colors.textPrimary
                                    : colors.success,
                              ),
                            ),
                            IconButton(
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              tooltip: 'Eliminar',
                              onPressed: () => ref
                                  .read(financeProvider.notifier)
                                  .deleteTransaction(tx.id),
                              icon: Icon(
                                Icons.delete_outline_rounded,
                                size: 17,
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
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
