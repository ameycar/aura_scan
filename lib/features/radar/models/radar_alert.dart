enum RadarUrgency {
  urgent,
  upcoming,
  renewal,
  valid,
  completed,
}

class RadarAlert {
  const RadarAlert({
    required this.id,
    required this.title,
    required this.category,
    required this.dueDate,
    this.documentId,
    this.remindDays = const [30, 7, 1],
    this.isCompleted = false,
    this.notes = '',
  });

  final String id;
  final String title;
  final String category; // Recibos, Facturas, Identidad, Contratos, Garantía, Seguro, Otros
  final DateTime dueDate;
  final String? documentId;
  final List<int> remindDays;
  final bool isCompleted;
  final String notes;

  int get daysRemaining {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dueDate.year, dueDate.month, dueDate.day);
    return target.difference(today).inDays;
  }

  RadarUrgency get urgency {
    if (isCompleted) return RadarUrgency.completed;
    final days = daysRemaining;
    if (days <= 3) return RadarUrgency.urgent;
    if (days <= 15) return RadarUrgency.upcoming;
    if (days <= 45) return RadarUrgency.renewal;
    return RadarUrgency.valid;
  }

  String get formattedDueDate {
    final d = dueDate.day.toString().padLeft(2, '0');
    final m = dueDate.month.toString().padLeft(2, '0');
    return '$d/$m/${dueDate.year}';
  }

  String get statusLabel {
    if (isCompleted) return 'Completado';
    final d = daysRemaining;
    if (d < 0) return 'Venció hace ${d.abs()} ${d.abs() == 1 ? 'día' : 'días'}';
    if (d == 0) return 'Vence hoy';
    if (d == 1) return 'Vence mañana';
    return 'En $d días';
  }

  RadarAlert copyWith({
    String? title,
    String? category,
    DateTime? dueDate,
    String? documentId,
    List<int>? remindDays,
    bool? isCompleted,
    String? notes,
  }) {
    return RadarAlert(
      id: id,
      title: title ?? this.title,
      category: category ?? this.category,
      dueDate: dueDate ?? this.dueDate,
      documentId: documentId ?? this.documentId,
      remindDays: remindDays ?? this.remindDays,
      isCompleted: isCompleted ?? this.isCompleted,
      notes: notes ?? this.notes,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'category': category,
      'dueDate': dueDate.toIso8601String(),
      'documentId': documentId,
      'remindDays': remindDays,
      'isCompleted': isCompleted,
      'notes': notes,
    };
  }

  factory RadarAlert.fromJson(Map<String, dynamic> json) {
    final rawDays = json['remindDays'] as List<dynamic>?;
    final parsedDays = rawDays != null
        ? rawDays.map((e) => (e as num).toInt()).toList()
        : const [30, 7, 1];
    return RadarAlert(
      id: json['id'] as String,
      title: json['title'] as String? ?? 'Recordatorio',
      category: json['category'] as String? ?? 'Otros',
      dueDate: DateTime.tryParse(json['dueDate'] as String? ?? '') ??
          DateTime.now(),
      documentId: json['documentId'] as String?,
      remindDays: parsedDays,
      isCompleted: json['isCompleted'] as bool? ?? false,
      notes: json['notes'] as String? ?? '',
    );
  }
}
