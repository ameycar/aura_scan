bool get isOfflineTranslationSupported => false;

Future<bool> isOfflineModelDownloaded(String langCode) async => false;

Future<bool> downloadOfflineModel(String langCode) async => false;

Future<bool> deleteOfflineModel(String langCode) async => false;

Future<String> translateOfflinePlatform({
  required String text,
  required String sourceCode,
  required String targetCode,
}) async {
  throw UnsupportedError('Traducción offline disponible solo en Android/iOS.');
}
