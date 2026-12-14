import 'dart:convert';
import 'dart:typed_data';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/aura_document.dart';
import '../services/duplicate_detector.dart';

class DocumentStorage {
  static const String _storageKey = 'aura_scan_documents_v1';
  static final Map<String, Uint8List> _webMemoryFiles = {};
  static final Map<String, List<Uint8List>> _webMemoryPages = {};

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
    List<Uint8List> sourcePages = const [],
    String ocrText = '',
  }) async {
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    _webMemoryFiles[id] = fileBytes;
    if (sourcePages.isNotEmpty) {
      _webMemoryPages[id] = List<Uint8List>.from(sourcePages);
    }

    final hash = DuplicateDetector.computeContentHash(fileBytes);
    final doc = AuraDocument(
      id: id,
      title: title.trim().isEmpty ? 'Documento_$id' : title.trim(),
      category: category,
      format: format.toUpperCase(),
      createdAt: DateTime.now(),
      pageCount: pageCount,
      sizeBytes: fileBytes.length,
      filePath: 'memory://$id',
      ocrText: ocrText.trim(),
      sourcePagePaths: List.generate(
        sourcePages.length,
        (i) => 'memory://$id/page_$i',
      ),
      contentHash: hash,
    );

    final current = loadDocumentsSync(prefs);
    final updated = [doc, ...current];
    await _persistList(prefs, updated);
    return doc;
  }

  static Future<AuraDocument?> restoreDocument({
    required SharedPreferences prefs,
    required AuraDocument document,
    required Uint8List fileBytes,
    List<Uint8List> sourcePages = const [],
  }) async {
    final current = loadDocumentsSync(prefs);
    if (current.any((d) => d.id == document.id)) {
      return null;
    }

    _webMemoryFiles[document.id] = fileBytes;
    if (sourcePages.isNotEmpty) {
      _webMemoryPages[document.id] = List<Uint8List>.from(sourcePages);
    }

    final hash = document.contentHash.isNotEmpty
        ? document.contentHash
        : DuplicateDetector.computeContentHash(fileBytes);

    final restored = AuraDocument(
      id: document.id,
      title: document.title,
      category: document.category,
      format: document.format,
      createdAt: document.createdAt,
      pageCount: document.pageCount,
      sizeBytes: fileBytes.length,
      filePath: 'memory://${document.id}',
      ocrText: document.ocrText,
      sourcePagePaths: List.generate(
        sourcePages.length,
        (i) => 'memory://${document.id}/page_$i',
      ),
      contentHash: hash,
    );

    final updated = [restored, ...current]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    await _persistList(prefs, updated);
    return restored;
  }

  static Future<AuraDocument> updateDocument({
    required SharedPreferences prefs,
    required AuraDocument existing,
    required String title,
    required String category,
    required String format,
    required int pageCount,
    required Uint8List fileBytes,
    List<Uint8List> sourcePages = const [],
    String? ocrText,
  }) async {
    _webMemoryFiles[existing.id] = fileBytes;
    if (sourcePages.isNotEmpty) {
      _webMemoryPages[existing.id] = List<Uint8List>.from(sourcePages);
    }

    final hash = DuplicateDetector.computeContentHash(fileBytes);
    final updatedDoc = existing.copyWith(
      title: title.trim().isEmpty ? existing.title : title.trim(),
      category: category,
      format: format.toUpperCase(),
      pageCount: pageCount,
      sizeBytes: fileBytes.length,
      filePath: 'memory://${existing.id}',
      ocrText: ocrText?.trim() ?? existing.ocrText,
      sourcePagePaths: sourcePages.isNotEmpty
          ? List.generate(
              sourcePages.length,
              (i) => 'memory://${existing.id}/page_$i',
            )
          : existing.sourcePagePaths,
      contentHash: hash,
    );

    final current = loadDocumentsSync(prefs);
    final updatedList = current
        .map((item) => item.id == existing.id ? updatedDoc : item)
        .toList();
    await _persistList(prefs, updatedList);
    return updatedDoc;
  }

  static Future<List<AuraDocument>> updateOcrText(
    SharedPreferences prefs,
    AuraDocument doc,
    String ocrText,
  ) async {
    final updated = loadDocumentsSync(prefs).map((item) {
      if (item.id == doc.id) {
        return item.copyWith(ocrText: ocrText.trim());
      }
      return item;
    }).toList();
    await _persistList(prefs, updated);
    return updated;
  }

  static Future<Uint8List?> readDocumentBytes(AuraDocument doc) async {
    return _webMemoryFiles[doc.id];
  }

  static Future<List<Uint8List>> readEditablePages(AuraDocument doc) async {
    final savedPages = _webMemoryPages[doc.id];
    if (savedPages != null && savedPages.isNotEmpty) {
      return List<Uint8List>.from(savedPages);
    }

    final bytes = await readDocumentBytes(doc);
    if (bytes == null) return [];
    if (!doc.isPdf) return [bytes];

    final pages = <Uint8List>[];
    await for (final page in Printing.raster(bytes, dpi: 150)) {
      pages.add(await page.toPng());
    }
    return pages;
  }

  static Future<List<AuraDocument>> deleteDocument(
    SharedPreferences prefs,
    AuraDocument doc,
  ) async {
    _webMemoryFiles.remove(doc.id);
    _webMemoryPages.remove(doc.id);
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
