import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:image_picker/image_picker.dart';

class ProBarcodeScanner {
  static bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static Future<String?> _scan(ImageSource source) async {
    if (!isSupported) return null;
    final picked = await ImagePicker().pickImage(
      source: source,
      imageQuality: 90,
      maxWidth: 1800,
      maxHeight: 1800,
    );
    if (picked == null) return null;

    final inputImage = InputImage.fromFilePath(picked.path);
    final scanner = BarcodeScanner(formats: [BarcodeFormat.all]);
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

  static Future<String?> scanFromCamera() => _scan(ImageSource.camera);

  static Future<String?> scanFromGallery() => _scan(ImageSource.gallery);
}
