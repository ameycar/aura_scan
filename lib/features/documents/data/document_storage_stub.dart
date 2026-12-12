import 'dart:convert';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/aura_document.dart';

class DocumentStorage {
  static const String _storageKey = 'aura_scan_documents_v1';
  static final Map<String, Uint8List> _webMemoryFiles = {};

  static List<AuraDocument> loadDocumentsSync(SharedPreferences prefs) {
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((item) => AuraDocument.fromJson(item as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _persistList(
    SharedPreferences prefs,
    List<AuraDocument> docs,
  ) async {
    final encoded = jsonEncode(docs.map((e) => e.toJson()).toList());
    await prefs.setString(_storageKey, encoded);
  }

  static Future<AuraDocument> saveDocument({
    required SharedPreferences prefs,
    required String title,
    required String category,
    required String format,
    required int pageCount,
    required Uint8List fileBytes,
  }) async {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    _webMemoryFiles[id] = fileBytes;

    final doc = AuraDocument(
      id: id,
      title: title.trim().isEmpty ? 'Documento_$id' : title.trim(),
      category: category,
      format: format.toUpperCase(),
      createdAt: DateTime.now(),
      pageCount: pageCount,
      sizeBytes: fileBytes.length,
      filePath: 'memory://$id',
    );

    final current = loadDocumentsSync(prefs);
    final updated = [doc, ...current];
    await _persistList(prefs, updated);
    return doc;
  }

  static Future<Uint8List?> readDocumentBytes(AuraDocument doc) async {
    return _webMemoryFiles[doc.id];
  }

  static Future<List<AuraDocument>> deleteDocument(
    SharedPreferences prefs,
    AuraDocument doc,
  ) async {
    _webMemoryFiles.remove(doc.id);
    final updated =
        loadDocumentsSync(prefs).where((item) => item.id != doc.id).toList();
    await _persistList(prefs, updated);
    return updated;
  }

  static Future<List<AuraDocument>> renameDocument(
    SharedPreferences prefs,
    AuraDocument doc,
    String newTitle,
  ) async {
    final clean = newTitle.trim();
    if (clean.isEmpty) return loadDocumentsSync(prefs);
    final updated = loadDocumentsSync(prefs).map((item) {
      if (item.id == doc.id) {
        return item.copyWith(title: clean);
      }
      return item;
    }).toList();
    await _persistList(prefs, updated);
    return updated;
  }
}
