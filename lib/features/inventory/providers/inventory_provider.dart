import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/inventory_item.dart';

class InventoryNotifier extends StateNotifier<List<InventoryItem>> {
  InventoryNotifier() : super(const []) {
    _load();
  }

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
  }) async {
    final now = DateTime.now();
    final id = existingId ?? 'inv_${now.microsecondsSinceEpoch}';
    final item = InventoryItem(
      id: id,
      code: code.trim(),
      name: name.trim(),
      category: category,
      quantity: quantity < 0 ? 0 : quantity,
      minStock: minStock < 0 ? 0 : minStock,
      unitPrice: unitPrice < 0 ? 0.0 : unitPrice,
      unit: unit.trim().isEmpty ? 'und' : unit.trim(),
      notes: notes.trim(),
      updatedAt: now,
    );

    final next = <InventoryItem>[
      item,
      ...state.where((e) => e.id != id),
    ];
    state = next;
    await _persist(next);
    return item;
  }

  Future<void> adjustQuantity(String id, int delta) async {
    final now = DateTime.now();
    final next = state.map((item) {
      if (item.id != id) return item;
      final updatedQty = item.quantity + delta;
      return item.copyWith(
        quantity: updatedQty < 0 ? 0 : updatedQty,
        updatedAt: now,
      );
    }).toList();
    state = next;
    await _persist(next);
  }

  Future<void> deleteItem(String id) async {
    final next = state.where((e) => e.id != id).toList();
    state = next;
    await _persist(next);
  }
}

final inventoryProvider =
    StateNotifierProvider<InventoryNotifier, List<InventoryItem>>(
  (ref) => InventoryNotifier(),
);
