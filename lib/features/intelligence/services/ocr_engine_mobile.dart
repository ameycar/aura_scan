import 'dart:io';
import 'dart:typed_data';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

class OcrEngine {
  static bool get supportsLocalOcr => Platform.isAndroid || Platform.isIOS;

  static Future<String> recognizePages(List<Uint8List> pages) async {
    if (!supportsLocalOcr || pages.isEmpty) return '';

    final tempDir = await getTemporaryDirectory();
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final buffer = StringBuffer();

    try {
      for (var i = 0; i < pages.length; i++) {
        final tempFile = File(
          '${tempDir.path}/aura_ocr_${DateTime.now().microsecondsSinceEpoch}_$i.jpg',
        );
        try {
          await tempFile.writeAsBytes(pages[i], flush: true);
          final inputImage = InputImage.fromFilePath(tempFile.path);
          final recognized = await recognizer.processImage(inputImage);
          final cleaned = recognized.text.trim();
          if (cleaned.isNotEmpty) {
            if (buffer.isNotEmpty) buffer.writeln('\n--- Página ${i + 1} ---\n');
            buffer.write(cleaned);
          }
        } finally {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
        }
      }
      return buffer.toString().trim();
    } finally {
      await recognizer.close();
    }
  }
}
