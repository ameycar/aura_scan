import 'dart:typed_data';
import '../models/redaction_box.dart';

class PrivacyDetector {
  static bool get supportsAutoDetection => false;

  static Future<List<RedactionBox>> detectSensitiveRegions(
    Uint8List imageBytes,
  ) async {
    return const [];
  }
}
