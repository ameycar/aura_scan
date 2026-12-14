import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path_provider/path_provider.dart';

class _AngleSample {
  const _AngleSample({
    required this.angleDeg,
    required this.weight,
  });

  final double angleDeg;
  final double weight;
}

class SkewDetector {
  static bool get _supported => Platform.isAndroid || Platform.isIOS;

  /// Devuelve el ángulo de inclinación en grados del texto del documento.
  /// Negativo = el texto sube hacia la derecha (requiere giro horario positivo).
  /// Positivo = el texto baja hacia la derecha (requiere giro antihorario).
  static Future<double> detectSkewAngle(Uint8List imageBytes) async {
    if (!_supported || imageBytes.isEmpty) return 0.0;

    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      '${tempDir.path}/aura_skew_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);

    try {
      await tempFile.writeAsBytes(imageBytes, flush: true);
      final inputImage = InputImage.fromFilePath(tempFile.path);
      final recognized = await recognizer.processImage(inputImage);

      final samples = <_AngleSample>[];
      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          final pts = line.cornerPoints;
          if (pts.length < 2) continue;

          final p0 = pts[0];
          final p1 = pts[1];
          final dx = (p1.x - p0.x).toDouble();
          final dy = (p1.y - p0.y).toDouble();
          final len = math.sqrt(dx * dx + dy * dy);

          // Ignorar palabras muy cortas o columnas verticales (ej. códigos de barras)
          if (len < 45.0 || dx <= 24.0) continue;

          final angleDeg = math.atan2(dy, dx) * (180.0 / math.pi);
          if (angleDeg.abs() > 24.0) continue;

          samples.add(_AngleSample(angleDeg: angleDeg, weight: len));
        }
      }

      if (samples.length < 2) return 0.0;

      samples.sort((a, b) => a.angleDeg.compareTo(b.angleDeg));
      final totalWeight =
          samples.fold<double>(0.0, (acc, s) => acc + s.weight);
      final halfWeight = totalWeight * 0.5;

      var accWeight = 0.0;
      var medianAngle = 0.0;
      for (final s in samples) {
        accWeight += s.weight;
        if (accWeight >= halfWeight) {
          medianAngle = s.angleDeg;
          break;
        }
      }

      // Verificar consistencia para evitar giros erróneos en fotos sin texto alineado
      final deviations = samples
          .map((s) => (s.angleDeg - medianAngle).abs())
          .toList()
        ..sort();
      final mad = deviations[deviations.length ~/ 2];
      if (mad > 4.5) return 0.0;

      if (medianAngle.abs() < 0.7) return 0.0;
      return medianAngle;
    } catch (_) {
      return 0.0;
    } finally {
      await recognizer.close();
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }
}
