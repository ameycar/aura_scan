enum TransactionType {
  expense,
  income,
}

class FinanceTransaction {
  const FinanceTransaction({
    required this.id,
    required this.title,
    required this.amount,
    required this.currency,
    required this.type,
    required this.category,
    required this.date,
    this.vendor = '',
    this.documentId,
    this.notes = '',
  });

  final String id;
  final String title;
  final double amount;
  final String currency; // PEN, USD, EUR
  final TransactionType type;
  final String category;
  final DateTime date;
  final String vendor;
  final String? documentId;
  final String notes;

  bool get isExpense => type == TransactionType.expense;

  String get currencySymbol => switch (currency) {
        'USD' => r'US$',
        'EUR' => '€',
        _ => 'S/',
      };

  String get formattedAmount {
    final sign = isExpense ? '-' : '+';
    return '$sign$currencySymbol ${amount.toStringAsFixed(2)}';
  }

  String get formattedDate {
    final d = date.day.toString().padLeft(2, '0');
    final m = date.month.toString().padLeft(2, '0');
    return '$d/$m/${date.year}';
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'amount': amount,
      'currency': currency,
      'type': type.name,
      'category': category,
      'date': date.toIso8601String(),
      'vendor': vendor,
      'documentId': documentId,
      'notes': notes,
    };
  }

  factory FinanceTransaction.fromJson(Map<String, dynamic> json) {
    final typeName = json['type'] as String? ?? 'expense';
    return FinanceTransaction(
      id: json['id'] as String,
      title: json['title'] as String? ?? 'Movimiento',
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      currency: json['currency'] as String? ?? 'PEN',
      type: TransactionType.values.firstWhere(
        (t) => t.name == typeName,
        orElse: () => TransactionType.expense,
      ),
      category: json['category'] as String? ?? 'Otros',
      date: DateTime.tryParse(json['date'] as String? ?? '') ?? DateTime.now(),
      vendor: json['vendor'] as String? ?? '',
      documentId: json['documentId'] as String?,
      notes: json['notes'] as String? ?? '',
    );
  }
}
