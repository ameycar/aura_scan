import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/count_record.dart';

class CountHistoryNotifier extends StateNotifier<List<CountRecord>> {
  CountHistoryNotifier() : super(const []) {
    _load();
  }

  static const String _storageKey = 'aura_count_history_v1';
  static const int _maxRecords = 25;

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => CountRecord.fromJson(e as Map<String, dynamic>))
          .toList();
      list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      state = list;
    } catch (_) {}
  }

  Future<void> _persist(List<CountRecord> records) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(records.map((e) => e.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }

  Future<CountRecord> saveRecord(CountRecord record) async {
    final next = <CountRecord>[
      record,
      ...state.where((r) => r.id != record.id),
    ];
    final trimmed =
        next.length > _maxRecords ? next.sublist(0, _maxRecords) : next;
    state = trimmed;
    await _persist(trimmed);
    return record;
  }

  Future<int> restoreRecords(List<CountRecord> incoming) async {
    final existingIds = state.map((r) => r.id).toSet();
    final toAdd = incoming.where((r) => !existingIds.contains(r.id)).toList();
    if (toAdd.isEmpty) return 0;
    final next = [...toAdd, ...state]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final trimmed =
        next.length > _maxRecords ? next.sublist(0, _maxRecords) : next;
    state = trimmed;
    await _persist(trimmed);
    return toAdd.length;
  }

  Future<void> deleteRecord(String id) async {
    final next = state.where((r) => r.id != id).toList();
    state = next;
    await _persist(next);
  }
}

final countHistoryProvider =
    StateNotifierProvider<CountHistoryNotifier, List<CountRecord>>(
  (ref) => CountHistoryNotifier(),
);
