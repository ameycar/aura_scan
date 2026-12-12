import 'dart:typed_data';

class OcrEngine {
  static bool get supportsLocalOcr => false;

  static Future<String> recognizePages(List<Uint8List> pages) async {
    return '';
  }
}
