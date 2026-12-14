import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

class _SpatialLine {
  const _SpatialLine({
    required this.text,
    required this.left,
    required this.centerY,
    required this.height,
  });

  final String text;
  final double left;
  final double centerY;
  final double height;
}

class _SpatialRow {
  _SpatialRow(_SpatialLine first)
      : lines = [first],
        sumY = first.centerY,
        sumHeight = first.height;

  final List<_SpatialLine> lines;
  double sumY;
  double sumHeight;

  double get avgY => sumY / lines.length;
  double get avgHeight => sumHeight / lines.length;

  void add(_SpatialLine line) {
    lines.add(line);
    sumY += line.centerY;
    sumHeight += line.height;
  }
}

class OcrEngine {
  static bool get supportsLocalOcr => Platform.isAndroid || Platform.isIOS;

  static String _reconstructRows(RecognizedText recognized) {
    final spatialLines = <_SpatialLine>[];

    for (final block in recognized.blocks) {
      for (final line in block.lines) {
        final text = line.text.trim();
        if (text.isEmpty) continue;
        final box = line.boundingBox;
        final height = math.max(1.0, box.height);
        spatialLines.add(
          _SpatialLine(
            text: text,
            left: box.left,
            centerY: (box.top + box.bottom) * 0.5,
            height: height,
          ),
        );
      }
    }

    if (spatialLines.isEmpty) {
      return recognized.text.trim();
    }

    spatialLines.sort((a, b) => a.centerY.compareTo(b.centerY));

    final rows = <_SpatialRow>[];
    for (final item in spatialLines) {
      _SpatialRow? bestRow;
      var bestDelta = double.infinity;

      for (final row in rows) {
        final tolerance = math.max(row.avgHeight, item.height) * 0.62;
        final delta = (item.centerY - row.avgY).abs();
        if (delta <= tolerance && delta < bestDelta) {
          bestDelta = delta;
          bestRow = row;
        }
      }

      if (bestRow != null) {
        bestRow.add(item);
      } else {
        rows.add(_SpatialRow(item));
      }
    }

    rows.sort((a, b) => a.avgY.compareTo(b.avgY));

    final out = StringBuffer();
    for (final row in rows) {
      row.lines.sort((a, b) => a.left.compareTo(b.left));
      out.writeln(row.lines.map((l) => l.text).join('  '));
    }
    return out.toString().trim();
  }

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
          final cleaned = _reconstructRows(recognized);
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
