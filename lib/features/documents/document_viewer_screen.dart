import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../finance/models/finance_transaction.dart';
import '../finance/providers/finance_provider.dart';
import '../intelligence/services/document_intelligence.dart';
import '../intelligence/services/ocr_engine.dart';
import '../privacy/privacy_redaction_screen.dart';
import '../scanner/scan_review_screen.dart';
import '../scanner/services/document_processor.dart';
import '../signature/signature_stamp_screen.dart';
import '../translate/translate_screen.dart';
import 'data/document_storage.dart';
import 'models/aura_document.dart';
import 'providers/documents_provider.dart';

class DocumentViewerScreen extends ConsumerStatefulWidget {
  const DocumentViewerScreen({
    super.key,
    required this.document,
  });

  final AuraDocument document;

  @override
  ConsumerState<DocumentViewerScreen> createState() =>
      _DocumentViewerScreenState();
}

class _DocumentViewerScreenState extends ConsumerState<DocumentViewerScreen> {
  late AuraDocument _doc;
  Uint8List? _bytes;
  bool _loading = true;
  bool _openingEditor = false;
  bool _runningOcr = false;
  bool _runningPrivacy = false;
  bool _runningSignature = false;
  bool _savingToPhone = false;
  int _reloadToken = 0;

  @override
  void initState() {
    super.initState();
    _doc = widget.document;
    _loadFile();
  }

  Future<void> _loadFile() async {
    setState(() => _loading = true);
    final data = await DocumentStorage.readDocumentBytes(_doc);
    if (!mounted) return;
    setState(() {
      _bytes = data;
      _loading = false;
      _reloadToken++;
    });
  }

  Future<void> _shareBytes(
    Uint8List data, {
    String? customTitle,
    bool forCanva = false,
  }) async {
    final baseTitle = customTitle ?? _doc.title;
    final safeName = baseTitle.replaceAll(RegExp(r'[^\w\-]'), '_');
    if (_doc.isPdf) {
      await Printing.sharePdf(bytes: data, filename: '$safeName.pdf');
    } else {
      await Share.shareXFiles(
        [
          XFile.fromData(
            data,
            mimeType: _doc.mimeType,
            name: '$safeName.${_doc.fileExtension}',
          ),
        ],
        text: forCanva
            ? 'Archivo PPTX por capas generado en AURA SCAN listo para editar en Canva.'
            : baseTitle,
      );
    }
  }

  Future<void> _shareFile({bool forCanva = false}) async {
    final data = _bytes;
    if (data == null) return;
    await _shareBytes(data, forCanva: forCanva);
  }

  Future<void> _saveToPhone() async {
    final data = _bytes;
    if (data == null || _savingToPhone) return;
    setState(() => _savingToPhone = true);
    try {
      final safeName = _doc.title.replaceAll(RegExp(r'[^\w\-]'), '_');
      final fileName = '$safeName.${_doc.fileExtension}';
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Guardar en el teléfono',
        fileName: fileName,
        bytes: data,
      );
      if (!mounted) return;
      if (kIsWeb || (savedPath != null && savedPath.isNotEmpty)) {
        HapticFeedback.lightImpact();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Guardado en tu dispositivo: $fileName')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar en el teléfono: $e')),
      );
    } finally {
      if (mounted) setState(() => _savingToPhone = false);
    }
  }

  Future<void> _openTranslate() async {
    if (_runningOcr || _doc.isOffice) return;
    var text = _doc.ocrText.trim();
    if (text.isEmpty && OcrEngine.supportsLocalOcr) {
      await _runOcrOnSavedDocument();
      if (!mounted) return;
      text = _doc.ocrText.trim();
    }
    if (!mounted) return;
    await context.push(
      '/translate',
      extra: TranslateScreenArgs(
        initialText: text,
        documentTitle: _doc.title,
      ),
    );
  }

  Future<void> _openSignatureStamp() async {
    if (_runningSignature || _openingEditor || _doc.isOffice) return;
    setState(() => _runningSignature = true);
    try {
      final pages = await DocumentStorage.readEditablePages(_doc);
      if (!mounted) return;
      if (pages.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudieron cargar páginas para firmar.'),
          ),
        );
        return;
      }

      var targetIndex = 0;
      if (pages.length > 1) {
        final chosen = await showModalBottomSheet<int>(
          context: context,
          backgroundColor: context.auraColors.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
          ),
          builder: (modalContext) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Text(
                  '¿Qué página deseas firmar o sellar?',
                  style: Theme.of(modalContext).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < pages.length; i++)
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text('Página ${i + 1} de ${pages.length}'),
                    onTap: () => Navigator.pop(modalContext, i),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
        if (chosen == null || !mounted) return;
        targetIndex = chosen;
      }

      final signedBytes = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(
          builder: (_) => SignatureStampScreen(pageBytes: pages[targetIndex]),
        ),
      );
      if (signedBytes == null || !mounted) return;

      final action = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: context.auraColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        builder: (modalContext) {
          final colors = modalContext.auraColors;
          final textTheme = Theme.of(modalContext).textTheme;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.draw_rounded, color: colors.accent),
                      const SizedBox(width: 8),
                      Text('Documento firmado', style: textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Elige si quieres compartir solo una copia firmada o guardar la firma directamente en este archivo.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () => Navigator.pop(modalContext, 'share_copy'),
                    icon: const Icon(Icons.share_outlined, size: 19),
                    label: const Text('Compartir copia firmada'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(modalContext, 'save'),
                    icon: const Icon(Icons.save_outlined, size: 19),
                    label: const Text('Guardar firma en este documento'),
                  ),
                ],
              ),
            ),
          );
        },
      );

      if (action == null || !mounted) return;

      final updatedPages = List<Uint8List>.from(pages);
      updatedPages[targetIndex] = signedBytes;

      final format = _doc.isPdf
          ? ExportFormat.pdf
          : (_doc.isPng ? ExportFormat.png : ExportFormat.jpg);
      final rebuiltBytes = await DocumentProcessor.buildExportBytes(
        processedPages: updatedPages,
        format: format,
        compression: CompressionPreset.standard,
      );

      if (action == 'share_copy') {
        await _shareBytes(
          rebuiltBytes,
          customTitle: '${_doc.title}_firmado',
        );
        return;
      }

      final updatedDoc = await ref
          .read(documentsProvider.notifier)
          .updateExistingDocument(
            existing: _doc,
            title: _doc.title,
            category: _doc.category,
            format: _doc.format,
            pageCount: _doc.isPdf ? updatedPages.length : 1,
            fileBytes: rebuiltBytes,
            sourcePages: updatedPages,
            ocrText: _doc.ocrText,
          );

      if (!mounted) return;
      setState(() => _doc = updatedDoc);
      await _loadFile();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Firma / sello guardado en el documento.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo firmar el documento: $e')),
      );
    } finally {
      if (mounted) setState(() => _runningSignature = false);
    }
  }

  Future<void> _openQuickPrivacy() async {
    if (_runningPrivacy || _openingEditor || _doc.isOffice) return;
    setState(() => _runningPrivacy = true);
    try {
      final pages = await DocumentStorage.readEditablePages(_doc);
      if (!mounted) return;
      if (pages.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudieron cargar páginas para censurar.'),
          ),
        );
        return;
      }

      var targetIndex = 0;
      if (pages.length > 1) {
        final chosen = await showModalBottomSheet<int>(
          context: context,
          backgroundColor: context.auraColors.surface,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
          ),
          builder: (modalContext) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Text(
                  '¿Qué página deseas censurar?',
                  style: Theme.of(modalContext).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                for (var i = 0; i < pages.length; i++)
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text('Página ${i + 1} de ${pages.length}'),
                    onTap: () => Navigator.pop(modalContext, i),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
        if (chosen == null || !mounted) return;
        targetIndex = chosen;
      }

      final redactedBytes = await Navigator.of(context).push<Uint8List>(
        MaterialPageRoute(
          builder: (_) => PrivacyRedactionScreen(
            imageBytes: pages[targetIndex],
          ),
        ),
      );
      if (redactedBytes == null || !mounted) return;

      final action = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: context.auraColors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
        ),
        builder: (modalContext) {
          final colors = modalContext.auraColors;
          final textTheme = Theme.of(modalContext).textTheme;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.shield_rounded, color: colors.accent),
                      const SizedBox(width: 8),
                      Text('AURA PRIVACY listo', style: textTheme.titleMedium),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Elige si quieres compartir solo una copia censurada (sin alterar tu original) o reemplazar el archivo en tu Bóveda.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () => Navigator.pop(modalContext, 'share_copy'),
                    icon: const Icon(Icons.share_outlined, size: 19),
                    label: const Text('Compartir copia censurada'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(modalContext, 'save'),
                    icon: const Icon(Icons.save_outlined, size: 19),
                    label: const Text('Guardar censura en este documento'),
                  ),
                ],
              ),
            ),
          );
        },
      );

      if (action == null || !mounted) return;

      final updatedPages = List<Uint8List>.from(pages);
      updatedPages[targetIndex] = redactedBytes;

      final format = _doc.isPdf
          ? ExportFormat.pdf
          : (_doc.isPng ? ExportFormat.png : ExportFormat.jpg);
      final rebuiltBytes = await DocumentProcessor.buildExportBytes(
        processedPages: updatedPages,
        format: format,
        compression: CompressionPreset.standard,
      );

      if (action == 'share_copy') {
        await _shareBytes(
          rebuiltBytes,
          customTitle: '${_doc.title}_censurado',
        );
        return;
      }

      var refreshedOcr = _doc.ocrText;
      if (OcrEngine.supportsLocalOcr) {
        try {
          refreshedOcr = await OcrEngine.recognizePages(updatedPages);
        } catch (_) {}
      }

      final updatedDoc = await ref
          .read(documentsProvider.notifier)
          .updateExistingDocument(
            existing: _doc,
            title: _doc.title,
            category: _doc.category,
            format: _doc.format,
            pageCount: _doc.isPdf ? updatedPages.length : 1,
            fileBytes: rebuiltBytes,
            sourcePages: updatedPages,
            ocrText: refreshedOcr,
          );

      if (!mounted) return;
      setState(() => _doc = updatedDoc);
      await _loadFile();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Documento actualizado con censura AURA PRIVACY.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo censurar el documento: $e')),
      );
    } finally {
      if (mounted) setState(() => _runningPrivacy = false);
    }
  }

  Future<void> _runOcrOnSavedDocument() async {
    if (_runningOcr || _doc.isOffice) return;
    setState(() => _runningOcr = true);
    try {
      final pages = await DocumentStorage.readEditablePages(_doc);
      if (pages.isEmpty) return;
      final text = await OcrEngine.recognizePages(pages);
      await ref.read(documentsProvider.notifier).updateOcrText(_doc, text);
      if (!mounted) return;
      setState(() => _doc = _doc.copyWith(ocrText: text));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            text.isEmpty
                ? 'No se detectó texto legible en este documento.'
                : 'Texto OCR extraído e indexado en tu bóveda.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al ejecutar OCR: $e')),
      );
    } finally {
      if (mounted) setState(() => _runningOcr = false);
    }
  }

  Future<void> _openOcrInsightsSheet() async {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final analysis = DocumentIntelligence.analyze(
      _doc.ocrText,
      fallbackCategory: _doc.category,
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, color: colors.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Texto OCR e Inteligencia Local',
                        style: textTheme.titleMedium,
                      ),
                    ),
                    if (_doc.ocrText.isNotEmpty)
                      IconButton(
                        tooltip: 'Copiar texto',
                        onPressed: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _doc.ocrText),
                          );
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Texto copiado al portapapeles.'),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 20),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_doc.ocrText.isEmpty) ...[
                  Text(
                    'Este documento todavía no tiene texto OCR indexado.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (OcrEngine.supportsLocalOcr)
                    ElevatedButton.icon(
                      onPressed: () async {
                        Navigator.pop(sheetContext);
                        await _runOcrOnSavedDocument();
                      },
                      icon: const Icon(Icons.document_scanner_outlined),
                      label: const Text('Analizar texto ahora (Offline)'),
                    ),
                ] else ...[
                  if (analysis.formattedAmount != null ||
                      analysis.vendor != null ||
                      analysis.taxId != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: colors.background,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: colors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Datos detectados (${analysis.suggestedCategory})',
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 4),
                          if (analysis.vendor != null)
                            Text('Emisor: ${analysis.vendor}'),
                          if (analysis.taxId != null)
                            Text('RUC / ID: ${analysis.taxId}'),
                          if (analysis.formattedDate != null)
                            Text('Fecha: ${analysis.formattedDate}'),
                          if (analysis.formattedAmount != null)
                            Text('Total: ${analysis.formattedAmount}'),
                        ],
                      ),
                    ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: SingleChildScrollView(
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colors.background,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: colors.border),
                        ),
                        child: SelectableText(
                          _doc.ocrText,
                          style: textTheme.bodyMedium?.copyWith(fontSize: 13),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Navigator.pop(sheetContext);
                            _openTranslate();
                          },
                          icon: const Icon(Icons.translate_rounded, size: 18),
                          label: const Text(
                            'Traducir',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (analysis.totalAmount != null) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: ElevatedButton.icon(
                            onPressed: () async {
                              await ref
                                  .read(financeProvider.notifier)
                                  .addTransaction(
                                    title: analysis.vendor ?? _doc.title,
                                    amount: analysis.totalAmount!,
                                    type: TransactionType.expense,
                                    category: analysis.expenseCategory,
                                    currency: analysis.currency,
                                    date: analysis.detectedDate ?? _doc.createdAt,
                                    vendor: analysis.vendor ?? '',
                                    documentId: _doc.id,
                                    notes: 'Confirmado desde ${_doc.title}',
                                  );
                              if (!sheetContext.mounted) return;
                              Navigator.pop(sheetContext);
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Movimiento ${analysis.formattedAmount} confirmado en Finanzas.',
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.add_chart_rounded, size: 18),
                            label: const Text(
                              'Finanzas',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _openEditor() async {
    if (_openingEditor || _doc.isOffice) return;
    setState(() => _openingEditor = true);
    try {
      final pages = await DocumentStorage.readEditablePages(_doc);
      if (!mounted) return;
      if (pages.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudieron cargar las páginas para editar.'),
          ),
        );
        return;
      }

      final initialFormat = _doc.isPdf
          ? ExportFormat.pdf
          : (_doc.isPng ? ExportFormat.png : ExportFormat.jpg);

      final updatedDoc = await context.push<AuraDocument>(
        '/scanner/review',
        extra: ScanReviewArgs(
          initialPages: pages,
          initialCategory: _doc.category,
          initialFormat: initialFormat,
          existingDocument: _doc,
        ),
      );

      if (!mounted || updatedDoc == null) return;
      setState(() => _doc = updatedDoc);
      await _loadFile();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo abrir el editor: $e')),
      );
    } finally {
      if (mounted) setState(() => _openingEditor = false);
    }
  }

  Future<void> _renameDialog() async {
    final controller = TextEditingController(text: _doc.title);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Renombrar documento'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Nuevo nombre'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (newName == null || newName.isEmpty || !mounted) return;
    await ref.read(documentsProvider.notifier).renameDocument(_doc, newName);
    setState(() => _doc = _doc.copyWith(title: newName));
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar documento'),
        content: Text(
          '¿Eliminar "${_doc.title}" de forma permanente de este dispositivo?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: context.auraColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;
    await ref.read(documentsProvider.notifier).deleteDocument(_doc);
    if (!mounted) return;
    context.pop();
  }

  Widget _buildOfficePreview(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final (Color badgeColor, IconData icon, String formatTitle) = _doc.isDocx
        ? (
            const Color(0xFF2563EB),
            Icons.description_outlined,
            'Documento Word Editable (.docx)',
          )
        : (_doc.isXlsx
            ? (
                const Color(0xFF10B981),
                Icons.table_chart_outlined,
                'Hoja de cálculo Excel (.xlsx)',
              )
            : (
                const Color(0xFF8B5CF6),
                Icons.slideshow_rounded,
                'Presentación PowerPoint / Canva (.pptx)',
              ));

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: badgeColor.withAlpha(110)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: badgeColor.withAlpha(28),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Icon(icon, size: 38, color: badgeColor),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeColor.withAlpha(24),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _doc.format,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: badgeColor,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                _doc.title,
                textAlign: TextAlign.center,
                style: textTheme.titleMedium?.copyWith(fontSize: 17),
              ),
              const SizedBox(height: 4),
              Text(
                formatTitle,
                textAlign: TextAlign.center,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '${_doc.formattedSize} • ${_doc.formattedDate}',
                style: textTheme.labelMedium,
              ),
              const SizedBox(height: 14),
              Text(
                'Archivo editable archivado en tu Bóveda. Guárdalo en la memoria del teléfono o ábrelo en tu editor favorito.',
                textAlign: TextAlign.center,
                style: textTheme.labelMedium?.copyWith(height: 1.35),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                  ),
                  onPressed: _savingToPhone ? null : _saveToPhone,
                  icon: _savingToPhone
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onAccent,
                          ),
                        )
                      : const Icon(Icons.download_rounded, size: 20),
                  label: Text(
                    _savingToPhone ? 'Guardando...' : 'Guardar en el teléfono',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                  ),
                  onPressed: _shareFile,
                  icon: const Icon(Icons.ios_share_rounded, size: 19),
                  label: const Text('Abrir / Compartir'),
                ),
              ),
              if (_doc.isPptx) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF8B5CF6),
                      side: const BorderSide(color: Color(0xFF8B5CF6)),
                      minimumSize: const Size.fromHeight(46),
                    ),
                    onPressed: () => _shareFile(forCanva: true),
                    icon: const Icon(Icons.brush_outlined, size: 19),
                    label: const Text('Editar en Canva'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final hasOcr = _doc.ocrText.trim().isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _doc.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.titleMedium,
            ),
            Text(
              '${_doc.category} • ${_doc.format} • ${_doc.formattedSize}',
              style: textTheme.labelMedium,
            ),
          ],
        ),
        actions: [
          if (!_doc.isOffice) ...[
            IconButton(
              tooltip: 'Firmar / Sellar documento',
              onPressed: (_runningSignature || _openingEditor)
                  ? null
                  : _openSignatureStamp,
              icon: Icon(
                Icons.draw_rounded,
                color: colors.accent,
              ),
            ),
            IconButton(
              tooltip: 'Traducir documento (AURA TRANSLATE)',
              onPressed: _runningOcr ? null : _openTranslate,
              icon: Icon(
                Icons.translate_rounded,
                color: colors.accent,
              ),
            ),
            IconButton(
              tooltip: 'Texto OCR e Inteligencia',
              onPressed: _runningOcr ? null : _openOcrInsightsSheet,
              icon: Icon(
                Icons.auto_awesome_rounded,
                color: hasOcr ? colors.accent : colors.textSecondary,
              ),
            ),
          ],
          IconButton(
            tooltip: 'Renombrar',
            onPressed: _renameDialog,
            icon: const Icon(Icons.drive_file_rename_outline_rounded),
          ),
          IconButton(
            tooltip: 'Eliminar',
            onPressed: _confirmDelete,
            icon: Icon(Icons.delete_outline_rounded, color: colors.danger),
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_loading && _bytes != null && !_doc.isOffice)
            InkWell(
              onTap: _runningOcr
                  ? null
                  : (hasOcr || !OcrEngine.supportsLocalOcr
                      ? _openOcrInsightsSheet
                      : _runOcrOnSavedDocument),
              child: Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border(
                    bottom: BorderSide(color: colors.border),
                  ),
                ),
                child: Row(
                  children: [
                    if (_runningOcr)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else
                      Icon(
                        hasOcr
                            ? Icons.text_snippet_outlined
                            : Icons.auto_awesome_outlined,
                        size: 18,
                        color: colors.accent,
                      ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _runningOcr
                            ? 'Leyendo texto OCR en el dispositivo...'
                            : (hasOcr
                                ? 'OCR indexado • Ver texto, traducir o pasar a Finanzas'
                                : (OcrEngine.supportsLocalOcr
                                    ? 'Sin OCR aún • Toca aquí para extraer texto local'
                                    : 'Ver panel de texto e inteligencia local')),
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: colors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _bytes == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Text(
                            'El archivo no está disponible en memoria local.',
                            textAlign: TextAlign.center,
                            style: textTheme.bodyMedium?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      )
                    : _doc.isOffice
                        ? _buildOfficePreview(context)
                        : _doc.isPdf
                            ? PdfPreview(
                                key: ValueKey('${_doc.id}_$_reloadToken'),
                                build: (_) async => _bytes!,
                                useActions: false,
                                canChangeOrientation: false,
                                canChangePageFormat: false,
                                canDebug: false,
                                allowPrinting: false,
                                allowSharing: false,
                                scrollViewDecoration: BoxDecoration(
                                  color: colors.background,
                                ),
                              )
                            : InteractiveViewer(
                                minScale: 0.8,
                                maxScale: 4.0,
                                child: Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Image.memory(
                                      _bytes!,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ),
                              ),
          ),
        ],
      ),
      bottomNavigationBar: (_bytes == null || _doc.isOffice)
          ? null
          : Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: colors.surface,
                border: Border(
                  top: BorderSide(color: colors.border),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    Tooltip(
                      message: 'Guardar en el teléfono',
                      child: SizedBox(
                        width: 46,
                        height: 46,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(46, 46),
                          ),
                          onPressed: (_savingToPhone ||
                                  _openingEditor ||
                                  _runningPrivacy)
                              ? null
                              : _saveToPhone,
                          child: _savingToPhone
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Icon(
                                  Icons.download_rounded,
                                  size: 20,
                                  color: colors.accent,
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Tooltip(
                      message: 'Censurar datos (AURA PRIVACY)',
                      child: SizedBox(
                        width: 46,
                        height: 46,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(46, 46),
                          ),
                          onPressed: (_openingEditor || _runningPrivacy)
                              ? null
                              : _openQuickPrivacy,
                          child: _runningPrivacy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Icon(
                                  Icons.privacy_tip_outlined,
                                  size: 20,
                                  color: colors.accent,
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: (_openingEditor || _runningPrivacy)
                            ? null
                            : _shareFile,
                        icon: const Icon(Icons.share_outlined, size: 19),
                        label: const Text(
                          'Compartir',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                        onPressed: (_openingEditor || _runningPrivacy)
                            ? null
                            : _openEditor,
                        icon: _openingEditor
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: colors.onAccent,
                                ),
                              )
                            : const Icon(Icons.tune_rounded, size: 19),
                        label: Text(
                          _openingEditor ? 'Abriendo...' : 'Editar',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
