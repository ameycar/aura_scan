import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_theme.dart';
import '../documents/providers/documents_provider.dart';
import '../finance/providers/finance_provider.dart';
import '../radar/models/radar_alert.dart';
import '../radar/providers/radar_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'services/aura_assistant_engine.dart';

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final List<AssistantMessage> _messages;

  @override
  void initState() {
    super.initState();
    _messages = [
      AssistantMessage(
        isUser: false,
        timestamp: DateTime.now(),
        text:
            'Hola, soy AURA AI local. Puedo consultar tus documentos indexados con OCR, tus movimientos financieros y tus alertas de AURA RADAR sin enviar ningún dato fuera de tu dispositivo.\n\n¿Qué deseas consultar hoy?',
      ),
    ];
  }

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  AssistantMessage? _tryAnswerRadarQuery(String query) {
    final lower = query.toLowerCase();
    final isRadarQuery = lower.contains('vence') ||
        lower.contains('vencim') ||
        lower.contains('radar') ||
        lower.contains('caduc') ||
        lower.contains('renov') ||
        lower.contains('recordatorio') ||
        lower.contains('alerta');
    if (!isRadarQuery) return null;

    final alerts =
        ref.read(radarProvider).where((a) => !a.isCompleted).toList();
    if (alerts.isEmpty) {
      return AssistantMessage(
        isUser: false,
        timestamp: DateTime.now(),
        text:
            'No tienes vencimientos activos en AURA RADAR. Al escanear un recibo, contrato o DNI puedes activar el recordatorio local desde la pantalla Revisar.',
      );
    }

    final urgent =
        alerts.where((a) => a.urgency == RadarUrgency.urgent).length;
    final upcoming =
        alerts.where((a) => a.urgency == RadarUrgency.upcoming).length;

    final buffer = StringBuffer();
    buffer.writeln(
      'Resumen de AURA RADAR (${alerts.length} activos • $urgent urgentes, $upcoming próximos):',
    );
    buffer.writeln();
    for (final a in alerts.take(5)) {
      buffer.writeln(
        '• ${a.title} (${a.category}) — ${a.formattedDueDate} (${a.statusLabel})',
      );
    }

    return AssistantMessage(
      isUser: false,
      timestamp: DateTime.now(),
      text: buffer.toString().trim(),
    );
  }

  void _sendPrompt(String text) {
    final clean = text.trim();
    if (clean.isEmpty) return;

    final docs = ref.read(documentsProvider);
    final txs = ref.read(financeProvider);
    final prefs = ref.read(preferencesProvider);

    final userMsg = AssistantMessage(
      isUser: true,
      text: clean,
      timestamp: DateTime.now(),
    );

    final reply = _tryAnswerRadarQuery(clean) ??
        AuraAssistantEngine.answer(
          query: clean,
          documents: docs,
          transactions: txs,
          currencySymbol: prefs.currencySymbol,
        );

    setState(() {
      _messages.add(userMsg);
      _messages.add(reply);
    });
    _inputController.clear();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final quickPrompts = [
      '¿Qué vence pronto?',
      ...AuraAssistantEngine.quickPrompts,
    ];

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Icon(Icons.auto_awesome_rounded, color: colors.accent, size: 22),
            const SizedBox(width: 8),
            const Text('AURA AI'),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.shield_outlined, size: 13, color: colors.success),
                    const SizedBox(width: 4),
                    Text(
                      'Offline',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 44,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              scrollDirection: Axis.horizontal,
              itemCount: quickPrompts.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final prompt = quickPrompts[index];
                return ActionChip(
                  label: Text(prompt),
                  backgroundColor: colors.surface,
                  side: BorderSide(color: colors.border),
                  labelStyle: TextStyle(
                    fontSize: 12,
                    color: colors.textPrimary,
                  ),
                  onPressed: () => _sendPrompt(prompt),
                );
              },
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView.separated(
              controller: _scrollController,
              padding: const EdgeInsets.all(16),
              itemCount: _messages.length,
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final msg = _messages[index];
                return Align(
                  alignment:
                      msg.isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.84,
                    ),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: msg.isUser ? colors.accent : colors.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: msg.isUser
                          ? null
                          : Border.all(color: colors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          msg.text,
                          style: textTheme.bodyMedium?.copyWith(
                            color: msg.isUser
                                ? colors.onAccent
                                : colors.textPrimary,
                            height: 1.4,
                          ),
                        ),
                        if (msg.sources.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: msg.sources.map((doc) {
                              return InkWell(
                                onTap: () => context.push(
                                  '/documents/view',
                                  extra: doc,
                                ),
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.background,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: colors.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.description_outlined,
                                        size: 14,
                                        color: colors.accent,
                                      ),
                                      const SizedBox(width: 5),
                                      ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 180,
                                        ),
                                        child: Text(
                                          doc.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: textTheme.labelMedium?.copyWith(
                                            color: colors.textPrimary,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _inputController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _sendPrompt,
                      decoration: const InputDecoration(
                        hintText: 'Pregunta por gastos, facturas o vencimientos...',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => _sendPrompt(_inputController.text),
                      child: const Icon(Icons.send_rounded, size: 20),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
