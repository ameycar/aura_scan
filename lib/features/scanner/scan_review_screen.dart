import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/models/aura_document.dart';
import '../documents/providers/documents_provider.dart';
import '../documents/services/duplicate_detector.dart';
import '../finance/models/finance_transaction.dart';
import '../finance/providers/finance_provider.dart';
import '../intelligence/models/extracted_document_data.dart';
import '../intelligence/services/document_intelligence.dart';
import '../intelligence/services/ocr_engine.dart';
import '../privacy/privacy_redaction_screen.dart';
import '../radar/providers/radar_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'perspective_crop_screen.dart';
import 'services/document_processor.dart';
import 'services/scanner_engine.dart';
import 'services/skew_detector.dart';
import 'widgets/scan_sweep_overlay.dart';

class ScanReviewArgs {
  const ScanReviewArgs({
    required this.initialPages,
    this.initialCategory = 'Otros',
    this.initialFormat = ExportFormat.pdf,
    this.existingDocument,
  });

  final List<Uint8List> initialPages;
  final String initialCategory;
  final ExportFormat initialFormat;
  final AuraDocument? existingDocument;
}

class _EditablePage {
  _EditablePage({
    required this.rawBytes,
    required this.originalBytes,
    required this.processedBytes,
  });

  Uint8List rawBytes;
  Uint8List originalBytes;
  Uint8List processedBytes;
  ScanFilter filter = ScanFilter.original;
  int quarterTurns = 0;
  double correctedSkewDeg = 0.0;
  bool didPerspectiveWarp = false;
}

class ScanReviewScreen extends ConsumerStatefulWidget {
  const ScanReviewScreen({
    super.key,
    required this.args,
  });

  final ScanReviewArgs args;

  @override
  ConsumerState<ScanReviewScreen> createState() => _ScanReviewScreenState();
}

class _ScanReviewScreenState extends ConsumerState<ScanReviewScreen> {
  static const List<String> _categories = [
    'Facturas',
    'Recibos',
    'Contratos',
    'Identidad',
    'Otros',
  ];

  static const List<String> _financeCategories = [
    'Alimentación',
    'Salud',
    'Servicios',
    'Transporte',
    'Compras',
    'Trabajo',
    'Otros',
  ];

  late final List<_EditablePage> _pages;
  late final TextEditingController _titleController;
  late final TextEditingController _vendorController;
  late final TextEditingController _amountController;
  late final TextEditingController _radarTitleController;

  late String _selectedCategory;
  late ExportFormat _selectedFormat;
  CompressionPreset _selectedCompression = CompressionPreset.standard;
  int _currentIndex = 0;
  bool _isProcessing = false;
  bool _isSaving = false;
  bool _comparingOriginal = false;
  String _processingStatus = 'Enderezando y enfocando...';
  int _sweepTrigger = 0;
  Uint8List? _sweepBeforeBytes;

  // Estado del motor OCR, Inteligencia y Duplicados
  bool _isAnalyzingOcr = false;
  String _ocrText = '';
  ExtractedDocumentData? _extracted;
  DuplicateMatch? _duplicateWarning;

  // Confirmación explícita del usuario para Finanzas
  bool _registerInFinance = false;
  TransactionType _financeType = TransactionType.expense;
  String _financeCategory = 'Compras';
  String _financeCurrency = 'PEN';
  DateTime _financeDate = DateTime.now();

  // Confirmación explícita del usuario para AURA RADAR
  bool _registerInRadar = false;
  DateTime _radarDueDate = DateTime.now().add(const Duration(days: 7));
  final Set<int> _radarOffsets = {30, 7, 1};

  bool get _isEditing => widget.args.existingDocument != null;

  @override
  void initState() {
    super.initState();
    _pages = widget.args.initialPages
        .map(
          (bytes) => _EditablePage(
            rawBytes: bytes,
            originalBytes: bytes,
            processedBytes: bytes,
          ),
        )
        .toList();

    _vendorController = TextEditingController();
    _amountController = TextEditingController();
    _radarTitleController = TextEditingController();
    _financeCurrency = ref.read(preferencesProvider).currency;

    final existing = widget.args.existingDocument;
    if (existing != null) {
      _selectedCategory = _categories.contains(existing.category)
          ? existing.category
          : 'Otros';
      _selectedFormat = existing.isPdf
          ? ExportFormat.pdf
          : (existing.isPng ? ExportFormat.png : ExportFormat.jpg);
      _titleController = TextEditingController(text: existing.title);
      _ocrText = existing.ocrText;
      if (_ocrText.isNotEmpty) {
        _applyExtraction(
          DocumentIntelligence.analyze(
            _ocrText,
            fallbackCategory: _selectedCategory,
          ),
        );
      }
    } else {
      _selectedCategory = _categories.contains(widget.args.initialCategory)
          ? widget.args.initialCategory
          : 'Otros';
      _selectedFormat = widget.args.initialFormat;

      final now = DateTime.now();
      final stamp =
          '${now.day.toString().padLeft(2, '0')}-${now.month.toString().padLeft(2, '0')}-${now.year}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
      final prefix = _selectedFormat == ExportFormat.idCardSinglePagePdf
          ? 'DNI'
          : (_selectedCategory == 'Otros' ? 'Documento' : _selectedCategory);
      _titleController = TextEditingController(text: '${prefix}_$stamp');
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeScanPipeline();
    });
  }

  Future<void> _initializeScanPipeline() async {
    if (!mounted || _pages.isEmpty) return;

    if (!_isEditing) {
      setState(() {
        _isProcessing = true;
        _processingStatus = 'Enderezando hoja y limpiando sombras...';
        _sweepBeforeBytes = _pages[_currentIndex].rawBytes;
      });
      try {
        for (final page in _pages) {
          final skewDeg = await SkewDetector.detectSkewAngle(page.rawBytes);
          if (!mounted) return;

          final straightened = await DocumentProcessor.straightenAndTrim(
            bytes: page.rawBytes,
            skewAngleDeg: skewDeg,
          );
          if (!mounted) return;

          final cleaned = await DocumentProcessor.processPage(
            originalBytes: straightened.bytes,
            filter: ScanFilter.magicColor,
            quarterTurns: page.quarterTurns,
          );
          if (!mounted) return;

          page.originalBytes = straightened.bytes;
          page.didPerspectiveWarp = straightened.didPerspectiveWarp;
          page.correctedSkewDeg = straightened.correctedSkewDeg;
          page.filter = ScanFilter.magicColor;
          page.processedBytes = cleaned;
        }
      } finally {
        if (mounted) {
          setState(() {
            _isProcessing = false;
            _sweepTrigger++;
          });
        }
      }
    }

    if (OcrEngine.supportsLocalOcr && _ocrText.isEmpty && mounted) {
      await _runLocalOcr();
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _vendorController.dispose();
    _amountController.dispose();
    _radarTitleController.dispose();
    super.dispose();
  }

  void _applyExtraction(ExtractedDocumentData data) {
    _extracted = data;
    _financeCurrency = data.currency;
    if (_financeCategories.contains(data.expenseCategory)) {
      _financeCategory = data.expenseCategory;
    }
    if (data.detectedDate != null) {
      _financeDate = data.detectedDate!;
    }
    if (data.vendor != null && data.vendor!.isNotEmpty) {
      _vendorController.text = data.vendor!;
    }
    if (data.totalAmount != null) {
      _amountController.text = data.totalAmount!.toStringAsFixed(2);
    }
    if (data.dueDate != null) {
      _radarDueDate = data.dueDate!;
    }
    if (data.suggestedReminderTitle != null &&
        data.suggestedReminderTitle!.isNotEmpty) {
      _radarTitleController.text = data.suggestedReminderTitle!;
    }

    if (!_isEditing) {
      _duplicateWarning = DuplicateDetector.findCandidate(
        existingDocs: ref.read(documentsProvider),
        ocrText: data.rawText,
        extracted: data,
      );
    }
  }

  Future<void> _runLocalOcr() async {
    if (_pages.isEmpty || _isAnalyzingOcr) return;
    setState(() => _isAnalyzingOcr = true);
    try {
      final bytesList = _pages.map((p) => p.processedBytes).toList();
      final text = await OcrEngine.recognizePages(bytesList);
      if (!mounted) return;
      final analysis = DocumentIntelligence.analyze(
        text,
        fallbackCategory: _selectedCategory,
      );
      setState(() {
        _ocrText = text;
        _applyExtraction(analysis);
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo analizar el texto OCR: $e')),
      );
    } finally {
      if (mounted) setState(() => _isAnalyzingOcr = false);
    }
  }

  Future<void> _openOcrTextEditor() async {
    final controller = TextEditingController(text: _ocrText);
    final edited = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) {
        final bottomInset = MediaQuery.of(context).viewInsets.bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Texto OCR detectado (Local)',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'Puedes revisar o corregir el texto; al guardar volveremos a extraer los datos.',
                style: Theme.of(context).textTheme.labelMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText: 'Texto extraído del documento...',
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Cancelar'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context, controller.text),
                      child: const Text('Re-analizar'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
    controller.dispose();

    if (edited == null || !mounted) return;
    final analysis = DocumentIntelligence.analyze(
      edited,
      fallbackCategory: _selectedCategory,
    );
    setState(() {
      _ocrText = edited.trim();
      _applyExtraction(analysis);
    });
  }

  Future<void> _pickRadarDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _radarDueDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(2040),
    );
    if (picked != null && mounted) {
      setState(() => _radarDueDate = picked);
    }
  }

  Future<bool?> _confirmDuplicateSave(DuplicateMatch match) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Posible documento duplicado'),
        content: Text(
          'AURA DUPLICATE encontró una coincidencia con "${match.existingDocument.title}".\n\n'
          '${match.reason}\n\n'
          '¿Deseas guardarlo de todos modos?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Guardar de todos modos'),
          ),
        ],
      ),
    );
  }

  Future<void> _applyFilterToCurrent(ScanFilter filter) async {
    if (_pages.isEmpty || _isProcessing) return;
    final page = _pages[_currentIndex];
    final previousBytes = page.processedBytes;

    setState(() {
      _isProcessing = true;
      _comparingOriginal = false;
      _processingStatus = 'Aplicando ${filter.label}...';
      _sweepBeforeBytes = previousBytes;
    });
    try {
      final updated = await DocumentProcessor.processPage(
        originalBytes: page.originalBytes,
        filter: filter,
        quarterTurns: page.quarterTurns,
      );
      if (!mounted) return;
      setState(() {
        page.filter = filter;
        page.processedBytes = updated;
        _sweepTrigger++;
      });
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _rotateCurrent() async {
    if (_pages.isEmpty || _isProcessing) return;
    final page = _pages[_currentIndex];
    setState(() {
      _isProcessing = true;
      _processingStatus = 'Rotando página...';
      _sweepBeforeBytes = page.processedBytes;
    });
    try {
      final nextTurns = (page.quarterTurns + 1) % 4;
      final updated = await DocumentProcessor.processPage(
        originalBytes: page.originalBytes,
        filter: page.filter,
        quarterTurns: nextTurns,
      );
      if (!mounted) return;
      setState(() {
        page.quarterTurns = nextTurns;
        page.processedBytes = updated;
      });
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _cropCurrent() async {
    if (_pages.isEmpty || _isProcessing || _isSaving) return;
    final page = _pages[_currentIndex];

    Uint8List inputForCrop = page.originalBytes;
    if (page.quarterTurns != 0) {
      setState(() {
        _isProcessing = true;
        _processingStatus = 'Preparando recorte...';
        _sweepBeforeBytes = page.processedBytes;
      });
      try {
        inputForCrop = await DocumentProcessor.processPage(
          originalBytes: page.originalBytes,
          filter: ScanFilter.original,
          quarterTurns: page.quarterTurns,
          quality: 96,
          maxDimension: 2000,
        );
      } finally {
        if (mounted) setState(() => _isProcessing = false);
      }
    }

    if (!mounted) return;
    final croppedBytes = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        builder: (_) => PerspectiveCropScreen(imageBytes: inputForCrop),
      ),
    );

    if (croppedBytes == null || !mounted) return;

    setState(() {
      _isProcessing = true;
      _comparingOriginal = false;
      _processingStatus = 'Ajustando perspectiva y nitidez...';
      _sweepBeforeBytes = croppedBytes;
    });
    try {
      final reprocessed = page.filter == ScanFilter.original
          ? croppedBytes
          : await DocumentProcessor.processPage(
              originalBytes: croppedBytes,
              filter: page.filter,
              quarterTurns: 0,
            );
      if (!mounted) return;
      setState(() {
        page.rawBytes = croppedBytes;
        page.originalBytes = croppedBytes;
        page.quarterTurns = 0;
        page.correctedSkewDeg = 0.0;
        page.didPerspectiveWarp = true;
        page.processedBytes = reprocessed;
        _sweepTrigger++;
      });
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }

    if (OcrEngine.supportsLocalOcr && mounted) {
      await _runLocalOcr();
    }
  }

  Future<void> _redactCurrent() async {
    if (_pages.isEmpty || _isProcessing || _isSaving) return;
    final page = _pages[_currentIndex];

    final redactedBytes = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        builder: (_) => PrivacyRedactionScreen(
          imageBytes: page.processedBytes,
        ),
      ),
    );

    if (redactedBytes == null || !mounted) return;

    setState(() {
      _comparingOriginal = false;
      page.rawBytes = redactedBytes;
      page.originalBytes = redactedBytes;
      page.processedBytes = redactedBytes;
      page.quarterTurns = 0;
      page.filter = ScanFilter.original;
    });

    if (OcrEngine.supportsLocalOcr && mounted) {
      await _runLocalOcr();
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Censura AURA PRIVACY aplicada a esta página.'),
      ),
    );
  }

  Future<void> _addPages({required bool fromCamera}) async {
    if (_isProcessing || _isSaving) return;
    try {
      final newBytes = fromCamera
          ? await ScannerEngine.scanWithCamera(pageLimit: 10)
          : await ScannerEngine.importFromGallery();
      if (newBytes.isEmpty || !mounted) return;

      setState(() {
        _isProcessing = true;
        _processingStatus = 'Enderezando nuevas páginas...';
        _sweepBeforeBytes = newBytes.last;
      });
      try {
        final targetFilter = _pages.isNotEmpty
            ? _pages[_currentIndex].filter
            : ScanFilter.magicColor;
        for (final bytes in newBytes) {
          final skewDeg = await SkewDetector.detectSkewAngle(bytes);
          if (!mounted) return;
          final straightened = await DocumentProcessor.straightenAndTrim(
            bytes: bytes,
            skewAngleDeg: skewDeg,
          );
          if (!mounted) return;

          final cleaned = targetFilter == ScanFilter.original
              ? straightened.bytes
              : await DocumentProcessor.processPage(
                  originalBytes: straightened.bytes,
                  filter: targetFilter,
                  quarterTurns: 0,
                );
          if (!mounted) return;
          final page = _EditablePage(
            rawBytes: bytes,
            originalBytes: straightened.bytes,
            processedBytes: cleaned,
          )
            ..filter = targetFilter
            ..didPerspectiveWarp = straightened.didPerspectiveWarp
            ..correctedSkewDeg = straightened.correctedSkewDeg;
          _pages.add(page);
        }
        if (mounted) {
          setState(() {
            _currentIndex = _pages.length - 1;
            _sweepTrigger++;
          });
        }
      } finally {
        if (mounted) setState(() => _isProcessing = false);
      }

      if (OcrEngine.supportsLocalOcr && mounted) {
        await _runLocalOcr();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudieron añadir páginas: $e')),
      );
    }
  }

  void _moveCurrentPage(int delta) {
    final target = _currentIndex + delta;
    if (target < 0 || target >= _pages.length) return;
    setState(() {
      final item = _pages.removeAt(_currentIndex);
      _pages.insert(target, item);
      _currentIndex = target;
    });
  }

  void _deleteCurrentPage() {
    if (_pages.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('El documento debe tener al menos una página.'),
        ),
      );
      return;
    }
    setState(() {
      _pages.removeAt(_currentIndex);
      if (_currentIndex >= _pages.length) {
        _currentIndex = _pages.length - 1;
      }
    });
  }

  Future<void> _saveDocument({required bool shareAfter}) async {
    if (_pages.isEmpty || _isSaving) return;

    double? confirmedAmount;
    if (_registerInFinance) {
      confirmedAmount = double.tryParse(
        _amountController.text.trim().replaceAll(',', '.'),
      );
      if (confirmedAmount == null || confirmedAmount <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Ingresa un monto válido para registrar el movimiento en Finanzas.',
            ),
          ),
        );
        return;
      }
    }

    setState(() => _isSaving = true);

    try {
      final processedList = _pages.map((p) => p.processedBytes).toList();
      final exportBytes = await DocumentProcessor.buildExportBytes(
        processedPages: processedList,
        format: _selectedFormat,
        compression: _selectedCompression,
      );

      if (!_isEditing) {
        final hash = DuplicateDetector.computeContentHash(exportBytes);
        final dup = DuplicateDetector.findCandidate(
          existingDocs: ref.read(documentsProvider),
          contentHash: hash,
          ocrText: _ocrText,
          extracted: _extracted,
        );
        if (dup != null) {
          if (!mounted) return;
          final proceed = await _confirmDuplicateSave(dup);
          if (proceed != true) return;
        }
      }

      final title = _titleController.text.trim().isEmpty
          ? 'Documento_AURA'
          : _titleController.text.trim();
      final formatLabel = _selectedFormat.fileFormat;
      final isSinglePageExport = _selectedFormat == ExportFormat.jpg ||
          _selectedFormat == ExportFormat.png ||
          _selectedFormat == ExportFormat.idCardSinglePagePdf;
      final pageCount = isSinglePageExport ? 1 : _pages.length;

      final existing = widget.args.existingDocument;
      final savedDoc = existing != null
          ? await ref.read(documentsProvider.notifier).updateExistingDocument(
                existing: existing,
                title: title,
                category: _selectedCategory,
                format: formatLabel,
                pageCount: pageCount,
                fileBytes: exportBytes,
                sourcePages: processedList,
                ocrText: _ocrText,
              )
          : await ref.read(documentsProvider.notifier).saveNewDocument(
                title: title,
                category: _selectedCategory,
                format: formatLabel,
                pageCount: pageCount,
                fileBytes: exportBytes,
                sourcePages: processedList,
                ocrText: _ocrText,
              );

      if (_registerInFinance && confirmedAmount != null) {
        await ref.read(financeProvider.notifier).addTransaction(
              title: _vendorController.text.trim().isNotEmpty
                  ? _vendorController.text.trim()
                  : savedDoc.title,
              amount: confirmedAmount,
              type: _financeType,
              category: _financeCategory,
              currency: _financeCurrency,
              date: _financeDate,
              vendor: _vendorController.text.trim(),
              documentId: savedDoc.id,
              notes: 'Confirmado desde ${savedDoc.title}',
            );
      }

      if (_registerInRadar) {
        final radarTitle = _radarTitleController.text.trim().isNotEmpty
            ? _radarTitleController.text.trim()
            : 'Vencimiento ${savedDoc.title}';
        await ref.read(radarProvider.notifier).addAlert(
              title: radarTitle,
              category: _selectedCategory,
              dueDate: _radarDueDate,
              documentId: savedDoc.id,
              remindDays: _radarOffsets.toList(),
              notes: 'Programado desde ${savedDoc.title}',
            );
      }

      if (!mounted) return;

      if (shareAfter) {
        final safeName = savedDoc.title.replaceAll(RegExp(r'[^\w\-]'), '_');
        if (savedDoc.isPdf) {
          await Printing.sharePdf(
            bytes: exportBytes,
            filename: '$safeName.pdf',
          );
        } else if (savedDoc.isPng) {
          await Share.shareXFiles(
            [
              XFile.fromData(
                exportBytes,
                mimeType: 'image/png',
                name: '$safeName.png',
              ),
            ],
            text: savedDoc.title,
          );
        } else {
          await Share.shareXFiles(
            [
              XFile.fromData(
                exportBytes,
                mimeType: 'image/jpeg',
                name: '$safeName.jpg',
              ),
            ],
            text: savedDoc.title,
          );
        }
      }

      if (!mounted) return;
      final extras = <String>[];
      if (_registerInFinance) extras.add('Finanzas');
      if (_registerInRadar) extras.add('Radar');
      final suffix = extras.isEmpty ? '' : ' + ${extras.join(' y ')}';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${_isEditing ? 'Actualizado' : 'Guardado'}: ${savedDoc.title} (${savedDoc.formattedSize})$suffix',
          ),
        ),
      );

      if (_isEditing) {
        context.pop(savedDoc);
      } else {
        context.go('/documents');
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al guardar documento: $e')),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    if (_pages.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Revisar documento')),
        body: const Center(child: Text('No hay páginas capturadas.')),
      );
    }

    final currentPage = _pages[_currentIndex];
    final extracted = _extracted;
    final beforeBytes = _comparingOriginal
        ? currentPage.rawBytes
        : (_sweepBeforeBytes ?? currentPage.rawBytes);
    final sweepColor =
        colors.isExecutiveGold ? colors.accent : const Color(0xFF38BDF8);

    final radarDateLabel =
        '${_radarDueDate.day.toString().padLeft(2, '0')}/${_radarDueDate.month.toString().padLeft(2, '0')}/${_radarDueDate.year}';

    final statusBadgeText = currentPage.didPerspectiveWarp
        ? 'Perspectiva ajustada'
        : (currentPage.correctedSkewDeg.abs() >= 0.7
            ? 'Enderezado ${currentPage.correctedSkewDeg.abs().toStringAsFixed(1)}°'
            : null);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${_isEditing ? 'Editar' : 'Revisar'} (${_currentIndex + 1}/${_pages.length})',
        ),
        actions: [
          IconButton(
            tooltip: 'Añadir con cámara',
            onPressed: () => _addPages(fromCamera: true),
            icon: const Icon(Icons.add_a_photo_outlined),
          ),
          IconButton(
            tooltip: 'Añadir desde galería',
            onPressed: () => _addPages(fromCamera: false),
            icon: const Icon(Icons.add_photo_alternate_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            flex: 4,
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              decoration: BoxDecoration(
                color: const Color(0xFF111827),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.border),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: ScanSweepPreview(
                          beforeBytes: beforeBytes,
                          afterBytes: currentPage.processedBytes,
                          isProcessing: _isProcessing,
                          sweepTrigger: _sweepTrigger,
                          comparingOriginal: _comparingOriginal,
                          accentColor: sweepColor,
                          statusLabel: _processingStatus,
                        ),
                      ),
                    ),
                  ),
                  if (_comparingOriginal)
                    Positioned(
                      left: 10,
                      top: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(200),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'Foto original',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    )
                  else if (!_isProcessing && statusBadgeText != null)
                    Positioned(
                      left: 10,
                      top: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(185),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: sweepColor.withAlpha(140),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.straighten_rounded,
                              size: 13,
                              color: sweepColor,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              statusBadgeText,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (currentPage.filter != ScanFilter.original && !_isProcessing)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: GestureDetector(
                        onTapDown: (_) =>
                            setState(() => _comparingOriginal = true),
                        onTapUp: (_) =>
                            setState(() => _comparingOriginal = false),
                        onTapCancel: () =>
                            setState(() => _comparingOriginal = false),
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(
                            color: _comparingOriginal
                                ? colors.accent
                                : colors.surface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: _comparingOriginal
                                  ? colors.accent
                                  : colors.border,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.compare_rounded,
                                size: 16,
                                color: _comparingOriginal
                                    ? colors.onAccent
                                    : colors.textPrimary,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Comparar',
                                style: TextStyle(
                                  color: _comparingOriginal
                                      ? colors.onAccent
                                      : colors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  _ToolbarChipButton(
                    icon: Icons.privacy_tip_outlined,
                    label: 'Censurar',
                    onTap: _redactCurrent,
                  ),
                  const SizedBox(width: 6),
                  _ToolbarChipButton(
                    icon: Icons.crop_rounded,
                    label: 'Recortar',
                    onTap: _cropCurrent,
                  ),
                  const SizedBox(width: 6),
                  _ToolbarChipButton(
                    icon: Icons.rotate_right_rounded,
                    label: 'Rotar',
                    onTap: _rotateCurrent,
                  ),
                  if (_pages.length > 1) ...[
                    const SizedBox(width: 6),
                    _ToolbarIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Mover antes',
                      onTap: _currentIndex > 0
                          ? () => _moveCurrentPage(-1)
                          : null,
                    ),
                    const SizedBox(width: 6),
                    _ToolbarIconButton(
                      icon: Icons.arrow_forward_rounded,
                      tooltip: 'Mover después',
                      onTap: _currentIndex < _pages.length - 1
                          ? () => _moveCurrentPage(1)
                          : null,
                    ),
                  ],
                  const SizedBox(width: 6),
                  _ToolbarIconButton(
                    icon: Icons.delete_outline_rounded,
                    tooltip: 'Eliminar página',
                    isDanger: true,
                    onTap: _deleteCurrentPage,
                  ),
                ],
              ),
            ),
          ),

          if (_pages.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SizedBox(
                height: 54,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: _pages.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final selected = index == _currentIndex;
                    return GestureDetector(
                      onTap: () => setState(() {
                        _currentIndex = index;
                        _sweepBeforeBytes = _pages[index].rawBytes;
                      }),
                      child: Container(
                        width: 46,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: selected ? colors.accent : colors.border,
                            width: selected ? 2 : 1,
                          ),
                        ),
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.memory(
                                  _pages[index].processedBytes,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                            Positioned(
                              left: 3,
                              bottom: 3,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withAlpha(170),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '${index + 1}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: (_isSaving || _isProcessing)
                        ? null
                        : () => _saveDocument(shareAfter: true),
                    icon: const Icon(Icons.share_outlined, size: 19),
                    label: const Text(
                      'Compartir',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: (_isSaving || _isProcessing)
                        ? null
                        : () => _saveDocument(shareAfter: false),
                    icon: _isSaving
                        ? SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.onAccent,
                            ),
                          )
                        : const Icon(Icons.check_rounded, size: 19),
                    label: Text(
                      _isSaving
                          ? 'Guardando...'
                          : (_isEditing ? 'Actualizar' : 'Guardar'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(),

          Expanded(
            flex: 5,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
              children: [
                Text('Filtro de escáner', style: textTheme.labelMedium),
                const SizedBox(height: 6),
                SizedBox(
                  height: 38,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: ScanFilter.values.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (context, index) {
                      final filter = ScanFilter.values[index];
                      final selected = currentPage.filter == filter;
                      return ChoiceChip(
                        label: Text(filter.label),
                        selected: selected,
                        onSelected: (_) => _applyFilterToCurrent(filter),
                        selectedColor: colors.accent,
                        backgroundColor: colors.surface,
                        visualDensity: VisualDensity.compact,
                        side: BorderSide(
                          color: selected ? colors.accent : colors.border,
                        ),
                        labelStyle: TextStyle(
                          color: selected ? colors.onAccent : colors.textPrimary,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                        showCheckmark: false,
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),

                if (_duplicateWarning != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colors.warning.withAlpha(24),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.warning.withAlpha(120)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.copy_all_rounded,
                          color: colors.warning,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Posible duplicado de "${_duplicateWarning!.existingDocument.title}": ${_duplicateWarning!.reason}',
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: (extracted != null && extracted.needsReview)
                          ? colors.warning.withAlpha(150)
                          : colors.border,
                    ),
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
                            child: Text(
                              'Inteligencia AURA (OCR local)',
                              style: textTheme.titleMedium?.copyWith(fontSize: 14),
                            ),
                          ),
                          if (_isAnalyzingOcr)
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else if (OcrEngine.supportsLocalOcr)
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: _runLocalOcr,
                              child: Text(
                                _ocrText.isEmpty ? 'Leer OCR' : 'Re-leer',
                                style: const TextStyle(fontSize: 12),
                              ),
                            )
                          else
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: _openOcrTextEditor,
                              child: const Text(
                                'Texto manual',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                      if (_isAnalyzingOcr) ...[
                        const SizedBox(height: 6),
                        Text(
                          'Leyendo texto y detectando campos en este dispositivo...',
                          style: textTheme.labelMedium,
                        ),
                      ] else if (extracted != null && _ocrText.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            _InfoTag(
                              label: 'Tipo: ${extracted.suggestedCategory}',
                              color: colors.accent,
                            ),
                            _InfoTag(
                              label: '${extracted.wordCount} palabras',
                              color: colors.success,
                            ),
                            if (extracted.formattedAmount != null)
                              _InfoTag(
                                label: 'Monto: ${extracted.formattedAmount}',
                                color: extracted.needsReview
                                    ? colors.warning
                                    : colors.success,
                              ),
                            if (extracted.formattedDueDate != null)
                              _InfoTag(
                                label: 'Vence: ${extracted.formattedDueDate}',
                                color: colors.warning,
                              ),
                            if (extracted.taxId != null)
                              _InfoTag(
                                label: 'ID: ${extracted.taxId}',
                                color: colors.textSecondary,
                              ),
                            if (extracted.formattedDate != null)
                              _InfoTag(
                                label: extracted.formattedDate!,
                                color: colors.textSecondary,
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                              ),
                              onPressed: () {
                                setState(() {
                                  _selectedCategory = extracted.suggestedCategory;
                                  _titleController.text = extracted.suggestedTitle;
                                });
                              },
                              icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                              label: const Text(
                                'Aplicar nombre y carpeta',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                            const Spacer(),
                            TextButton(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 6),
                              ),
                              onPressed: _openOcrTextEditor,
                              child: const Text(
                                'Ver texto',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ] else ...[
                        const SizedBox(height: 4),
                        Text(
                          OcrEngine.supportsLocalOcr
                              ? 'Toca "Leer OCR" para indexar el texto y detectar datos de facturas.'
                              : 'En vista previa web puedes pegar texto con "Texto manual" para probar el extractor.',
                          style: textTheme.labelMedium,
                        ),
                      ],
                      const Divider(height: 18),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: _registerInFinance,
                        onChanged: (v) => setState(() => _registerInFinance = v),
                        title: Text(
                          'Registrar en Finanzas (con tu confirmación)',
                          style: textTheme.titleMedium?.copyWith(fontSize: 13),
                        ),
                        subtitle: Text(
                          'Verifica emisor y monto antes de guardar.',
                          style: textTheme.labelMedium,
                        ),
                      ),
                      if (_registerInFinance) ...[
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: ChoiceChip(
                                label: const Text('Gasto'),
                                selected: _financeType == TransactionType.expense,
                                onSelected: (_) => setState(
                                  () => _financeType = TransactionType.expense,
                                ),
                                selectedColor: colors.accent,
                                backgroundColor: colors.background,
                                labelStyle: TextStyle(
                                  color: _financeType == TransactionType.expense
                                      ? colors.onAccent
                                      : colors.textPrimary,
                                  fontSize: 12,
                                ),
                                showCheckmark: false,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: ChoiceChip(
                                label: const Text('Ingreso'),
                                selected: _financeType == TransactionType.income,
                                onSelected: (_) => setState(
                                  () => _financeType = TransactionType.income,
                                ),
                                selectedColor: colors.success,
                                backgroundColor: colors.background,
                                labelStyle: TextStyle(
                                  color: _financeType == TransactionType.income
                                      ? Colors.white
                                      : colors.textPrimary,
                                  fontSize: 12,
                                ),
                                showCheckmark: false,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          controller: _vendorController,
                          decoration: const InputDecoration(
                            labelText: 'Emisor / Concepto',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: _amountController,
                                keyboardType: const TextInputType.numberWithOptions(
                                  decimal: true,
                                ),
                                decoration: InputDecoration(
                                  labelText: 'Monto ($_financeCurrency)',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: _financeCategory,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Categoría',
                                  isDense: true,
                                ),
                                items: _financeCategories
                                    .map(
                                      (c) => DropdownMenuItem(
                                        value: c,
                                        child: Text(
                                          c,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (value) {
                                  if (value != null) {
                                    setState(() => _financeCategory = value);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                      ],
                      const Divider(height: 18),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: _registerInRadar,
                        onChanged: (v) => setState(() => _registerInRadar = v),
                        title: Text(
                          'Programar en AURA RADAR (vencimiento)',
                          style: textTheme.titleMedium?.copyWith(fontSize: 13),
                        ),
                        subtitle: Text(
                          extracted?.formattedDueDate != null
                              ? 'Fecha sugerida: ${extracted!.formattedDueDate} • Notificaciones locales'
                              : 'Recibe alertas locales 30, 7 y 1 día antes.',
                          style: textTheme.labelMedium,
                        ),
                      ),
                      if (_registerInRadar) ...[
                        const SizedBox(height: 8),
                        TextField(
                          controller: _radarTitleController,
                          decoration: const InputDecoration(
                            labelText: 'Nombre del recordatorio',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _pickRadarDate,
                                icon: const Icon(Icons.event_outlined, size: 17),
                                label: Text('Vence: $radarDateLabel'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          children: const [30, 7, 1].map((days) {
                            final active = _radarOffsets.contains(days);
                            return FilterChip(
                              label: Text(days == 1 ? '1 día' : '$days días'),
                              selected: active,
                              onSelected: (v) {
                                setState(() {
                                  if (v) {
                                    _radarOffsets.add(days);
                                  } else {
                                    _radarOffsets.remove(days);
                                  }
                                });
                              },
                              selectedColor: colors.accent,
                              backgroundColor: colors.background,
                              visualDensity: VisualDensity.compact,
                              labelStyle: TextStyle(
                                color: active
                                    ? colors.onAccent
                                    : colors.textPrimary,
                                fontSize: 11,
                              ),
                              showCheckmark: false,
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),

                const SizedBox(height: 12),
                TextField(
                  controller: _titleController,
                  decoration: const InputDecoration(
                    labelText: 'Nombre del documento',
                    prefixIcon: Icon(Icons.description_outlined),
                  ),
                ),
                const SizedBox(height: 12),
                Text('Carpeta / Tipo', style: textTheme.labelMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: _categories.map((cat) {
                    final selected = _selectedCategory == cat;
                    return ChoiceChip(
                      label: Text(cat),
                      selected: selected,
                      onSelected: (_) =>
                          setState(() => _selectedCategory = cat),
                      selectedColor: colors.accent,
                      backgroundColor: colors.surface,
                      side: BorderSide(
                        color: selected ? colors.accent : colors.border,
                      ),
                      labelStyle: TextStyle(
                        color: selected ? colors.onAccent : colors.textPrimary,
                        fontSize: 12,
                      ),
                      showCheckmark: false,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Text('Formato', style: textTheme.labelMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: ExportFormat.values.map((fmt) {
                    final selected = _selectedFormat == fmt;
                    return ChoiceChip(
                      label: Text(fmt.label),
                      selected: selected,
                      onSelected: (_) =>
                          setState(() => _selectedFormat = fmt),
                      selectedColor: colors.accent,
                      backgroundColor: colors.surface,
                      side: BorderSide(
                        color: selected ? colors.accent : colors.border,
                      ),
                      labelStyle: TextStyle(
                        color: selected ? colors.onAccent : colors.textPrimary,
                        fontSize: 12,
                      ),
                      showCheckmark: false,
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                Text('Peso objetivo (Compresor)', style: textTheme.labelMedium),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: CompressionPreset.values.map((preset) {
                    final selected = _selectedCompression == preset;
                    return ChoiceChip(
                      label: Text(preset.label),
                      selected: selected,
                      onSelected: (_) =>
                          setState(() => _selectedCompression = preset),
                      selectedColor: colors.accent,
                      backgroundColor: colors.surface,
                      side: BorderSide(
                        color: selected ? colors.accent : colors.border,
                      ),
                      labelStyle: TextStyle(
                        color: selected ? colors.onAccent : colors.textPrimary,
                        fontSize: 12,
                      ),
                      showCheckmark: false,
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoTag extends StatelessWidget {
  const _InfoTag({
    required this.label,
    required this.color,
  });

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withAlpha(80)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _ToolbarChipButton extends StatelessWidget {
  const _ToolbarChipButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: colors.textPrimary),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolbarIconButton extends StatelessWidget {
  const _ToolbarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isDanger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool isDanger;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final enabled = onTap != null;
    final fgColor = isDanger
        ? colors.danger
        : (enabled ? colors.textPrimary : colors.textSecondary.withAlpha(110));

    return Tooltip(
      message: tooltip,
      child: Material(
        color: isDanger ? colors.danger.withAlpha(24) : colors.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isDanger ? colors.danger.withAlpha(90) : colors.border,
              ),
            ),
            child: Icon(icon, size: 18, color: fgColor),
          ),
        ),
      ),
    );
  }
}
