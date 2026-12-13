import 'dart:io';
import 'dart:typed_data';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';
import 'package:image_picker/image_picker.dart';

class ScannerEngine {
  static bool get supportsNativeScanner => Platform.isAndroid;

  static Future<List<Uint8List>> scanWithCamera({int pageLimit = 10}) async {
    if (Platform.isAndroid) {
      final options = DocumentScannerOptions(
        documentFormat: DocumentFormat.jpeg,
        // Modo base: conserva detección de bordes, recorte y rotación sin
        // pasar por los filtros débiles de ML Kit, entrando directo al motor AURA.
        mode: ScannerMode.base,
        pageLimit: pageLimit,
        isGalleryImport: true,
      );
      final scanner = DocumentScanner(options: options);
      try {
        final result = await scanner.scanDocument();
        final pages = <Uint8List>[];
        for (final path in result.images) {
          final file = File(path);
          if (await file.exists()) {
            pages.add(await file.readAsBytes());
          }
        }
        return pages;
      } finally {
        await scanner.close();
      }
    }

    // Respaldo para iOS u otras plataformas móviles
    final picker = ImagePicker();
    final photo = await picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 95,
    );
    if (photo == null) return [];
    return [await photo.readAsBytes()];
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
