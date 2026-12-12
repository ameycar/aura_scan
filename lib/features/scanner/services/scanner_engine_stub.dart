import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';

class ScannerEngine {
  static bool get supportsNativeScanner => false;

  static Future<List<Uint8List>> scanWithCamera({int pageLimit = 10}) async {
    return importFromGallery();
  }

  static Future<List<Uint8List>> importFromGallery() async {
    final picker = ImagePicker();
    final files = await picker.pickMultiImage(imageQuality: 95);
    if (files.isEmpty) return [];
    final pages = <Uint8List>[];
    for (final file in files) {
      pages.add(await file.readAsBytes());
    }
    return pages;
  }
}
