import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';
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
  final SpeechToText _speech = SpeechToText();

  late final List<AssistantMessage> _messages;
  bool _speechReady = false;
  bool _isListening = false;
  bool _voiceSubmitted = false;
  String? _spanishLocaleId;

  @override
  void initState() {
    super.initState();
    _messages = [
      AssistantMessage(
        isUser: false,
        timestamp: DateTime.now(),
        text:
            'Hola, soy AURA AI local. Puedo consultar tus documentos indexados con OCR, tus movimientos financieros y tus alertas de AURA RADAR sin enviar ningún dato fuera de tu dispositivo.\n\nEscribe o toca el micrófono de AURA VOICE para dictarme tu consulta.',
      ),
    ];
  }

  @override
  void dispose() {
    if (_isListening) {
      _speech.stop();
    }
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<bool> _ensureSpeechInitialized() async {
    if (_speechReady) return true;
    try {
      final available = await _speech.initialize(
        onStatus: (status) {
          if (!mounted) return;
          if (status == 'done' || status == 'notListening') {
            setState(() => _isListening = false);
          }
        },
        onError: (_) {
          if (!mounted) return;
          setState(() => _isListening = false);
        },
      );
      if (!available) return false;

      try {
        final locales = await _speech.locales();
        for (final pref in const ['es_PE', 'es-PE', 'es_419', 'es_ES', 'es']) {
          final match = locales.where(
            (l) => l.localeId.toLowerCase().startsWith(pref.toLowerCase()),
          );
          if (match.isNotEmpty) {
            _spanishLocaleId = match.first.localeId;
            break;
          }
        }
      } catch (_) {}

      _speechReady = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _toggleVoiceListening() async {
    if (_isListening) {
      await _speech.stop();
      if (!mounted) return;
      setState(() => _isListening = false);
      final spoken = _inputController.text.trim();
      if (spoken.isNotEmpty && !_voiceSubmitted) {
        _voiceSubmitted = true;
        _sendPrompt(spoken);
      }
      return;
    }

    final ok = await _ensureSpeechInitialized();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'AURA VOICE requiere permiso de micrófono o reconocimiento de voz disponible en el dispositivo.',
          ),
        ),
      );
      return;
    }

    _voiceSubmitted = false;
    setState(() => _isListening = true);

    try {
      await _speech.listen(
        onResult: _onSpeechResult,
        localeId: _spanishLocaleId,
        listenFor: const Duration(seconds: 25),
        pauseFor: const Duration(seconds: 4),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isListening = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo activar el micrófono: $e')),
      );
    }
  }

  void _onSpeechResult(SpeechRecognitionResult result) {
    if (!mounted) return;
    final words = result.recognizedWords.trim();
    if (words.isNotEmpty) {
      _inputController.value = TextEditingValue(
        text: words,
        selection: TextSelection.collapsed(offset: words.length),
      );
    }
    if (result.finalResult && words.isNotEmpty && !_voiceSubmitted) {
      _voiceSubmitted = true;
      setState(() => _isListening = false);
      _sendPrompt(words);
    }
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

    if (_isListening) {
      _speech.stop();
      _isListening = false;
    }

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
          if (_isListening)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              color: colors.danger.withAlpha(24),
              child: Row(
                children: [
                  Icon(
                    Icons.graphic_eq_rounded,
                    size: 18,
                    color: colors.danger,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'AURA VOICE escuchando... habla tu consulta ahora',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _toggleVoiceListening,
                    child: const Text('Detener'),
                  ),
                ],
              ),
            ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            decoration: BoxDecoration(
              color: colors.surface,
              border: Border(top: BorderSide(color: colors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  SizedBox(
                    width: 46,
                    height: 46,
                    child: Material(
                      color: _isListening
                          ? colors.danger
                          : colors.accent.withAlpha(26),
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: _toggleVoiceListening,
                        child: Icon(
                          _isListening
                              ? Icons.stop_rounded
                              : Icons.mic_none_rounded,
                          color: _isListening ? Colors.white : colors.accent,
                          size: 22,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _inputController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: _sendPrompt,
                      decoration: const InputDecoration(
                        hintText: 'Escribe o dicta tu consulta...',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 46,
                    height: 46,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(46, 46),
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
