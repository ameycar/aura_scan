import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../models/finance_transaction.dart';

enum FinancePeriod {
  month,
  quarter,
  year,
}

class FinanceSummary {
  const FinanceSummary({
    required this.totalExpenses,
    required this.totalIncome,
    required this.balance,
    required this.categoryExpenses,
    required this.filteredTransactions,
  });

  final double totalExpenses;
  final double totalIncome;
  final double balance;
  final Map<String, double> categoryExpenses;
  final List<FinanceTransaction> filteredTransactions;
}

class FinanceController extends Notifier<List<FinanceTransaction>> {
  static const String _storageKey = 'aura_scan_transactions_v1';

  @override
  List<FinanceTransaction> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => FinanceTransaction.fromJson(e as Map<String, dynamic>))
          .toList()
        ..sort((a, b) => b.date.compareTo(a.date));
    } catch (_) {
      return [];
    }
  }

  Future<void> _persist(List<FinanceTransaction> items) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }

  Future<FinanceTransaction> addTransaction({
    required String title,
    required double amount,
    required TransactionType type,
    required String category,
    String currency = 'PEN',
    DateTime? date,
    String vendor = '',
    String? documentId,
    String notes = '',
  }) async {
    final tx = FinanceTransaction(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: title.trim().isEmpty ? 'Movimiento' : title.trim(),
      amount: amount.abs(),
      currency: currency,
      type: type,
      category: category,
      date: date ?? DateTime.now(),
      vendor: vendor.trim(),
      documentId: documentId,
      notes: notes.trim(),
    );
    final updated = [tx, ...state]..sort((a, b) => b.date.compareTo(a.date));
    state = updated;
    await _persist(updated);
    return tx;
  }

  Future<int> restoreTransactions(List<FinanceTransaction> incoming) async {
    final existingIds = state.map((t) => t.id).toSet();
    final toAdd = incoming.where((t) => !existingIds.contains(t.id)).toList();
    if (toAdd.isEmpty) return 0;

    final updated = [...toAdd, ...state]
      ..sort((a, b) => b.date.compareTo(a.date));
    state = updated;
    await _persist(updated);
    return toAdd.length;
  }

  Future<void> deleteTransaction(String id) async {
    final updated = state.where((tx) => tx.id != id).toList();
    state = updated;
    await _persist(updated);
  }
}

final financeProvider =
    NotifierProvider<FinanceController, List<FinanceTransaction>>(
  FinanceController.new,
);

FinanceSummary computeFinanceSummary(
  List<FinanceTransaction> all,
  FinancePeriod period,
) {
  final now = DateTime.now();
  final filtered = all.where((tx) {
    return switch (period) {
      FinancePeriod.month =>
        tx.date.year == now.year && tx.date.month == now.month,
      FinancePeriod.quarter => tx.date.isAfter(
          DateTime(now.year, now.month - 2, 1).subtract(const Duration(days: 1)),
        ),
      FinancePeriod.year => tx.date.year == now.year,
    };
  }).toList();

  double expenses = 0;
  double income = 0;
  final categoryTotals = <String, double>{};

  for (final tx in filtered) {
    if (tx.isExpense) {
      expenses += tx.amount;
      categoryTotals[tx.category] =
          (categoryTotals[tx.category] ?? 0) + tx.amount;
    } else {
      income += tx.amount;
    }
  }

  final sortedEntries = categoryTotals.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));

  return FinanceSummary(
    totalExpenses: expenses,
    totalIncome: income,
    balance: income - expenses,
    categoryExpenses: Map.fromEntries(sortedEntries),
    filteredTransactions: filtered,
  );
}

String buildFinanceCsvReport(List<FinanceTransaction> transactions) {
  final buffer = StringBuffer('\uFEFF');
  buffer.writeln('Fecha,Tipo,Categoria,Titulo,Emisor,Moneda,Monto,Notas');
  String esc(String value) {
    final safe = value.replaceAll('"', '""');
    return '"$safe"';
  }

  for (final tx in transactions) {
    buffer.writeln(
      [
        esc(tx.formattedDate),
        esc(tx.isExpense ? 'Gasto' : 'Ingreso'),
        esc(tx.category),
        esc(tx.title),
        esc(tx.vendor),
        esc(tx.currency),
        tx.amount.toStringAsFixed(2),
        esc(tx.notes),
      ].join(','),
    );
  }
  return buffer.toString();
}
