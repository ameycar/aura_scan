import 'dart:convert';
import 'dart:typed_data';
import 'package:share_plus/share_plus.dart';
import '../../count/models/count_record.dart';
import '../../documents/data/document_storage.dart';
import '../../documents/models/aura_document.dart';
import '../../documents/providers/documents_provider.dart';
import '../../finance/models/finance_transaction.dart';
import '../../inventory/models/inventory_item.dart';
import '../../signature/providers/signature_provider.dart';
import '../providers/preferences_provider.dart';
import 'backup_file_reader.dart';

class ParsedBackupBundle {
  const ParsedBackupBundle({
    required this.documents,
    required this.transactions,
    this.inventoryItems = const [],
    this.kardexMovements = const [],
    this.countRecords = const [],
    this.signatureBase64,
    this.stampBase64,
    this.currency,
    this.businessName,
    this.businessTaxId,
  });

  final List<RestoredDocumentEntry> documents;
  final List<FinanceTransaction> transactions;
  final List<InventoryItem> inventoryItems;
  final List<InventoryMovement> kardexMovements;
  final List<CountRecord> countRecords;
  final String? signatureBase64;
  final String? stampBase64;
  final String? currency;
  final String? businessName;
  final String? businessTaxId;
}

class BackupService {
  static Future<void> exportAndShare({
    required List<AuraDocument> documents,
    required List<FinanceTransaction> transactions,
    required AppPreferences preferences,
    List<InventoryItem> inventoryItems = const [],
    List<InventoryMovement> kardexMovements = const [],
    List<CountRecord> countRecords = const [],
    SignatureAssets? signatureAssets,
  }) async {
    final List<Object> encodedDocs = [];

    for (final doc in documents) {
      final fileBytes = await DocumentStorage.readDocumentBytes(doc);
      if (fileBytes == null) continue;

      final sourcePagesBase64 = <String>[];
      if (doc.sourcePagePaths.isNotEmpty) {
        final pages = await DocumentStorage.readEditablePages(doc);
        for (final pageBytes in pages) {
          sourcePagesBase64.add(base64Encode(pageBytes));
        }
      }

      encodedDocs.add({
        'meta': doc.toJson(),
        'fileBase64': base64Encode(fileBytes),
        'sourcePagesBase64': sourcePagesBase64,
      });
    }

    final payload = {
      'app': 'AURA_SCAN',
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'currency': preferences.currency,
      'businessName': preferences.businessName,
      'businessTaxId': preferences.businessTaxId,
      'documents': encodedDocs,
      'transactions': transactions.map((t) => t.toJson()).toList(),
      'inventoryItems': inventoryItems.map((i) => i.toJson()).toList(),
      'kardexMovements': kardexMovements.map((m) => m.toJson()).toList(),
      'countRecords': countRecords.map((c) => c.toJson()).toList(),
      'signatureBase64': signatureAssets?.signatureBase64 ?? '',
      'stampBase64': signatureAssets?.stampBase64 ?? '',
    };

    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}-${now.month.toString().padLeft(2, '0')}-${now.year}';

    await Share.shareXFiles(
      [
        XFile.fromData(
          bytes,
          mimeType: 'application/json',
          name: 'AURA_SCAN_Backup_$stamp.aurabackup',
        ),
      ],
      text: 'Respaldo integral de AURA SCAN ($stamp)',
    );
  }

  static Future<ParsedBackupBundle?> pickAndParseBackup() async {
    final bytes = await BackupFileReader.pickBackupBytes();
    if (bytes == null) return null;

    final raw = utf8.decode(bytes);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    if (decoded['app'] != 'AURA_SCAN') {
      throw const FormatException(
        'El archivo seleccionado no es un respaldo válido de AURA SCAN.',
      );
    }

    final rawDocs = decoded['documents'] as List<dynamic>? ?? const [];
    final parsedDocs = <RestoredDocumentEntry>[];

    for (final item in rawDocs) {
      final map = item as Map<String, dynamic>;
      final meta = AuraDocument.fromJson(map['meta'] as Map<String, dynamic>);
      final fileBase64 = map['fileBase64'] as String? ?? '';
      if (fileBase64.isEmpty) continue;
      final fileBytes = base64Decode(fileBase64);

      final rawPages = map['sourcePagesBase64'] as List<dynamic>? ?? const [];
      final sourcePages = rawPages
          .map((e) => base64Decode(e.toString()))
          .toList();

      parsedDocs.add(
        RestoredDocumentEntry(
          document: meta,
          fileBytes: fileBytes,
          sourcePages: sourcePages,
        ),
      );
    }

    final rawTxs = decoded['transactions'] as List<dynamic>? ?? const [];
    final parsedTxs = rawTxs
        .map((e) => FinanceTransaction.fromJson(e as Map<String, dynamic>))
        .toList();

    final rawInv = decoded['inventoryItems'] as List<dynamic>? ?? const [];
    final parsedInv = rawInv
        .map((e) => InventoryItem.fromJson(e as Map<String, dynamic>))
        .toList();

    final rawKardex = decoded['kardexMovements'] as List<dynamic>? ?? const [];
    final parsedKardex = rawKardex
        .map((e) => InventoryMovement.fromJson(e as Map<String, dynamic>))
        .toList();

    final rawCounts = decoded['countRecords'] as List<dynamic>? ?? const [];
    final parsedCounts = rawCounts
        .map((e) => CountRecord.fromJson(e as Map<String, dynamic>))
        .toList();

    return ParsedBackupBundle(
      documents: parsedDocs,
      transactions: parsedTxs,
      inventoryItems: parsedInv,
      kardexMovements: parsedKardex,
      countRecords: parsedCounts,
      signatureBase64: decoded['signatureBase64'] as String?,
      stampBase64: decoded['stampBase64'] as String?,
      currency: decoded['currency'] as String?,
      businessName: decoded['businessName'] as String?,
      businessTaxId: decoded['businessTaxId'] as String?,
    );
  }
}
