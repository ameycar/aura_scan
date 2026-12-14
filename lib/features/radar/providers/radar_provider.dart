import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../models/radar_alert.dart';
import '../services/radar_notifications.dart';

class RadarController extends Notifier<List<RadarAlert>> {
  static const String _storageKey = 'aura_scan_radar_alerts_v1';

  @override
  List<RadarAlert> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => RadarAlert.fromJson(e as Map<String, dynamic>))
          .toList()
        ..sort(_sortAlerts);
    } catch (_) {
      return [];
    }
  }

  static int _sortAlerts(RadarAlert a, RadarAlert b) {
    if (a.isCompleted != b.isCompleted) {
      return a.isCompleted ? 1 : -1;
    }
    return a.dueDate.compareTo(b.dueDate);
  }

  Future<void> _persist(List<RadarAlert> items) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(
      _storageKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<RadarAlert> addAlert({
    required String title,
    required String category,
    required DateTime dueDate,
    String? documentId,
    List<int> remindDays = const [30, 7, 1],
    String notes = '',
  }) async {
    final alert = RadarAlert(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: title.trim().isEmpty ? 'Vencimiento' : title.trim(),
      category: category,
      dueDate: DateTime(dueDate.year, dueDate.month, dueDate.day),
      documentId: documentId,
      remindDays: remindDays.isEmpty ? const [7, 1] : remindDays,
      notes: notes.trim(),
    );

    final updated = [alert, ...state]..sort(_sortAlerts);
    state = updated;
    await _persist(updated);
    await RadarNotifications.scheduleForAlert(alert);
    return alert;
  }

  Future<void> toggleCompleted(RadarAlert alert) async {
    final toggled = alert.copyWith(isCompleted: !alert.isCompleted);
    final updated = state
        .map((item) => item.id == alert.id ? toggled : item)
        .toList()
      ..sort(_sortAlerts);
    state = updated;
    await _persist(updated);
    if (toggled.isCompleted) {
      await RadarNotifications.cancelForAlert(toggled);
    } else {
      await RadarNotifications.scheduleForAlert(toggled);
    }
  }

  Future<void> deleteAlert(RadarAlert alert) async {
    final updated = state.where((item) => item.id != alert.id).toList();
    state = updated;
    await _persist(updated);
    await RadarNotifications.cancelForAlert(alert);
  }
}

final radarProvider = NotifierProvider<RadarController, List<RadarAlert>>(
  RadarController.new,
);
