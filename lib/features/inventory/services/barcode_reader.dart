import 'dart:convert';
import 'dart:typed_data';
import '../models/inventory_item.dart';
import 'barcode_reader_stub.dart'
    if (dart.library.io) 'barcode_reader_io.dart' as platform;

class BarcodeReader {
  static bool get supportsCameraScan => platform.isBarcodeScanningSupported;

  /// Devuelve `null` si el usuario canceló la captura, `''` si no se encontró
  /// ningún código legible en la foto, o el valor leído del código de barras/QR.
  static Future<String?> scan({required bool fromCamera}) {
    return platform.scanBarcodeFromPlatform(fromCamera: fromCamera);
  }

  static Uint8List buildInventoryCsvBytes({
    required List<InventoryItem> items,
    required String currency,
  }) {
    String esc(String value) {
      final clean = value.replaceAll('"', '""').replaceAll('\r', ' ').replaceAll('\n', ' ');
      return '"$clean"';
    }

    final buffer = StringBuffer();
    buffer.writeln(
      'Codigo,Producto,Categoria,Cantidad,Unidad,Stock Minimo,Precio ($currency),Valor Total ($currency),Estado,Notas,Actualizado',
    );

    for (final item in items) {
      final status = item.quantity <= 0
          ? 'Agotado'
          : (item.isLowStock ? 'Stock bajo' : 'OK');
      final dt = item.updatedAt;
      final dateStr =
          '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
      buffer.writeln(
        '${esc(item.code)},'
        '${esc(item.name)},'
        '${esc(item.category)},'
        '${item.quantity},'
        '${esc(item.unit)},'
        '${item.minStock},'
        '${item.unitPrice.toStringAsFixed(2)},'
        '${item.totalValue.toStringAsFixed(2)},'
        '${esc(status)},'
        '${esc(item.notes)},'
        '${esc(dateStr)}',
      );
    }

    // UTF-8 con BOM para que Excel abra acentos y símbolos correctamente
    final utf8Bytes = utf8.encode(buffer.toString());
    return Uint8List.fromList(<int>[0xEF, 0xBB, 0xBF, ...utf8Bytes]);
  }
}
