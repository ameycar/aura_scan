import '../models/radar_alert.dart';

class RadarNotifications {
  static bool get supportsLocalNotifications => false;

  static Future<void> initialize() async {}

  static Future<bool> requestPermissions() async => false;

  static Future<void> scheduleForAlert(RadarAlert alert) async {}

  static Future<void> cancelForAlert(RadarAlert alert) async {}
}
