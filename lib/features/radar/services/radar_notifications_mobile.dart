import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import '../models/radar_alert.dart';

class RadarNotifications {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _initialized = false;

  static bool get supportsLocalNotifications =>
      Platform.isAndroid || Platform.isIOS;

  static Future<void> initialize() async {
    if (_initialized || !supportsLocalNotifications) return;
    tz_data.initializeTimeZones();

    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosInit = DarwinInitializationSettings();
    const settings = InitializationSettings(
      android: androidInit,
      iOS: iosInit,
    );

    await _plugin.initialize(settings);
    _initialized = true;
  }

  static Future<bool> requestPermissions() async {
    if (!supportsLocalNotifications) return false;
    await initialize();

    if (Platform.isAndroid) {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await android?.requestNotificationsPermission();
      return granted ?? true;
    }

    if (Platform.isIOS) {
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      final granted = await ios?.requestPermissions(
        alert: true,
        badge: true,
        sound: true,
      );
      return granted ?? false;
    }

    return false;
  }

  static int _notificationIdForSlot(String alertId, int slot) {
    final base = (alertId.hashCode & 0x7FFFFFFF) % 100000000;
    return base * 10 + (slot % 10);
  }

  static Future<void> cancelForAlert(RadarAlert alert) async {
    if (!supportsLocalNotifications) return;
    await initialize();
    for (var slot = 0; slot < 6; slot++) {
      await _plugin.cancel(_notificationIdForSlot(alert.id, slot));
    }
  }

  static Future<void> scheduleForAlert(RadarAlert alert) async {
    if (!supportsLocalNotifications) return;
    await initialize();
    await cancelForAlert(alert);

    if (alert.isCompleted) return;
    await requestPermissions();

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'aura_radar_channel',
        'AURA RADAR — Vencimientos',
        channelDescription:
            'Alertas locales sobre vencimientos de recibos, contratos y DNI',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
    );

    final now = DateTime.now();
    final offsets = <int>{...alert.remindDays, 0}.toList()
      ..sort((a, b) => b.compareTo(a));

    var slot = 0;
    for (final daysBefore in offsets) {
      if (slot >= 6) break;
      final targetDay = DateTime(
        alert.dueDate.year,
        alert.dueDate.month,
        alert.dueDate.day,
        9,
        0,
      ).subtract(Duration(days: daysBefore));

      if (!targetDay.isAfter(now)) continue;

      final scheduledUtc = tz.TZDateTime.from(targetDay.toUtc(), tz.UTC);
      final body = daysBefore == 0
          ? '${alert.title} vence hoy (${alert.formattedDueDate}).'
          : '${alert.title} vence en $daysBefore ${daysBefore == 1 ? 'día' : 'días'} (${alert.formattedDueDate}).';

      try {
        await _plugin.zonedSchedule(
          _notificationIdForSlot(alert.id, slot),
          'AURA RADAR • ${alert.category}',
          body,
          scheduledUtc,
          details,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      } catch (_) {}
      slot++;
    }
  }
}
