import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/aura_document.dart';
import '../services/duplicate_detector.dart';

class DocumentStorage {
  static const String _storageKey = 'aura_scan_documents_v1';

  static String _extForFormat(String format) {
    return switch (format.toUpperCase()) {
      'PDF' => 'pdf',
      'PNG' => 'png',
      'DOCX' => 'docx',
      'XLSX' => 'xlsx',
      'PPTX' => 'pptx',
      _ => 'jpg',
    };
  }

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

  static Future<List<String>> _writeSourcePages(
    Directory vaultDir,
    List<Uint8List> sourcePages,
  ) async {
    final pagesDir = Directory('${vaultDir.path}/pages');
    if (await pagesDir.exists()) {
      await pagesDir.delete(recursive: true);
    }
    if (sourcePages.isEmpty) return const [];

    await pagesDir.create(recursive: true);
    final savedPaths = <String>[];
    for (var i = 0; i < sourcePages.length; i++) {
      final pageFile = File('${pagesDir.path}/page_$i.jpg');
      await pageFile.writeAsBytes(sourcePages[i], flush: true);
      savedPaths.add(pageFile.path);
    }
    return savedPaths;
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
    final appDir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${appDir.path}/aura_vault/$id');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }

    final ext = _extForFormat(format);
    final file = File('${vaultDir.path}/document.$ext');
    await file.writeAsBytes(fileBytes, flush: true);

    final savedPagePaths = await _writeSourcePages(vaultDir, sourcePages);
    final hash = DuplicateDetector.computeContentHash(fileBytes);

    final doc = AuraDocument(
      id: id,
      title: title.trim().isEmpty ? 'Documento_$id' : title.trim(),
      category: category,
      format: format.toUpperCase(),
      createdAt: DateTime.now(),
      pageCount: pageCount,
      sizeBytes: fileBytes.length,
      filePath: file.path,
      ocrText: ocrText.trim(),
      sourcePagePaths: savedPagePaths,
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

    final appDir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${appDir.path}/aura_vault/${document.id}');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }

    final ext = _extForFormat(document.format);
    final file = File('${vaultDir.path}/document.$ext');
    await file.writeAsBytes(fileBytes, flush: true);

    final savedPagePaths = await _writeSourcePages(vaultDir, sourcePages);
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
      filePath: file.path,
      ocrText: document.ocrText,
      sourcePagePaths: savedPagePaths,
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
    final appDir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${appDir.path}/aura_vault/${existing.id}');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }

    final ext = _extForFormat(format);
    final newFile = File('${vaultDir.path}/document.$ext');

    if (existing.filePath.isNotEmpty && existing.filePath != newFile.path) {
      try {
        final oldFile = File(existing.filePath);
        if (await oldFile.exists()) {
          await oldFile.delete();
        }
      } catch (_) {}
    }

    await newFile.writeAsBytes(fileBytes, flush: true);

    final savedPagePaths = sourcePages.isNotEmpty
        ? await _writeSourcePages(vaultDir, sourcePages)
        : existing.sourcePagePaths;
    final hash = DuplicateDetector.computeContentHash(fileBytes);

    final updatedDoc = existing.copyWith(
      title: title.trim().isEmpty ? existing.title : title.trim(),
      category: category,
      format: format.toUpperCase(),
      pageCount: pageCount,
      sizeBytes: fileBytes.length,
      filePath: newFile.path,
      ocrText: ocrText?.trim() ?? existing.ocrText,
      sourcePagePaths: savedPagePaths,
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
    if (doc.filePath.isEmpty) return null;
    final file = File(doc.filePath);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  static Future<List<Uint8List>> readEditablePages(AuraDocument doc) async {
    if (doc.isOffice) return const [];
    if (doc.sourcePagePaths.isNotEmpty) {
      final loaded = <Uint8List>[];
      for (final path in doc.sourcePagePaths) {
        final f = File(path);
        if (await f.exists()) {
          loaded.add(await f.readAsBytes());
        }
      }
      if (loaded.isNotEmpty) return loaded;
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
    try {
      if (doc.filePath.isNotEmpty) {
        final file = File(doc.filePath);
        final parent = file.parent;
        if (await parent.exists()) {
          await parent.delete(recursive: true);
        }
      }
    } catch (_) {}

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
