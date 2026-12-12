import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_theme.dart';

class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key});

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends State<DocumentsScreen> {
  final List<String> _filters = const [
    'Todos',
    'Facturas',
    'Recibos',
    'Contratos',
    'Identidad',
  ];
  int _selectedFilter = 0;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Documentos'),
        actions: [
          IconButton(
            tooltip: 'Importar archivo',
            onPressed: () {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Importación y conversor listos en Sprint 2'),
                ),
              );
            },
            icon: const Icon(Icons.upload_file_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'Buscar por título o texto OCR...',
                prefixIcon: Icon(Icons.search_rounded),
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
          Expanded(
            child: Center(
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
                      'Bóveda vacía',
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Escanea tu primer documento para organizarlo automáticamente en "${_filters[_selectedFilter]}".',
                      textAlign: TextAlign.center,
                      style: textTheme.labelMedium?.copyWith(fontSize: 13),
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
            ),
          ),
        ],
      ),
    );
  }
}
