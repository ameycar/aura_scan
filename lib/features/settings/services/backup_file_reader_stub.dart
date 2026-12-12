import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';

class BackupFileReader {
  static Future<Uint8List?> pickBackupBytes() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      withData: true,
    );
    if (result == null || result.files.isEmpty) return null;
    return result.files.single.bytes;
  }
}
