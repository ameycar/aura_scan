import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

class SignatureAssets {
  const SignatureAssets({
    this.signatureBase64 = '',
    this.stampBase64 = '',
  });

  final String signatureBase64;
  final String stampBase64;

  bool get hasSignature => signatureBase64.isNotEmpty;
  bool get hasStamp => stampBase64.isNotEmpty;

  Uint8List? get signatureBytes {
    if (signatureBase64.isEmpty) return null;
    try {
      return base64Decode(signatureBase64);
    } catch (_) {
      return null;
    }
  }

  Uint8List? get stampBytes {
    if (stampBase64.isEmpty) return null;
    try {
      return base64Decode(stampBase64);
    } catch (_) {
      return null;
    }
  }

  SignatureAssets copyWith({
    String? signatureBase64,
    String? stampBase64,
  }) {
    return SignatureAssets(
      signatureBase64: signatureBase64 ?? this.signatureBase64,
      stampBase64: stampBase64 ?? this.stampBase64,
    );
  }
}

Uint8List _cleanPaperToTransparentPngIsolate(Uint8List rawBytes) {
  final decoded = img.decodeImage(rawBytes);
  if (decoded == null) return rawBytes;
  var work = img.bakeOrientation(decoded);
  const maxSide = 680;
  if (work.width > maxSide || work.height > maxSide) {
    if (work.width >= work.height) {
      work = img.copyResize(work, width: maxSide);
    } else {
      work = img.copyResize(work, height: maxSide);
    }
  }

  final rgba = img.Image(
    width: work.width,
    height: work.height,
    numChannels: 4,
  );

  var lumSum = 0;
  var borderCount = 0;
  for (var x = 0; x < work.width; x++) {
    final pTop = work.getPixel(x, 0);
    final pBot = work.getPixel(x, work.height - 1);
    lumSum +=
        ((pTop.r + pTop.g + pTop.b) ~/ 3) + ((pBot.r + pBot.g + pBot.b) ~/ 3);
    borderCount += 2;
  }
  final avgBg = borderCount > 0 ? (lumSum / borderCount) : 230.0;
  final highCut = (avgBg - 22).clamp(150.0, 232.0).toDouble();
  final lowCut = (highCut - 50).clamp(85.0, highCut - 12).toDouble();

  var minX = work.width;
  var minY = work.height;
  var maxX = 0;
  var maxY = 0;

  for (var y = 0; y < work.height; y++) {
    for (var x = 0; x < work.width; x++) {
      final p = work.getPixel(x, y);
      final r = p.r.toInt();
      final g = p.g.toInt();
      final b = p.b.toInt();
      final lum = 0.299 * r + 0.587 * g + 0.114 * b;
      final sat = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));

      int alpha;
      if (lum >= highCut && sat < 28) {
        alpha = 0;
      } else if (lum <= lowCut || sat >= 42) {
        alpha = 255;
      } else {
        alpha = (((highCut - lum) / (highCut - lowCut)) * 255)
            .round()
            .clamp(0, 255)
            .toInt();
      }
      rgba.setPixelRgba(x, y, r, g, b, alpha);
      if (alpha > 25) {
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
      }
    }
  }

  img.Image finalImg = rgba;
  if (maxX > minX + 6 && maxY > minY + 6) {
    final pad = 10;
    final cx0 = math.max(0, minX - pad);
    final cy0 = math.max(0, minY - pad);
    final cx1 = math.min(rgba.width, maxX + pad + 1);
    final cy1 = math.min(rgba.height, maxY + pad + 1);
    finalImg = img.copyCrop(
      rgba,
      x: cx0,
      y: cy0,
      width: cx1 - cx0,
      height: cy1 - cy0,
    );
  }

  return Uint8List.fromList(img.encodePng(finalImg));
}

Future<Uint8List> cleanInkPhotoToTransparentPng(Uint8List rawBytes) {
  return compute(_cleanPaperToTransparentPngIsolate, rawBytes);
}

class SignatureNotifier extends StateNotifier<SignatureAssets> {
  SignatureNotifier() : super(const SignatureAssets()) {
    _load();
  }

  static const String signatureStorageKey = 'aura_saved_signature_v1';
  static const String stampStorageKey = 'aura_saved_stamp_v1';

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = SignatureAssets(
      signatureBase64: prefs.getString(signatureStorageKey) ?? '',
      stampBase64: prefs.getString(stampStorageKey) ?? '',
    );
  }

  Future<void> saveSignatureBytes(Uint8List pngBytes) async {
    final b64 = base64Encode(pngBytes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(signatureStorageKey, b64);
    state = state.copyWith(signatureBase64: b64);
  }

  Future<void> saveStampBytes(Uint8List pngBytes) async {
    final b64 = base64Encode(pngBytes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(stampStorageKey, b64);
    state = state.copyWith(stampBase64: b64);
  }

  Future<void> clearSignature() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(signatureStorageKey);
    state = state.copyWith(signatureBase64: '');
  }

  Future<void> clearStamp() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(stampStorageKey);
    state = state.copyWith(stampBase64: '');
  }

  Future<void> restoreAssets({
    String? signatureBase64,
    String? stampBase64,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    var nextSig = state.signatureBase64;
    var nextStamp = state.stampBase64;
    if (signatureBase64 != null && signatureBase64.isNotEmpty) {
      nextSig = signatureBase64;
      await prefs.setString(signatureStorageKey, nextSig);
    }
    if (stampBase64 != null && stampBase64.isNotEmpty) {
      nextStamp = stampBase64;
      await prefs.setString(stampStorageKey, nextStamp);
    }
    state = SignatureAssets(signatureBase64: nextSig, stampBase64: nextStamp);
  }
}

final signatureProvider =
    StateNotifierProvider<SignatureNotifier, SignatureAssets>(
  (ref) => SignatureNotifier(),
);
