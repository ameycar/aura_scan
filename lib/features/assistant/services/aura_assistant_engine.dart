import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../documents/models/aura_document.dart';
import '../../documents/providers/documents_provider.dart';
import '../../finance/models/finance_transaction.dart';
import '../../finance/providers/finance_provider.dart';
import '../../inventory/models/inventory_item.dart';
import '../../radar/models/radar_alert.dart';
import '../../settings/providers/preferences_provider.dart';

class AssistantAction {
  const AssistantAction({
    required this.label,
    required this.route,
    this.isGoRoute = false,
  });

  final String label;
  final String route;
  final bool isGoRoute;
}

class AssistantMessage {
  const AssistantMessage({
    required this.isUser,
    required this.text,
    required this.timestamp,
    this.sources = const [],
    this.actions = const [],
    this.fromCloud = false,
  });

  final bool isUser;
  final String text;
  final DateTime timestamp;
  final List<AuraDocument> sources;
  final List<AssistantAction> actions;
  final bool fromCloud;
}

class AuraAssistantEngine {
  static const List<String> quickPrompts = [
    '¿Qué falta reponer?',
    '¿Qué vence pronto?',
    '¿Cuánto vendí hoy?',
    'Resumen de mi negocio',
    '¿Cuánto gasté este mes?',
    'Valor de mi inventario',
    'Resumen de mi bóveda',
  ];

  static Future<AssistantMessage> answerSmart({
    required String query,
    required List<AuraDocument> documents,
    required List<FinanceTransaction> transactions,
    required List<InventoryItem> inventoryItems,
    required List<InventoryMovement> kardexMovements,
    required List<RadarAlert> radarAlerts,
    required int countHistoryTotal,
    required AppPreferences preferences,
  }) async {
    final localReply = answerLocal(
      query: query,
      documents: documents,
      transactions: transactions,
      inventoryItems: inventoryItems,
      kardexMovements: kardexMovements,
      radarAlerts: radarAlerts,
      countHistoryTotal: countHistoryTotal,
      preferences: preferences,
    );

    // Si la consulta fue respondida con datos locales directos o no hay IA online activa, devolvemos al instante.
    if (localReply != null ||
        !preferences.onlineAiEnabled ||
        !preferences.hasAnyVisionBackend) {
      return localReply ??
          _searchDocumentsFallback(
            query: query,
            documents: documents,
          );
    }

    // Modo Híbrido: consulta abierta apoyada en contexto resumido local
    final cloudText = await _askHybridCloud(
      query: query,
      documents: documents,
      transactions: transactions,
      inventoryItems: inventoryItems,
      kardexMovements: kardexMovements,
      radarAlerts: radarAlerts,
      countHistoryTotal: countHistoryTotal,
      preferences: preferences,
    );

    if (cloudText != null && cloudText.trim().isNotEmpty) {
      return AssistantMessage(
        isUser: false,
        timestamp: DateTime.now(),
        text: cloudText.trim(),
        fromCloud: true,
      );
    }

    return _searchDocumentsFallback(
      query: query,
      documents: documents,
    );
  }

  static AssistantMessage? answerLocal({
    required String query,
    required List<AuraDocument> documents,
    required List<FinanceTransaction> transactions,
    required List<InventoryItem> inventoryItems,
    required List<InventoryMovement> kardexMovements,
    required List<RadarAlert> radarAlerts,
    required int countHistoryTotal,
    required AppPreferences preferences,
  }) {
    final clean = query.trim();
    final lower = clean.toLowerCase();
    final now = DateTime.now();
    final sym = preferences.currencySymbol;

    // 1. Resumen ejecutivo completo del negocio / app
    if (_matchesAny(lower, [
      'resumen de mi negocio',
      'resumen general',
      'resumen del dia',
      'resumen del día',
      'como voy',
      'cómo voy',
      'estado general',
    ])) {
      final month = computeFinanceSummary(transactions, FinancePeriod.month);
      final lowStock = inventoryItems.where((i) => i.isLowStock).length;
      final invValue =
          inventoryItems.fold<double>(0.0, (s, i) => s + i.totalValue);
      final invProfit =
          inventoryItems.fold<double>(0.0, (s, i) => s + i.totalProfit);
      final activeAlerts = radarAlerts.where((a) => !a.isCompleted).toList();
      final urgentAlerts =
          activeAlerts.where((a) => a.urgency == RadarUrgency.urgent).length;

      final b = StringBuffer()
        ..writeln(
          preferences.businessName.isNotEmpty
              ? 'Resumen general — ${preferences.businessName}:'
              : 'Resumen general de AURA SCAN:',
        )
        ..writeln()
        ..writeln('• Finanzas (este mes):')
        ..writeln(
          '  Ingresos: $sym ${month.totalIncome.toStringAsFixed(2)} | Gastos: $sym ${month.totalExpenses.toStringAsFixed(2)} | Balance: $sym ${month.balance.toStringAsFixed(2)}',
        )
        ..writeln('• Inventario Pro:')
        ..writeln(
          '  ${inventoryItems.length} productos ($lowStock con stock bajo) | Valor venta: $sym ${invValue.toStringAsFixed(2)} | Ganancia est.: $sym ${invProfit.toStringAsFixed(2)}',
        )
        ..writeln('• AURA RADAR:')
        ..writeln(
          '  ${activeAlerts.length} alertas activas ($urgentAlerts urgentes)',
        )
        ..writeln('• Bóveda y Conteos:')
        ..writeln(
          '  ${documents.length} documentos (${formatTotalStorage(documents)}) | $countHistoryTotal conteos en AURA COUNT',
        );

      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text: b.toString().trim(),
        actions: const [
          AssistantAction(label: 'Abrir Inventario', route: '/inventory'),
          AssistantAction(
            label: 'Ver Finanzas',
            route: '/finance',
            isGoRoute: true,
          ),
          AssistantAction(label: 'Ver AURA RADAR', route: '/radar'),
        ],
      );
    }

    // 2. Vencimientos y AURA RADAR (incluye productos por vencer)
    if (_matchesAny(lower, [
      'vence',
      'vencim',
      'radar',
      'caduc',
      'renov',
      'recordatorio',
      'alerta',
    ])) {
      final alerts = radarAlerts.where((a) => !a.isCompleted).toList();
      final expiringItems = inventoryItems
          .where((i) => i.isExpired || i.isExpiringSoon)
          .toList();

      if (alerts.isEmpty && expiringItems.isEmpty) {
        return AssistantMessage(
          isUser: false,
          timestamp: now,
          text:
              'No tienes vencimientos activos en AURA RADAR ni productos próximos a vencer en Inventario.',
          actions: const [
            AssistantAction(label: 'Abrir AURA RADAR', route: '/radar'),
          ],
        );
      }

      final urgent =
          alerts.where((a) => a.urgency == RadarUrgency.urgent).length;
      final upcoming =
          alerts.where((a) => a.urgency == RadarUrgency.upcoming).length;

      final b = StringBuffer()
        ..writeln(
          'AURA RADAR (${alerts.length} activos • $urgent urgentes, $upcoming próximos):',
        );
      for (final a in alerts.take(5)) {
        b.writeln(
          '• ${a.title} (${a.category}) — ${a.formattedDueDate} (${a.statusLabel})',
        );
      }
      if (expiringItems.isNotEmpty) {
        b.writeln('\nEn Inventario (${expiringItems.length} por vencer/vencidos):');
        for (final it in expiringItems.take(4)) {
          b.writeln(
            '• ${it.name} (${it.quantity} ${it.unit}) — ${it.expiryBadgeLabel}',
          );
        }
      }

      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text: b.toString().trim(),
        actions: const [
          AssistantAction(label: 'Abrir AURA RADAR', route: '/radar'),
          AssistantAction(label: 'Ir a Inventario', route: '/inventory'),
        ],
      );
    }

    // 3. Ventas de hoy / movimientos recientes de Kardex y Finanzas
    if (_matchesAny(lower, ['vend', 'venta', 'hoy']) &&
        _matchesAny(lower, ['hoy', 'vend', 'kardex', 'cuanto', 'cuánto'])) {
      final todayStart = DateTime(now.year, now.month, now.day);
      final todaySalesMovs = kardexMovements
          .where(
            (m) =>
                m.type == MovementType.sale &&
                !m.createdAt.isBefore(todayStart),
          )
          .toList();
      final todayIncomeTxs = transactions
          .where((t) => !t.isExpense && !t.date.isBefore(todayStart))
          .toList();

      final totalTodayIncome =
          todayIncomeTxs.fold<double>(0.0, (s, t) => s + t.amount);
      final totalUnitsSold =
          todaySalesMovs.fold<int>(0, (s, m) => s + m.delta.abs());

      final b = StringBuffer()..writeln('Actividad de ventas hoy:');
      b.writeln(
        '• Ingresos registrados en Finanzas hoy: $sym ${totalTodayIncome.toStringAsFixed(2)} (${todayIncomeTxs.length} mov.)',
      );
      b.writeln(
        '• Salidas por venta en Kardex hoy: $totalUnitsSold unidades (${todaySalesMovs.length} registros)',
      );

      if (todaySalesMovs.isNotEmpty) {
        b.writeln('\nÚltimas salidas de hoy:');
        for (final m in todaySalesMovs.take(4)) {
          b.writeln(
            '• ${m.itemName} (${m.signedDelta}) — ${m.formattedDate.split(' ').last}',
          );
        }
      }

      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text: b.toString().trim(),
        actions: const [
          AssistantAction(label: 'Ver Kardex', route: '/inventory'),
          AssistantAction(
            label: 'Ver Finanzas',
            route: '/finance',
            isGoRoute: true,
          ),
        ],
      );
    }

    // 4. Stock bajo / reposición / inventario / kardex / ganancia
    if (_matchesAny(lower, [
      'reponer',
      'stock',
      'inventario',
      'almacen',
      'almacén',
      'kardex',
      'producto',
      'ganancia',
      'margen',
      'capital',
    ])) {
      if (inventoryItems.isEmpty) {
        return AssistantMessage(
          isUser: false,
          timestamp: now,
          text:
              'Tu Inventario Pro aún no tiene productos registrados. Agrega ítems o escanea un código de barras/QR desde Inventario.',
          actions: const [
            AssistantAction(label: 'Abrir Inventario', route: '/inventory'),
          ],
        );
      }

      final lowItems = inventoryItems.where((i) => i.isLowStock).toList();
      final wantsLowOnly = _matchesAny(lower, ['reponer', 'bajo', 'falta', 'agot']);

      if (wantsLowOnly) {
        if (lowItems.isEmpty) {
          return AssistantMessage(
            isUser: false,
            timestamp: now,
            text:
                'Todo bien en almacén: ninguno de tus ${inventoryItems.length} productos está por debajo del stock mínimo.',
            actions: const [
              AssistantAction(label: 'Abrir Inventario', route: '/inventory'),
            ],
          );
        }
        final b = StringBuffer()
          ..writeln(
            'Productos para reponer (${lowItems.length} con stock bajo):',
          );
        for (final it in lowItems.take(8)) {
          b.writeln(
            '• ${it.name}: ${it.quantity} ${it.unit} (mín. ${it.minStock})${it.supplier.isNotEmpty ? ' • Prov.: ${it.supplier}' : ''}',
          );
        }
        return AssistantMessage(
          isUser: false,
          timestamp: now,
          text: b.toString().trim(),
          actions: const [
            AssistantAction(label: 'Abrir Inventario', route: '/inventory'),
          ],
        );
      }

      if (lower.contains('kardex')) {
        if (kardexMovements.isEmpty) {
          return AssistantMessage(
            isUser: false,
            timestamp: now,
            text: 'Aún no hay movimientos registrados en el Kardex.',
            actions: const [
              AssistantAction(label: 'Abrir Inventario', route: '/inventory'),
            ],
          );
        }
        final b = StringBuffer()
          ..writeln('Últimos movimientos de Kardex (${kardexMovements.length} totales):');
        for (final m in kardexMovements.take(6)) {
          b.writeln(
            '• ${m.itemName} (${m.signedDelta}) • ${m.type.label} (${m.previousQty}→${m.newQty}) — ${m.formattedDate}',
          );
        }
        return AssistantMessage(
          isUser: false,
          timestamp: now,
          text: b.toString().trim(),
          actions: const [
            AssistantAction(label: 'Abrir Kardex', route: '/inventory'),
          ],
        );
      }

      final totalUnits = inventoryItems.fold<int>(0, (s, i) => s + i.quantity);
      final totalCost =
          inventoryItems.fold<double>(0.0, (s, i) => s + i.totalCost);
      final totalSale =
          inventoryItems.fold<double>(0.0, (s, i) => s + i.totalValue);
      final totalProfit =
          inventoryItems.fold<double>(0.0, (s, i) => s + i.totalProfit);

      final b = StringBuffer()
        ..writeln('Estado actual de AURA INVENTORY Pro:')
        ..writeln('• Productos: ${inventoryItems.length} ($totalUnits unidades)')
        ..writeln('• Capital invertido (costo): $sym ${totalCost.toStringAsFixed(2)}')
        ..writeln('• Valor de venta total: $sym ${totalSale.toStringAsFixed(2)}')
        ..writeln('• Ganancia estimada: $sym ${totalProfit.toStringAsFixed(2)}')
        ..writeln('• Stock bajo: ${lowItems.length} productos')
        ..writeln('• Movimientos en Kardex: ${kardexMovements.length}');

      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text: b.toString().trim(),
        actions: const [
          AssistantAction(label: 'Abrir Inventario', route: '/inventory'),
        ],
      );
    }

    // 5. Finanzas (gastos, ingresos, balance, categorías)
    if (_matchesAny(lower, [
      'gast',
      'ingres',
      'balance',
      'dinero',
      'cuanto',
      'cuánto',
      'finanz',
      'mes',
      'categor',
    ])) {
      final summary = computeFinanceSummary(transactions, FinancePeriod.month);
      if (summary.filteredTransactions.isEmpty) {
        return AssistantMessage(
          isUser: false,
          timestamp: now,
          text:
              'Aún no tienes movimientos confirmados este mes.\n\nPuedes registrar ventas/compras desde Inventario o escanear una factura/recibo activando "Registrar en Finanzas".',
          actions: const [
            AssistantAction(
              label: 'Ir a Finanzas',
              route: '/finance',
              isGoRoute: true,
            ),
          ],
        );
      }

      final topCategory = summary.categoryExpenses.isNotEmpty
          ? summary.categoryExpenses.entries.first
          : null;

      final linkedDocs = <AuraDocument>[];
      for (final tx in summary.filteredTransactions) {
        if (tx.documentId == null) continue;
        for (final doc in documents) {
          if (doc.id == tx.documentId && !linkedDocs.any((d) => d.id == doc.id)) {
            linkedDocs.add(doc);
          }
        }
      }

      final buffer = StringBuffer()
        ..writeln('Resumen financiero de este mes (100 % local):')
        ..writeln('• Gastos: $sym ${summary.totalExpenses.toStringAsFixed(2)}')
        ..writeln('• Ingresos: $sym ${summary.totalIncome.toStringAsFixed(2)}')
        ..writeln('• Balance: $sym ${summary.balance.toStringAsFixed(2)}')
        ..writeln('• Movimientos: ${summary.filteredTransactions.length}');

      if (topCategory != null) {
        buffer.writeln(
          '\nMayor gasto por categoría: ${topCategory.key} ($sym ${topCategory.value.toStringAsFixed(2)}).',
        );
      }

      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text: buffer.toString().trim(),
        sources: linkedDocs.take(4).toList(),
        actions: const [
          AssistantAction(
            label: 'Abrir Finanzas',
            route: '/finance',
            isGoRoute: true,
          ),
        ],
      );
    }

    // 6. Bóveda y almacenamiento
    if (_matchesAny(lower, [
      'resumen',
      'bóveda',
      'boveda',
      'espacio',
      'cuantos documentos',
      'cuántos documentos',
      'almacenamiento',
    ])) {
      final totalStorage = formatTotalStorage(documents);
      final ocrCount =
          documents.where((d) => d.ocrText.trim().isNotEmpty).length;

      final byCat = <String, int>{};
      for (final doc in documents) {
        byCat[doc.category] = (byCat[doc.category] ?? 0) + 1;
      }

      final catSummary = byCat.isEmpty
          ? 'Ninguna todavía.'
          : byCat.entries.map((e) => '${e.key}: ${e.value}').join(' • ');

      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text: 'Estado actual de tu bóveda local:\n'
            '• Documentos guardados: ${documents.length}\n'
            '• Indexados con OCR: $ocrCount\n'
            '• Espacio ocupado: $totalStorage\n'
            '• Por carpeta: $catSummary',
        sources: documents.take(3).toList(),
        actions: const [
          AssistantAction(
            label: 'Abrir Bóveda',
            route: '/documents',
            isGoRoute: true,
          ),
        ],
      );
    }

    // 7. Búsqueda puntual de un producto por nombre o SKU
    for (final it in inventoryItems) {
      final nameLow = it.name.toLowerCase();
      final codeLow = it.code.toLowerCase();
      if ((nameLow.length >= 3 && lower.contains(nameLow)) ||
          (codeLow.length >= 3 && lower.contains(codeLow))) {
        return AssistantMessage(
          isUser: false,
          timestamp: now,
          text: 'Producto encontrado en Inventario:\n'
              '• ${it.name}${it.code.isNotEmpty ? ' (SKU: ${it.code})' : ''}\n'
              '• Stock actual: ${it.quantity} ${it.unit} (mín. ${it.minStock})\n'
              '• Precio venta: $sym ${it.unitPrice.toStringAsFixed(2)}'
              '${it.hasCost ? ' | Costo: $sym ${it.costPrice.toStringAsFixed(2)} | Margen: ${it.marginPercent.toStringAsFixed(0)}%' : ''}'
              '${it.location.isNotEmpty ? '\n• Ubicación: ${it.location}' : ''}'
              '${it.expiryDate != null ? '\n• Vencimiento: ${it.expiryBadgeLabel}' : ''}',
          actions: const [
            AssistantAction(label: 'Abrir Inventario', route: '/inventory'),
          ],
        );
      }
    }

    return null;
  }

  static AssistantMessage _searchDocumentsFallback({
    required String query,
    required List<AuraDocument> documents,
  }) {
    final clean = query.trim();
    final lower = clean.toLowerCase();
    final now = DateTime.now();

    final stopWords = {
      'busca',
      'buscar',
      'encuentra',
      'encontrar',
      'donde',
      'dónde',
      'esta',
      'está',
      'mis',
      'mi',
      'los',
      'las',
      'del',
      'de',
      'el',
      'la',
      'un',
      'una',
      'por',
      'con',
      'sobre',
      'documento',
      'documentos',
      'archivo',
      'archivos',
    };

    final tokens = lower
        .replaceAll(RegExp(r'[^\w\sáéíóúñ]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2 && !stopWords.contains(w))
        .toList();

    if (documents.isEmpty) {
      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text:
            'Tu bóveda aún no tiene documentos guardados. Escanea o importa tu primer archivo y podré buscar datos dentro de su texto automáticamente.',
      );
    }

    final scored = <(AuraDocument, int, String?)>[];
    for (final doc in documents) {
      var score = 0;
      String? snippet;

      final titleLow = doc.title.toLowerCase();
      final catLow = doc.category.toLowerCase();
      final ocrLow = doc.ocrText.toLowerCase();
      final dateLow = doc.formattedDate.toLowerCase();

      if (tokens.isEmpty) {
        score = 1;
      } else {
        for (final token in tokens) {
          if (titleLow.contains(token)) score += 4;
          if (catLow.contains(token)) score += 3;
          if (dateLow.contains(token)) score += 2;
          if (ocrLow.contains(token)) {
            score += 5;
            snippet ??= _extractSnippet(doc.ocrText, token);
          }
        }
      }

      if (score > 0) {
        scored.add((doc, score, snippet));
      }
    }

    scored.sort((a, b) => b.$2.compareTo(a.$2));

    if (scored.isEmpty) {
      return AssistantMessage(
        isUser: false,
        timestamp: now,
        text:
            'No encontré coincidencias para "$clean" en tus ${documents.length} documentos locales.\n\nPrueba consultando por un producto de tu inventario, tus gastos/ventas, vencimientos de AURA RADAR o una palabra que aparezca en tus documentos.',
      );
    }

    final top = scored.take(4).toList();
    final buffer = StringBuffer()
      ..writeln(
        'Encontré ${scored.length} ${scored.length == 1 ? 'documento relacionado' : 'documentos relacionados'} con "$clean":',
      );

    for (final item in top) {
      final doc = item.$1;
      final snip = item.$3;
      buffer.writeln('\n• ${doc.title} (${doc.category} • ${doc.formattedDate})');
      if (snip != null && snip.isNotEmpty) {
        buffer.writeln('  "$snip"');
      }
    }

    buffer.writeln('\nToca cualquiera de las fuentes de abajo para abrir el archivo original.');

    return AssistantMessage(
      isUser: false,
      timestamp: now,
      text: buffer.toString().trim(),
      sources: top.map((e) => e.$1).toList(),
    );
  }

  static Future<String?> _askHybridCloud({
    required String query,
    required List<AuraDocument> documents,
    required List<FinanceTransaction> transactions,
    required List<InventoryItem> inventoryItems,
    required List<InventoryMovement> kardexMovements,
    required List<RadarAlert> radarAlerts,
    required int countHistoryTotal,
    required AppPreferences preferences,
  }) async {
    final month = computeFinanceSummary(transactions, FinancePeriod.month);
    final lowItems = inventoryItems.where((i) => i.isLowStock).toList();
    final activeAlerts = radarAlerts.where((a) => !a.isCompleted).toList();
    final sym = preferences.currencySymbol;

    final contextSummary = '''
Negocio: ${preferences.businessName.isNotEmpty ? preferences.businessName : 'Usuario AURA SCAN'}
Moneda: ${preferences.currency} ($sym)
Finanzas mes: Ingresos $sym ${month.totalIncome.toStringAsFixed(2)}, Gastos $sym ${month.totalExpenses.toStringAsFixed(2)}, Balance $sym ${month.balance.toStringAsFixed(2)} (${month.filteredTransactions.length} mov.)
Inventario: ${inventoryItems.length} productos, ${lowItems.length} stock bajo (${lowItems.take(5).map((e) => '${e.name}:${e.quantity}').join(', ')}), ${kardexMovements.length} mov. Kardex
AURA RADAR: ${activeAlerts.length} alertas activas (${activeAlerts.take(4).map((e) => '${e.title}:${e.statusLabel}').join(', ')})
Bóveda: ${documents.length} documentos (${documents.take(5).map((e) => e.title).join(', ')})
AURA COUNT: $countHistoryTotal conteos guardados
''';

    try {
      // 1. AURA Cloud (Netlify)
      if (preferences.hasAuraCloudServer) {
        var base = preferences.auraCloudUrl.trim();
        while (base.endsWith('/')) {
          base = base.substring(0, base.length - 1);
        }
        final uri = Uri.parse(
          base.contains('/.netlify/functions/')
              ? base.replaceAll(RegExp(r'/aura-[a-z]+$'), '/aura-chat')
              : '$base/.netlify/functions/aura-chat',
        );
        final resp = await http
            .post(
              uri,
              headers: {
                'Content-Type': 'application/json',
                if (preferences.auraCloudToken.trim().isNotEmpty)
                  'x-aura-token': preferences.auraCloudToken.trim(),
              },
              body: jsonEncode({
                'query': query,
                'context': contextSummary,
              }),
            )
            .timeout(const Duration(seconds: 22));
        if (resp.statusCode == 200) {
          final map = jsonDecode(resp.body) as Map<String, dynamic>;
          final reply = (map['reply'] as String?)?.trim();
          if (reply != null && reply.isNotEmpty) return reply;
        }
      }

      // 2. Gemini directo (si el usuario configuró su API Key)
      if (preferences.hasGeminiApiKey) {
        final model = preferences.geminiVisionModel.trim().isNotEmpty
            ? preferences.geminiVisionModel.trim()
            : 'gemini-2.5-flash';
        final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${preferences.geminiApiKey.trim()}',
        );
        final resp = await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'contents': [
                  {
                    'parts': [
                      {
                        'text':
                            'Eres AURA AI, el asistente personal y de negocios de AURA SCAN. Responde en español, claro, conciso y accionable usando este contexto real del usuario:\n$contextSummary\nPregunta del usuario: $query',
                      },
                    ],
                  },
                ],
                'generationConfig': {
                  'temperature': 0.35,
                  'maxOutputTokens': 420,
                },
              }),
            )
            .timeout(const Duration(seconds: 22));
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final candidates = data['candidates'] as List<dynamic>?;
          if (candidates != null && candidates.isNotEmpty) {
            final parts = (candidates.first['content']?['parts'] as List<dynamic>?);
            if (parts != null && parts.isNotEmpty) {
              return (parts.first['text'] as String?)?.trim();
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static bool _matchesAny(String text, List<String> keywords) {
    return keywords.any(text.contains);
  }

  static String _extractSnippet(String fullText, String token) {
    final lower = fullText.toLowerCase();
    final idx = lower.indexOf(token);
    if (idx < 0) return '';
    final start = (idx - 35).clamp(0, fullText.length);
    final end = (idx + token.length + 55).clamp(0, fullText.length);
    final raw = fullText.substring(start, end).replaceAll(RegExp(r'\s+'), ' ').trim();
    return '${start > 0 ? '...' : ''}$raw${end < fullText.length ? '...' : ''}';
  }
}
