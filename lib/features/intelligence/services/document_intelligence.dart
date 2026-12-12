import '../models/extracted_document_data.dart';

class DocumentIntelligence {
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

    return ExtractedDocumentData(
      rawText: cleaned,
      suggestedCategory: category,
      suggestedTitle: suggestedTitle,
      vendor: vendor,
      taxId: taxId,
      detectedDate: detectedDate,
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

    if (upper.contains('FACTURA') ||
        upper.contains('BOLETA DE VENTA') ||
        upper.contains('BOLETA ELECTR') ||
        upper.contains('COMPROBANTE DE PAGO') ||
        upper.contains('IGV') ||
        upper.contains('RUC')) {
      return 'Facturas';
    }

    if (upper.contains('RECIBO') ||
        upper.contains('TICKET') ||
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

  static DateTime? _extractDate(String text) {
    final dmy = RegExp(r'\b(0?[1-9]|[12][0-9]|3[01])[/\-\.](0?[1-9]|1[0-2])[/\-\.](20\d{2}|\d{2})\b')
        .firstMatch(text);
    if (dmy != null) {
      final day = int.parse(dmy.group(1)!);
      final month = int.parse(dmy.group(2)!);
      var year = int.parse(dmy.group(3)!);
      if (year < 100) year += 2000;
      if (year >= 2000 && year <= 2100) {
        return DateTime(year, month, day);
      }
    }

    final ymd = RegExp(r'\b(20\d{2})[/\-\.](0?[1-9]|1[0-2])[/\-\.](0?[1-9]|[12][0-9]|3[01])\b')
        .firstMatch(text);
    if (ymd != null) {
      final year = int.parse(ymd.group(1)!);
      final month = int.parse(ymd.group(2)!);
      final day = int.parse(ymd.group(3)!);
      return DateTime(year, month, day);
    }
    return null;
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

  static double? _extractTotalAmount(List<String> lines) {
    final amountRegex = RegExp(r'(?:S\/\.?|US\$|\$|€)?\s*([0-9]{1,3}(?:[.,][0-9]{3})*[.,][0-9]{2}|[0-9]+[.,][0-9]{2})');

    double? labeledTotal;
    for (var i = 0; i < lines.length; i++) {
      final upper = lines[i].toUpperCase();
      final isTotalLine = (upper.contains('TOTAL') &&
              !upper.contains('SUBTOTAL') &&
              !upper.contains('SUB TOTAL') &&
              !upper.contains('OP. GRAVADA') &&
              !upper.contains('IGV')) ||
          upper.contains('IMPORTE A PAGAR') ||
          upper.contains('MONTO TOTAL') ||
          upper.contains('NETO A PAGAR');

      if (!isTotalLine) continue;

      final matches = amountRegex.allMatches(lines[i]).toList();
      if (matches.isNotEmpty) {
        final parsed = _parseNumber(matches.last.group(1)!);
        if (parsed != null) labeledTotal = parsed;
      } else if (i + 1 < lines.length) {
        final nextMatches = amountRegex.allMatches(lines[i + 1]).toList();
        if (nextMatches.isNotEmpty) {
          final parsed = _parseNumber(nextMatches.last.group(1)!);
          if (parsed != null) labeledTotal = parsed;
        }
      }
    }

    if (labeledTotal != null) return labeledTotal;

    // Respaldo: mayor importe con decimales presente en el comprobante
    double? maxDecimal;
    for (final line in lines) {
      for (final match in amountRegex.allMatches(line)) {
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
        upper.contains('POLLER') ||
        upper.contains('PANADER')) {
      return 'Alimentación';
    }
    if (upper.contains('ENEL') ||
        upper.contains('LUZ DEL SUR') ||
        upper.contains('PLUZ') ||
        upper.contains('SEDAPAL') ||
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
