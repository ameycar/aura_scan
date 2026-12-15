import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:image_picker/image_picker.dart';

bool get isBarcodeScanningSupported =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS);

Future<String?> scanBarcodeFromPlatform({required bool fromCamera}) async {
  if (!isBarcodeScanningSupported) return null;

  final picker = ImagePicker();
  final picked = await picker.pickImage(
    source: fromCamera ? ImageSource.camera : ImageSource.gallery,
    imageQuality: 90,
    maxWidth: 2000,
    maxHeight: 2000,
  );
  if (picked == null) return null;

  final inputImage = InputImage.fromFilePath(picked.path);
  final scanner = BarcodeScanner(formats: [BarcodeFormat.all]);
  try {
    final barcodes = await scanner.processImage(inputImage);
    for (final barcode in barcodes) {
      final value = (barcode.rawValue ?? barcode.displayValue ?? '').trim();
      if (value.isNotEmpty) return value;
    }
    return '';
  } finally {
    await scanner.close();
  }
}
