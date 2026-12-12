import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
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

  @override
  void initState() {
    super.initState();
    _doc = widget.document;
    _loadFile();
  }

  Future<void> _loadFile() async {
    final data = await DocumentStorage.readDocumentBytes(_doc);
    if (!mounted) return;
    setState(() {
      _bytes = data;
      _loading = false;
    });
  }

  Future<void> _shareFile() async {
    final data = _bytes;
    if (data == null) return;
    final safeName = _doc.title.replaceAll(RegExp(r'[^\w\-]'), '_');
    if (_doc.isPdf) {
      await Printing.sharePdf(bytes: data, filename: '$safeName.pdf');
    } else {
      await Share.shareXFiles(
        [
          XFile.fromData(
            data,
            mimeType: 'image/jpeg',
            name: '$safeName.jpg',
          ),
        ],
        text: _doc.title,
      );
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

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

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
          IconButton(
            tooltip: 'Compartir / Exportar',
            onPressed: _bytes != null ? _shareFile : null,
            icon: const Icon(Icons.share_outlined),
          ),
          IconButton(
            tooltip: 'Renombrar',
            onPressed: _renameDialog,
            icon: const Icon(Icons.edit_outlined),
          ),
          IconButton(
            tooltip: 'Eliminar',
            onPressed: _confirmDelete,
            icon: Icon(Icons.delete_outline_rounded, color: colors.danger),
          ),
        ],
      ),
      body: _loading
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
              : _doc.isPdf
                  ? PdfPreview(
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
                          child: Image.memory(_bytes!, fit: BoxFit.contain),
                        ),
                      ),
                    ),
    );
  }
}
