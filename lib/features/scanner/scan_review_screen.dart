import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/models/aura_document.dart';
import '../documents/providers/documents_provider.dart';
import 'services/document_processor.dart';
import 'services/scanner_engine.dart';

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
    required this.originalBytes,
    required this.processedBytes,
  });

  final Uint8List originalBytes;
  Uint8List processedBytes;
  ScanFilter filter = ScanFilter.original;
  int quarterTurns = 0;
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

  late final List<_EditablePage> _pages;
  late final TextEditingController _titleController;
  late String _selectedCategory;
  late ExportFormat _selectedFormat;
  CompressionPreset _selectedCompression = CompressionPreset.standard;
  int _currentIndex = 0;
  bool _isProcessing = false;
  bool _isSaving = false;

  bool get _isEditing => widget.args.existingDocument != null;

  @override
  void initState() {
    super.initState();
    _pages = widget.args.initialPages
        .map(
          (bytes) => _EditablePage(
            originalBytes: bytes,
            processedBytes: bytes,
          ),
        )
        .toList();

    final existing = widget.args.existingDocument;
    if (existing != null) {
      _selectedCategory = _categories.contains(existing.category)
          ? existing.category
          : 'Otros';
      _selectedFormat = existing.isPdf ? ExportFormat.pdf : ExportFormat.jpg;
      _titleController = TextEditingController(text: existing.title);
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
  }

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _applyFilterToCurrent(ScanFilter filter) async {
    if (_pages.isEmpty || _isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      final page = _pages[_currentIndex];
      final updated = await DocumentProcessor.processPage(
        originalBytes: page.originalBytes,
        filter: filter,
        quarterTurns: page.quarterTurns,
      );
      if (!mounted) return;
      setState(() {
        page.filter = filter;
        page.processedBytes = updated;
      });
    } finally {
      if (mounted) setState(() => _isProcessing = false);
    }
  }

  Future<void> _rotateCurrent() async {
    if (_pages.isEmpty || _isProcessing) return;
    setState(() => _isProcessing = true);
    try {
      final page = _pages[_currentIndex];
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

  Future<void> _addPages({required bool fromCamera}) async {
    if (_isProcessing || _isSaving) return;
    try {
      final newBytes = fromCamera
          ? await ScannerEngine.scanWithCamera(pageLimit: 10)
          : await ScannerEngine.importFromGallery();
      if (newBytes.isEmpty || !mounted) return;
      setState(() {
        for (final bytes in newBytes) {
          _pages.add(
            _EditablePage(originalBytes: bytes, processedBytes: bytes),
          );
        }
        _currentIndex = _pages.length - 1;
      });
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
    setState(() => _isSaving = true);

    try {
      final processedList = _pages.map((p) => p.processedBytes).toList();
      final exportBytes = await DocumentProcessor.buildExportBytes(
        processedPages: processedList,
        format: _selectedFormat,
        compression: _selectedCompression,
      );

      final title = _titleController.text.trim().isEmpty
          ? 'Documento_AURA'
          : _titleController.text.trim();
      final formatLabel = _selectedFormat.fileFormat;
      final pageCount = _selectedFormat == ExportFormat.jpg
          ? 1
          : (_selectedFormat == ExportFormat.idCardSinglePagePdf
              ? 1
              : _pages.length);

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
              )
          : await ref.read(documentsProvider.notifier).saveNewDocument(
                title: title,
                category: _selectedCategory,
                format: formatLabel,
                pageCount: pageCount,
                fileBytes: exportBytes,
                sourcePages: processedList,
              );

      if (!mounted) return;

      if (shareAfter) {
        final safeName = savedDoc.title.replaceAll(RegExp(r'[^\w\-]'), '_');
        if (savedDoc.isPdf) {
          await Printing.sharePdf(
            bytes: exportBytes,
            filename: '$safeName.pdf',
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${_isEditing ? 'Actualizado' : 'Guardado'}: ${savedDoc.title} (${savedDoc.formattedSize})',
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
          // Vista previa principal de la página actual
          Expanded(
            flex: 5,
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.border),
              ),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: InteractiveViewer(
                        minScale: 0.8,
                        maxScale: 4.0,
                        child: Center(
                          child: Image.memory(
                            currentPage.processedBytes,
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_isProcessing)
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(90),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Center(
                          child: CircularProgressIndicator(),
                        ),
                      ),
                    ),
                  // Controles rápidos sobre la hoja (rotar, mover orden, eliminar)
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Row(
                      children: [
                        if (_pages.length > 1) ...[
                          _FloatingToolButton(
                            icon: Icons.arrow_back_rounded,
                            tooltip: 'Mover antes',
                            onTap: _currentIndex > 0
                                ? () => _moveCurrentPage(-1)
                                : null,
                          ),
                          const SizedBox(width: 6),
                          _FloatingToolButton(
                            icon: Icons.arrow_forward_rounded,
                            tooltip: 'Mover después',
                            onTap: _currentIndex < _pages.length - 1
                                ? () => _moveCurrentPage(1)
                                : null,
                          ),
                          const SizedBox(width: 6),
                        ],
                        _FloatingToolButton(
                          icon: Icons.rotate_right_rounded,
                          tooltip: 'Rotar 90°',
                          onTap: _rotateCurrent,
                        ),
                        const SizedBox(width: 6),
                        _FloatingToolButton(
                          icon: Icons.delete_outline_rounded,
                          tooltip: 'Eliminar página',
                          isDanger: true,
                          onTap: _deleteCurrentPage,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Miniaturas multipágina
          if (_pages.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SizedBox(
                height: 58,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  scrollDirection: Axis.horizontal,
                  itemCount: _pages.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final selected = index == _currentIndex;
                    return GestureDetector(
                      onTap: () => setState(() => _currentIndex = index),
                      child: Container(
                        width: 48,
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

          // Barra fija de acciones rápidas: siempre visible sin hacer scroll
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: _isSaving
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
                      minimumSize: const Size.fromHeight(46),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    onPressed: _isSaving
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

          // Panel inferior desplazable con filtros y opciones completas de edición
          Expanded(
            flex: 5,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
              children: [
                Text('Filtro de imagen', style: textTheme.labelMedium),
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

class _FloatingToolButton extends StatelessWidget {
  const _FloatingToolButton({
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
    return Tooltip(
      message: tooltip,
      child: Material(
        color: isDanger
            ? colors.danger.withAlpha(220)
            : Colors.black.withAlpha(175),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(
              icon,
              size: 20,
              color: enabled ? Colors.white : Colors.white38,
            ),
          ),
        ),
      ),
    );
  }
}
