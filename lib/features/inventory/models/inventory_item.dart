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
    this.costPrice = 0.0,
    this.location = '',
    this.supplier = '',
    this.batchCode = '',
    this.expiryDate,
    this.photoBase64 = '',
  });

  final String id;
  final String code;
  final String name;
  final String category;
  final int quantity;
  final int minStock;
  final double unitPrice; // Precio de venta unitario
  final double costPrice; // Costo de compra unitario
  final String unit;
  final String notes;
  final String location; // Estante / Almacén
  final String supplier; // Proveedor
  final String batchCode; // Lote
  final DateTime? expiryDate; // Vencimiento conectado a AURA RADAR
  final String photoBase64; // Foto miniatura JPG base64
  final DateTime updatedAt;

  bool get isLowStock => quantity <= minStock;
  double get totalValue => quantity * unitPrice;
  double get totalCost => quantity * costPrice;
  bool get hasCost => costPrice > 0;
  double get unitProfit => unitPrice - costPrice;
  double get totalProfit => quantity * unitProfit;

  double get marginPercent {
    if (unitPrice <= 0 || costPrice <= 0) return 0.0;
    return ((unitPrice - costPrice) / unitPrice) * 100.0;
  }

  int? get daysToExpiry {
    final exp = expiryDate;
    if (exp == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(exp.year, exp.month, exp.day);
    return target.difference(today).inDays;
  }

  bool get isExpired {
    final days = daysToExpiry;
    return days != null && days < 0;
  }

  bool get isExpiringSoon {
    final days = daysToExpiry;
    return days != null && days >= 0 && days <= 30;
  }

  String get formattedExpiry {
    final exp = expiryDate;
    if (exp == null) return '';
    final d = exp.day.toString().padLeft(2, '0');
    final m = exp.month.toString().padLeft(2, '0');
    return '$d/$m/${exp.year}';
  }

  String get expiryBadgeLabel {
    final days = daysToExpiry;
    if (days == null) return '';
    if (days < 0) return 'Vencido hace ${days.abs()}d';
    if (days == 0) return 'Vence hoy';
    if (days <= 30) return 'Vence en ${days}d';
    return 'Vence $formattedExpiry';
  }

  InventoryItem copyWith({
    String? id,
    String? code,
    String? name,
    String? category,
    int? quantity,
    int? minStock,
    double? unitPrice,
    double? costPrice,
    String? unit,
    String? notes,
    String? location,
    String? supplier,
    String? batchCode,
    DateTime? expiryDate,
    bool clearExpiryDate = false,
    String? photoBase64,
    bool clearPhoto = false,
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
      costPrice: costPrice ?? this.costPrice,
      unit: unit ?? this.unit,
      notes: notes ?? this.notes,
      location: location ?? this.location,
      supplier: supplier ?? this.supplier,
      batchCode: batchCode ?? this.batchCode,
      expiryDate: clearExpiryDate ? null : (expiryDate ?? this.expiryDate),
      photoBase64: clearPhoto ? '' : (photoBase64 ?? this.photoBase64),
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
      'costPrice': costPrice,
      'unit': unit,
      'notes': notes,
      'location': location,
      'supplier': supplier,
      'batchCode': batchCode,
      'expiryDate': expiryDate?.toIso8601String(),
      'photoBase64': photoBase64,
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
      costPrice: (json['costPrice'] as num?)?.toDouble() ?? 0.0,
      unit: (json['unit'] as String?) ?? 'und',
      notes: (json['notes'] as String?) ?? '',
      location: (json['location'] as String?) ?? '',
      supplier: (json['supplier'] as String?) ?? '',
      batchCode: (json['batchCode'] as String?) ?? '',
      expiryDate: json['expiryDate'] != null
          ? DateTime.tryParse(json['expiryDate'].toString())
          : null,
      photoBase64: (json['photoBase64'] as String?) ?? '',
      updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

enum MovementType {
  initial,
  purchase,
  sale,
  audit,
  loss,
  adjustment,
}

extension MovementTypeX on MovementType {
  String get code => name;

  String get label => switch (this) {
        MovementType.initial => 'Stock inicial',
        MovementType.purchase => 'Entrada / Compra',
        MovementType.sale => 'Salida / Venta',
        MovementType.audit => 'Auditoría',
        MovementType.loss => 'Merma / Daño',
        MovementType.adjustment => 'Ajuste',
      };

  static MovementType fromCode(String? raw) {
    for (final v in MovementType.values) {
      if (v.name == raw) return v;
    }
    return MovementType.adjustment;
  }
}

class InventoryMovement {
  const InventoryMovement({
    required this.id,
    required this.itemId,
    required this.itemName,
    required this.itemCode,
    required this.type,
    required this.delta,
    required this.previousQty,
    required this.newQty,
    required this.unitCost,
    required this.unitPrice,
    required this.note,
    required this.createdAt,
  });

  final String id;
  final String itemId;
  final String itemName;
  final String itemCode;
  final MovementType type;
  final int delta;
  final int previousQty;
  final int newQty;
  final double unitCost;
  final double unitPrice;
  final String note;
  final DateTime createdAt;

  String get formattedDate {
    final d = createdAt.day.toString().padLeft(2, '0');
    final m = createdAt.month.toString().padLeft(2, '0');
    final y = createdAt.year.toString();
    final hh = createdAt.hour.toString().padLeft(2, '0');
    final mm = createdAt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $hh:$mm';
  }

  String get signedDelta => delta > 0 ? '+$delta' : '$delta';

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'itemId': itemId,
      'itemName': itemName,
      'itemCode': itemCode,
      'type': type.code,
      'delta': delta,
      'previousQty': previousQty,
      'newQty': newQty,
      'unitCost': unitCost,
      'unitPrice': unitPrice,
      'note': note,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory InventoryMovement.fromJson(Map<String, dynamic> json) {
    return InventoryMovement(
      id: (json['id'] as String?) ?? '',
      itemId: (json['itemId'] as String?) ?? '',
      itemName: (json['itemName'] as String?) ?? '',
      itemCode: (json['itemCode'] as String?) ?? '',
      type: MovementTypeX.fromCode(json['type'] as String?),
      delta: (json['delta'] as num?)?.toInt() ?? 0,
      previousQty: (json['previousQty'] as num?)?.toInt() ?? 0,
      newQty: (json['newQty'] as num?)?.toInt() ?? 0,
      unitCost: (json['unitCost'] as num?)?.toDouble() ?? 0.0,
      unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0.0,
      note: (json['note'] as String?) ?? '',
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
