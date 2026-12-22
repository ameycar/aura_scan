class AuraDocument {
  const AuraDocument({
    required this.id,
    required this.title,
    required this.category,
    required this.format,
    required this.createdAt,
    required this.pageCount,
    required this.sizeBytes,
    required this.filePath,
    this.ocrText = '',
    this.sourcePagePaths = const [],
    this.contentHash = '',
  });

  final String id;
  final String title;
  final String category;
  final String format; // 'PDF', 'JPG', 'PNG', 'DOCX', 'XLSX', 'PPTX'
  final DateTime createdAt;
  final int pageCount;
  final int sizeBytes;
  final String filePath;
  final String ocrText;
  final List<String> sourcePagePaths;
  final String contentHash;

  String get _fmt => format.toUpperCase();

  bool get isPdf => _fmt == 'PDF';
  bool get isPng => _fmt == 'PNG';
  bool get isDocx => _fmt == 'DOCX';
  bool get isXlsx => _fmt == 'XLSX';
  bool get isPptx => _fmt == 'PPTX';
  bool get isOffice => isDocx || isXlsx || isPptx;

  String get fileExtension => switch (_fmt) {
        'PDF' => 'pdf',
        'PNG' => 'png',
        'DOCX' => 'docx',
        'XLSX' => 'xlsx',
        'PPTX' => 'pptx',
        _ => 'jpg',
      };

  String get mimeType => switch (_fmt) {
        'PDF' => 'application/pdf',
        'PNG' => 'image/png',
        'DOCX' =>
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'XLSX' =>
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        'PPTX' =>
          'application/vnd.openxmlformats-officedocument.presentationml.presentation',
        _ => 'image/jpeg',
      };

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    final kb = sizeBytes / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
    final mb = kb / 1024;
    return '${mb.toStringAsFixed(2)} MB';
  }

  String get formattedDate {
    final d = createdAt.day.toString().padLeft(2, '0');
    final m = createdAt.month.toString().padLeft(2, '0');
    final y = createdAt.year.toString();
    final hh = createdAt.hour.toString().padLeft(2, '0');
    final mm = createdAt.minute.toString().padLeft(2, '0');
    return '$d/$m/$y • $hh:$mm';
  }

  AuraDocument copyWith({
    String? title,
    String? category,
    String? format,
    int? pageCount,
    int? sizeBytes,
    String? filePath,
    String? ocrText,
    List<String>? sourcePagePaths,
    String? contentHash,
  }) {
    return AuraDocument(
      id: id,
      title: title ?? this.title,
      category: category ?? this.category,
      format: format ?? this.format,
      createdAt: createdAt,
      pageCount: pageCount ?? this.pageCount,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      filePath: filePath ?? this.filePath,
      ocrText: ocrText ?? this.ocrText,
      sourcePagePaths: sourcePagePaths ?? this.sourcePagePaths,
      contentHash: contentHash ?? this.contentHash,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'category': category,
      'format': format,
      'createdAt': createdAt.toIso8601String(),
      'pageCount': pageCount,
      'sizeBytes': sizeBytes,
      'filePath': filePath,
      'ocrText': ocrText,
      'sourcePagePaths': sourcePagePaths,
      'contentHash': contentHash,
    };
  }

  factory AuraDocument.fromJson(Map<String, dynamic> json) {
    return AuraDocument(
      id: json['id'] as String,
      title: json['title'] as String,
      category: json['category'] as String? ?? 'Otros',
      format: json['format'] as String? ?? 'PDF',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      pageCount: json['pageCount'] as int? ?? 1,
      sizeBytes: json['sizeBytes'] as int? ?? 0,
      filePath: json['filePath'] as String? ?? '',
      ocrText: json['ocrText'] as String? ?? '',
      sourcePagePaths: (json['sourcePagePaths'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      contentHash: json['contentHash'] as String? ?? '',
    );
  }
}
