import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/providers/documents_provider.dart';
import '../finance/models/finance_transaction.dart';
import '../finance/providers/finance_provider.dart';
import '../radar/providers/radar_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'models/inventory_item.dart';
import 'providers/inventory_provider.dart';
import 'services/inventory_export_service.dart';
import '../qr/live_qr_camera_screen.dart';
import 'services/pro_barcode_scanner.dart';

const List<String> _inventoryCategories = [
  'Productos',
  'Insumos',
  'Equipos',
  'Repuestos',
  'Otros',
];

const List<String> _quickUnits = ['und', 'caja', 'paq', 'kg', 'lt', 'm', 'par'];

class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  final ImagePicker _picker = ImagePicker();

  int _activeTab = 0; // 0 = Almacén, 1 = Kardex
  String _selectedFilter = 'Todos';
  MovementType? _kardexFilter;
  bool _scanning = false;
  bool _exporting = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _syncRadarExpiryAlert(InventoryItem item) async {
    final docKey = 'inv_${item.id}';
    final existingAlerts = ref
        .read(radarProvider)
        .where((a) => a.documentId == docKey)
        .toList();
    for (final alert in existingAlerts) {
      await ref.read(radarProvider.notifier).deleteAlert(alert);
    }

    final expiry = item.expiryDate;
    if (expiry != null) {
      await ref.read(radarProvider.notifier).addAlert(
            title: 'Vence: ${item.name}',
            category: 'Inventario',
            dueDate: expiry,
            documentId: docKey,
            remindDays: const [30, 7, 1],
            notes: [
              if (item.code.isNotEmpty) 'SKU: ${item.code}',
              if (item.batchCode.isNotEmpty) 'Lote: ${item.batchCode}',
              if (item.location.isNotEmpty) 'Ubicación: ${item.location}',
              'Stock: ${item.quantity} ${item.unit}',
            ].join(' • '),
          );
    }
  }

  Future<void> _removeRadarExpiryAlert(String itemId) async {
    final docKey = 'inv_$itemId';
    final existingAlerts = ref
        .read(radarProvider)
        .where((a) => a.documentId == docKey)
        .toList();
    for (final alert in existingAlerts) {
      await ref.read(radarProvider.notifier).deleteAlert(alert);
    }
  }

  Future<void> _scanBarcodeFlow() async {
    if (_scanning) return;
    if (!ProBarcodeScanner.isSupported) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'El escáner de cámara está disponible en Android/iOS. Puedes escribir el SKU en el buscador.',
          ),
        ),
      );
      return;
    }

    setState(() => _scanning = true);
    try {
      final scanned = await Navigator.of(context).push<String>(
        MaterialPageRoute(builder: (_) => const LiveQrCameraScreen()),
      );
      if (!mounted || scanned == null) return;
      if (scanned.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se detectó ningún código de barras o QR en la foto.'),
          ),
        );
        return;
      }

      HapticFeedback.mediumImpact();
      final existing = ref.read(inventoryProvider.notifier).findByCode(scanned);
      if (existing != null) {
        await _openMovementDialog(existing);
      } else {
        await _openItemFormDialog(prefilledCode: scanned);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al escanear código: $e')),
      );
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<void> _openItemFormDialog({
    InventoryItem? existing,
    String? prefilledCode,
  }) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final codeCtrl = TextEditingController(
      text: existing?.code ?? (prefilledCode ?? ''),
    );
    final qtyCtrl = TextEditingController(
      text: (existing?.quantity ?? 0).toString(),
    );
    final minCtrl = TextEditingController(
      text: (existing?.minStock ?? 5).toString(),
    );
    final costCtrl = TextEditingController(
      text: (existing != null && existing.costPrice > 0)
          ? existing.costPrice.toStringAsFixed(2)
          : '',
    );
    final priceCtrl = TextEditingController(
      text: (existing != null && existing.unitPrice > 0)
          ? existing.unitPrice.toStringAsFixed(2)
          : '',
    );
    final unitCtrl = TextEditingController(text: existing?.unit ?? 'und');
    final locationCtrl = TextEditingController(text: existing?.location ?? '');
    final supplierCtrl = TextEditingController(text: existing?.supplier ?? '');
    final batchCtrl = TextEditingController(text: existing?.batchCode ?? '');
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');

    var selectedCategory = existing?.category ?? _inventoryCategories.first;
    if (!_inventoryCategories.contains(selectedCategory)) {
      selectedCategory = _inventoryCategories.first;
    }
    DateTime? selectedExpiry = existing?.expiryDate;
    var photoB64 = existing?.photoBase64 ?? '';
    var loadingPhoto = false;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final colors = ctx.auraColors;
          final textTheme = Theme.of(ctx).textTheme;

          Future<void> pickProductPhoto(ImageSource source) async {
            setModalState(() => loadingPhoto = true);
            try {
              final picked = await _picker.pickImage(
                source: source,
                imageQuality: 80,
                maxWidth: 900,
                maxHeight: 900,
              );
              if (picked != null) {
                final bytes = await picked.readAsBytes();
                final thumb =
                    await InventoryExportService.buildThumbnailBase64(bytes);
                if (thumb.isNotEmpty) {
                  setModalState(() => photoB64 = thumb);
                }
              }
            } finally {
              setModalState(() => loadingPhoto = false);
            }
          }

          Future<void> pickExpiryDate() async {
            final now = DateTime.now();
            final picked = await showDatePicker(
              context: ctx,
              initialDate: selectedExpiry ?? now.add(const Duration(days: 60)),
              firstDate: DateTime(now.year - 2),
              lastDate: DateTime(now.year + 15),
            );
            if (picked != null) {
              setModalState(() => selectedExpiry = picked);
            }
          }

          Uint8List? previewBytes;
          if (photoB64.isNotEmpty) {
            try {
              previewBytes = base64Decode(photoB64);
            } catch (_) {}
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                16,
                18,
                MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          existing == null
                              ? Icons.add_box_outlined
                              : Icons.edit_outlined,
                          color: colors.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            existing == null
                                ? 'Nuevo producto (Pro)'
                                : 'Editar producto',
                            style: textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetCtx, false),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    // Foto del producto
                    Row(
                      children: [
                        Container(
                          width: 64,
                          height: 64,
                          decoration: BoxDecoration(
                            color: colors.background,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: colors.border),
                          ),
                          child: loadingPhoto
                              ? const Center(
                                  child: SizedBox(
                                    width: 22,
                                    height: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  ),
                                )
                              : (previewBytes != null
                                  ? ClipRRect(
                                      borderRadius: BorderRadius.circular(11),
                                      child: Image.memory(
                                        previewBytes,
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  : Icon(
                                      Icons.inventory_2_outlined,
                                      color: colors.textSecondary,
                                      size: 26,
                                    )),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              if (!kIsWeb)
                                OutlinedButton.icon(
                                  onPressed: loadingPhoto
                                      ? null
                                      : () =>
                                          pickProductPhoto(ImageSource.camera),
                                  icon: const Icon(
                                    Icons.camera_alt_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('Foto'),
                                ),
                              OutlinedButton.icon(
                                onPressed: loadingPhoto
                                    ? null
                                    : () =>
                                        pickProductPhoto(ImageSource.gallery),
                                icon: const Icon(
                                  Icons.photo_library_outlined,
                                  size: 16,
                                ),
                                label: const Text('Galería'),
                              ),
                              if (photoB64.isNotEmpty)
                                IconButton(
                                  tooltip: 'Quitar foto',
                                  onPressed: () =>
                                      setModalState(() => photoB64 = ''),
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: colors.danger,
                                    size: 20,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    TextField(
                      controller: nameCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Nombre del producto / insumo *',
                      ),
                    ),
                    const SizedBox(height: 10),

                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: codeCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Código / SKU',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            value: selectedCategory,
                            decoration: const InputDecoration(
                              labelText: 'Categoría',
                            ),
                            items: _inventoryCategories
                                .map(
                                  (c) => DropdownMenuItem(
                                    value: c,
                                    child: Text(c),
                                  ),
                                )
                                .toList(),
                            onChanged: (v) {
                              if (v != null) {
                                setModalState(() => selectedCategory = v);
                              }
                            },
                          ),
                        ),
                      ],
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
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: minCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Stock mín.',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: unitCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Unidad',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: _quickUnits
                          .map(
                            (u) => ActionChip(
                              label: Text(u, style: const TextStyle(fontSize: 11)),
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  setModalState(() => unitCtrl.text = u),
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 10),

                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: costCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Costo compra (c/u)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: priceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Precio venta (c/u)',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: locationCtrl,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: const InputDecoration(
                              labelText: 'Ubicación / Estante',
                              hintText: 'Ej: Estante A-2',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: supplierCtrl,
                            textCapitalization: TextCapitalization.sentences,
                            decoration: const InputDecoration(
                              labelText: 'Proveedor',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: batchCtrl,
                            decoration: const InputDecoration(
                              labelText: 'Lote (opcional)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: InkWell(
                            onTap: pickExpiryDate,
                            borderRadius: BorderRadius.circular(10),
                            child: InputDecorator(
                              decoration: InputDecoration(
                                labelText: 'Vencimiento (Radar)',
                                suffixIcon: selectedExpiry != null
                                    ? IconButton(
                                        icon: const Icon(
                                          Icons.close_rounded,
                                          size: 16,
                                        ),
                                        onPressed: () => setModalState(
                                          () => selectedExpiry = null,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.calendar_today_outlined,
                                        size: 16,
                                      ),
                              ),
                              child: Text(
                                selectedExpiry != null
                                    ? '${selectedExpiry!.day.toString().padLeft(2, '0')}/${selectedExpiry!.month.toString().padLeft(2, '0')}/${selectedExpiry!.year}'
                                    : 'Sin fecha',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: selectedExpiry != null
                                      ? colors.textPrimary
                                      : colors.textSecondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),

                    TextField(
                      controller: notesCtrl,
                      maxLines: 2,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Notas adicionales',
                      ),
                    ),
                    const SizedBox(height: 16),

                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                        ),
                        onPressed: () {
                          if (nameCtrl.text.trim().isEmpty) return;
                          Navigator.pop(sheetCtx, true);
                        },
                        icon: const Icon(Icons.save_outlined),
                        label: Text(
                          existing == null
                              ? 'Guardar en Inventario'
                              : 'Guardar cambios',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    final name = nameCtrl.text.trim();
    final code = codeCtrl.text.trim();
    final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
    final minStock = int.tryParse(minCtrl.text.trim()) ?? 5;
    final cost =
        double.tryParse(costCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;
    final price =
        double.tryParse(priceCtrl.text.trim().replaceAll(',', '.')) ?? 0.0;
    final unit = unitCtrl.text.trim();
    final location = locationCtrl.text.trim();
    final supplier = supplierCtrl.text.trim();
    final batch = batchCtrl.text.trim();
    final notes = notesCtrl.text.trim();

    nameCtrl.dispose();
    codeCtrl.dispose();
    qtyCtrl.dispose();
    minCtrl.dispose();
    costCtrl.dispose();
    priceCtrl.dispose();
    unitCtrl.dispose();
    locationCtrl.dispose();
    supplierCtrl.dispose();
    batchCtrl.dispose();
    notesCtrl.dispose();

    if (confirmed != true || name.isEmpty || !mounted) return;

    final saved = await ref.read(inventoryProvider.notifier).saveItem(
          existingId: existing?.id,
          code: code,
          name: name,
          category: selectedCategory,
          quantity: qty,
          minStock: minStock,
          unitPrice: price,
          costPrice: cost,
          unit: unit,
          notes: notes,
          location: location,
          supplier: supplier,
          batchCode: batch,
          expiryDate: selectedExpiry,
          clearExpiryDate: selectedExpiry == null,
          photoBase64: photoB64,
          clearPhoto: photoB64.isEmpty,
        );

    await _syncRadarExpiryAlert(saved);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved.expiryDate != null
              ? '"${saved.name}" guardado y conectado a AURA RADAR.'
              : '"${saved.name}" guardado en inventario.',
        ),
      ),
    );
  }

  Future<void> _openMovementDialog(InventoryItem item) async {
    final prefs = ref.read(preferencesProvider);
    final qtyCtrl = TextEditingController(text: '1');
    final noteCtrl = TextEditingController();
    var selectedType = MovementType.purchase;
    var sendToFinance = true;

    double calcMoney(MovementType type, int qty) {
      if (type == MovementType.sale) return qty * item.unitPrice;
      if (type == MovementType.purchase) {
        final unit = item.costPrice > 0 ? item.costPrice : item.unitPrice;
        return qty * unit;
      }
      return 0.0;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final qty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
          final money = calcMoney(selectedType, qty);
          final canSyncFinance =
              selectedType != MovementType.loss && money > 0;
          return AlertDialog(
            title: Text('Movimiento: ${item.name}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Stock actual: ${item.quantity} ${item.unit}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('+ Entrada / Compra'),
                        selected: selectedType == MovementType.purchase,
                        onSelected: (_) => setModalState(
                          () => selectedType = MovementType.purchase,
                        ),
                      ),
                      ChoiceChip(
                        label: const Text('- Salida / Venta'),
                        selected: selectedType == MovementType.sale,
                        onSelected: (_) =>
                            setModalState(() => selectedType = MovementType.sale),
                      ),
                      ChoiceChip(
                        label: const Text('- Merma / Daño'),
                        selected: selectedType == MovementType.loss,
                        onSelected: (_) =>
                            setModalState(() => selectedType = MovementType.loss),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: qtyCtrl,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setModalState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Cantidad (${item.unit})',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Motivo / Comprobante (opcional)',
                      hintText: 'Ej: Factura F001-204, Venta mostrador',
                    ),
                  ),
                  if (canSyncFinance) ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: sendToFinance,
                      onChanged: (v) => setModalState(() => sendToFinance = v),
                      title: Text(
                        selectedType == MovementType.sale
                            ? 'Registrar Ingreso en Finanzas'
                            : 'Registrar Gasto en Finanzas',
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: Text(
                        prefs.formatAmount(money),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, false),
                child: const Text('Cancelar'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogCtx, true),
                child: const Text('Registrar en Kardex'),
              ),
            ],
          );
        },
      ),
    );

    final amount = int.tryParse(qtyCtrl.text.trim()) ?? 0;
    final note = noteCtrl.text.trim();
    qtyCtrl.dispose();
    noteCtrl.dispose();

    if (ok != true || amount <= 0 || !mounted) return;
    final isEntry = selectedType == MovementType.purchase;
    final delta = isEntry ? amount : -amount;

    await ref.read(inventoryProvider.notifier).adjustQuantity(
          item.id,
          delta,
          type: selectedType,
          note: note,
        );

    final money = calcMoney(selectedType, amount);
    var syncedFinance = false;
    if (sendToFinance && selectedType != MovementType.loss && money > 0) {
      await ref.read(financeProvider.notifier).addTransaction(
            title: selectedType == MovementType.sale
                ? 'Venta: ${item.name} (x$amount)'
                : 'Compra: ${item.name} (x$amount)',
            amount: money,
            type: selectedType == MovementType.sale
                ? TransactionType.income
                : TransactionType.expense,
            category: selectedType == MovementType.sale ? 'Ventas' : 'Inventario',
            currency: prefs.currency,
            vendor: item.supplier,
            notes: note.isNotEmpty ? note : 'Desde AURA INVENTORY Pro',
          );
      syncedFinance = true;
    }

    if (!mounted) return;
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          syncedFinance
              ? '${selectedType.label} registrada en Kardex y Finanzas (${prefs.formatAmount(money)}).'
              : '${selectedType.label} (${delta > 0 ? '+$delta' : '$delta'} ${item.unit}) registrada en Kardex.',
        ),
      ),
    );
  }

  Future<void> _openSalesNoteDialog() async {
    final items = ref.read(inventoryProvider);
    final prefs = ref.read(preferencesProvider);
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Agrega productos al inventario primero.'),
        ),
      );
      return;
    }

    final clientCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    var isQuote = false;
    var applySaleEffects = true;
    var saveToVault = true;
    final selectedMap = <String, int>{};

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final colors = ctx.auraColors;
          var total = 0.0;
          for (final entry in selectedMap.entries) {
            final found = items.where((e) => e.id == entry.key);
            if (found.isNotEmpty) {
              total += found.first.unitPrice * entry.value;
            }
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                16,
                18,
                MediaQuery.of(ctx).viewInsets.bottom + 16,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.receipt_long_rounded, color: colors.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Nota de Venta / Cotización PDF',
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetCtx, false),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        ChoiceChip(
                          label: const Text('Nota de Venta'),
                          selected: !isQuote,
                          onSelected: (_) =>
                              setModalState(() => isQuote = false),
                        ),
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: const Text('Cotización'),
                          selected: isQuote,
                          onSelected: (_) =>
                              setModalState(() => isQuote = true),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: clientCtrl,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Cliente (opcional)',
                        hintText: 'Ej: Juan Pérez / Empresa SAC',
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Selecciona productos y cantidades:',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 220),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: items.length,
                        itemBuilder: (_, idx) {
                          final it = items[idx];
                          final q = selectedMap[it.id] ?? 0;
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              it.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${prefs.formatAmount(it.unitPrice)} • Stock: ${it.quantity} ${it.unit}',
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.remove_circle_outline, size: 20),
                                  onPressed: q <= 0
                                      ? null
                                      : () => setModalState(() {
                                            if (q <= 1) {
                                              selectedMap.remove(it.id);
                                            } else {
                                              selectedMap[it.id] = q - 1;
                                            }
                                          }),
                                ),
                                Text(
                                  '$q',
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                                IconButton(
                                  icon: Icon(Icons.add_circle_outline, size: 20, color: colors.accent),
                                  onPressed: () => setModalState(() {
                                    selectedMap[it.id] = q + 1;
                                  }),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: notesCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Observaciones / Condiciones (opcional)',
                      ),
                    ),
                    if (!isQuote)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        value: applySaleEffects,
                        onChanged: (v) =>
                            setModalState(() => applySaleEffects = v),
                        title: const Text(
                          'Descontar stock (Kardex) y sumar a Finanzas',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      value: saveToVault,
                      onChanged: (v) => setModalState(() => saveToVault = v),
                      title: const Text(
                        'Archivar copia del PDF en mi Bóveda',
                        style: TextStyle(fontSize: 12.5),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                        ),
                        onPressed: selectedMap.isEmpty
                            ? null
                            : () => Navigator.pop(sheetCtx, true),
                        icon: const Icon(Icons.picture_as_pdf_rounded),
                        label: Text(
                          'Generar PDF • ${prefs.formatAmount(total)}',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    final client = clientCtrl.text.trim();
    final notes = notesCtrl.text.trim();
    clientCtrl.dispose();
    notesCtrl.dispose();

    if (ok != true || selectedMap.isEmpty || !mounted) return;

    final lines = <({InventoryItem item, int qty, double unitPrice})>[];
    for (final entry in selectedMap.entries) {
      final found = items.where((e) => e.id == entry.key);
      if (found.isNotEmpty) {
        lines.add((
          item: found.first,
          qty: entry.value,
          unitPrice: found.first.unitPrice,
        ));
      }
    }
    if (lines.isEmpty) return;

    final total = lines.fold<double>(0.0, (s, l) => s + (l.qty * l.unitPrice));
    final pdfBytes = await InventoryExportService.buildSalesNotePdf(
      isQuote: isQuote,
      clientName: client,
      businessName: prefs.businessName,
      businessTaxId: prefs.businessTaxId,
      lines: lines,
      notes: notes,
      formatAmount: prefs.formatAmount,
    );

    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final docTitle =
        '${isQuote ? 'Cotizacion' : 'Nota_Venta'}_${client.isNotEmpty ? client.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_') : stamp}';

    if (!isQuote && applySaleEffects) {
      for (final l in lines) {
        await ref.read(inventoryProvider.notifier).adjustQuantity(
              l.item.id,
              -l.qty,
              type: MovementType.sale,
              note: client.isNotEmpty
                  ? 'Nota de venta - $client'
                  : 'Nota de venta PDF',
            );
      }
      if (total > 0) {
        await ref.read(financeProvider.notifier).addTransaction(
              title: client.isNotEmpty
                  ? 'Nota de Venta - $client'
                  : 'Nota de Venta (${lines.length} ítems)',
              amount: total,
              type: TransactionType.income,
              category: 'Ventas',
              currency: prefs.currency,
              vendor: client,
              notes: 'Generado desde AURA INVENTORY Pro',
            );
      }
    }

    if (saveToVault) {
      await ref.read(documentsProvider.notifier).saveNewDocument(
            title: docTitle,
            category: isQuote ? 'Documentos' : 'Facturas',
            format: 'PDF',
            pageCount: 1,
            fileBytes: pdfBytes,
          );
    }

    if (!mounted) return;
    await _exportFile(
      bytes: pdfBytes,
      filename: '$docTitle.pdf',
      mimeType: 'application/pdf',
      isPdf: true,
    );
  }

  Future<void> _openAuditDialog({InventoryItem? preselected}) async {
    final items = ref.read(inventoryProvider);
    if (items.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Agrega al menos un producto para auditar.')),
      );
      return;
    }

    var target = preselected ?? items.first;
    final countedCtrl = TextEditingController(text: target.quantity.toString());
    final noteCtrl = TextEditingController();

    final action = await showDialog<String>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final counted = int.tryParse(countedCtrl.text.trim()) ?? target.quantity;
          final diff = counted - target.quantity;
          final colors = ctx.auraColors;
          return AlertDialog(
            title: const Row(
              children: [
                Icon(Icons.fact_check_outlined, size: 22),
                SizedBox(width: 8),
                Expanded(child: Text('Auditoría de Stock')),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (preselected == null) ...[
                    DropdownButtonFormField<String>(
                      value: target.id,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Producto'),
                      items: items
                          .map(
                            (it) => DropdownMenuItem(
                              value: it.id,
                              child: Text(
                                '${it.name} (${it.quantity} ${it.unit})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        final found = items.firstWhere((e) => e.id == v);
                        setModalState(() {
                          target = found;
                          countedCtrl.text = found.quantity.toString();
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                  ],
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.background,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('En sistema', style: TextStyle(fontSize: 11)),
                            Text(
                              '${target.quantity} ${target.unit}',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Text('Diferencia', style: TextStyle(fontSize: 11)),
                            Text(
                              diff == 0
                                  ? 'Exacto (0)'
                                  : (diff > 0 ? 'Sobrante +$diff' : 'Faltante $diff'),
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: diff == 0
                                    ? colors.success
                                    : (diff > 0 ? colors.accent : colors.danger),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: countedCtrl,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => setModalState(() {}),
                    decoration: InputDecoration(
                      labelText: 'Conteo físico real (${target.unit})',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: noteCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Observación de auditoría (opcional)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(dialogCtx, 'aura_count'),
                    icon: const Icon(Icons.camera_alt_outlined, size: 17),
                    label: const Text('Contar primero con AURA COUNT IA'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx, 'cancel'),
                child: const Text('Cancelar'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogCtx, 'apply'),
                child: const Text('Aplicar auditoría'),
              ),
            ],
          );
        },
      ),
    );

    final counted = int.tryParse(countedCtrl.text.trim()) ?? target.quantity;
    final note = noteCtrl.text.trim();
    countedCtrl.dispose();
    noteCtrl.dispose();

    if (!mounted) return;
    if (action == 'aura_count') {
      context.push('/count');
      return;
    }
    if (action != 'apply') return;

    final diff = await ref.read(inventoryProvider.notifier).applyAudit(
          id: target.id,
          countedQuantity: counted,
          note: note,
        );
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          diff == 0
              ? 'Auditoría conforme para "${target.name}" (0 diferencia).'
              : 'Auditoría aplicada a "${target.name}": ajuste de ${diff > 0 ? '+$diff' : '$diff'} ${target.unit} en Kardex.',
        ),
      ),
    );
  }

  Future<void> _exportFile({
    required Uint8List bytes,
    required String filename,
    required String mimeType,
    required bool isPdf,
  }) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(filename, style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 10),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.download_rounded),
                title: const Text('Guardar en el teléfono'),
                subtitle: const Text('Descargas / Documentos'),
                onTap: () => Navigator.pop(ctx, 'save'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.ios_share_rounded),
                title: const Text('Compartir / Abrir'),
                subtitle: const Text('WhatsApp, Correo, Drive o Impresora'),
                onTap: () => Navigator.pop(ctx, 'share'),
              ),
            ],
          ),
        ),
      ),
    );

    if (choice == null || !mounted) return;
    if (choice == 'save') {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: 'Guardar archivo',
        fileName: filename,
        bytes: bytes,
      );
      if (!mounted) return;
      if (kIsWeb || (path != null && path.isNotEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Guardado: $filename')),
        );
      }
      return;
    }

    if (isPdf) {
      await Printing.sharePdf(bytes: bytes, filename: filename);
    } else {
      await Share.shareXFiles(
        [XFile.fromData(bytes, mimeType: mimeType, name: filename)],
        text: 'Reporte AURA INVENTORY Pro',
      );
    }
  }

  Future<void> _runExportAction(String mode, {InventoryItem? singleItem}) async {
    if (_exporting) return;
    final items = ref.read(inventoryProvider);
    final movements = ref.read(kardexProvider);
    final prefs = ref.read(preferencesProvider);

    if (items.isEmpty && singleItem == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tu inventario está vacío.')),
      );
      return;
    }

    setState(() => _exporting = true);
    try {
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';

      if (mode == 'excel') {
        final bytes = InventoryExportService.buildProExcel(
          items: items,
          movements: movements,
        );
        if (!mounted) return;
        await _exportFile(
          bytes: bytes,
          filename: 'AURA_Inventario_Kardex_$stamp.xlsx',
          mimeType:
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          isPdf: false,
        );
      } else if (mode == 'catalog') {
        final bytes = await InventoryExportService.buildCatalogPdf(
          items: items,
          businessTitle: prefs.businessName,
          formatAmount: prefs.formatAmount,
        );
        if (!mounted) return;
        await _exportFile(
          bytes: bytes,
          filename: 'AURA_Catalogo_$stamp.pdf',
          mimeType: 'application/pdf',
          isPdf: true,
        );
      } else if (mode == 'labels') {
        final targetItems = singleItem != null ? [singleItem] : items;
        final bytes = await InventoryExportService.buildLabelsPdf(
          items: targetItems,
          formatAmount: prefs.formatAmount,
        );
        if (!mounted) return;
        final labelName = singleItem != null
            ? 'Etiqueta_${singleItem.name.replaceAll(RegExp(r'[^\w]'), '_')}.pdf'
            : 'AURA_Etiquetas_QR_$stamp.pdf';
        await _exportFile(
          bytes: bytes,
          filename: labelName,
          mimeType: 'application/pdf',
          isPdf: true,
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al exportar: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _confirmDeleteItem(InventoryItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar producto'),
        content: Text('¿Eliminar "${item.name}" del inventario?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: context.auraColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ref.read(inventoryProvider.notifier).deleteItem(item.id);
    await _removeRadarExpiryAlert(item.id);
  }

  void _openItemDetailSheet(InventoryItem item) {
    final prefs = ref.read(preferencesProvider);
    final itemMovements = ref
        .read(kardexProvider)
        .where((m) => m.itemId == item.id)
        .take(5)
        .toList();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        final colors = sheetCtx.auraColors;
        final textTheme = Theme.of(sheetCtx).textTheme;
        Uint8List? thumb;
        if (item.photoBase64.isNotEmpty) {
          try {
            thumb = base64Decode(item.photoBase64);
          } catch (_) {}
        }

        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: thumb != null
                          ? Image.memory(
                              thumb,
                              width: 58,
                              height: 58,
                              fit: BoxFit.cover,
                            )
                          : Container(
                              width: 58,
                              height: 58,
                              color: colors.accent.withAlpha(24),
                              child: Icon(
                                Icons.inventory_2_outlined,
                                color: colors.accent,
                              ),
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            style: textTheme.titleMedium?.copyWith(fontSize: 16),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${item.category}'
                            '${item.code.isNotEmpty ? ' • SKU: ${item.code}' : ''}',
                            style: textTheme.labelMedium,
                          ),
                          if (item.location.isNotEmpty ||
                              item.supplier.isNotEmpty)
                            Text(
                              [
                                if (item.location.isNotEmpty)
                                  'Ubic.: ${item.location}',
                                if (item.supplier.isNotEmpty)
                                  'Prov.: ${item.supplier}',
                              ].join(' • '),
                              style: textTheme.labelMedium,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Métricas financieras del ítem
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.background,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _DetailStat(
                          label: 'Stock',
                          value: '${item.quantity} ${item.unit}',
                          color: item.isLowStock ? colors.danger : colors.textPrimary,
                        ),
                      ),
                      Expanded(
                        child: _DetailStat(
                          label: 'Costo c/u',
                          value: prefs.formatAmount(item.costPrice),
                          color: colors.textSecondary,
                        ),
                      ),
                      Expanded(
                        child: _DetailStat(
                          label: 'Venta c/u',
                          value: prefs.formatAmount(item.unitPrice),
                          color: colors.accent,
                        ),
                      ),
                      Expanded(
                        child: _DetailStat(
                          label: 'Margen',
                          value: item.hasCost
                              ? '${item.marginPercent.toStringAsFixed(0)}%'
                              : '—',
                          color: colors.success,
                        ),
                      ),
                    ],
                  ),
                ),

                if (item.expiryDate != null || item.batchCode.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.radar_rounded,
                        size: 16,
                        color: item.isExpired
                            ? colors.danger
                            : (item.isExpiringSoon
                                ? colors.warning
                                : colors.accent),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          [
                            if (item.batchCode.isNotEmpty)
                              'Lote: ${item.batchCode}',
                            if (item.expiryDate != null)
                              '${item.expiryBadgeLabel} (${item.formattedExpiry})',
                          ].join(' • '),
                          style: textTheme.labelMedium?.copyWith(
                            color: item.isExpired ? colors.danger : null,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],

                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          _openMovementDialog(item);
                        },
                        icon: const Icon(Icons.swap_vert_rounded, size: 18),
                        label: const Text('Entrada / Salida'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          _openAuditDialog(preselected: item);
                        },
                        icon: const Icon(Icons.fact_check_outlined, size: 18),
                        label: const Text('Auditar'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          _runExportAction('labels', singleItem: item);
                        },
                        icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                        label: const Text('Etiqueta QR'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          _openItemFormDialog(existing: item);
                        },
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: const Text('Editar'),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Eliminar',
                      onPressed: () {
                        Navigator.pop(sheetCtx);
                        _confirmDeleteItem(item);
                      },
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: colors.danger,
                      ),
                    ),
                  ],
                ),

                if (itemMovements.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Últimos movimientos (Kardex)',
                    style: textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...itemMovements.map(
                    (m) => Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            decoration: BoxDecoration(
                              color: (m.delta >= 0 ? colors.success : colors.danger)
                                  .withAlpha(24),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              m.signedDelta,
                              style: GoogleFonts.robotoMono(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color:
                                    m.delta >= 0 ? colors.success : colors.danger,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${m.type.label} (${m.previousQty}→${m.newQty}) · ${m.note}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.labelMedium,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            m.formattedDate.split(' ').first,
                            style: textTheme.labelMedium?.copyWith(fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final prefs = ref.watch(preferencesProvider);
    final items = ref.watch(inventoryProvider);
    final movements = ref.watch(kardexProvider);

    final totalUnits = items.fold<int>(0, (s, i) => s + i.quantity);
    final totalCost = items.fold<double>(0.0, (s, i) => s + i.totalCost);
    final totalSale = items.fold<double>(0.0, (s, i) => s + i.totalValue);
    final totalProfit = items.fold<double>(0.0, (s, i) => s + i.totalProfit);
    final lowCount = items.where((i) => i.isLowStock).length;
    final expCount =
        items.where((i) => i.isExpired || i.isExpiringSoon).length;

    final query = _searchCtrl.text.trim().toLowerCase();
    final filteredItems = items.where((it) {
      if (_selectedFilter == 'Stock bajo' && !it.isLowStock) return false;
      if (_selectedFilter == 'Por vencer' && !(it.isExpired || it.isExpiringSoon)) {
        return false;
      }
      if (_selectedFilter != 'Todos' &&
          _selectedFilter != 'Stock bajo' &&
          _selectedFilter != 'Por vencer' &&
          it.category != _selectedFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return it.name.toLowerCase().contains(query) ||
          it.code.toLowerCase().contains(query) ||
          it.location.toLowerCase().contains(query) ||
          it.supplier.toLowerCase().contains(query) ||
          it.batchCode.toLowerCase().contains(query);
    }).toList();

    final filteredMovements = movements.where((m) {
      if (_kardexFilter != null && m.type != _kardexFilter) return false;
      if (query.isEmpty) return true;
      return m.itemName.toLowerCase().contains(query) ||
          m.itemCode.toLowerCase().contains(query) ||
          m.note.toLowerCase().contains(query);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('AURA INVENTORY Pro'),
        actions: [
          IconButton(
            tooltip: 'Conteo visual AURA COUNT',
            onPressed: () => context.push('/count'),
            icon: const Icon(Icons.format_list_numbered_rtl_rounded),
          ),
          IconButton(
            tooltip: 'Escanear código de barras / QR',
            onPressed: _scanning ? null : _scanBarcodeFlow,
            icon: _scanning
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.qr_code_scanner_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: 'Exportar reportes Pro',
            icon: _exporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_rounded),
            onSelected: (val) {
              if (val == 'sales_note') {
                _openSalesNoteDialog();
              } else {
                _runExportAction(val);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'sales_note',
                child: Text('Crear Nota de Venta / Cotización PDF'),
              ),
              PopupMenuItem(
                value: 'excel',
                child: Text('Exportar Excel Pro (Stock + Kardex)'),
              ),
              PopupMenuItem(
                value: 'catalog',
                child: Text('Exportar Catálogo Comercial (PDF)'),
              ),
              PopupMenuItem(
                value: 'labels',
                child: Text('Generar Etiquetas QR / Barras (PDF)'),
              ),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
        children: [
          // Dashboard Financiero Pro
          Container(
            padding: const EdgeInsets.all(14),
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
                      child: _MetricTile(
                        label: 'Productos / Und',
                        value: '${items.length} • $totalUnits',
                        color: colors.textPrimary,
                      ),
                    ),
                    Container(width: 1, height: 30, color: colors.border),
                    Expanded(
                      child: _MetricTile(
                        label: 'Capital (Costo)',
                        value: prefs.formatAmount(totalCost),
                        color: colors.textSecondary,
                      ),
                    ),
                    Container(width: 1, height: 30, color: colors.border),
                    Expanded(
                      child: _MetricTile(
                        label: 'Valor Venta',
                        value: prefs.formatAmount(totalSale),
                        color: colors.accent,
                      ),
                    ),
                  ],
                ),
                const Divider(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.trending_up_rounded,
                          size: 16,
                          color: colors.success,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'Ganancia est.: ',
                          style: textTheme.labelMedium,
                        ),
                        Text(
                          prefs.formatAmount(totalProfit),
                          style: GoogleFonts.robotoMono(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: colors.success,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        if (lowCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.danger.withAlpha(26),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '$lowCount bajo',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: colors.danger,
                              ),
                            ),
                          ),
                        if (expCount > 0) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.warning.withAlpha(28),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              '$expCount vto.',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: colors.warning,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Acciones rápidas
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size.fromHeight(42),
                  ),
                  onPressed: _scanning ? null : _scanBarcodeFlow,
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
                  label: const Text(
                    'Escanear',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size.fromHeight(42),
                  ),
                  onPressed: () => _openAuditDialog(),
                  icon: const Icon(Icons.fact_check_outlined, size: 17),
                  label: const Text(
                    'Auditar',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: const Size.fromHeight(42),
                  ),
                  onPressed: () => _openItemFormDialog(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text(
                    'Nuevo',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Selector Almacén / Kardex
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _TabPill(
                    label: 'Almacén (${items.length})',
                    selected: _activeTab == 0,
                    onTap: () => setState(() => _activeTab = 0),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _TabPill(
                    label: 'Kardex (${movements.length})',
                    selected: _activeTab == 1,
                    onTap: () => setState(() => _activeTab = 1),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          TextField(
            controller: _searchCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: _activeTab == 0
                  ? 'Buscar producto, SKU, estante o proveedor...'
                  : 'Buscar movimiento por producto o nota...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _searchCtrl.text.isNotEmpty
                  ? IconButton(
                      onPressed: () {
                        _searchCtrl.clear();
                        setState(() {});
                      },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 10),

          if (_activeTab == 0) ...[
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final filter in [
                    'Todos',
                    'Stock bajo',
                    'Por vencer',
                    ..._inventoryCategories,
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(
                          filter == 'Stock bajo' && lowCount > 0
                              ? 'Stock bajo ($lowCount)'
                              : (filter == 'Por vencer' && expCount > 0
                                  ? 'Por vencer ($expCount)'
                                  : filter),
                        ),
                        selected: _selectedFilter == filter,
                        onSelected: (_) =>
                            setState(() => _selectedFilter = filter),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            if (filteredItems.isEmpty)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.inventory_2_outlined,
                      size: 38,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      items.isEmpty
                          ? 'Tu almacén está listo'
                          : 'Sin resultados para este filtro',
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      items.isEmpty
                          ? 'Agrega tu primer producto, escanea un código de barras o importa un conteo desde AURA COUNT.'
                          : 'Prueba otro término de búsqueda o cambia el filtro superior.',
                      textAlign: TextAlign.center,
                      style: textTheme.labelMedium,
                    ),
                  ],
                ),
              )
            else
              Column(
                children: filteredItems.map((item) {
                  Uint8List? thumb;
                  if (item.photoBase64.isNotEmpty) {
                    try {
                      thumb = base64Decode(item.photoBase64);
                    } catch (_) {}
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Material(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        onTap: () => _openItemDetailSheet(item),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: item.isExpired
                                  ? colors.danger.withAlpha(150)
                                  : (item.isLowStock
                                      ? colors.warning.withAlpha(140)
                                      : colors.border),
                            ),
                          ),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: thumb != null
                                    ? Image.memory(
                                        thumb,
                                        width: 48,
                                        height: 48,
                                        fit: BoxFit.cover,
                                      )
                                    : Container(
                                        width: 48,
                                        height: 48,
                                        color: colors.accent.withAlpha(24),
                                        child: Icon(
                                          Icons.inventory_2_outlined,
                                          color: colors.accent,
                                          size: 22,
                                        ),
                                      ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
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
                                            margin: const EdgeInsets.only(left: 6),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colors.warning.withAlpha(28),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              'Bajo',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: colors.warning,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      [
                                        item.category,
                                        if (item.location.isNotEmpty) item.location,
                                        if (item.code.isNotEmpty) item.code,
                                      ].join(' • '),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: textTheme.labelMedium,
                                    ),
                                    const SizedBox(height: 3),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 2,
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      children: [
                                        Text(
                                          '${prefs.formatAmount(item.unitPrice)} c/u',
                                          style: GoogleFonts.robotoMono(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: colors.textPrimary,
                                          ),
                                        ),
                                        if (item.hasCost)
                                          Text(
                                            'Margen ${item.marginPercent.toStringAsFixed(0)}%',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: colors.success,
                                            ),
                                          ),
                                        if (item.expiryDate != null &&
                                            (item.isExpired || item.isExpiringSoon))
                                          Text(
                                            item.expiryBadgeLabel,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w700,
                                              color: item.isExpired
                                                  ? colors.danger
                                                  : colors.warning,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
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
                                        minWidth: 32,
                                        minHeight: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(Icons.remove_rounded, size: 17),
                                      onPressed: item.quantity <= 0
                                          ? null
                                          : () {
                                              HapticFeedback.selectionClick();
                                              ref
                                                  .read(inventoryProvider.notifier)
                                                  .adjustQuantity(
                                                    item.id,
                                                    -1,
                                                    type: MovementType.sale,
                                                    note: 'Salida rápida (-1)',
                                                  );
                                            },
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      child: Column(
                                        children: [
                                          Text(
                                            '${item.quantity}',
                                            style: GoogleFonts.robotoMono(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w800,
                                              color: item.isLowStock
                                                  ? colors.warning
                                                  : colors.textPrimary,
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
                                        minWidth: 32,
                                        minHeight: 34,
                                      ),
                                      padding: EdgeInsets.zero,
                                      icon: const Icon(Icons.add_rounded, size: 17),
                                      onPressed: () {
                                        HapticFeedback.selectionClick();
                                        ref
                                            .read(inventoryProvider.notifier)
                                            .adjustQuantity(
                                              item.id,
                                              1,
                                              type: MovementType.purchase,
                                              note: 'Ingreso rápido (+1)',
                                            );
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
          ] else ...[
            // Pestaña Kardex
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: const Text('Todos'),
                      selected: _kardexFilter == null,
                      onSelected: (_) => setState(() => _kardexFilter = null),
                    ),
                  ),
                  for (final type in [
                    MovementType.purchase,
                    MovementType.sale,
                    MovementType.audit,
                    MovementType.loss,
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(type.label),
                        selected: _kardexFilter == type,
                        onSelected: (_) => setState(() => _kardexFilter = type),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (filteredMovements.isEmpty)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.border),
                ),
                child: Text(
                  'Aún no hay movimientos registrados en el Kardex. Cada entrada, salida, auditoría o conteo desde AURA COUNT aparecerá aquí automáticamente.',
                  textAlign: TextAlign.center,
                  style: textTheme.labelMedium,
                ),
              )
            else
              Column(
                children: filteredMovements.map((m) {
                  final badgeColor = m.type == MovementType.audit
                      ? colors.accent
                      : (m.delta >= 0 ? colors.success : colors.danger);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 48,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: badgeColor.withAlpha(24),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              m.signedDelta,
                              style: GoogleFonts.robotoMono(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: badgeColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.itemName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.titleMedium
                                      ?.copyWith(fontSize: 13.5),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${m.type.label} • Stock: ${m.previousQty} → ${m.newQty}',
                                  style: textTheme.labelMedium?.copyWith(
                                    color: colors.textPrimary,
                                    fontSize: 11.5,
                                  ),
                                ),
                                if (m.note.isNotEmpty)
                                  Text(
                                    m.note,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.labelMedium
                                        ?.copyWith(fontSize: 11),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            m.formattedDate.replaceFirst(' ', '\n'),
                            textAlign: TextAlign.right,
                            style: textTheme.labelMedium?.copyWith(fontSize: 10),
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
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.labelMedium?.copyWith(fontSize: 11),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.robotoMono(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _DetailStat extends StatelessWidget {
  const _DetailStat({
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
        Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(fontSize: 10.5)),
        const SizedBox(height: 2),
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

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.accent : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: selected ? colors.onAccent : colors.textSecondary,
          ),
        ),
      ),
    );
  }
}
