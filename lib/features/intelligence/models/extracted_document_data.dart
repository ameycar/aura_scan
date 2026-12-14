class ExtractedDocumentData {
  const ExtractedDocumentData({
    required this.rawText,
    required this.suggestedCategory,
    required this.suggestedTitle,
    required this.currency,
    required this.expenseCategory,
    required this.isFinancialDocument,
    required this.confidence,
    required this.needsReview,
    this.vendor,
    this.taxId,
    this.detectedDate,
    this.dueDate,
    this.suggestedReminderTitle,
    this.totalAmount,
  });

  final String rawText;
  final String suggestedCategory;
  final String suggestedTitle;
  final String? vendor;
  final String? taxId;
  final DateTime? detectedDate;
  final DateTime? dueDate;
  final String? suggestedReminderTitle;
  final String currency; // PEN, USD, EUR
  final double? totalAmount;
  final String expenseCategory;
  final bool isFinancialDocument;
  final String confidence; // alta, media, baja
  final bool needsReview;

  String get currencySymbol => switch (currency) {
        'USD' => r'US$',
        'EUR' => '€',
        _ => 'S/',
      };

  int get wordCount {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return 0;
    return trimmed.split(RegExp(r'\s+')).length;
  }

  String? get formattedDate {
    final dt = detectedDate;
    if (dt == null) return null;
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    return '$d/$m/${dt.year}';
  }

  String? get formattedDueDate {
    final dt = dueDate;
    if (dt == null) return null;
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    return '$d/$m/${dt.year}';
  }

  String? get formattedAmount {
    final amount = totalAmount;
    if (amount == null) return null;
    return '$currencySymbol ${amount.toStringAsFixed(2)}';
  }
}
