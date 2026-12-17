import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'object_counter_engine.dart';

class VisionCountResult {
  const VisionCountResult({
    required this.pins,
    required this.detectedLabel,
    required this.confidence,
    required this.notes,
    required this.modelUsed,
  });

  final List<CountPin> pins;
  final String detectedLabel;
  final String confidence;
  final String notes;
  final String modelUsed;
}

class _PrepareVisionTask {
  const _PrepareVisionTask({
    required this.bytes,
    required this.maxSide,
    this.sampleX,
    this.sampleY,
  });

  final Uint8List bytes;
  final int maxSide;
  final double? sampleX;
  final double? sampleY;
}

Uint8List _prepareImageForVisionIsolate(_PrepareVisionTask task) {
  final decoded = img.decodeImage(task.bytes);
  if (decoded == null) return task.bytes;

  img.Image work = decoded;
  if (work.width > task.maxSide || work.height > task.maxSide) {
    if (work.width >= work.height) {
      work = img.copyResize(work, width: task.maxSide);
    } else {
      work = img.copyResize(work, height: task.maxSide);
    }
  }

  if (task.sampleX != null && task.sampleY != null) {
    final w = work.width;
    final h = work.height;
    final cx = (task.sampleX!.clamp(0.0, 1.0) * (w - 1)).round();
    final cy = (task.sampleY!.clamp(0.0, 1.0) * (h - 1)).round();
    final rOuter = math.max(16, (math.min(w, h) * 0.032).round());
    final rInner = math.max(10, rOuter - 4);
    final crossLen = rOuter + 10;

    void plot(int x, int y, int r, int g, int b) {
      if (x >= 0 && x < w && y >= 0 && y < h) {
        work.setPixelRgb(x, y, r, g, b);
      }
    }

    for (var dy = -rOuter - 2; dy <= rOuter + 2; dy++) {
      for (var dx = -rOuter - 2; dx <= rOuter + 2; dx++) {
        final d = math.sqrt(dx * dx + dy * dy);
        if (d >= rInner && d <= rOuter) {
          plot(cx + dx, cy + dy, 255, 0, 210);
        } else if (d > rOuter && d <= rOuter + 2) {
          plot(cx + dx, cy + dy, 255, 255, 255);
        }
      }
    }

    for (var k = -crossLen; k <= crossLen; k++) {
      if (k.abs() >= 4) {
        for (var t = -1; t <= 1; t++) {
          plot(cx + k, cy + t, 255, 0, 210);
          plot(cx + t, cy + k, 255, 0, 210);
        }
      }
    }
  }

  return Uint8List.fromList(img.encodeJpg(work, quality: 82));
}

String _buildThumbnailBase64Isolate(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return '';
  img.Image thumb = decoded;
  const maxSide = 260;
  if (thumb.width > maxSide || thumb.height > maxSide) {
    if (thumb.width >= thumb.height) {
      thumb = img.copyResize(thumb, width: maxSide);
    } else {
      thumb = img.copyResize(thumb, height: maxSide);
    }
  }
  final jpg = img.encodeJpg(thumb, quality: 72);
  return base64Encode(jpg);
}

class GeminiVisionCounter {
  static Future<String> buildThumbnailBase64(Uint8List bytes) {
    return compute(_buildThumbnailBase64Isolate, bytes);
  }

  static String _extractGoogleErrorMessage(String body, int statusCode) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map<String, dynamic>) {
          final msg = (err['message'] as String?)?.trim();
          if (msg != null && msg.isNotEmpty) {
            return 'Error Visión IA ($statusCode):$msg';
          }
        }
      }
    } catch (_) {}
    return 'Error del servidor de Visión IA ($statusCode).';
  }

  static Future<VisionCountResult> countObjects({
    required Uint8List bytes,
    required String apiKey,
    String model = 'gemini-2.5-flash',
    String targetDescription = '',
    double? sampleX,
    double? sampleY,
  }) async {
    final cleanKey = apiKey.trim();
    if (cleanKey.isEmpty) {
      throw Exception(
        'Configura tu Gemini API Key en Ajustes para usar Visión IA.',
      );
    }

    final preferredModel =
        model.trim().isEmpty ? 'gemini-2.5-flash' : model.trim();
    final isSampleMode = sampleX != null && sampleY != null;

    final preparedBytes = await compute(
      _prepareImageForVisionIsolate,
      _PrepareVisionTask(
        bytes: bytes,
        maxSide: 960,
        sampleX: sampleX,
        sampleY: sampleY,
      ),
    ).timeout(
      const Duration(seconds: 12),
      onTimeout: () => bytes,
    );

    final prompt = _buildPrompt(
      targetDescription: targetDescription.trim(),
      sampleX: sampleX,
      sampleY: sampleY,
    );

    final payload = {
      'contents': [
        {
          'parts': [
            {'text': prompt},
            {
              'inline_data': {
                'mime_type': 'image/jpeg',
                'data': base64Encode(preparedBytes),
              },
            },
          ],
        },
      ],
      'generationConfig': {
        'temperature': 0.1,
        'responseMimeType': 'application/json',
        'responseSchema': {
          'type': 'OBJECT',
          'properties': {
            'detectedLabel': {'type': 'STRING'},
            'confidence': {
              'type': 'STRING',
              'enum': ['alta', 'media', 'baja'],
            },
            'notes': {'type': 'STRING'},
            'points': {
              'type': 'ARRAY',
              'items': {
                'type': 'OBJECT',
                'properties': {
                  'y': {'type': 'INTEGER'},
                  'x': {'type': 'INTEGER'},
                },
                'required': ['y', 'x'],
              },
            },
          },
          'required': ['detectedLabel', 'confidence', 'points'],
        },
      },
    };

    final candidateModels = <String>{
      preferredModel,
      'gemini-2.5-flash',
      'gemini-3.8-flash',
      'gemini-2.5-pro',
    }.toList();

    http.Response? response;
    var activeModel = preferredModel;
    final encodedBody = jsonEncode(payload);

    for (final candidate in candidateModels) {
      activeModel = candidate;
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$candidate:generateContent?key=${Uri.encodeQueryComponent(cleanKey)}',
      );

      http.Response? candidateResp;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          final resp = await http
              .post(
                uri,
                headers: {'Content-Type': 'application/json'},
                body: encodedBody,
              )
              .timeout(const Duration(seconds: 35));

          candidateResp = resp;
          if (resp.statusCode == 503 || resp.statusCode == 429) {
            if (attempt < 2) {
              await Future<void>.delayed(Duration(milliseconds: 1400 * (attempt + 1)));
              continue;
            }
          }
          break;
        } on TimeoutException {
          if (attempt < 2) {
            await Future<void>.delayed(Duration(milliseconds: 1200 * (attempt + 1)));
            continue;
          }
          if (candidate == candidateModels.last) {
            throw Exception(
              'Tiempo de espera agotado al conectar con Gemini Vision. Verifica tu internet e intenta nuevamente.',
            );
          }
        }
      }

      if (candidateResp != null) {
        response = candidateResp;
        if (candidateResp.statusCode != 404 && candidateResp.statusCode != 503) {
          break;
        }
      }
    }

    if (response == null) {
      throw Exception(
        'No se recibió respuesta del servidor de Visión IA. Revisa tu conexión.',
      );
    }

    final finalResp = response;

    if (finalResp.statusCode == 400 ||
        finalResp.statusCode == 401 ||
        finalResp.statusCode == 403) {
      throw Exception(
        _extractGoogleErrorMessage(finalResp.body, finalResp.statusCode),
      );
    }
    if (finalResp.statusCode == 429) {
      throw Exception(
        'Límite temporal de consultas alcanzado (429). Espera unos segundos e intenta de nuevo.',
      );
    }
    if (finalResp.statusCode != 200) {
      throw Exception(
        _extractGoogleErrorMessage(finalResp.body, finalResp.statusCode),
      );
    }

    final root = jsonDecode(finalResp.body) as Map<String, dynamic>;
    final candidates = (root['candidates'] as List<dynamic>?) ?? const [];
    if (candidates.isEmpty) {
      throw Exception('La IA no devolvió resultado para esta imagen.');
    }

    final firstCandidate = candidates.first as Map<String, dynamic>;
    final content = firstCandidate['content'] as Map<String, dynamic>?;
    final parts = (content?['parts'] as List<dynamic>?) ?? const [];
    if (parts.isEmpty) {
      throw Exception('Respuesta vacía del motor de Visión IA.');
    }

    var rawText =
        ((parts.first as Map<String, dynamic>)['text'] as String?) ?? '';
    rawText = rawText.trim();
    if (rawText.startsWith('```')) {
      rawText = rawText
          .replaceFirst(RegExp(r'^```(?:json)?\s*'), '')
          .replaceFirst(RegExp(r'\s*```$'), '')
          .trim();
    }

    final parsed = jsonDecode(rawText) as Map<String, dynamic>;
    final detectedLabel = ((parsed['detectedLabel'] as String?) ?? '').trim();
    final confidence = ((parsed['confidence'] as String?) ?? 'media').trim();
    final notes = ((parsed['notes'] as String?) ?? '').trim();
    final rawPoints = (parsed['points'] as List<dynamic>?) ?? const [];

    final normalized = <(double, double)>[];
    const minDistSq = 0.015 * 0.015;

    for (final item in rawPoints) {
      if (item is! Map<String, dynamic>) continue;
      final yRaw = (item['y'] as num?)?.toDouble();
      final xRaw = (item['x'] as num?)?.toDouble();
      if (yRaw == null || xRaw == null) continue;

      final nx = (xRaw > 1.0 ? xRaw / 1000.0 : xRaw).clamp(0.01, 0.99);
      final ny = (yRaw > 1.0 ? yRaw / 1000.0 : yRaw).clamp(0.01, 0.99);

      var dup = false;
      for (final existing in normalized) {
        final dx = existing.$1 - nx;
        final dy = existing.$2 - ny;
        if (dx * dx + dy * dy < minDistSq) {
          dup = true;
          break;
        }
      }
      if (!dup) {
        normalized.add((nx, ny));
      }
    }

    normalized.sort((a, b) {
      final rowA = (a.$2 / 0.08).floor();
      final rowB = (b.$2 / 0.08).floor();
      if (rowA != rowB) return rowA.compareTo(rowB);
      return a.$1.compareTo(b.$1);
    });

    final pins = normalized
        .map((p) => CountPin(x: p.$1, y: p.$2, isAuto: true))
        .toList();

    return VisionCountResult(
      pins: pins,
      detectedLabel: detectedLabel.isNotEmpty
          ? detectedLabel
          : (targetDescription.isNotEmpty
              ? targetDescription
              : (isSampleMode ? 'Objetos similares' : 'Objetos detectados')),
      confidence: confidence,
      notes: notes,
      modelUsed: activeModel,
    );
  }

  static String _buildPrompt({
    required String targetDescription,
    double? sampleX,
    double? sampleY,
  }) {
    if (sampleX != null && sampleY != null) {
      final sy = (sampleY * 1000).round().clamp(0, 1000);
      final sx = (sampleX * 1000).round().clamp(0, 1000);
      return '''
Eres un sistema profesional de auditoría de inventario y conteo visual de altísima precisión.
En la imagen hay una mira circular magenta dibujada sobre UN objeto de referencia en la coordenada aproximada [y=$sy, x=$sx] (escala 0..1000).

INSTRUCCIONES ESTRICTAS:
1. Identifica exactamente qué objeto físico está bajo la mira magenta (por ejemplo: lapicero, frasco, caja, tabla de madera, tubo, botella).
2. Localiza TODAS las unidades físicas reales de ese MISMO tipo de objeto visibles en la imagen (incluyendo el objeto marcado con la mira).
3. Devuelve exactamente UN punto central [y, x] (enteros de 0 a 1000, donde y=0 es arriba y x=0 es izquierda) por cada unidad distinta.
4. IGNORA completamente reflejos en vidrio/espejos, sombras, paredes, techos, barandas, luces, muebles o el soporte si no es el objeto.
5. Si no hay otros objetos iguales, devuelve solo el punto de la unidad marcada. Nunca inventes objetos falsos.
6. En "detectedLabel" escribe un nombre corto en español (máximo 3 palabras). En "notes" indica brevemente si alguna pieza está parcialmente tapada.
''';
    }

    if (targetDescription.isNotEmpty) {
      return '''
Eres un sistema profesional de auditoría de inventario y conteo visual de altísima precisión.
El usuario quiere contar exactamente: "$targetDescription".

INSTRUCCIONES ESTRICTAS:
1. Localiza TODAS las unidades físicas reales de "$targetDescription" visibles en la imagen.
2. Devuelve exactamente UN punto central [y, x] (enteros de 0 a 1000, donde y=0 es arriba y x=0 es izquierda) sobre cada unidad.
3. Si las piezas están apiladas o juntas (como maderas, tubos, cajas o frascos), coloca un punto distinto en el centro o cara frontal visible de cada unidad individual.
4. IGNORA completamente reflejos en vidrio/espejos, sombras, paredes, techos, luces, muebles, personas u otros objetos distintos.
5. Si no ves ninguno, devuelve points: []. Nunca inventes conteos falsos.
6. En "detectedLabel" confirma el nombre corto en español. En "notes" indica en máximo una frase si hubo piezas tapadas o borrosas.
''';
    }

    return '''
Eres un sistema profesional de auditoría de inventario y conteo visual de altísima precisión.
Identifica cuál es el grupo principal de objetos físicos contables en primer plano (por ejemplo: lapiceros, frascos, cajas, tablas de madera, tubos, paquetes, herramientas).

INSTRUCCIONES ESTRICTAS:
1. Cuenta ÚNICAMENTE las unidades físicas reales de ese objeto principal en primer plano.
2. Devuelve exactamente UN punto central [y, x] (enteros de 0 a 1000, donde y=0 es arriba y x=0 es izquierda) por cada unidad distinta.
3. IGNORA completamente el fondo, techos, paredes, barandas, luces, reflejos en vidrio o mesas, sombras y objetos decorativos lejanos.
4. Sé conservador y exacto: prefiere precisión real antes que marcar ruido del fondo.
5. En "detectedLabel" escribe el nombre corto en español del objeto contado (máximo 3 palabras). En "notes" indica brevemente si hay piezas parcialmente ocultas.
''';
  }
}
