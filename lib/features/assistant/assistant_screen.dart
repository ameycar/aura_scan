import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';
import '../../core/theme/app_theme.dart';
import '../count/providers/count_history_provider.dart';
import '../documents/providers/documents_provider.dart';
import '../finance/providers/finance_provider.dart';
import '../inventory/providers/inventory_provider.dart';
import '../radar/providers/radar_provider.dart';
import '../settings/providers/preferences_provider.dart';
import '../settings/widgets/aura_quota_guard.dart';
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
  bool _thinking = false;
  String? _spanishLocaleId;

  @override
  void initState() {
    super.initState();
    _messages = [
      AssistantMessage(
        isUser: false,
        timestamp: DateTime.now(),
        text:
            'Hola, soy AURA AI conectado a tus datos reales: Inventario Pro, Kardex, Finanzas, AURA RADAR y tu Bóveda OCR.\n\nPregúntame qué falta reponer, cuánto vendiste hoy, qué está por vencer o dicta tu consulta con AURA VOICE.',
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

  void _scrollToBottom() {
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

  Future<void> _sendPrompt(String text) async {
    final clean = text.trim();
    if (clean.isEmpty || _thinking) return;

    if (_isListening) {
      await _speech.stop();
      _isListening = false;
    }

    final docs = ref.read(documentsProvider);
    final txs = ref.read(financeProvider);
    final inv = ref.read(inventoryProvider);
    final kardex = ref.read(kardexProvider);
    final alerts = ref.read(radarProvider);
    final countTotal = ref.read(countHistoryProvider).length;
    final prefs = ref.read(preferencesProvider);

    final userMsg = AssistantMessage(
      isUser: true,
      text: clean,
      timestamp: DateTime.now(),
    );

    setState(() {
      _messages.add(userMsg);
      _thinking = true;
    });
    _inputController.clear();
    _scrollToBottom();

    try {
      final localOnly = AuraAssistantEngine.answerLocal(
        query: clean,
        documents: docs,
        transactions: txs,
        inventoryItems: inv,
        kardexMovements: kardex,
        radarAlerts: alerts,
        countHistoryTotal: countTotal,
        preferences: prefs,
      );

      var effectivePrefs = prefs;
      if (localOnly == null && prefs.onlineAiEnabled && prefs.hasAnyVisionBackend) {
        final allowed = await checkAndConsumeCloudAiQuota(
          context,
          ref,
          featureName: 'AURA AI Híbrido',
        );
        if (!mounted) return;
        if (!allowed) {
          effectivePrefs = prefs.copyWith(onlineAiEnabled: false);
        }
      }

      final reply = localOnly ??
          await AuraAssistantEngine.answerSmart(
            query: clean,
            documents: docs,
            transactions: txs,
            inventoryItems: inv,
            kardexMovements: kardex,
            radarAlerts: alerts,
            countHistoryTotal: countTotal,
            preferences: effectivePrefs,
          );
      if (!mounted) return;
      setState(() {
        _messages.add(reply);
      });
    } finally {
      if (mounted) {
        setState(() => _thinking = false);
        _scrollToBottom();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final prefs = ref.watch(preferencesProvider);
    final isHybrid = prefs.onlineAiEnabled && prefs.hasAnyVisionBackend;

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
                    Icon(
                      isHybrid
                          ? Icons.cloud_sync_outlined
                          : Icons.shield_outlined,
                      size: 13,
                      color: isHybrid ? colors.accent : colors.success,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isHybrid ? 'Híbrido' : 'Offline',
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
              itemCount: AuraAssistantEngine.quickPrompts.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final prompt = AuraAssistantEngine.quickPrompts[index];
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
              itemCount: _messages.length + (_thinking ? 1 : 0),
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                if (_thinking && index == _messages.length) {
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.accent,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Analizando tus datos...',
                            style: textTheme.labelMedium,
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final msg = _messages[index];
                return Align(
                  alignment:
                      msg.isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.86,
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
                        if (msg.fromCloud && !msg.isUser)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.auto_awesome_rounded,
                                  size: 12,
                                  color: colors.accent,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'AURA Cloud IA',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: colors.accent,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        Text(
                          msg.text,
                          style: textTheme.bodyMedium?.copyWith(
                            color: msg.isUser
                                ? colors.onAccent
                                : colors.textPrimary,
                            height: 1.4,
                          ),
                        ),
                        if (msg.actions.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: msg.actions.map((act) {
                              return OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                ),
                                onPressed: () {
                                  if (act.isGoRoute) {
                                    context.go(act.route);
                                  } else {
                                    context.push(act.route);
                                  }
                                },
                                icon: const Icon(
                                  Icons.arrow_outward_rounded,
                                  size: 14,
                                ),
                                label: Text(
                                  act.label,
                                  style: const TextStyle(fontSize: 11.5),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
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
                      onPressed: _thinking
                          ? null
                          : () => _sendPrompt(_inputController.text),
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
