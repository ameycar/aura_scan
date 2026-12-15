import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/models/aura_document.dart';
import '../documents/providers/documents_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'services/translate_engine.dart';

class TranslateScreenArgs {
  const TranslateScreenArgs({
    this.initialText = '',
    this.documentTitle = '',
  });

  final String initialText;
  final String documentTitle;
}

class TranslateScreen extends ConsumerStatefulWidget {
  const TranslateScreen({
    super.key,
    this.args = const TranslateScreenArgs(),
  });

  final TranslateScreenArgs args;

  @override
  ConsumerState<TranslateScreen> createState() => _TranslateScreenState();
}

class _TranslateScreenState extends ConsumerState<TranslateScreen> {
  late final TextEditingController _sourceController;
  String _documentTitle = '';
  String _sourceLang = 'es';
  String _targetLang = 'en';
  String _translatedText = '';
  String _lastEngine = '';
  bool _translating = false;
  bool _exportingPdf = false;
  bool _downloadingPack = false;
  bool _sourcePackReady = false;
  bool _targetPackReady = false;
  bool _allowOnline = true;
  bool _includeOriginalInPdf = true;

  @override
  void initState() {
    super.initState();
    _sourceController = TextEditingController(text: widget.args.initialText);
    _documentTitle = widget.args.documentTitle;
    _allowOnline =
        !TranslateEngine.supportsOffline || ref.read(preferencesProvider).onlineAiEnabled;

    if (widget.args.initialText.trim().isNotEmpty) {
      final guessed = TranslateEngine.guessLanguageCode(widget.args.initialText);
      _sourceLang = guessed;
      _targetLang = guessed == 'es' ? 'en' : 'es';
    }
    _refreshModelStatus();
  }

  @override
  void dispose() {
    _sourceController.dispose();
    super.dispose();
  }

  Future<void> _refreshModelStatus() async {
    if (!TranslateEngine.supportsOffline) return;
    final sReady = await TranslateEngine.isModelDownloaded(_sourceLang);
    final tReady = await TranslateEngine.isModelDownloaded(_targetLang);
    if (!mounted) return;
    setState(() {
      _sourcePackReady = sReady;
      _targetPackReady = tReady;
    });
  }

  Future<void> _downloadSelectedPacks() async {
    if (_downloadingPack || !TranslateEngine.supportsOffline) return;
    setState(() => _downloadingPack = true);
    try {
      if (!_sourcePackReady) {
        await TranslateEngine.downloadModel(_sourceLang);
      }
      if (!_targetPackReady) {
        await TranslateEngine.downloadModel(_targetLang);
      }
      await _refreshModelStatus();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Paquetes de idioma descargados para uso 100% offline.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo descargar el paquete: $e')),
      );
    } finally {
      if (mounted) setState(() => _downloadingPack = false);
    }
  }

  void _swapLanguages() {
    setState(() {
      final prevSrc = _sourceLang;
      _sourceLang = _targetLang;
      _targetLang = prevSrc;
      if (_translatedText.trim().isNotEmpty) {
        final prevText = _sourceController.text;
        _sourceController.text = _translatedText;
        _translatedText = prevText;
      }
    });
    _refreshModelStatus();
  }

  Future<void> _pickLanguage({required bool isSource}) async {
    final currentCode = isSource ? _sourceLang : _targetLang;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        final colors = sheetContext.auraColors;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Text(
                isSource ? 'Idioma de origen' : 'Idioma de destino',
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: TranslateEngine.languages.length,
                  itemBuilder: (_, index) {
                    final lang = TranslateEngine.languages[index];
                    final selected = lang.code == currentCode;
                    return ListTile(
                      leading: Container(
                        width: 34,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: selected
                              ? colors.accent
                              : colors.background,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: colors.border),
                        ),
                        child: Text(
                          lang.shortTag,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? colors.onAccent
                                : colors.textPrimary,
                          ),
                        ),
                      ),
                      title: Text(lang.label),
                      trailing: selected
                          ? Icon(Icons.check_rounded, color: colors.accent)
                          : null,
                      onTap: () => Navigator.pop(sheetContext, lang.code),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    if (chosen == null || !mounted) return;
    setState(() {
      if (isSource) {
        _sourceLang = chosen;
        if (_targetLang == chosen) {
          _targetLang = chosen == 'es' ? 'en' : 'es';
        }
      } else {
        _targetLang = chosen;
        if (_sourceLang == chosen) {
          _sourceLang = chosen == 'es' ? 'en' : 'es';
        }
      }
    });
    await _refreshModelStatus();
  }

  Future<void> _pickDocumentFromVault(List<AuraDocument> docs) async {
    final withOcr = docs.where((d) => d.ocrText.trim().isNotEmpty).toList();
    if (withOcr.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Aún no tienes documentos con OCR en tu bóveda. Puedes pegar texto manualmente.',
          ),
        ),
      );
      return;
    }

    final selected = await showModalBottomSheet<AuraDocument>(
      context: context,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Text(
              'Cargar documento con OCR',
              style: Theme.of(sheetContext).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: withOcr.length,
                itemBuilder: (_, index) {
                  final doc = withOcr[index];
                  return ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text(
                      doc.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      '${doc.category} • ${doc.ocrText.split(RegExp(r'\s+')).length} palabras',
                    ),
                    onTap: () => Navigator.pop(sheetContext, doc),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (selected == null || !mounted) return;
    final guessed = TranslateEngine.guessLanguageCode(selected.ocrText);
    setState(() {
      _documentTitle = selected.title;
      _sourceController.text = selected.ocrText;
      _sourceLang = guessed;
      _targetLang = guessed == 'es' ? 'en' : 'es';
      _translatedText = '';
    });
    await _refreshModelStatus();
  }

  Future<void> _runTranslation() async {
    final text = _sourceController.text.trim();
    if (text.isEmpty || _translating) return;

    setState(() => _translating = true);
    try {
      final result = await TranslateEngine.translate(
        text: text,
        sourceCode: _sourceLang,
        targetCode: _targetLang,
        preferOffline: TranslateEngine.supportsOffline,
        allowOnlineFallback: _allowOnline,
      );
      if (!mounted) return;
      setState(() {
        _translatedText = result.translatedText;
        _lastEngine = result.engineLabel;
      });
      await _refreshModelStatus();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo traducir: $e')),
      );
    } finally {
      if (mounted) setState(() => _translating = false);
    }
  }

  Future<void> _exportTranslatedPdf() async {
    if (_translatedText.trim().isEmpty || _exportingPdf) return;
    setState(() => _exportingPdf = true);
    try {
      final srcLang = TranslateEngine.byCode(_sourceLang);
      final dstLang = TranslateEngine.byCode(_targetLang);
      final pdfBytes = await TranslateEngine.buildTranslatedPdf(
        title: _documentTitle,
        sourceLangLabel: srcLang.label,
        targetLangLabel: dstLang.label,
        originalText: _sourceController.text.trim(),
        translatedText: _translatedText,
        includeOriginal: _includeOriginalInPdf,
      );
      final safeBase = (_documentTitle.isEmpty ? 'Traduccion_AURA' : _documentTitle)
          .replaceAll(RegExp(r'[^\w\-]'), '_');
      await Printing.sharePdf(
        bytes: pdfBytes,
        filename: '${safeBase}_${dstLang.shortTag}.pdf',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al exportar PDF: $e')),
      );
    } finally {
      if (mounted) setState(() => _exportingPdf = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final docs = ref.watch(documentsProvider);
    final srcLang = TranslateEngine.byCode(_sourceLang);
    final dstLang = TranslateEngine.byCode(_targetLang);
    final bothPacksReady = _sourcePackReady && _targetPackReady;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AURA TRANSLATE'),
        actions: [
          IconButton(
            tooltip: 'Cargar documento desde Bóveda',
            onPressed: () => _pickDocumentFromVault(docs),
            icon: const Icon(Icons.folder_open_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
        children: [
          // Selector de idiomas
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _LanguageButton(
                        caption: 'Origen',
                        lang: srcLang,
                        onTap: () => _pickLanguage(isSource: true),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: IconButton(
                        tooltip: 'Intercambiar idiomas',
                        onPressed: _swapLanguages,
                        icon: Icon(
                          Icons.swap_horiz_rounded,
                          color: colors.accent,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _LanguageButton(
                        caption: 'Destino',
                        lang: dstLang,
                        onTap: () => _pickLanguage(isSource: false),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      TranslateEngine.supportsOffline
                          ? (bothPacksReady
                              ? Icons.offline_pin_rounded
                              : Icons.cloud_download_outlined)
                          : Icons.public_rounded,
                      size: 18,
                      color: bothPacksReady ? colors.success : colors.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        TranslateEngine.supportsOffline
                            ? (bothPacksReady
                                ? 'Paquetes ${srcLang.shortTag} + ${dstLang.shortTag} listos 100% offline'
                                : 'Descarga los paquetes para traducir sin internet')
                            : 'Vista Web: traducción por puente online',
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    if (TranslateEngine.supportsOffline && !bothPacksReady)
                      TextButton(
                        onPressed:
                            _downloadingPack ? null : _downloadSelectedPacks,
                        child: Text(
                          _downloadingPack ? 'Bajando...' : 'Descargar',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: _allowOnline,
                  onChanged: (v) => setState(() => _allowOnline = v),
                  title: Text(
                    'Permitir puente online de respaldo',
                    style: textTheme.labelMedium?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    'Útil en Web o si aún no descargas el paquete local.',
                    style: textTheme.labelMedium?.copyWith(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Texto original
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  _documentTitle.isEmpty
                      ? 'Texto original (${srcLang.label})'
                      : 'Origen: $_documentTitle',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleMedium?.copyWith(fontSize: 14),
                ),
              ),
              TextButton.icon(
                onPressed: () => _pickDocumentFromVault(docs),
                icon: const Icon(Icons.description_outlined, size: 16),
                label: const Text('Elegir doc', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _sourceController,
            maxLines: 7,
            decoration: const InputDecoration(
              hintText:
                  'Pega texto aquí o toca "Elegir doc" para cargar el OCR de cualquier documento escaneado...',
            ),
          ),
          const SizedBox(height: 12),

          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: _translating ? null : _runTranslation,
            icon: _translating
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.onAccent,
                    ),
                  )
                : const Icon(Icons.translate_rounded, size: 20),
            label: Text(
              _translating
                  ? 'Traduciendo a ${dstLang.label}...'
                  : 'Traducir a ${dstLang.label}',
            ),
          ),

          if (_translatedText.isNotEmpty) ...[
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.accent.withAlpha(120)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 18,
                        color: colors.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Traducción (${dstLang.label})',
                              style:
                                  textTheme.titleMedium?.copyWith(fontSize: 14),
                            ),
                            if (_lastEngine.isNotEmpty)
                              Text(
                                _lastEngine,
                                style: textTheme.labelMedium?.copyWith(
                                  fontSize: 11,
                                  color: colors.accent,
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copiar traducción',
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _translatedText),
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Traducción copiada al portapapeles.'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 19),
                      ),
                      IconButton(
                        tooltip: 'Compartir texto',
                        onPressed: () {
                          Share.share(
                            _translatedText,
                            subject: _documentTitle.isEmpty
                                ? 'Traducción AURA SCAN'
                                : '${_documentTitle}_${dstLang.shortTag}',
                          );
                        },
                        icon: const Icon(Icons.share_outlined, size: 19),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.background,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: colors.border),
                    ),
                    child: SelectableText(
                      _translatedText,
                      style: textTheme.bodyMedium?.copyWith(height: 1.45),
                    ),
                  ),
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: _includeOriginalInPdf,
                    onChanged: (v) =>
                        setState(() => _includeOriginalInPdf = v ?? true),
                    title: Text(
                      'Incluir también el texto original al final del PDF',
                      style: textTheme.labelMedium?.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                    ),
                    onPressed: _exportingPdf ? null : _exportTranslatedPdf,
                    icon: _exportingPdf
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.picture_as_pdf_outlined, size: 19),
                    label: Text(
                      _exportingPdf
                          ? 'Generando PDF...'
                          : 'Exportar PDF traducido',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _LanguageButton extends StatelessWidget {
  const _LanguageButton({
    required this.caption,
    required this.lang,
    required this.onTap,
  });

  final String caption;
  final AuraLanguage lang;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: colors.background,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(caption, style: textTheme.labelMedium?.copyWith(fontSize: 10.5)),
            const SizedBox(height: 2),
            Row(
              children: [
                Expanded(
                  child: Text(
                    lang.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(fontSize: 13.5),
                  ),
                ),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: colors.textSecondary,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
