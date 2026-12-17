import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'object_counter_engine.dart';

class VisionBox {
  const VisionBox({
    required this.ymin,
    required this.xmin,
    required this.ymax,
    required this.xmax,
  });

  final double ymin;
  final double xmin;
  final double ymax;
  final double xmax;

  double get width => math.max(0.0, xmax - xmin);
  double get height => math.max(0.0, ymax - ymin);
  double get area => width * height;
  double get centerX => ((xmin + xmax) * 0.5).clamp(0.01, 0.99);
  double get centerY => ((ymin + ymax) * 0.5).clamp(0.01, 0.99);

  bool containsPoint(double x, double y) {
    return x >= xmin && x <= xmax && y >= ymin && y <= ymax;
  }

  double iou(VisionBox other) {
    final interX1 = math.max(xmin, other.xmin);
    final interY1 = math.max(ymin, other.ymin);
    final interX2 = math.min(xmax, other.xmax);
    final interY2 = math.min(ymax, other.ymax);
    final interW = math.max(0.0, interX2 - interX1);
    final interH = math.max(0.0, interY2 - interY1);
    final interArea = interW * interH;
    if (interArea <= 0) return 0.0;
    final unionArea = area + other.area - interArea;
    if (unionArea <= 0) return 0.0;
    return interArea / unionArea;
  }
}

class VisionCountResult {
  const VisionCountResult({
    required this.pins,
    required this.detectedLabel,
    required this.confidence,
    required this.notes,
    required this.modelUsed,
    this.boxes = const [],
  });

  final List<CountPin> pins;
  final String detectedLabel;
  final String confidence;
  final String notes;
  final String modelUsed;
  final List<VisionBox> boxes;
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
            return 'Error Visión IA ($statusCode): $msg';
          }
        } else if (err is String && err.trim().isNotEmpty) {
          return 'Error Visión IA ($statusCode): ${err.trim()}';
        }
      }
    } catch (_) {}
    return 'Error del servidor de Visión IA ($statusCode).';
  }

  static Future<VisionCountResult> countObjects({
    required Uint8List bytes,
    String apiKey = '',
    String model = 'gemini-3.8-flash',
    String targetDescription = '',
    double? sampleX,
    double? sampleY,
    String cloudUrl = '',
    String cloudToken = '',
  }) async {
    final cleanCloudUrl = cloudUrl.trim();
    final cleanKey = apiKey.trim();

    if (cleanCloudUrl.isEmpty && cleanKey.isEmpty) {
      throw Exception(
        'Configura tu servidor AURA Cloud (Netlify) o tu Gemini API Key para usar Visión IA.',
      );
    }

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

    final imageB64 = base64Encode(preparedBytes);

    // 1. Vía Principal Permanente: Servidor Multi-Motor AURA Cloud (Netlify)
    if (cleanCloudUrl.isNotEmpty) {
      try {
        return await _countViaAuraCloud(
          cloudUrl: cleanCloudUrl,
          cloudToken: cloudToken.trim(),
          imageB64: imageB64,
          preferredModel: model.trim(),
          targetDescription: targetDescription.trim(),
          sampleX: sampleX,
          sampleY: sampleY,
        );
      } catch (cloudErr) {
        if (cleanKey.isEmpty) rethrow;
        // Si además existe clave directa configurada, cae a respaldo directo
      }
    }

    // 2. Vía Directa (Pruebas / Respaldo local) usando header x-goog-api-key
    return _countViaDirectGemini(
      imageB64: imageB64,
      apiKey: cleanKey,
      model: model,
      targetDescription: targetDescription.trim(),
      sampleX: sampleX,
      sampleY: sampleY,
    );
  }

  static Future<VisionCountResult> _countViaAuraCloud({
    required String cloudUrl,
    required String cloudToken,
    required String imageB64,
    required String preferredModel,
    required String targetDescription,
    double? sampleX,
    double? sampleY,
  }) async {
    final uri = Uri.parse(cloudUrl);
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (cloudToken.isNotEmpty) 'X-Aura-App-Token': cloudToken,
    };

    final payload = <String, dynamic>{
      'imageBase64': imageB64,
      'targetDescription': targetDescription,
      if (preferredModel.isNotEmpty) 'preferredModel': preferredModel,
      if (sampleX != null) 'sampleX': sampleX,
      if (sampleY != null) 'sampleY': sampleY,
    };

    final resp = await http
        .post(uri, headers: headers, body: jsonEncode(payload))
        .timeout(const Duration(seconds: 26));

    if (resp.statusCode != 200) {
      throw Exception(_extractGoogleErrorMessage(resp.body, resp.statusCode));
    }

    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    if (decoded['ok'] != true) {
      final err = (decoded['error'] as String?)?.trim() ??
          'El servidor AURA Cloud no pudo completar el conteo.';
      throw Exception(err);
    }

    final engineUsed =
        ((decoded['engineUsed'] as String?) ?? 'AURA Cloud').trim();
    return _postProcessParsedResponse(
      parsed: decoded,
      modelUsed: engineUsed,
      targetDescription: targetDescription,
      sampleX: sampleX,
      sampleY: sampleY,
    );
  }

  static Future<VisionCountResult> _countViaDirectGemini({
    required String imageB64,
    required String apiKey,
    required String model,
    required String targetDescription,
    double? sampleX,
    double? sampleY,
  }) async {
    final preferredModel =
        model.trim().isEmpty ? 'gemini-3.8-flash' : model.trim();

    final prompt = _buildPrompt(
      targetDescription: targetDescription,
      sampleX: sampleX,
      sampleY: sampleY,
    );

    final candidateModels = <String>{
      preferredModel,
      'gemini-3.8-flash',
      'gemini-2.5-flash',
      'gemini-2.5-pro',
    }.toList();

    http.Response? response;
    var activeModel = preferredModel;

    for (final candidate in candidateModels) {
      activeModel = candidate;
      final generationConfig = <String, dynamic>{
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
            'detections': {
              'type': 'ARRAY',
              'items': {
                'type': 'OBJECT',
                'properties': {
                  'box_2d': {
                    'type': 'ARRAY',
                    'items': {'type': 'INTEGER'},
                  },
                },
                'required': ['box_2d'],
              },
            },
          },
          'required': ['detectedLabel', 'confidence', 'detections'],
        },
      };

      if (candidate.startsWith('gemini-2.5-flash')) {
        generationConfig['thinkingConfig'] = {'thinkingBudget': 0};
      }

      final payload = {
        'contents': [
          {
            'parts': [
              {'text': prompt},
              {
                'inline_data': {
                  'mime_type': 'image/jpeg',
                  'data': imageB64,
                },
              },
            ],
          },
        ],
        'generationConfig': generationConfig,
      };

      final uri = Uri.parse(
        '[https://generativelanguage.googleapis.com/v1beta/models/$candidate:generateContent](https://generativelanguage.googleapis.com/v1beta/models/$candidate:generateContent)',
      );

      http.Response? candidateResp;
      for (var attempt = 0; attempt < 2; attempt++) {
        try {
          final resp = await http
              .post(
                uri,
                headers: {
                  'Content-Type': 'application/json',
                  'x-goog-api-key': apiKey,
                },
                body: jsonEncode(payload),
              )
              .timeout(const Duration(seconds: 22));

          candidateResp = resp;
          if (resp.statusCode == 503 || resp.statusCode == 429) {
            if (attempt == 0) {
              await Future<void>.delayed(const Duration(milliseconds: 1200));
              continue;
            }
          }
          break;
        } on TimeoutException {
          if (attempt == 0) continue;
          if (candidate == candidateModels.last) {
            throw Exception(
              'Tiempo de espera agotado al conectar con Gemini Vision. Verifica tu internet e intenta nuevamente.',
            );
          }
        }
      }

      if (candidateResp != null) {
        response = candidateResp;
        if (candidateResp.statusCode != 404 &&
            candidateResp.statusCode != 503) {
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
    return _postProcessParsedResponse(
      parsed: parsed,
      modelUsed: activeModel,
      targetDescription: targetDescription,
      sampleX: sampleX,
      sampleY: sampleY,
    );
  }

  static VisionCountResult _postProcessParsedResponse({
    required Map<String, dynamic> parsed,
    required String modelUsed,
    required String targetDescription,
    double? sampleX,
    double? sampleY,
  }) {
    final isSampleMode = sampleX != null && sampleY != null;
    final detectedLabel = ((parsed['detectedLabel'] as String?) ?? '').trim();
    final confidence = ((parsed['confidence'] as String?) ?? 'media').trim();
    final notes = ((parsed['notes'] as String?) ?? '').trim();

    final rawDetections = (parsed['detections'] as List<dynamic>?) ?? const [];
    final rawPoints = (parsed['points'] as List<dynamic>?) ?? const [];

    final parsedBoxes = <VisionBox>[];

    for (final item in rawDetections) {
      if (item is! Map<String, dynamic>) continue;
      final box = item['box_2d'];
      if (box is! List || box.length != 4) continue;
      final y1 = (box[0] as num?)?.toDouble();
      final x1 = (box[1] as num?)?.toDouble();
      final y2 = (box[2] as num?)?.toDouble();
      final x2 = (box[3] as num?)?.toDouble();
      if (y1 == null || x1 == null || y2 == null || x2 == null) continue;

      final isNormalized = y1 <= 1.0 && x1 <= 1.0 && y2 <= 1.0 && x2 <= 1.0;
      final scale = isNormalized ? 1.0 : 1000.0;

      final ymin = (math.min(y1, y2) / scale).clamp(0.0, 1.0);
      final xmin = (math.min(x1, x2) / scale).clamp(0.0, 1.0);
      final ymax = (math.max(y1, y2) / scale).clamp(0.0, 1.0);
      final xmax = (math.max(x1, x2) / scale).clamp(0.0, 1.0);

      // Descarta cajas degeneradas o que cubren casi toda la foto (fondo completo)
      final vb = VisionBox(ymin: ymin, xmin: xmin, ymax: ymax, xmax: xmax);
      if (vb.width < 0.008 || vb.height < 0.008) continue;
      if (vb.area > 0.78) continue;
      parsedBoxes.add(vb);
    }

    // Compatibilidad hacia atrás si un motor devuelve solo points
    if (parsedBoxes.isEmpty && rawPoints.isNotEmpty) {
      for (final item in rawPoints) {
        if (item is! Map<String, dynamic>) continue;
        final yRaw = (item['y'] as num?)?.toDouble();
        final xRaw = (item['x'] as num?)?.toDouble();
        if (yRaw == null || xRaw == null) continue;
        final nx = (xRaw > 1.0 ? xRaw / 1000.0 : xRaw).clamp(0.01, 0.99);
        final ny = (yRaw > 1.0 ? yRaw / 1000.0 : yRaw).clamp(0.01, 0.99);
        parsedBoxes.add(
          VisionBox(
            ymin: (ny - 0.025).clamp(0.0, 1.0),
            xmin: (nx - 0.025).clamp(0.0, 1.0),
            ymax: (ny + 0.025).clamp(0.0, 1.0),
            xmax: (nx + 0.025).clamp(0.0, 1.0),
          ),
        );
      }
    }

    // 1. Motor Geométrico: NMS (Non-Maximum Suppression) para evitar doble conteo
    final nmsBoxes = <VisionBox>[];
    const iouThreshold = 0.42;
    const minCenterDistSq = 0.016 * 0.016;

    // Prioriza cajas bien formadas (ni diminutas ni gigantes)
    parsedBoxes.sort((a, b) => b.area.compareTo(a.area));

    for (final candidate in parsedBoxes) {
      var overlaps = false;
      for (final kept in nmsBoxes) {
        if (candidate.iou(kept) > iouThreshold) {
          overlaps = true;
          break;
        }
        final dx = candidate.centerX - kept.centerX;
        final dy = candidate.centerY - kept.centerY;
        if (dx * dx + dy * dy < minCenterDistSq) {
          overlaps = true;
          break;
        }
      }
      if (!overlaps) {
        nmsBoxes.add(candidate);
      }
    }

    // 2. Filtro de Proporción en modo "Por muestra":
    //    Descarta objetos desproporcionados respecto al objeto tocado por el usuario.
    var filteredBoxes = nmsBoxes;
    if (isSampleMode && nmsBoxes.length > 1) {
      VisionBox? refBox;
      var bestDist = double.infinity;
      for (final b in nmsBoxes) {
        if (b.containsPoint(sampleX, sampleY)) {
          refBox = b;
          break;
        }
        final dx = b.centerX - sampleX;
        final dy = b.centerY - sampleY;
        final d = dx * dx + dy * dy;
        if (d < bestDist) {
          bestDist = d;
          refBox = b;
        }
      }
      if (refBox != null && refBox.area > 0.0004) {
        final minArea = refBox.area * 0.22;
        final maxArea = refBox.area * 4.5;
        final kept = nmsBoxes
            .where((b) => b == refBox || (b.area >= minArea && b.area <= maxArea))
            .toList();
        if (kept.isNotEmpty) {
          filteredBoxes = kept;
        }
      }
    }

    // 3. Orden natural de lectura (arriba → abajo, izquierda → derecha)
    filteredBoxes.sort((a, b) {
      final rowA = (a.centerY / 0.08).floor();
      final rowB = (b.centerY / 0.08).floor();
      if (rowA != rowB) return rowA.compareTo(rowB);
      return a.centerX.compareTo(b.centerX);
    });

    final pins = filteredBoxes
        .map((b) => CountPin(x: b.centerX, y: b.centerY, isAuto: true))
        .toList();

    return VisionCountResult(
      pins: pins,
      boxes: filteredBoxes,
      detectedLabel: detectedLabel.isNotEmpty
          ? detectedLabel
          : (targetDescription.isNotEmpty
              ? targetDescription
              : (isSampleMode ? 'Objetos similares' : 'Objetos detectados')),
      confidence: confidence,
      notes: notes,
      modelUsed: modelUsed,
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
Eres un sistema industrial de auditoría de inventario y detección visual de altísima precisión.
En la imagen hay una mira circular magenta dibujada sobre UN objeto de referencia en [y=$sy, x=$sx] (escala 0..1000).

INSTRUCCIONES ESTRICTAS:
1. Identifica exactamente qué objeto físico está bajo la mira magenta.
2. Detecta TODAS las unidades físicas reales de ese MISMO tipo de objeto visibles en la imagen (incluyendo el marcado con la mira).
3. Devuelve una caja delimitadora ajustada "box_2d": [ymin, xmin, ymax, xmax] (enteros 0..1000) por cada unidad distinta.
4. IGNORA por completo reflejos en vidrio, sombras, teclas de calculadora, mesas, paredes, manos u otros objetos diferentes.
5. Nunca dupliques una misma pieza. Si no hay otros iguales, devuelve solo la caja de la unidad marcada.
6. En "detectedLabel" escribe un nombre corto en español (máximo 3 palabras). En "notes" indica brevemente si alguna pieza está parcialmente tapada.
''';
    }

    if (targetDescription.isNotEmpty) {
      return '''
Eres un sistema industrial de auditoría de inventario y detección visual de altísima precisión.
El usuario quiere contar exclusivamente: "$targetDescription".

INSTRUCCIONES ESTRICTAS:
1. Detecta TODAS las unidades físicas reales de "$targetDescription" visibles en la imagen.
2. Devuelve una caja delimitadora ajustada "box_2d": [ymin, xmin, ymax, xmax] (enteros 0..1000) sobre cada unidad individual.
3. Si las piezas están apiladas o juntas (maderas, tubos, cajas, caramelos o frascos), coloca una caja separada para cada unidad visible.
4. IGNORA completamente reflejos en vidrio, sombras, teclas, paredes, mesas, personas u otros objetos distintos.
5. Si no ves ninguno, devuelve detections: []. Nunca inventes conteos falsos.
6. En "detectedLabel" confirma el nombre corto en español. En "notes" indica en máximo una frase si hubo piezas tapadas.
''';
    }

    return '''
Eres un sistema industrial de auditoría de inventario y detección visual de altísima precisión.
Identifica el grupo principal de objetos físicos contables en primer plano (ej: caramelos, cubos, lapiceros, frascos, cajas, tablas de madera, tubos).

INSTRUCCIONES ESTRICTAS:
1. Cuenta ÚNICAMENTE las unidades físicas reales de ese objeto principal en primer plano.
2. Devuelve una caja delimitadora ajustada "box_2d": [ymin, xmin, ymax, xmax] (enteros 0..1000) por cada unidad distinta.
3. IGNORA completamente el fondo, calculadoras, teclas, paredes, reflejos en vidrio o mesas, sombras y objetos decorativos lejanos.
4. Sé conservador y exacto: nunca dupliques un mismo objeto ni marques ruido del fondo.
5. En "detectedLabel" escribe el nombre corto en español del objeto contado (máximo 3 palabras). En "notes" indica brevemente si hay piezas parcialmente ocultas.
''';
  }
}
