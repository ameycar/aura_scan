import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_theme.dart';
import '../scanner/scan_review_screen.dart';
import '../scanner/services/scanner_engine.dart';
import 'models/aura_document.dart';
import 'providers/documents_provider.dart';

class DocumentsScreen extends ConsumerStatefulWidget {
  const DocumentsScreen({super.key});

  @override
  ConsumerState<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends ConsumerState<DocumentsScreen> {
  final List<String> _filters = const [
    'Todos',
    'Facturas',
    'Recibos',
    'Contratos',
    'Identidad',
    'Otros',
  ];
  late final TextEditingController _searchController;
  int _selectedFilter = 0;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(documentsSearchQueryProvider),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _importImages() async {
    try {
      final pages = await ScannerEngine.importFromGallery();
      if (!mounted || pages.isEmpty) return;
      context.push(
        '/scanner/review',
        extra: ScanReviewArgs(initialPages: pages),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo importar: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final allDocuments = ref.watch(documentsProvider);
    final query = ref.watch(documentsSearchQueryProvider);

    if (_searchController.text != query) {
      _searchController.value = TextEditingValue(
        text: query,
        selection: TextSelection.collapsed(offset: query.length),
      );
    }

    final selectedCategory = _filters[_selectedFilter];
    final lowerQuery = query.trim().toLowerCase();

    final filteredDocs = allDocuments.where((doc) {
      final matchesCategory =
          selectedCategory == 'Todos' || doc.category == selectedCategory;
      if (!matchesCategory) return false;
      if (lowerQuery.isEmpty) return true;
      return doc.title.toLowerCase().contains(lowerQuery) ||
          doc.category.toLowerCase().contains(lowerQuery) ||
          doc.format.toLowerCase().contains(lowerQuery) ||
          doc.formattedDate.toLowerCase().contains(lowerQuery) ||
          doc.ocrText.toLowerCase().contains(lowerQuery);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Documentos'),
        actions: [
          IconButton(
            tooltip: 'Importar imágenes',
            onPressed: _importImages,
            icon: const Icon(Icons.upload_file_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: TextField(
              controller: _searchController,
              onChanged: (value) => ref
                  .read(documentsSearchQueryProvider.notifier)
                  .setQuery(value),
              decoration: InputDecoration(
                hintText: 'Buscar por nombre, tipo, fecha o OCR...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        tooltip: 'Limpiar búsqueda',
                        onPressed: () {
                          _searchController.clear();
                          ref
                              .read(documentsSearchQueryProvider.notifier)
                              .clear();
                        },
                        icon: const Icon(Icons.close_rounded, size: 20),
                      )
                    : null,
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              scrollDirection: Axis.horizontal,
              itemCount: _filters.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final isSelected = index == _selectedFilter;
                return ChoiceChip(
                  label: Text(_filters[index]),
                  selected: isSelected,
                  onSelected: (_) => setState(() => _selectedFilter = index),
                  selectedColor: colors.accent,
                  backgroundColor: colors.surface,
                  side: BorderSide(
                    color: isSelected ? colors.accent : colors.border,
                  ),
                  labelStyle: TextStyle(
                    color: isSelected ? colors.onAccent : colors.textPrimary,
                    fontWeight: FontWeight.w500,
                    fontSize: 13,
                  ),
                  showCheckmark: false,
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: filteredDocs.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.folder_open_rounded,
                            size: 48,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            allDocuments.isEmpty
                                ? 'Bóveda vacía'
                                : 'Sin resultados',
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            allDocuments.isEmpty
                                ? 'Escanea o importa tu primer documento para organizarlo en "$selectedCategory".'
                                : 'No encontramos documentos que coincidan con tu búsqueda o filtro.',
                            textAlign: TextAlign.center,
                            style:
                                textTheme.labelMedium?.copyWith(fontSize: 13),
                          ),
                          const SizedBox(height: 20),
                          SizedBox(
                            width: 220,
                            child: ElevatedButton.icon(
                              onPressed: () => context.push('/scanner'),
                              icon: const Icon(Icons.document_scanner_rounded),
                              label: const Text('Escanear ahora'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    itemCount: filteredDocs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final doc = filteredDocs[index];
                      return _VaultDocumentCard(
                        document: doc,
                        onTap: () =>
                            context.push('/documents/view', extra: doc),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _VaultDocumentCard extends StatelessWidget {
  const _VaultDocumentCard({
    required this.document,
    required this.onTap,
  });

  final AuraDocument document;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: colors.accent.withAlpha(24),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: Text(
                    document.format,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: colors.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(fontSize: 15),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${document.category} • ${document.pageCount} ${document.pageCount == 1 ? 'página' : 'páginas'} • ${document.formattedSize}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      document.formattedDate,
                      style: textTheme.labelMedium?.copyWith(fontSize: 11),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
