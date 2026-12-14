enum RedactionCategory {
  dni,
  ruc,
  phone,
  email,
  bankAccount,
  manual,
}

extension RedactionCategoryLabel on RedactionCategory {
  String get label => switch (this) {
        RedactionCategory.dni => 'DNI',
        RedactionCategory.ruc => 'RUC',
        RedactionCategory.phone => 'Teléfono',
        RedactionCategory.email => 'Correo',
        RedactionCategory.bankAccount => 'Cuenta/Tarjeta',
        RedactionCategory.manual => 'Manual',
      };
}

enum RedactionStyle {
  blackBar,
  pixelate,
}

extension RedactionStyleLabel on RedactionStyle {
  String get label => switch (this) {
        RedactionStyle.blackBar => 'Barra negra',
        RedactionStyle.pixelate => 'Pixelado',
      };
}

class RedactionBox {
  const RedactionBox({
    required this.id,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.category,
    required this.detectedText,
    this.enabled = true,
  });

  final String id;
  // Coordenadas normalizadas (0.0 .. 1.0) sobre la imagen
  final double left;
  final double top;
  final double right;
  final double bottom;
  final RedactionCategory category;
  final String detectedText;
  final bool enabled;

  String get chipLabel {
    if (category == RedactionCategory.manual) {
      return detectedText;
    }
    final clean = detectedText.trim();
    final preview = clean.length > 12 ? '${clean.substring(0, 12)}…' : clean;
    return '${category.label}: $preview';
  }

  RedactionBox copyWith({
    double? left,
    double? top,
    double? right,
    double? bottom,
    bool? enabled,
  }) {
    return RedactionBox(
      id: id,
      left: left ?? this.left,
      top: top ?? this.top,
      right: right ?? this.right,
      bottom: bottom ?? this.bottom,
      category: category,
      detectedText: detectedText,
      enabled: enabled ?? this.enabled,
    );
  }
}
