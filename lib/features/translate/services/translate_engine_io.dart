import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

bool get isOfflineTranslationSupported =>
    !kIsWeb && (Platform.isAndroid || Platform.isIOS);

TranslateLanguage? _toMlKitLanguage(String code) {
  return switch (code) {
    'es' => TranslateLanguage.spanish,
    'en' => TranslateLanguage.english,
    'pt' => TranslateLanguage.portuguese,
    'fr' => TranslateLanguage.french,
    'it' => TranslateLanguage.italian,
    'de' => TranslateLanguage.german,
    'zh' => TranslateLanguage.chinese,
    'ja' => TranslateLanguage.japanese,
    'ko' => TranslateLanguage.korean,
    'ru' => TranslateLanguage.russian,
    'ar' => TranslateLanguage.arabic,
    'nl' => TranslateLanguage.dutch,
    _ => null,
  };
}

Future<bool> isOfflineModelDownloaded(String langCode) async {
  if (!isOfflineTranslationSupported) return false;
  final lang = _toMlKitLanguage(langCode);
  if (lang == null) return false;
  final manager = OnDeviceTranslatorModelManager();
  return manager.isModelDownloaded(lang.bcpCode);
}

Future<bool> downloadOfflineModel(String langCode) async {
  if (!isOfflineTranslationSupported) return false;
  final lang = _toMlKitLanguage(langCode);
  if (lang == null) return false;
  final manager = OnDeviceTranslatorModelManager();
  return manager.downloadModel(lang.bcpCode, isWifiRequired: false);
}

Future<bool> deleteOfflineModel(String langCode) async {
  if (!isOfflineTranslationSupported) return false;
  final lang = _toMlKitLanguage(langCode);
  if (lang == null) return false;
  final manager = OnDeviceTranslatorModelManager();
  return manager.deleteModel(lang.bcpCode);
}

Future<String> translateOfflinePlatform({
  required String text,
  required String sourceCode,
  required String targetCode,
}) async {
  final src = _toMlKitLanguage(sourceCode);
  final dst = _toMlKitLanguage(targetCode);
  if (src == null || dst == null) {
    throw Exception('Idioma no soportado por el motor offline.');
  }

  final manager = OnDeviceTranslatorModelManager();
  if (!await manager.isModelDownloaded(src.bcpCode)) {
    await manager.downloadModel(src.bcpCode, isWifiRequired: false);
  }
  if (!await manager.isModelDownloaded(dst.bcpCode)) {
    await manager.downloadModel(dst.bcpCode, isWifiRequired: false);
  }

  final translator = OnDeviceTranslator(
    sourceLanguage: src,
    targetLanguage: dst,
  );
  try {
    final lines = text.split('\n');
    final buffer = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty) {
        buffer.writeln();
      } else {
        final translated = await translator.translateText(line);
        buffer.write(translated);
        if (i < lines.length - 1) buffer.writeln();
      }
    }
    return buffer.toString().trim();
  } finally {
    await translator.close();
  }
}
