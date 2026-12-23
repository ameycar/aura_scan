import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/inventory_item.dart';

class KardexNotifier extends StateNotifier<List<InventoryMovement>> {
  KardexNotifier() : super(const []) {
    _load();
  }

  static const String _storageKey = 'aura_inventory_kardex_v1';
  static const int _maxEntries = 500;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => InventoryMovement.fromJson(e as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      state = list;
    } catch (_) {}
  }

  Future<void> _persist(List<InventoryMovement> list) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(list.map((e) => e.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }

  Future<void> recordMovement(InventoryMovement movement) async {
    final next = [movement, ...state];
    final trimmed =
        next.length > _maxEntries ? next.sublist(0, _maxEntries) : next;
    state = trimmed;
    await _persist(trimmed);
  }

  Future<int> restoreMovements(List<InventoryMovement> incoming) async {
    final existingIds = state.map((m) => m.id).toSet();
    final toAdd = incoming.where((m) => !existingIds.contains(m.id)).toList();
    if (toAdd.isEmpty) return 0;
    final next = [...toAdd, ...state]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final trimmed =
        next.length > _maxEntries ? next.sublist(0, _maxEntries) : next;
    state = trimmed;
    await _persist(trimmed);
    return toAdd.length;
  }

  Future<void> clearHistory() async {
    state = const [];
    await _persist(const []);
  }
}

final kardexProvider =
    StateNotifierProvider<KardexNotifier, List<InventoryMovement>>(
  (ref) => KardexNotifier(),
);

class InventoryNotifier extends StateNotifier<List<InventoryItem>> {
  InventoryNotifier(this._ref) : super(const []) {
    _load();
  }

  final Ref _ref;
  static const String _storageKey = 'aura_inventory_items_v1';

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => InventoryItem.fromJson(e as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      state = list;
    } catch (_) {}
  }

  Future<void> _persist(List<InventoryItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }

  InventoryItem? findById(String id) {
    for (final item in state) {
      if (item.id == id) return item;
    }
    return null;
  }

  InventoryItem? findByCode(String code) {
    final target = code.trim().toUpperCase();
    if (target.isEmpty) return null;
    for (final item in state) {
      if (item.code.trim().toUpperCase() == target) return item;
    }
    return null;
  }

  Future<InventoryItem> saveItem({
    String? existingId,
    required String code,
    required String name,
    required String category,
    required int quantity,
    required int minStock,
    required double unitPrice,
    required String unit,
    String notes = '',
    double? costPrice,
    String? location,
    String? supplier,
    String? batchCode,
    DateTime? expiryDate,
    bool clearExpiryDate = false,
    String? photoBase64,
    bool clearPhoto = false,
    MovementType? movementType,
    String? movementNote,
  }) async {
    final now = DateTime.now();
    final previous = existingId != null ? findById(existingId) : null;
    final id = existingId ?? 'inv_${now.microsecondsSinceEpoch}';
    final safeQty = quantity < 0 ? 0 : quantity;
    final safeCost = costPrice != null
        ? (costPrice < 0 ? 0.0 : costPrice)
        : (previous?.costPrice ?? 0.0);

    final item = InventoryItem(
      id: id,
      code: code.trim(),
      name: name.trim(),
      category: category,
      quantity: safeQty,
      minStock: minStock < 0 ? 0 : minStock,
      unitPrice: unitPrice < 0 ? 0.0 : unitPrice,
      costPrice: safeCost,
      unit: unit.trim().isEmpty ? 'und' : unit.trim(),
      notes: notes.trim(),
      location: location != null ? location.trim() : (previous?.location ?? ''),
      supplier: supplier != null ? supplier.trim() : (previous?.supplier ?? ''),
      batchCode:
          batchCode != null ? batchCode.trim() : (previous?.batchCode ?? ''),
      expiryDate:
          clearExpiryDate ? null : (expiryDate ?? previous?.expiryDate),
      photoBase64:
          clearPhoto ? '' : (photoBase64 ?? previous?.photoBase64 ?? ''),
      updatedAt: now,
    );

    final next = <InventoryItem>[
      item,
      ...state.where((e) => e.id != id),
    ];
    state = next;
    await _persist(next);

    // Registro automático en Kardex
    if (previous == null) {
      if (item.quantity > 0) {
        await _ref.read(kardexProvider.notifier).recordMovement(
              InventoryMovement(
                id: 'mov_${now.microsecondsSinceEpoch}',
                itemId: item.id,
                itemName: item.name,
                itemCode: item.code,
                type: movementType ?? MovementType.initial,
                delta: item.quantity,
                previousQty: 0,
                newQty: item.quantity,
                unitCost: item.costPrice,
                unitPrice: item.unitPrice,
                note: (movementNote ?? '').trim().isNotEmpty
                    ? movementNote!.trim()
                    : (item.notes.isNotEmpty
                        ? item.notes
                        : 'Registro inicial de producto'),
                createdAt: now,
              ),
            );
      }
    } else if (previous.quantity != item.quantity) {
      final delta = item.quantity - previous.quantity;
      await _ref.read(kardexProvider.notifier).recordMovement(
            InventoryMovement(
              id: 'mov_${now.microsecondsSinceEpoch}',
              itemId: item.id,
              itemName: item.name,
              itemCode: item.code,
              type: movementType ?? MovementType.adjustment,
              delta: delta,
              previousQty: previous.quantity,
              newQty: item.quantity,
              unitCost: item.costPrice,
              unitPrice: item.unitPrice,
              note: (movementNote ?? '').trim().isNotEmpty
                  ? movementNote!.trim()
                  : 'Actualización de ficha / conteo',
              createdAt: now,
            ),
          );
    }

    return item;
  }

  Future<void> adjustQuantity(
    String id,
    int delta, {
    MovementType? type,
    String note = '',
  }) async {
    if (delta == 0) return;
    final target = findById(id);
    if (target == null) return;

    final now = DateTime.now();
    final updatedQty = (target.quantity + delta) < 0 ? 0 : (target.quantity + delta);
    final actualDelta = updatedQty - target.quantity;
    if (actualDelta == 0) return;

    final next = state.map((item) {
      if (item.id != id) return item;
      return item.copyWith(
        quantity: updatedQty,
        updatedAt: now,
      );
    }).toList();
    state = next;
    await _persist(next);

    final resolvedType = type ??
        (actualDelta > 0 ? MovementType.purchase : MovementType.sale);
    await _ref.read(kardexProvider.notifier).recordMovement(
          InventoryMovement(
            id: 'mov_${now.microsecondsSinceEpoch}',
            itemId: target.id,
            itemName: target.name,
            itemCode: target.code,
            type: resolvedType,
            delta: actualDelta,
            previousQty: target.quantity,
            newQty: updatedQty,
            unitCost: target.costPrice,
            unitPrice: target.unitPrice,
            note: note.trim().isNotEmpty
                ? note.trim()
                : (actualDelta > 0 ? 'Ingreso rápido' : 'Salida rápida'),
            createdAt: now,
          ),
        );
  }

  Future<int> applyAudit({
    required String id,
    required int countedQuantity,
    String note = '',
  }) async {
    final target = findById(id);
    if (target == null) return 0;

    final now = DateTime.now();
    final safeCount = countedQuantity < 0 ? 0 : countedQuantity;
    final delta = safeCount - target.quantity;

    final next = state.map((item) {
      if (item.id != id) return item;
      return item.copyWith(
        quantity: safeCount,
        updatedAt: now,
      );
    }).toList();
    state = next;
    await _persist(next);

    await _ref.read(kardexProvider.notifier).recordMovement(
          InventoryMovement(
            id: 'mov_${now.microsecondsSinceEpoch}',
            itemId: target.id,
            itemName: target.name,
            itemCode: target.code,
            type: MovementType.audit,
            delta: delta,
            previousQty: target.quantity,
            newQty: safeCount,
            unitCost: target.costPrice,
            unitPrice: target.unitPrice,
            note: note.trim().isNotEmpty
                ? note.trim()
                : (delta == 0
                    ? 'Auditoría conforme (sin diferencia)'
                    : 'Auditoría física (${delta > 0 ? 'sobrante +$delta' : 'faltante $delta'})'),
            createdAt: now,
          ),
        );
    return delta;
  }

  Future<int> restoreItems(List<InventoryItem> incoming) async {
    final existingIds = state.map((i) => i.id).toSet();
    final toAdd = incoming.where((i) => !existingIds.contains(i.id)).toList();
    if (toAdd.isEmpty) return 0;
    final next = [...toAdd, ...state]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    state = next;
    await _persist(next);
    return toAdd.length;
  }

  Future<void> deleteItem(String id) async {
    final next = state.where((e) => e.id != id).toList();
    state = next;
    await _persist(next);
  }
}

final inventoryProvider =
    StateNotifierProvider<InventoryNotifier, List<InventoryItem>>(
  (ref) => InventoryNotifier(ref),
);
