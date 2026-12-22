import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:image_picker/image_picker.dart';

class ProBarcodeScanner {
  static bool get isSupported => true;

  static Future<String?> scanFromCamera() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 88,
      maxWidth: 1600,
      maxHeight: 1600,
    );
    if (picked == null) return null;

    final inputImage = InputImage.fromFilePath(picked.path);
    final scanner = BarcodeScanner();
    try {
      final codes = await scanner.processImage(inputImage);
      for (final code in codes) {
        final val = (code.rawValue ?? code.displayValue ?? '').trim();
        if (val.isNotEmpty) return val;
      }
      return '';
    } finally {
      await scanner.close();
    }
  }
}
