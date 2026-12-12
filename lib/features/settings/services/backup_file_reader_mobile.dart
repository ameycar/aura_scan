import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';

class BackupFileReader {
  static Future<Uint8List?> pickBackupBytes() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    final picked = result.files.single;
    if (picked.bytes != null) return picked.bytes;
    if (picked.path != null) {
      final file = File(picked.path!);
      if (await file.exists()) {
        return file.readAsBytes();
      }
    }
    return null;
  }
}
