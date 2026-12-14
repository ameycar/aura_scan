import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import '../models/redaction_box.dart';

class _RedactionTask {
  const _RedactionTask({
    required this.bytes,
    required this.rects,
    required this.pixelate,
  });

  final Uint8List bytes;
  // Cada entrada: [left, top, right, bottom] en 0.0..1.0
  final List<List<double>> rects;
  final bool pixelate;
}

Uint8List _applyRedactionsIsolate(_RedactionTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null || task.rects.isEmpty) return task.bytes;

  final w = decoded.width;
  final h = decoded.height;
  final blockSize = math.max(10, math.min(w, h) ~/ 52);

  for (final r in task.rects) {
    if (r.length != 4) continue;
    final x0 = (r[0].clamp(0.0, 1.0) * w).floor().clamp(0, w - 1);
    final y0 = (r[1].clamp(0.0, 1.0) * h).floor().clamp(0, h - 1);
    final x1 = (r[2].clamp(0.0, 1.0) * w).ceil().clamp(x0 + 1, w);
    final y1 = (r[3].clamp(0.0, 1.0) * h).ceil().clamp(y0 + 1, h);

    if (!task.pixelate) {
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          decoded.setPixelRgb(x, y, 10, 14, 22);
        }
      }
    } else {
      for (var by = y0; by < y1; by += blockSize) {
        final byEnd = math.min(y1, by + blockSize);
        for (var bx = x0; bx < x1; bx += blockSize) {
          final bxEnd = math.min(x1, bx + blockSize);
          var sumR = 0;
          var sumG = 0;
          var sumB = 0;
          var count = 0;

          for (var y = by; y < byEnd; y++) {
            for (var x = bx; x < bxEnd; x++) {
              final p = decoded.getPixel(x, y);
              sumR += p.r.toInt();
              sumG += p.g.toInt();
              sumB += p.b.toInt();
              count++;
            }
          }

          if (count == 0) continue;
          final avgR = (sumR ~/ count).clamp(0, 255);
          final avgG = (sumG ~/ count).clamp(0, 255);
          final avgB = (sumB ~/ count).clamp(0, 255);

          for (var y = by; y < byEnd; y++) {
            for (var x = bx; x < bxEnd; x++) {
              decoded.setPixelRgb(x, y, avgR, avgG, avgB);
            }
          }
        }
      }
    }
  }

  return Uint8List.fromList(img.encodeJpg(decoded, quality: 94));
}

class PrivacyRedactor {
  static Future<Uint8List> applyRedactions({
    required Uint8List imageBytes,
    required List<RedactionBox> boxes,
    required RedactionStyle style,
  }) {
    final active = boxes.where((b) => b.enabled).toList();
    if (active.isEmpty) return Future.value(imageBytes);

    final rectList = active
        .map((b) => <double>[b.left, b.top, b.right, b.bottom])
        .toList();

    return compute(
      _applyRedactionsIsolate,
      _RedactionTask(
        bytes: imageBytes,
        rects: rectList,
        pixelate: style == RedactionStyle.pixelate,
      ),
    );
  }
}
