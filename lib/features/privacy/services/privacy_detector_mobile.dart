import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Rect;
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import '../models/redaction_box.dart';

class PrivacyDetector {
  static bool get supportsAutoDetection =>
      Platform.isAndroid || Platform.isIOS;

  static final RegExp _emailRegex = RegExp(
    r'[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}',
  );
  static final RegExp _rucRegex = RegExp(r'^(?:10|20)\d{9}$');
  static final RegExp _dniRegex = RegExp(r'^\d{8}$');
  static final RegExp _mobilePeruRegex = RegExp(r'^(?:\+?51)?9\d{8}$');
  static final RegExp _bankDigitsRegex = RegExp(r'^\d{13,20}$');

  static RedactionBox _normalizeBox({
    required String id,
    required Rect rect,
    required double imgW,
    required double imgH,
    required RedactionCategory category,
    required String text,
  }) {
    const padX = 0.012;
    const padY = 0.008;
    final l = ((rect.left / imgW) - padX).clamp(0.0, 1.0);
    final t = ((rect.top / imgH) - padY).clamp(0.0, 1.0);
    final r = ((rect.right / imgW) + padX).clamp(0.0, 1.0);
    final b = ((rect.bottom / imgH) + padY).clamp(0.0, 1.0);
    return RedactionBox(
      id: id,
      left: l,
      top: t,
      right: math.max(l + 0.02, r),
      bottom: math.max(t + 0.015, b),
      category: category,
      detectedText: text,
      enabled: true,
    );
  }

  static bool _isLikelyDateOrCode(String raw) {
    return raw.contains('/') || raw.contains(':');
  }

  static Future<List<RedactionBox>> detectSensitiveRegions(
    Uint8List imageBytes,
  ) async {
    if (!supportsAutoDetection || imageBytes.isEmpty) return const [];

    final decoded = img.decodeImage(imageBytes);
    if (decoded == null || decoded.width < 10 || decoded.height < 10) {
      return const [];
    }
    final imgW = decoded.width.toDouble();
    final imgH = decoded.height.toDouble();

    final tempDir = await getTemporaryDirectory();
    final tempFile = File(
      '${tempDir.path}/aura_privacy_${DateTime.now().microsecondsSinceEpoch}.jpg',
    );
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final detected = <RedactionBox>[];
    var seq = 0;

    try {
      await tempFile.writeAsBytes(imageBytes, flush: true);
      final inputImage = InputImage.fromFilePath(tempFile.path);
      final recognized = await recognizer.processImage(inputImage);

      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          final lineUpper = line.text.toUpperCase();
          final lineMentionsPhone = lineUpper.contains('TEL') ||
              lineUpper.contains('CEL') ||
              lineUpper.contains('WHATSAPP') ||
              lineUpper.contains('FONO') ||
              lineUpper.contains('LLAMA');
          final lineMentionsBank = lineUpper.contains('CTA') ||
              lineUpper.contains('CUENTA') ||
              lineUpper.contains('CCI') ||
              lineUpper.contains('BCP') ||
              lineUpper.contains('BBVA') ||
              lineUpper.contains('INTERBANK') ||
              lineUpper.contains('SCOTIA') ||
              lineUpper.contains('TARJETA');

          final elements = line.elements;
          final consumed = <int>{};

          // 1. Detección elemento por elemento (precisión exacta por palabra)
          for (var i = 0; i < elements.length; i++) {
            final el = elements[i];
            final raw = el.text.trim();
            if (raw.isEmpty || _isLikelyDateOrCode(raw)) continue;

            if (_emailRegex.hasMatch(raw)) {
              consumed.add(i);
              detected.add(
                _normalizeBox(
                  id: 'auto_${seq++}',
                  rect: el.boundingBox,
                  imgW: imgW,
                  imgH: imgH,
                  category: RedactionCategory.email,
                  text: raw,
                ),
              );
              continue;
            }

            final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
            if (digits.isEmpty) continue;

            if (_bankDigitsRegex.hasMatch(digits)) {
              consumed.add(i);
              detected.add(
                _normalizeBox(
                  id: 'auto_${seq++}',
                  rect: el.boundingBox,
                  imgW: imgW,
                  imgH: imgH,
                  category: RedactionCategory.bankAccount,
                  text: raw,
                ),
              );
            } else if (_rucRegex.hasMatch(digits)) {
              consumed.add(i);
              detected.add(
                _normalizeBox(
                  id: 'auto_${seq++}',
                  rect: el.boundingBox,
                  imgW: imgW,
                  imgH: imgH,
                  category: RedactionCategory.ruc,
                  text: digits,
                ),
              );
            } else if (_mobilePeruRegex.hasMatch(digits)) {
              consumed.add(i);
              detected.add(
                _normalizeBox(
                  id: 'auto_${seq++}',
                  rect: el.boundingBox,
                  imgW: imgW,
                  imgH: imgH,
                  category: RedactionCategory.phone,
                  text: raw,
                ),
              );
            } else if (_dniRegex.hasMatch(digits)) {
              consumed.add(i);
              detected.add(
                _normalizeBox(
                  id: 'auto_${seq++}',
                  rect: el.boundingBox,
                  imgW: imgW,
                  imgH: imgH,
                  category: RedactionCategory.dni,
                  text: digits,
                ),
              );
            }
          }

          // 2. Detección de números divididos en varios elementos (teléfonos o cuentas con espacios)
          for (var i = 0; i < elements.length; i++) {
            if (consumed.contains(i)) continue;
            final startDigits =
                elements[i].text.replaceAll(RegExp(r'[^0-9]'), '');
            if (startDigits.isEmpty || _isLikelyDateOrCode(elements[i].text)) {
              continue;
            }

            var combinedDigits = startDigits;
            var combinedText = elements[i].text.trim();
            var unionRect = elements[i].boundingBox;
            var lastIdx = i;

            for (var j = i + 1; j < elements.length && j <= i + 4; j++) {
              if (consumed.contains(j)) break;
              final nextText = elements[j].text.trim();
              if (_isLikelyDateOrCode(nextText)) break;
              final nextDigits = nextText.replaceAll(RegExp(r'[^0-9]'), '');
              if (nextDigits.isEmpty) break;
              // Permitir solo tokens puramente numéricos o con guiones
              if (RegExp(r'[A-Za-z]').hasMatch(nextText)) break;

              combinedDigits += nextDigits;
              combinedText = '$combinedText $nextText';
              unionRect = unionRect.expandToInclude(elements[j].boundingBox);
              lastIdx = j;

              if (combinedDigits.length >= 13 && combinedDigits.length <= 20) {
                for (var k = i; k <= lastIdx; k++) {
                  consumed.add(k);
                }
                detected.add(
                  _normalizeBox(
                    id: 'auto_${seq++}',
                    rect: unionRect,
                    imgW: imgW,
                    imgH: imgH,
                    category: RedactionCategory.bankAccount,
                    text: combinedText,
                  ),
                );
                break;
              }

              if (_mobilePeruRegex.hasMatch(combinedDigits) ||
                  (lineMentionsPhone &&
                      combinedDigits.length >= 7 &&
                      combinedDigits.length <= 11)) {
                for (var k = i; k <= lastIdx; k++) {
                  consumed.add(k);
                }
                detected.add(
                  _normalizeBox(
                    id: 'auto_${seq++}',
                    rect: unionRect,
                    imgW: imgW,
                    imgH: imgH,
                    category: RedactionCategory.phone,
                    text: combinedText,
                  ),
                );
                break;
              }

              if (lineMentionsBank && combinedDigits.length >= 10) {
                for (var k = i; k <= lastIdx; k++) {
                  consumed.add(k);
                }
                detected.add(
                  _normalizeBox(
                    id: 'auto_${seq++}',
                    rect: unionRect,
                    imgW: imgW,
                    imgH: imgH,
                    category: RedactionCategory.bankAccount,
                    text: combinedText,
                  ),
                );
                break;
              }
            }
          }
        }
      }

      return detected;
    } finally {
      await recognizer.close();
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }
}
