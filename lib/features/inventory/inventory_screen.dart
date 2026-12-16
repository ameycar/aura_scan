import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../settings/providers/preferences_provider.dart';
import 'models/inventory_item.dart';
import 'providers/inventory_provider.dart';
import 'services/barcode_reader.dart';

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  static const List<String> _categories = [
    'Productos',
    'Insumos',
    'Medicamentos',
    'Equipos',
    'Papelería',
    'Otros',
  ];

  static const List<String> _units = [
    'und',
    'caja',
    'frasco',
    'paq',
    'kg',
    'lt',
  ];

  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _selectedFilter = 'Todos';
  bool _scanning = false;
  bool _exporting = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _scanCodeFlow() async {
    if (_scanning) return;

    if (!BarcodeReader.supportsCameraScan) {
      await _openManualCodeLookupDialog();
      return;
    }

    final source = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        final colors = sheetContext.auraColors;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.qr_code_scanner_rounded, color: colors.accent),
                    const SizedBox(width: 8),
                    Text(
                      'Escanear código de barras o QR',
                      style: Theme.of(sheetContext).textTheme.titleMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: colors.accent.withAlpha(26),
                    child: Icon(Icons.camera_alt_outlined, color: colors.accent),
                  ),
                  title: const Text('Usar cámara'),
                  subtitle: const Text(
                    'Foto rápida al código EAN, UPC, Code128 o QR',
                  ),
                  onTap: () => Navigator.pop(sheetContext, 'camera'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: colors.accent.withAlpha(26),
                    child:
                        Icon(Icons.photo_library_outlined, color: colors.accent),
                  ),
                  title: const Text('Elegir foto de galería'),
                  subtitle: const Text('Leer código desde una imagen guardada'),
                  onTap: () => Navigator.pop(sheetContext, 'gallery'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: colors.background,
                    child: Icon(
                      Icons.keyboard_alt_outlined,
                      color: colors.textPrimary,
                    ),
                  ),
                  title: const Text('Ingresar código manual'),
                  subtitle: const Text('Buscar o crear por SKU / código'),
                  onTap: () => Navigator.pop(sheetContext, 'manual'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (source == null || !mounted) return;
    if (source == 'manual') {
      await _openManualCodeLookupDialog();
      return;
    }

    setState(() => _scanning = true);
    try {
      final scanned = await BarcodeReader.scan(fromCamera: source == 'camera');
      if (!mounted || scanned == null) return;
      if (scanned.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se detectó un código claro en la imagen. Acerca un poco más el código e intenta de nuevo.',
            ),
          ),
        );
        return;
      }

      HapticFeedback.mediumImpact();
      await _handleDetectedCode(scanned);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al leer el código: $e')),
      );
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _openManualCodeLookupDialog() async {
    final ctrl = TextEditingController();
    final entered = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Buscar o registrar código'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Código de barras / SKU / QR',
            prefixIcon: Icon(Icons.qr_code_2_rounded),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, ctrl.text.trim()),
            child: const Text('Continuar'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (entered == null || entered.isEmpty || !mounted) return;
    await _handleDetectedCode(entered);
  }

  Future<void> _handleDetectedCode(String code) async {
    final existing = ref.read(inventoryProvider.notifier).findByCode(code);
    if (existing != null) {
      await _showScannedExistingSheet(existing);
    } else {
      await _openItemEditor(prefilledCode: code);
    }
  }

  Future<void> _showScannedExistingSheet(InventoryItem item) async {
    final prefs = ref.read(preferencesProvider);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        final colors = sheetContext.auraColors;
        final textTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.check_circle_rounded, color: colors.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Producto encontrado',
                        style: textTheme.titleMedium,
                      ),
                    ),
                    Text(
                      item.code,
                      style: GoogleFonts.robotoMono(
                        fontSize: 11,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  item.name,
                  style: textTheme.titleMedium?.copyWith(fontSize: 16),
                ),
                const SizedBox(height: 4),
                Text(
                  'Stock actual: ${item.quantity} ${item.unit} • Precio: ${prefs.formatAmount(item.unitPrice)}',
                  style: textTheme.labelMedium,
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.pop(sheetContext, 'sub1'),
                        icon: const Icon(Icons.remove_rounded, size: 18),
                        label: const Text('Restar 1'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.pop(sheetContext, 'add1'),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Sumar 1'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: () => Navigator.pop(sheetContext, 'edit'),
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: const Text('Editar ficha completa'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (action == null || !mounted) return;
    if (action == 'add1') {
      await ref.read(inventoryProvider.notifier).adjustQuantity(item.id, 1);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('+1 agregado a "${item.name}".')),
      );
    } else if (action == 'sub1') {
      await ref.read(inventoryProvider.notifier).adjustQuantity(item.id, -1);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('-1 descontado de "${item.name}".')),
      );
    } else if (action == 'edit') {
      await _openItemEditor(existing: item);
    }
  }

  Future<void> _openItemEditor({
    InventoryItem? existing,
    String? prefilledCode,
  }) async {
    final codeCtrl = TextEditingController(
      text: existing?.code ?? prefilledCode ?? '',
    );
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final qtyCtrl = TextEditingController(
      text: (existing?.quantity ?? 1).toString(),
    );
    final minCtrl = TextEditingController(
      text: (existing?.minStock ?? 5).toString(),
    );
    final priceCtrl = TextEditingController(
      text: existing != null && existing.unitPrice > 0
          ? existing.unitPrice.toStringAsFixed(2)
          : '',
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');

    var selectedCategory =
        existing != null && _categories.contains(existing.category)
            ? existing.category
            : _categories.first;
    var selectedUnit = existing != null && _units.contains(existing.unit)
        ? existing.unit
        : _units.first;

    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        final colors = sheetContext.auraColors;
        final textTheme = Theme.of(sheetContext).textTheme;
        final bottomInset = MediaQuery.of(sheetContext).viewInsets.bottom;

        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(20, 18, 20, 18 + bottomInset),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            existing == null
                                ? 'Nuevo ítem de inventario'
                                : 'Editar producto',
                            style: textTheme.titleMedium,
                          ),
                        ),
                        if (existing != null)
                          IconButton(
                            tooltip: 'Eliminar ítem',
                            onPressed: () =>
                                Navigator.pop(sheetContext, 'delete'),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: colors.danger,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: nameCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Nombre del producto / insumo *',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: codeCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Código de barras / SKU / QR',
                        prefixIcon: Icon(Icons.qr_code_2_rounded, size: 19),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: qtyCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Stock actual',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: minCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Stock mínimo',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: priceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText:
                                  'Precio (${ref.read(preferencesProvider).currency})',
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text('Categoría', style: textTheme.labelMedium),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _categories.map((cat) {
                        final selected = selectedCategory == cat;
                        return ChoiceChip(
                          label: Text(cat),
                          selected: selected,
                          onSelected: (_) =>
                              setModalState(() => selectedCategory = cat),
                          selectedColor: colors.accent,
                          backgroundColor: colors.background,
                          visualDensity: VisualDensity.compact,
                          labelStyle: TextStyle(
                            color:
                                selected ? colors.onAccent : colors.textPrimary,
                            fontSize: 12,
                          ),
                          showCheckmark: false,
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                    Text('Unidad', style: textTheme.labelMedium),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _units.map((u) {
                        final selected = selectedUnit == u;
                        return ChoiceChip(
                          label: Text(u),
                          selected: selected,
                          onSelected: (_) =>
                              setModalState(() => selectedUnit = u),
                          selectedColor: colors.accent,
                          backgroundColor: colors.background,
                          visualDensity: VisualDensity.compact,
                          labelStyle: TextStyle(
                            color:
                                selected ? colors.onAccent : colors.textPrimary,
                            fontSize: 12,
                          ),
                          showCheckmark: false,
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: notesCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Ubicación / lote / notas (opcional)',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            child: const Text('Cancelar'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: ElevatedButton.icon(
                            onPressed: () {
                              if (nameCtrl.text.trim().isEmpty) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Ingresa el nombre del producto.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              Navigator.pop(sheetContext, 'save');
                            },
                            icon: const Icon(Icons.check_rounded, size: 18),
                            label: Text(
                              existing == null ? 'Agregar' : 'Guardar cambios',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (result == 'save' && mounted) {
      final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
      final minStock = int.tryParse(minCtrl.text.trim()) ?? 5;
      final price = double.tryParse(
            priceCtrl.text.trim().replaceAll(',', '.'),
          ) ??
          0.0;
      await ref.read(inventoryProvider.notifier).saveItem(
            existingId: existing?.id,
            code: codeCtrl.text.trim(),
            name: nameCtrl.text.trim(),
            category: selectedCategory,
            quantity: qty,
            minStock: minStock,
            unitPrice: price,
            unit: selectedUnit,
            notes: notesCtrl.text.trim(),
          );
    } else if (result == 'delete' && existing != null && mounted) {
      await ref.read(inventoryProvider.notifier).deleteItem(existing.id);
    }

    codeCtrl.dispose();
    nameCtrl.dispose();
    qtyCtrl.dispose();
    minCtrl.dispose();
    priceCtrl.dispose();
    notesCtrl.dispose();
  }

  Future<void> _exportCsv(List<InventoryItem> items) async {
    if (_exporting) return;
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Agrega al menos un producto para exportar el inventario.',
          ),
        ),
      );
      return;
    }
    setState(() => _exporting = true);
    try {
      final prefs = ref.read(preferencesProvider);
      final bytes = BarcodeReader.buildInventoryCsvBytes(
        items: items,
        currency: prefs.currency,
      );
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      await Share.shareXFiles(
        [
          XFile.fromData(
            bytes,
            mimeType: 'text/csv',
            name: 'AURA_INVENTORY_$stamp.csv',
          ),
        ],
        text: 'Inventario AURA SCAN (${items.length} ítems)',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al exportar inventario: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final prefs = ref.watch(preferencesProvider);
    final items = ref.watch(inventoryProvider);

    final totalUnits = items.fold<int>(0, (sum, i) => sum + i.quantity);
    final totalValue = items.fold<double>(0.0, (sum, i) => sum + i.totalValue);
    final lowStockCount = items.where((i) => i.isLowStock).length;

    final query = _searchQuery.trim().toLowerCase();
    final filtered = items.where((item) {
      if (_selectedFilter == 'Stock bajo' && !item.isLowStock) return false;
      if (_selectedFilter != 'Todos' &&
          _selectedFilter != 'Stock bajo' &&
          item.category != _selectedFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return item.name.toLowerCase().contains(query) ||
          item.code.toLowerCase().contains(query) ||
          item.category.toLowerCase().contains(query) ||
          item.notes.toLowerCase().contains(query);
    }).toList();

    final filterChips = <String>['Todos', 'Stock bajo', ..._categories];

    return Scaffold(
      appBar: AppBar(
        title: const Text('AURA INVENTORY'),
        actions: [
          IconButton(
            tooltip: 'Conteo visual (AURA COUNT)',
            onPressed: () => context.push('/count'),
            icon: const Icon(Icons.format_list_numbered_rtl_rounded),
          ),
          IconButton(
            tooltip: 'Exportar inventario (CSV / Excel)',
            onPressed: _exporting ? null : () => _exportCsv(items),
            icon: _exporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_rounded),
          ),
          IconButton(
            tooltip: 'Escanear código de barras o QR',
            onPressed: _scanning ? null : _scanCodeFlow,
            icon: const Icon(Icons.qr_code_scanner_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          // Resumen KPI
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 10),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.border),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _InvKpi(
                      label: 'Ítems',
                      value: '${items.length}',
                      color: colors.textPrimary,
                    ),
                  ),
                  Container(width: 1, height: 30, color: colors.border),
                  Expanded(
                    child: _InvKpi(
                      label: 'Unidades',
                      value: '$totalUnits',
                      color: colors.accent,
                    ),
                  ),
                  Container(width: 1, height: 30, color: colors.border),
                  Expanded(
                    child: _InvKpi(
                      label: 'Valorizado',
                      value: prefs.formatAmount(totalValue),
                      color: colors.success,
                    ),
                  ),
                  Container(width: 1, height: 30, color: colors.border),
                  Expanded(
                    child: _InvKpi(
                      label: 'Stock bajo',
                      value: '$lowStockCount',
                      color: lowStockCount > 0 ? colors.danger : colors.success,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Botones principales de captura: Barras/QR + Conteo Visual + Manual
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: _scanning ? null : _scanCodeFlow,
                    icon: _scanning
                        ? SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: colors.onAccent,
                            ),
                          )
                        : const Icon(Icons.qr_code_scanner_rounded, size: 18),
                    label: Text(
                      _scanning ? 'Leyendo...' : 'Escanear',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => context.push('/count'),
                    icon: const Icon(
                      Icons.format_list_numbered_rtl_rounded,
                      size: 18,
                    ),
                    label: const Text(
                      'Contar',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () => _openItemEditor(),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text(
                      'Nuevo',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Buscador y filtros
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _searchQuery = v),
              decoration: InputDecoration(
                hintText: 'Buscar por nombre, SKU o código...',
                prefixIcon: const Icon(Icons.search_rounded, size: 20),
                isDense: true,
                suffixIcon: _searchQuery.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
              ),
            ),
          ),
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              scrollDirection: Axis.horizontal,
              itemCount: filterChips.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (context, index) {
                final chip = filterChips[index];
                final selected = _selectedFilter == chip;
                final isAlert = chip == 'Stock bajo' && lowStockCount > 0;
                return ChoiceChip(
                  label: Text(
                    isAlert ? '$chip ($lowStockCount)' : chip,
                  ),
                  selected: selected,
                  onSelected: (_) => setState(() => _selectedFilter = chip),
                  selectedColor: isAlert ? colors.danger : colors.accent,
                  backgroundColor: colors.surface,
                  visualDensity: VisualDensity.compact,
                  labelStyle: TextStyle(
                    color: selected
                        ? (isAlert ? Colors.white : colors.onAccent)
                        : colors.textPrimary,
                    fontSize: 12,
                  ),
                  showCheckmark: false,
                );
              },
            ),
          ),
          const SizedBox(height: 8),

          // Lista de inventario
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.inventory_2_outlined,
                            size: 46,
                            color: colors.textSecondary,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            items.isEmpty
                                ? 'Tu inventario está vacío'
                                : 'Sin resultados para este filtro',
                            style: textTheme.titleMedium,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            items.isEmpty
                                ? 'Escanea un código de barras/QR o usa Contar (AURA COUNT) para registrar tu primer producto, controlar stock y exportar a Excel.'
                                : 'Prueba limpiar la búsqueda o cambiar la categoría.',
                            textAlign: TextAlign.center,
                            style: textTheme.labelMedium,
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = filtered[index];
                      final statusColor = item.quantity <= 0
                          ? colors.danger
                          : (item.isLowStock ? colors.warning : colors.success);

                      return Material(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          onTap: () => _openItemEditor(existing: item),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: item.isLowStock
                                    ? statusColor.withAlpha(130)
                                    : colors.border,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.titleMedium
                                                  ?.copyWith(fontSize: 14.5),
                                            ),
                                          ),
                                          if (item.isLowStock)
                                            Container(
                                              margin: const EdgeInsets.only(
                                                left: 6,
                                              ),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color:
                                                    statusColor.withAlpha(28),
                                                borderRadius:
                                                    BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                item.quantity <= 0
                                                    ? 'Agotado'
                                                    : 'Bajo',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: statusColor,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '${item.category}'
                                        '${item.code.isNotEmpty ? ' • ${item.code}' : ''}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.robotoMono(
                                          fontSize: 11,
                                          color: colors.textSecondary,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${prefs.formatAmount(item.unitPrice)} c/u • Total ${prefs.formatAmount(item.totalValue)}',
                                        style: textTheme.labelMedium?.copyWith(
                                          fontSize: 11.5,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                // Controles rápidos - / +
                                Container(
                                  decoration: BoxDecoration(
                                    color: colors.background,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: colors.border),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        constraints: const BoxConstraints(
                                          minWidth: 34,
                                          minHeight: 36,
                                        ),
                                        padding: EdgeInsets.zero,
                                        iconSize: 18,
                                        onPressed: item.quantity <= 0
                                            ? null
                                            : () {
                                                HapticFeedback.selectionClick();
                                                ref
                                                    .read(
                                                      inventoryProvider
                                                          .notifier,
                                                    )
                                                    .adjustQuantity(
                                                      item.id,
                                                      -1,
                                                    );
                                              },
                                        icon: const Icon(Icons.remove_rounded),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              '${item.quantity}',
                                              style: GoogleFonts.robotoMono(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w700,
                                                color: statusColor,
                                              ),
                                            ),
                                            Text(
                                              item.unit,
                                              style: textTheme.labelMedium
                                                  ?.copyWith(fontSize: 9.5),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        constraints: const BoxConstraints(
                                          minWidth: 34,
                                          minHeight: 36,
                                        ),
                                        padding: EdgeInsets.zero,
                                        iconSize: 18,
                                        onPressed: () {
                                          HapticFeedback.selectionClick();
                                          ref
                                              .read(inventoryProvider.notifier)
                                              .adjustQuantity(item.id, 1);
                                        },
                                        icon: const Icon(Icons.add_rounded),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _InvKpi extends StatelessWidget {
  const _InvKpi({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context)
              .textTheme
              .labelMedium
              ?.copyWith(fontSize: 10.5),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.robotoMono(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}
