import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/aura_document.dart';

class DocumentStorage {
  static const String _storageKey = 'aura_scan_documents_v1';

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
    final appDir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${appDir.path}/aura_vault/$id');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }

    final ext = format.toUpperCase() == 'PDF' ? 'pdf' : 'jpg';
    final file = File('${vaultDir.path}/document.$ext');
    await file.writeAsBytes(fileBytes, flush: true);

    final doc = AuraDocument(
      id: id,
      title: title.trim().isEmpty ? 'Documento_$id' : title.trim(),
      category: category,
      format: format.toUpperCase(),
      createdAt: DateTime.now(),
      pageCount: pageCount,
      sizeBytes: fileBytes.length,
      filePath: file.path,
    );

    final current = loadDocumentsSync(prefs);
    final updated = [doc, ...current];
    await _persistList(prefs, updated);
    return doc;
  }

  static Future<Uint8List?> readDocumentBytes(AuraDocument doc) async {
    if (doc.filePath.isEmpty) return null;
    final file = File(doc.filePath);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  static Future<List<AuraDocument>> deleteDocument(
    SharedPreferences prefs,
    AuraDocument doc,
  ) async {
    try {
      if (doc.filePath.isNotEmpty) {
        final file = File(doc.filePath);
        final parent = file.parent;
        if (await parent.exists()) {
          await parent.delete(recursive: true);
        }
      }
    } catch (_) {
      // Continuar con limpieza de índice local aunque el archivo ya no exista
    }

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
