import '../services/object_counter_engine.dart';

class CountRecord {
  const CountRecord({
    required this.id,
    required this.label,
    required this.totalCount,
    required this.modeLabel,
    required this.pins,
    required this.createdAt,
    this.linkedInventoryId = '',
    this.linkedInventoryName = '',
    this.thumbnailBase64 = '',
  });

  final String id;
  final String label;
  final int totalCount;
  final String modeLabel;
  final List<CountPin> pins;
  final DateTime createdAt;
  final String linkedInventoryId;
  final String linkedInventoryName;
  final String thumbnailBase64;

  bool get isLinkedToInventory => linkedInventoryId.trim().isNotEmpty;

  String get formattedDate {
    final d = createdAt.day.toString().padLeft(2, '0');
    final m = createdAt.month.toString().padLeft(2, '0');
    final hh = createdAt.hour.toString().padLeft(2, '0');
    final mm = createdAt.minute.toString().padLeft(2, '0');
    return '$d/$m/${createdAt.year} • $hh:$mm';
  }

  CountRecord copyWith({
    String? id,
    String? label,
    int? totalCount,
    String? modeLabel,
    List<CountPin>? pins,
    DateTime? createdAt,
    String? linkedInventoryId,
    String? linkedInventoryName,
    String? thumbnailBase64,
  }) {
    return CountRecord(
      id: id ?? this.id,
      label: label ?? this.label,
      totalCount: totalCount ?? this.totalCount,
      modeLabel: modeLabel ?? this.modeLabel,
      pins: pins ?? this.pins,
      createdAt: createdAt ?? this.createdAt,
      linkedInventoryId: linkedInventoryId ?? this.linkedInventoryId,
      linkedInventoryName: linkedInventoryName ?? this.linkedInventoryName,
      thumbnailBase64: thumbnailBase64 ?? this.thumbnailBase64,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'label': label,
      'totalCount': totalCount,
      'modeLabel': modeLabel,
      'pins': pins
          .map((p) => {'x': p.x, 'y': p.y, 'isAuto': p.isAuto})
          .toList(),
      'createdAt': createdAt.toIso8601String(),
      'linkedInventoryId': linkedInventoryId,
      'linkedInventoryName': linkedInventoryName,
      'thumbnailBase64': thumbnailBase64,
    };
  }

  factory CountRecord.fromJson(Map<String, dynamic> json) {
    final rawPins = (json['pins'] as List<dynamic>?) ?? const [];
    final parsedPins = rawPins.map((e) {
      final m = e as Map<String, dynamic>;
      return CountPin(
        x: (m['x'] as num?)?.toDouble() ?? 0.5,
        y: (m['y'] as num?)?.toDouble() ?? 0.5,
        isAuto: (m['isAuto'] as bool?) ?? true,
      );
    }).toList();

    return CountRecord(
      id: (json['id'] as String?) ?? '',
      label: (json['label'] as String?) ?? 'Conteo visual',
      totalCount: (json['totalCount'] as num?)?.toInt() ?? parsedPins.length,
      modeLabel: (json['modeLabel'] as String?) ?? 'IA Visión',
      pins: parsedPins,
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
      linkedInventoryId: (json['linkedInventoryId'] as String?) ?? '',
      linkedInventoryName: (json['linkedInventoryName'] as String?) ?? '',
      thumbnailBase64: (json['thumbnailBase64'] as String?) ?? '',
    );
  }
}
