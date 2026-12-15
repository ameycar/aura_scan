import '../models/extracted_document_data.dart';

class _AmountCandidate {
  const _AmountCandidate({
    required this.amount,
    required this.priority,
    required this.hasCurrency,
    required this.lineIndex,
  });

  final double amount;
  final int priority;
  final bool hasCurrency;
  final int lineIndex;
}

class DocumentIntelligence {
  static final RegExp _dmyDateRegex = RegExp(
    r'\b(0?[1-9]|[12][0-9]|3[01])[/\-\.](0?[1-9]|1[0-2])[/\-\.](20\d{2}|\d{2})\b',
  );

  static final RegExp _ymdDateRegex = RegExp(
    r'\b(20\d{2})[/\-\.](0?[1-9]|1[0-2])[/\-\.](0?[1-9]|[12][0-9]|3[01])\b',
  );

  static final RegExp _timeRegex = RegExp(r'\b\d{1,2}:\d{2}(?::\d{2})?\b');

  static final RegExp _percentRegex = RegExp(r'\b\d+(?:[.,]\d+)?\s*%');

  static final RegExp _unitRegex = RegExp(
    r'\b\d+(?:[.,]\d+)?\s*(?:M3|M2|KWH|KW|KG|GR|ML|LT|CM|MM)\b',
    caseSensitive: false,
  );

  static final RegExp _currencyAmountRegex = RegExp(
    r'(?:S\s*\/\.?|US\$|\$|€)[\s\*\.\-]*([0-9]{1,3}(?:[.,][0-9]{3})*[.,][0-9]{2}|[0-9]+[.,][0-9]{2})(?![0-9.,\-])',
    caseSensitive: false,
  );

  static final RegExp _plainAmountRegex = RegExp(
    r'(?<![0-9.,\-])([0-9]{1,3}(?:[.,][0-9]{3})*[.,][0-9]{2}|[0-9]+[.,][0-9]{2})(?![0-9.,\-])',
  );

  static ExtractedDocumentData analyze(
    String rawText, {
    String? fallbackCategory,
  }) {
    final cleaned = rawText.trim();
    final upper = cleaned.toUpperCase();
    final lines = cleaned
        .split(RegExp(r'\r?\n'))
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final category = _detectDocumentCategory(upper, fallbackCategory);
    final currency = _detectCurrency(upper);
    final taxId = _extractTaxOrId(upper);
    final detectedDate = _extractDate(cleaned);
    final dueDate = _extractDueDate(lines, category);
    final totalAmount = _extractTotalAmount(lines);
    final vendor = _extractVendor(lines);
    final expenseCategory = _detectExpenseCategory(upper);
    final isFinancial = category == 'Facturas' ||
        category == 'Recibos' ||
        totalAmount != null;

    final hasAmount = totalAmount != null;
    final hasVendor = vendor != null && vendor.isNotEmpty;
    final hasDate = detectedDate != null;

    final String confidence;
    if (isFinancial && hasAmount && hasVendor && hasDate) {
      confidence = 'alta';
    } else if ((isFinancial && hasAmount) || (!isFinancial && cleaned.length > 35)) {
      confidence = 'media';
    } else {
      confidence = 'baja';
    }

    final needsReview = confidence != 'alta';
    final suggestedTitle = _buildSuggestedTitle(
      category: category,
      vendor: vendor,
      date: detectedDate,
    );
    final reminderTitle = _buildReminderTitle(category, vendor);

    return ExtractedDocumentData(
      rawText: cleaned,
      suggestedCategory: category,
      suggestedTitle: suggestedTitle,
      vendor: vendor,
      taxId: taxId,
      detectedDate: detectedDate,
      dueDate: dueDate,
      suggestedReminderTitle: reminderTitle,
      currency: currency,
      totalAmount: totalAmount,
      expenseCategory: expenseCategory,
      isFinancialDocument: isFinancial,
      confidence: confidence,
      needsReview: needsReview,
    );
  }

  static String _detectDocumentCategory(String upper, String? fallback) {
    if (upper.isEmpty) return fallback ?? 'Otros';

    if (upper.contains('RENIEC') ||
        upper.contains('DOCUMENTO NACIONAL DE IDENTIDAD') ||
        upper.contains('CÉDULA') ||
        upper.contains('CEDULA') ||
        upper.contains('PASAPORTE') ||
        upper.contains('CARNET DE EXTRANJER')) {
      return 'Identidad';
    }

    if (upper.contains('SEDAPAL') ||
        upper.contains('LUZ DEL SUR') ||
        upper.contains('ENEL') ||
        upper.contains('PLUZ') ||
        upper.contains('CALIDDA') ||
        upper.contains('CÁLIDDA') ||
        upper.contains('SUMINISTRO') ||
        upper.contains('RECIBO')) {
      return 'Recibos';
    }

    if (upper.contains('FACTURA') ||
        upper.contains('BOLETA DE VENTA') ||
        upper.contains('BOLETA ELECTR') ||
        upper.contains('COMPROBANTE DE PAGO') ||
        upper.contains('IGV') ||
        upper.contains('I.G.V') ||
        upper.contains('RUC')) {
      return 'Facturas';
    }

    if (upper.contains('TICKET') ||
        upper.contains('VOUCHER') ||
        upper.contains('OPERACION') ||
        upper.contains('TOTAL A PAGAR') ||
        upper.contains('IMPORTE TOTAL')) {
      return 'Recibos';
    }

    if (upper.contains('CONTRATO') ||
        upper.contains('CLÁUSULA') ||
        upper.contains('CLAUSULA') ||
        upper.contains('ARRENDAMIENTO') ||
        upper.contains('ACUERDO DE')) {
      return 'Contratos';
    }

    return fallback ?? 'Otros';
  }

  static String _detectCurrency(String upper) {
    if (upper.contains('S/') ||
        upper.contains('S/.') ||
        upper.contains('PEN') ||
        upper.contains('SOLES')) {
      return 'PEN';
    }
    if (upper.contains('USD') ||
        upper.contains('US\$') ||
        upper.contains('DOLARES') ||
        upper.contains('DÓLARES')) {
      return 'USD';
    }
    if (upper.contains('EUR') || upper.contains('€')) {
      return 'EUR';
    }
    if (upper.contains('\$')) {
      return 'USD';
    }
    return 'PEN';
  }

  static String? _extractTaxOrId(String upper) {
    final rucMatch = RegExp(
      r'(?:R\.?U\.?C\.?|N\.?I\.?T\.?|R\.?F\.?C\.?)[:\s#\-]*([0-9]{8,13})',
    ).firstMatch(upper);
    if (rucMatch != null) return rucMatch.group(1);

    final peruRuc = RegExp(r'\b((?:10|20)[0-9]{9})\b').firstMatch(upper);
    if (peruRuc != null) return peruRuc.group(1);

    final dniMatch = RegExp(r'D\.?N\.?I\.?[:\s#\-]*([0-9]{8})\b').firstMatch(upper);
    if (dniMatch != null) return dniMatch.group(1);

    return null;
  }

  static List<DateTime> _extractAllDates(String text) {
    final found = <DateTime>[];
    for (final m in _dmyDateRegex.allMatches(text)) {
      final day = int.parse(m.group(1)!);
      final month = int.parse(m.group(2)!);
      var year = int.parse(m.group(3)!);
      if (year < 100) year += 2000;
      if (year >= 2000 && year <= 2100) {
        found.add(DateTime(year, month, day));
      }
    }
    for (final m in _ymdDateRegex.allMatches(text)) {
      final year = int.parse(m.group(1)!);
      final month = int.parse(m.group(2)!);
      final day = int.parse(m.group(3)!);
      if (year >= 2000 && year <= 2100) {
        found.add(DateTime(year, month, day));
      }
    }
    return found;
  }

  static DateTime? _extractDate(String text) {
    final all = _extractAllDates(text);
    if (all.isEmpty) return null;
    return all.first;
  }

  static DateTime? _extractDueDate(List<String> lines, String category) {
    const dueKeywords = [
      'VENCIMIENTO',
      'FECHA DE VENC',
      'VENCE',
      'ULTIMO DIA',
      'ÚLTIMO DÍA',
      'FECHA LIMITE',
      'FECHA LÍMITE',
      'CADUCIDAD',
      'CADUCA',
      'VALIDO HASTA',
      'VÁLIDO HASTA',
      'VIGENCIA HASTA',
      'FIN DE CONTRATO',
      'FINALIZACION',
      'FINALIZACIÓN',
      'RENOVACION',
      'RENOVACIÓN',
      'GARANTIA',
      'GARANTÍA',
      'PAGO HASTA',
    ];

    for (var i = 0; i < lines.length; i++) {
      final upper = lines[i].toUpperCase();
      if (!dueKeywords.any(upper.contains)) continue;

      final sameLineDates = _extractAllDates(lines[i]);
      if (sameLineDates.isNotEmpty) return sameLineDates.last;

      if (i + 1 < lines.length) {
        final nextDates = _extractAllDates(lines[i + 1]);
        if (nextDates.isNotEmpty) return nextDates.first;
      }
    }

    if (category == 'Recibos' ||
        category == 'Identidad' ||
        category == 'Contratos') {
      final all = _extractAllDates(lines.join('\n'))
        ..sort((a, b) => a.compareTo(b));
      if (all.length >= 2 && all.last.isAfter(all.first)) {
        return all.last;
      }
    }

    return null;
  }

  static String _buildReminderTitle(String category, String? vendor) {
    if (category == 'Identidad') return 'Caducidad de documento de identidad';
    if (category == 'Contratos') {
      return vendor != null && vendor.isNotEmpty
          ? 'Renovación contrato • $vendor'
          : 'Vencimiento de contrato';
    }
    if (vendor != null && vendor.isNotEmpty) {
      return 'Vencimiento $vendor';
    }
    return 'Vencimiento $category';
  }

  static double? _parseNumber(String raw) {
    var clean = raw.replaceAll(RegExp(r'[^0-9.,]'), '');
    if (clean.isEmpty) return null;

    final hasComma = clean.contains(',');
    final hasDot = clean.contains('.');

    if (hasComma && hasDot) {
      if (clean.lastIndexOf(',') > clean.lastIndexOf('.')) {
        clean = clean.replaceAll('.', '').replaceAll(',', '.');
      } else {
        clean = clean.replaceAll(',', '');
      }
    } else if (hasComma) {
      final parts = clean.split(',');
      if (parts.length == 2 && parts.last.length <= 2) {
        clean = '${parts.first}.${parts.last}';
      } else {
        clean = clean.replaceAll(',', '');
      }
    }

    final value = double.tryParse(clean);
    if (value == null || value <= 0 || value > 9999999) return null;
    return value;
  }

  static String _sanitizeForAmounts(String line) {
    return line
        .replaceAll(_dmyDateRegex, ' ')
        .replaceAll(_ymdDateRegex, ' ')
        .replaceAll(_timeRegex, ' ')
        .replaceAll(_percentRegex, ' ')
        .replaceAll(_unitRegex, ' ');
  }

  static bool _isExcludedLine(String upper) {
    const blocked = [
      'SUBTOTAL',
      'SUB TOTAL',
      'SUB-TOTAL',
      'VUELTO',
      'CAMBIO',
      'EFECTIVO',
      'OP. GRAVADA',
      'OP. EXONERADA',
      'OP. INAFECTA',
      'EXONERADA',
      'INAFECTA',
      'GRAVADA',
      'IGV',
      'I.G.V',
      'REDONDEO',
      'TARIFA',
      'SUBSIDIO',
      'DESCUENTO',
      'DSCTO',
      'DSTO',
      'DCTO',
      'DESC.',
      'P.UNIT',
      'P. UNIT',
      'P UNIT',
      'PRECIO UNIT',
      'RESOLUCION',
      'RESOLUCIÓN',
      'PORCENTAJE',
      'SALDO ANTERIOR',
      'CONSUMO',
      'LECTURA',
      'ESTRUCTURA TARIFARIA',
    ];
    if (blocked.any(upper.contains)) return true;

    final trimmed = upper.trim();
    if (trimmed.startsWith('SOLES') && !trimmed.contains('TOTAL')) {
      return true;
    }
    return false;
  }

  static int _totalLabelPriority(String upper) {
    if (_isExcludedLine(upper)) return 0;

    const tier1 = [
      'IMPORTE TOTAL A PAGAR',
      'MONTO TOTAL A PAGAR',
      'TOTAL A PAGAR',
      'NETO A PAGAR',
      'TOTAL DEL MES',
      'TOTAL RECIBO',
      'TOTAL A CANCELAR',
      'IMPORTE A PAGAR',
      'TOTAL FACTURADO',
    ];
    if (tier1.any(upper.contains)) return 100;

    const tier2 = [
      'IMPORTE TOTAL',
      'MONTO TOTAL',
      'TOTAL GENERAL',
      'TOTAL VENTA',
      'TOTAL FACTURA',
      'TOTAL BOLETA',
      'TOTAL COMPROBANTE',
      'VALOR TOTAL',
    ];
    if (tier2.any(upper.contains)) return 85;

    if (upper.contains('TOTAL') ||
        upper.contains('T0TAL') ||
        RegExp(r'\b[1I]OTAL\b').hasMatch(upper)) {
      return 70;
    }
    return 0;
  }

  static (double, bool)? _extractLineAmount(String rawLine) {
    final sanitized = _sanitizeForAmounts(rawLine);

    final currMatches = _currencyAmountRegex.allMatches(sanitized).toList();
    if (currMatches.isNotEmpty) {
      final parsed = _parseNumber(currMatches.last.group(1)!);
      if (parsed != null) return (parsed, true);
    }

    final plainMatches = _plainAmountRegex.allMatches(sanitized).toList();
    if (plainMatches.isNotEmpty) {
      final parsed = _parseNumber(plainMatches.last.group(1)!);
      if (parsed != null) return (parsed, false);
    }

    return null;
  }

  static double? _extractTotalAmount(List<String> lines) {
    final candidates = <_AmountCandidate>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final upper = line.toUpperCase();
      final priority = _totalLabelPriority(upper);

      if (priority > 0) {
        final sameLine = _extractLineAmount(line);
        if (sameLine != null) {
          candidates.add(
            _AmountCandidate(
              amount: sameLine.$1,
              priority: priority,
              hasCurrency: sameLine.$2,
              lineIndex: i,
            ),
          );
          continue;
        }

        for (var offset = 1; offset <= 2 && (i + offset) < lines.length; offset++) {
          final nextLine = lines[i + offset];
          if (_isExcludedLine(nextLine.toUpperCase())) break;
          final nextMatch = _extractLineAmount(nextLine);
          if (nextMatch != null) {
            candidates.add(
              _AmountCandidate(
                amount: nextMatch.$1,
                priority: priority - (offset * 3),
                hasCurrency: nextMatch.$2,
                lineIndex: i + offset,
              ),
            );
            break;
          }
        }
      } else if (!_isExcludedLine(upper)) {
        final sanitized = _sanitizeForAmounts(line);
        final currMatches = _currencyAmountRegex.allMatches(sanitized).toList();
        if (currMatches.isNotEmpty) {
          final parsed = _parseNumber(currMatches.last.group(1)!);
          if (parsed != null) {
            final hasAsterisks = line.contains('*');
            candidates.add(
              _AmountCandidate(
                amount: parsed,
                priority: hasAsterisks ? 65 : 45,
                hasCurrency: true,
                lineIndex: i,
              ),
            );
          }
        }
      }
    }

    if (candidates.isNotEmpty) {
      candidates.sort((a, b) {
        final byPriority = b.priority.compareTo(a.priority);
        if (byPriority != 0) return byPriority;
        if (a.hasCurrency != b.hasCurrency) {
          return b.hasCurrency ? 1 : -1;
        }
        return b.lineIndex.compareTo(a.lineIndex);
      });
      return candidates.first.amount;
    }

    double? maxDecimal;
    for (final line in lines) {
      final upper = line.toUpperCase();
      if (_isExcludedLine(upper)) continue;
      final sanitized = _sanitizeForAmounts(line);
      for (final match in _plainAmountRegex.allMatches(sanitized)) {
        final parsed = _parseNumber(match.group(1)!);
        if (parsed != null && (maxDecimal == null || parsed > maxDecimal)) {
          maxDecimal = parsed;
        }
      }
    }
    return maxDecimal;
  }

  static String? _extractVendor(List<String> lines) {
    const ignored = [
      'FACTURA',
      'BOLETA',
      'RECIBO',
      'TICKET',
      'COMPROBANTE',
      'RUC',
      'FECHA',
      'DIRECCION',
      'DIRECCIÓN',
      'TELEFONO',
      'TELÉFONO',
      'CLIENTE',
      'SEÑOR',
      'DOCUMENTO',
      'ELECTRONICA',
      'ELECTRÓNICA',
    ];

    for (final line in lines.take(7)) {
      if (line.length < 3 || line.length > 52) continue;
      final upper = line.toUpperCase();
      final hasLetters = RegExp(r'[A-ZÁÉÍÓÚÑ]').hasMatch(upper);
      if (!hasLetters) continue;
      final isIgnored = ignored.any((word) => upper.startsWith(word));
      if (isIgnored) continue;
      if (RegExp(r'^[0-9\-\/\.\s:]+$').hasMatch(line)) continue;
      return line;
    }
    return null;
  }

  static String _detectExpenseCategory(String upper) {
    if (upper.contains('CLÍNICA') ||
        upper.contains('CLINICA') ||
        upper.contains('LABORATORIO') ||
        upper.contains('FARMACIA') ||
        upper.contains('BOTICA') ||
        upper.contains('INKAFARMA') ||
        upper.contains('MIFARMA') ||
        upper.contains('MEDIC') ||
        upper.contains('DOCTOR') ||
        upper.contains('DR.') ||
        upper.contains('RESONANCIA') ||
        upper.contains('TOMOGRAF')) {
      return 'Salud';
    }
    if (upper.contains('RESTAUR') ||
        upper.contains('CAFE') ||
        upper.contains('CAFÉ') ||
        upper.contains('MARKET') ||
        upper.contains('PLAZA VEA') ||
        upper.contains('TOTTUS') ||
        upper.contains('METRO') ||
        upper.contains('WONG') ||
        upper.contains('TAMBO') ||
        upper.contains('MASS') ||
        upper.contains('HARD DISCOUNT') ||
        upper.contains('POLLER') ||
        upper.contains('PANADER')) {
      return 'Alimentación';
    }
    if (upper.contains('ENEL') ||
        upper.contains('LUZ DEL SUR') ||
        upper.contains('PLUZ') ||
        upper.contains('SEDAPAL') ||
        upper.contains('CALIDDA') ||
        upper.contains('CÁLIDDA') ||
        upper.contains('CLARO') ||
        upper.contains('MOVISTAR') ||
        upper.contains('ENTEL') ||
        upper.contains('BITEL') ||
        upper.contains('INTERNET') ||
        upper.contains('ENERGIA') ||
        upper.contains('AGUA')) {
      return 'Servicios';
    }
    if (upper.contains('GRIFO') ||
        upper.contains('COMBUSTIBLE') ||
        upper.contains('GASOLINA') ||
        upper.contains('PRIMAX') ||
        upper.contains('REPSOL') ||
        upper.contains('PEAJE') ||
        upper.contains('TAXI') ||
        upper.contains('UBER') ||
        upper.contains('PASAJE')) {
      return 'Transporte';
    }
    if (upper.contains('LIBRER') ||
        upper.contains('IMPRENTA') ||
        upper.contains('FERRETER') ||
        upper.contains('OFICINA') ||
        upper.contains('SOFTWARE') ||
        upper.contains('SERVICIOS PROFESIONALES')) {
      return 'Trabajo';
    }
    return 'Compras';
  }

  static String _buildSuggestedTitle({
    required String category,
    required String? vendor,
    required DateTime? date,
  }) {
    final dt = date ?? DateTime.now();
    final stamp =
        '${dt.day.toString().padLeft(2, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.year}';
    if (vendor != null && vendor.isNotEmpty) {
      final cleanVendor = vendor
          .replaceAll(RegExp(r'[^\w\sÁÉÍÓÚáéíóúÑñ\-]'), '')
          .trim();
      final shortVendor = cleanVendor.length > 24
          ? cleanVendor.substring(0, 24).trim()
          : cleanVendor;
      if (shortVendor.isNotEmpty) {
        return '${shortVendor}_$stamp';
      }
    }
    final prefix = category == 'Otros' ? 'Documento' : category;
    return '${prefix}_$stamp';
  }
}
