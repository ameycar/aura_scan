class InventoryItem {
  const InventoryItem({
    required this.id,
    required this.code,
    required this.name,
    required this.category,
    required this.quantity,
    required this.minStock,
    required this.unitPrice,
    required this.unit,
    required this.notes,
    required this.updatedAt,
  });

  final String id;
  final String code;
  final String name;
  final String category;
  final int quantity;
  final int minStock;
  final double unitPrice;
  final String unit;
  final String notes;
  final DateTime updatedAt;

  bool get isLowStock => quantity <= minStock;
  double get totalValue => quantity * unitPrice;

  InventoryItem copyWith({
    String? id,
    String? code,
    String? name,
    String? category,
    int? quantity,
    int? minStock,
    double? unitPrice,
    String? unit,
    String? notes,
    DateTime? updatedAt,
  }) {
    return InventoryItem(
      id: id ?? this.id,
      code: code ?? this.code,
      name: name ?? this.name,
      category: category ?? this.category,
      quantity: quantity ?? this.quantity,
      minStock: minStock ?? this.minStock,
      unitPrice: unitPrice ?? this.unitPrice,
      unit: unit ?? this.unit,
      notes: notes ?? this.notes,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'code': code,
      'name': name,
      'category': category,
      'quantity': quantity,
      'minStock': minStock,
      'unitPrice': unitPrice,
      'unit': unit,
      'notes': notes,
      'updatedAt': updatedAt.toIso8601String(),
    };
  }

  factory InventoryItem.fromJson(Map<String, dynamic> json) {
    return InventoryItem(
      id: (json['id'] as String?) ?? '',
      code: (json['code'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      category: (json['category'] as String?) ?? 'Productos',
      quantity: (json['quantity'] as num?)?.toInt() ?? 0,
      minStock: (json['minStock'] as num?)?.toInt() ?? 5,
      unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0.0,
      unit: (json['unit'] as String?) ?? 'und',
      notes: (json['notes'] as String?) ?? '',
      updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
