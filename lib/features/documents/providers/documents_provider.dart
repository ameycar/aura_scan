import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';
import '../data/document_storage.dart';
import '../models/aura_document.dart';

class RestoredDocumentEntry {
  const RestoredDocumentEntry({
    required this.document,
    required this.fileBytes,
    this.sourcePages = const [],
  });

  final AuraDocument document;
  final Uint8List fileBytes;
  final List<Uint8List> sourcePages;
}

class DocumentsController extends Notifier<List<AuraDocument>> {
  @override
  List<AuraDocument> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return DocumentStorage.loadDocumentsSync(prefs);
  }

  Future<AuraDocument> saveNewDocument({
    required String title,
    required String category,
    required String format,
    required int pageCount,
    required Uint8List fileBytes,
    List<Uint8List> sourcePages = const [],
    String ocrText = '',
  }) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final created = await DocumentStorage.saveDocument(
      prefs: prefs,
      title: title,
      category: category,
      format: format,
      pageCount: pageCount,
      fileBytes: fileBytes,
      sourcePages: sourcePages,
      ocrText: ocrText,
    );
    state = [created, ...state];
    return created;
  }

  Future<int> restoreDocuments(List<RestoredDocumentEntry> entries) async {
    final prefs = ref.read(sharedPreferencesProvider);
    var added = 0;
    for (final entry in entries) {
      final restored = await DocumentStorage.restoreDocument(
        prefs: prefs,
        document: entry.document,
        fileBytes: entry.fileBytes,
        sourcePages: entry.sourcePages,
      );
      if (restored != null) {
        added++;
      }
    }
    state = DocumentStorage.loadDocumentsSync(prefs);
    return added;
  }

  Future<AuraDocument> updateExistingDocument({
    required AuraDocument existing,
    required String title,
    required String category,
    required String format,
    required int pageCount,
    required Uint8List fileBytes,
    List<Uint8List> sourcePages = const [],
    String? ocrText,
  }) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final updated = await DocumentStorage.updateDocument(
      prefs: prefs,
      existing: existing,
      title: title,
      category: category,
      format: format,
      pageCount: pageCount,
      fileBytes: fileBytes,
      sourcePages: sourcePages,
      ocrText: ocrText,
    );
    state = [
      for (final item in state)
        if (item.id == updated.id) updated else item,
    ];
    return updated;
  }

  Future<void> updateOcrText(AuraDocument doc, String ocrText) async {
    final prefs = ref.read(sharedPreferencesProvider);
    state = await DocumentStorage.updateOcrText(prefs, doc, ocrText);
  }

  Future<void> deleteDocument(AuraDocument doc) async {
    final prefs = ref.read(sharedPreferencesProvider);
    state = await DocumentStorage.deleteDocument(prefs, doc);
  }

  Future<void> renameDocument(AuraDocument doc, String newTitle) async {
    final prefs = ref.read(sharedPreferencesProvider);
    state = await DocumentStorage.renameDocument(prefs, doc, newTitle);
  }
}

final documentsProvider =
    NotifierProvider<DocumentsController, List<AuraDocument>>(
  DocumentsController.new,
);

class SearchQueryController extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String value) => state = value;

  void clear() => state = '';
}

final documentsSearchQueryProvider =
    NotifierProvider<SearchQueryController, String>(
  SearchQueryController.new,
);

String formatTotalStorage(List<AuraDocument> docs) {
  final totalBytes = docs.fold<int>(0, (sum, d) => sum + d.sizeBytes);
  if (totalBytes == 0) return '0 KB';
  if (totalBytes < 1024 * 1024) {
    return '${(totalBytes / 1024).toStringAsFixed(0)} KB';
  }
  return '${(totalBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}
