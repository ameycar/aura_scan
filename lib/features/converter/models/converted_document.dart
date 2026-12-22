import 'dart:typed_data';

enum DocBlockType {
  heading,
  paragraph,
  listItem,
  table,
  visual,
}

enum VisualAssetKind {
  logo,
  signature,
  stamp,
  photo,
}

class ExtractedVisualBox {
  const ExtractedVisualBox({
    required this.ymin,
    required this.xmin,
    required this.ymax,
    required this.xmax,
  });

  final double ymin;
  final double xmin;
  final double ymax;
  final double xmax;

  double get width => (xmax - xmin).clamp(0.0, 1.0);
  double get height => (ymax - ymin).clamp(0.0, 1.0);
}

class DocBlock {
  const DocBlock({
    required this.type,
    this.text = '',
    this.level = 1,
    this.align = 'left',
    this.bold = false,
    this.rows = const [],
    this.visualKind = VisualAssetKind.photo,
    this.box,
    this.croppedPngBytes,
    this.croppedWidthPx = 0,
    this.croppedHeightPx = 0,
  });

  final DocBlockType type;
  final String text;
  final int level;
  final String align;
  final bool bold;
  final List<List<String>> rows;
  final VisualAssetKind visualKind;
  final ExtractedVisualBox? box;
  final Uint8List? croppedPngBytes;
  final int croppedWidthPx;
  final int croppedHeightPx;

  DocBlock copyWith({
    Uint8List? croppedPngBytes,
    int? croppedWidthPx,
    int? croppedHeightPx,
  }) {
    return DocBlock(
      type: type,
      text: text,
      level: level,
      align: align,
      bold: bold,
      rows: rows,
      visualKind: visualKind,
      box: box,
      croppedPngBytes: croppedPngBytes ?? this.croppedPngBytes,
      croppedWidthPx: croppedWidthPx ?? this.croppedWidthPx,
      croppedHeightPx: croppedHeightPx ?? this.croppedHeightPx,
    );
  }

  String get visualKindLabel => switch (visualKind) {
        VisualAssetKind.logo => 'Logo',
        VisualAssetKind.signature => 'Firma',
        VisualAssetKind.stamp => 'Sello',
        VisualAssetKind.photo => 'Imagen',
      };
}

class ConvertedPage {
  const ConvertedPage({
    required this.title,
    required this.orientation,
    required this.blocks,
  });

  final String title;
  final String orientation;
  final List<DocBlock> blocks;
}

class ConvertedOutputFile {
  const ConvertedOutputFile({
    required this.bytes,
    required this.filename,
    required this.mimeType,
  });

  final Uint8List bytes;
  final String filename;
  final String mimeType;
}

class ConversionJobResult {
  const ConversionJobResult({
    required this.files,
    required this.title,
    required this.formatLabel,
    required this.engineUsed,
    required this.elapsedMs,
    this.visualPreviews = const [],
    this.visualLabels = const [],
    this.tablesCount = 0,
    this.blocksCount = 0,
    this.canOpenInCanva = false,
    this.isPdf = false,
  });

  final List<ConvertedOutputFile> files;
  final String title;
  final String formatLabel;
  final String engineUsed;
  final int elapsedMs;
  final List<Uint8List> visualPreviews;
  final List<String> visualLabels;
  final int tablesCount;
  final int blocksCount;
  final bool canOpenInCanva;
  final bool isPdf;

  ConvertedOutputFile get primaryFile => files.first;
}
