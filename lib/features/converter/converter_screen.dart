import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../settings/providers/preferences_provider.dart';
import 'models/converted_document.dart';
import 'services/aura_converter_service.dart';

class ConverterScreen extends ConsumerStatefulWidget {
  const ConverterScreen({super.key});

  @override
  ConsumerState<ConverterScreen> createState() => _ConverterScreenState();
}

class _ConverterScreenState extends ConsumerState<ConverterScreen> {
  final ImagePicker _picker = ImagePicker();
  bool _processing = false;
  String _statusMessage = '';
  ConversionJobResult? _lastResult;

  Future<List<Uint8List>?> _askImageOrPdfSource({
    required bool allowPdf,
    required bool allowMultipleImages,
  }) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) {
        final colors = sheetCtx.auraColors;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Selecciona el origen del documento',
                  style: Theme.of(sheetCtx).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                if (!kIsWeb)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: colors.accent.withAlpha(28),
                      child: Icon(Icons.camera_alt_rounded, color: colors.accent),
                    ),
                    title: const Text('Tomar foto con la cámara'),
                    subtitle: const Text('Ideal para hojas impresas, recibos y firmas'),
                    onTap: () => Navigator.pop(sheetCtx, 'camera'),
                  ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: colors.accent.withAlpha(28),
                    child: Icon(Icons.photo_library_outlined, color: colors.accent),
                  ),
                  title: Text(
                    allowMultipleImages
                        ? 'Elegir imagen(es) de galería'
                        : 'Elegir imagen de galería',
                  ),
                  subtitle: const Text('JPG, PNG o capturas de pantalla'),
                  onTap: () => Navigator.pop(sheetCtx, 'gallery'),
                ),
                if (allowPdf)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      backgroundColor: const Color(0xFFEF4444).withAlpha(28),
                      child: const Icon(
                        Icons.picture_as_pdf_outlined,
                        color: Color(0xFFEF4444),
                      ),
                    ),
                    title: const Text('Seleccionar archivo PDF'),
                    subtitle: const Text('Convierte hasta 5 páginas por lote'),
                    onTap: () => Navigator.pop(sheetCtx, 'pdf'),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (choice == null || !mounted) return null;

    if (choice == 'camera') {
      final picked = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 88,
        maxWidth: 1800,
        maxHeight: 1800,
      );
      if (picked == null) return null;
      return [await picked.readAsBytes()];
    }

    if (choice == 'gallery') {
      if (allowMultipleImages) {
        final pickedList = await _picker.pickMultiImage(
          imageQuality: 88,
          maxWidth: 1800,
          maxHeight: 1800,
        );
        if (pickedList.isEmpty) return null;
        final out = <Uint8List>[];
        for (final x in pickedList.take(8)) {
          out.add(await x.readAsBytes());
        }
        return out;
      } else {
        final picked = await _picker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 88,
          maxWidth: 1800,
          maxHeight: 1800,
        );
        if (picked == null) return null;
        return [await picked.readAsBytes()];
      }
    }

    if (choice == 'pdf') {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        withData: true,
      );
      final file = res?.files.first;
      if (file == null || file.bytes == null || file.bytes!.isEmpty) return null;
      setState(() {
        _processing = true;
        _statusMessage = 'Leyendo páginas del PDF...';
      });
      return AuraConverterService.rasterizePdfPages(file.bytes!, maxPages: 5);
    }

    return null;
  }

  Future<void> _runAiConversion({
    required String targetFormat,
    required bool allowPdf,
  }) async {
    if (_processing) return;
    try {
      final pages = await _askImageOrPdfSource(
        allowPdf: allowPdf,
        allowMultipleImages: true,
      );
      if (!mounted || pages == null || pages.isEmpty) {
        if (mounted) setState(() => _processing = false);
        return;
      }

      setState(() {
        _processing = true;
        _statusMessage = 'Conectando con AURA Cloud...';
      });

      final prefs = ref.read(preferencesProvider);
      final result = await AuraConverterService.convertImagesWithAi(
        pageImages: pages,
        targetFormat: targetFormat,
        convertUrl: AuraConverterService.deriveConvertUrl(prefs.auraCloudUrl),
        cloudToken: prefs.auraCloudToken,
        preferredModel: prefs.geminiVisionModel,
        onProgress: (msg) {
          if (mounted) setState(() => _statusMessage = msg);
        },
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _lastResult = result;
        _processing = false;
        _statusMessage = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _statusMessage = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Future<void> _runPdfToWord() async {
    if (_processing) return;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        withData: true,
      );
      final file = res?.files.first;
      if (file == null || file.bytes == null || file.bytes!.isEmpty) return;

      setState(() {
        _processing = true;
        _statusMessage = 'Preparando páginas del PDF...';
      });

      final pages = await AuraConverterService.rasterizePdfPages(
        file.bytes!,
        maxPages: 5,
      );
      final prefs = ref.read(preferencesProvider);
      final result = await AuraConverterService.convertImagesWithAi(
        pageImages: pages,
        targetFormat: 'docx',
        convertUrl: AuraConverterService.deriveConvertUrl(prefs.auraCloudUrl),
        cloudToken: prefs.auraCloudToken,
        preferredModel: prefs.geminiVisionModel,
        onProgress: (msg) {
          if (mounted) setState(() => _statusMessage = msg);
        },
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _lastResult = result;
        _processing = false;
        _statusMessage = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _statusMessage = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Future<void> _runWordToPdf() async {
    if (_processing) return;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['docx'],
        withData: true,
      );
      final file = res?.files.first;
      if (file == null || file.bytes == null || file.bytes!.isEmpty) return;

      setState(() {
        _processing = true;
        _statusMessage = 'Convirtiendo Word (.docx) a PDF...';
      });

      final result = await AuraConverterService.convertDocxToPdf(
        docxBytes: file.bytes!,
        originalName: file.name,
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _lastResult = result;
        _processing = false;
        _statusMessage = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _statusMessage = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  Future<void> _runImagesToPdf() async {
    if (_processing) return;
    try {
      final images = await _askImageOrPdfSource(
        allowPdf: false,
        allowMultipleImages: true,
      );
      if (!mounted || images == null || images.isEmpty) return;

      setState(() {
        _processing = true;
        _statusMessage = 'Armando PDF con ${images.length} imagen(es)...';
      });

      final result = await AuraConverterService.convertImagesToPdf(
        images: images,
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _lastResult = result;
        _processing = false;
        _statusMessage = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _statusMessage = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo crear el PDF: $e')),
      );
    }
  }

  Future<void> _runPdfToImages({required bool asJpg}) async {
    if (_processing) return;
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
        withData: true,
      );
      final file = res?.files.first;
      if (file == null || file.bytes == null || file.bytes!.isEmpty) return;

      setState(() {
        _processing = true;
        _statusMessage =
            'Extrayendo páginas del PDF a ${asJpg ? 'JPG' : 'PNG'}...';
      });

      final result = await AuraConverterService.convertPdfToImages(
        pdfBytes: file.bytes!,
        originalName: file.name,
        asJpg: asJpg,
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _lastResult = result;
        _processing = false;
        _statusMessage = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _statusMessage = '';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo extraer imágenes del PDF: $e')),
      );
    }
  }

  Future<void> _shareResult(ConversionJobResult result, {bool forCanva = false}) async {
    try {
      if (result.isPdf && result.files.length == 1) {
        await Printing.sharePdf(
          bytes: result.primaryFile.bytes,
          filename: result.primaryFile.filename,
        );
        return;
      }

      final xfiles = result.files
          .map(
            (f) => XFile.fromData(
              f.bytes,
              mimeType: f.mimeType,
              name: f.filename,
            ),
          )
          .toList();

      await Share.shareXFiles(
        xfiles,
        text: forCanva
            ? 'Archivo PPTX por capas generado en AURA SCAN listo para editar en Canva.'
            : 'Convertido con AURA SCAN (${result.formatLabel})',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al compartir archivo: $e')),
      );
    }
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final result = _lastResult;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Conversor Pro'),
        actions: [
          if (result != null)
            IconButton(
              tooltip: 'Limpiar resultado',
              onPressed: () => setState(() => _lastResult = null),
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
            children: [
              if (result != null) ...[
                _ResultCard(
                  result: result,
                  sizeLabel: _formatSize(
                    result.files.fold<int>(0, (s, f) => s + f.bytes.length),
                  ),
                  onShare: () => _shareResult(result),
                  onOpenCanva: result.canOpenInCanva
                      ? () => _shareResult(result, forCanva: true)
                      : null,
                ),
                const SizedBox(height: 18),
              ],

              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.accent.withAlpha(110)),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: colors.accent.withAlpha(28),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.auto_awesome_rounded,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Reconstrucción Editable con IA',
                            style: textTheme.titleMedium?.copyWith(fontSize: 14.5),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Conserva texto, tablas, logos, sellos y firmas recortados para editar e imprimir.',
                            style: textTheme.labelMedium,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              Text(
                'Documentos editables (IA)',
                style: textTheme.titleMedium?.copyWith(fontSize: 15),
              ),
              const SizedBox(height: 10),

              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: 1.16,
                children: [
                  _ConverterActionCard(
                    icon: Icons.description_outlined,
                    iconColor: const Color(0xFF2563EB),
                    title: 'Foto / JPG → Word',
                    subtitle: 'Texto, tablas, logo, sello y firma editables (.docx)',
                    badge: 'PRO',
                    onTap: () => _runAiConversion(
                      targetFormat: 'docx',
                      allowPdf: false,
                    ),
                  ),
                  _ConverterActionCard(
                    icon: Icons.picture_as_pdf_outlined,
                    iconColor: const Color(0xFF0EA5E9),
                    title: 'PDF → Word',
                    subtitle: 'Convierte hojas PDF en documento .docx editable',
                    badge: 'IA',
                    onTap: _runPdfToWord,
                  ),
                  _ConverterActionCard(
                    icon: Icons.table_chart_outlined,
                    iconColor: const Color(0xFF10B981),
                    title: 'Foto / PDF → Excel',
                    subtitle: 'Extrae tablas, montos y totales a .xlsx real',
                    badge: 'XLSX',
                    onTap: () => _runAiConversion(
                      targetFormat: 'xlsx',
                      allowPdf: true,
                    ),
                  ),
                  _ConverterActionCard(
                    icon: Icons.slideshow_rounded,
                    iconColor: const Color(0xFF8B5CF6),
                    title: 'PowerPoint / Canva',
                    subtitle: 'Separa textos, logos y firmas por capas (.pptx)',
                    badge: 'CANVA',
                    onTap: () => _runAiConversion(
                      targetFormat: 'pptx',
                      allowPdf: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              Text(
                'Conversiones rápidas (100 % Offline)',
                style: textTheme.titleMedium?.copyWith(fontSize: 15),
              ),
              const SizedBox(height: 10),

              _OfflineToolTile(
                icon: Icons.picture_as_pdf_rounded,
                iconColor: const Color(0xFFEF4444),
                title: 'Word (.docx) → PDF',
                subtitle: 'Instantáneo sin internet · Mantiene tablas e imágenes',
                onTap: _runWordToPdf,
              ),
              const SizedBox(height: 10),
              _OfflineToolTile(
                icon: Icons.collections_outlined,
                iconColor: colors.accent,
                title: 'JPG / PNG / Fotos → PDF',
                subtitle: 'Une una o varias fotos en un documento PDF limpio',
                onTap: _runImagesToPdf,
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _OfflineToolTile(
                      icon: Icons.image_outlined,
                      iconColor: const Color(0xFFF59E0B),
                      title: 'PDF → JPG',
                      subtitle: 'Páginas ligeras',
                      onTap: () => _runPdfToImages(asJpg: true),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _OfflineToolTile(
                      icon: Icons.high_quality_outlined,
                      iconColor: const Color(0xFF14B8A6),
                      title: 'PDF → PNG',
                      subtitle: 'Máxima nitidez',
                      onTap: () => _runPdfToImages(asJpg: false),
                    ),
                  ),
                ],
              ),
            ],
          ),

          if (_processing)
            Positioned.fill(
              child: Container(
                color: Colors.black.withAlpha(170),
                child: Center(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 28),
                    padding: const EdgeInsets.all(22),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0B1220),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: colors.accent.withAlpha(140)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: colors.accent),
                        const SizedBox(height: 14),
                        Text(
                          _statusMessage.isNotEmpty
                              ? _statusMessage
                              : 'Procesando documento...',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.result,
    required this.sizeLabel,
    required this.onShare,
    this.onOpenCanva,
  });

  final ConversionJobResult result;
  final String sizeLabel;
  final VoidCallback onShare;
  final VoidCallback? onOpenCanva;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final secs = (result.elapsedMs / 1000).toStringAsFixed(1);

    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.success.withAlpha(160)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_rounded, color: colors.success, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${result.formatLabel} listo',
                  style: textTheme.titleMedium?.copyWith(fontSize: 15),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.success.withAlpha(26),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${secs}s • $sizeLabel',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: colors.success,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            result.primaryFile.filename,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            '${result.engineUsed}'
            '${result.tablesCount > 0 ? ' • ${result.tablesCount} tabla(s)' : ''}'
            '${result.visualPreviews.isNotEmpty ? ' • ${result.visualPreviews.length} elemento(s) visual(es)' : ''}',
            style: textTheme.labelMedium,
          ),

          if (result.visualPreviews.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 68,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: result.visualPreviews.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, idx) => Column(
                  children: [
                    Container(
                      width: 56,
                      height: 48,
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: colors.border),
                      ),
                      child: Image.memory(
                        result.visualPreviews[idx],
                        fit: BoxFit.contain,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      idx < result.visualLabels.length
                          ? result.visualLabels[idx]
                          : 'Recorte',
                      style: textTheme.labelMedium?.copyWith(fontSize: 10),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: onShare,
                  icon: const Icon(Icons.ios_share_rounded, size: 18),
                  label: Text(
                    result.isPdf ? 'Abrir / Compartir PDF' : 'Guardar / Compartir',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (onOpenCanva != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onOpenCanva,
                    icon: const Icon(Icons.brush_outlined, size: 18),
                    label: const Text(
                      'Editar en Canva',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (result.canOpenInCanva) ...[
            const SizedBox(height: 6),
            Text(
              'Tip Canva: al pulsar "Editar en Canva", elige Canva (o impórtalo en canva.com) para mover cada texto, logo, sello y firma por separado.',
              style: textTheme.labelMedium?.copyWith(fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

class _ConverterActionCard extends StatelessWidget {
  const _ConverterActionCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final String badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: iconColor.withAlpha(28),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, color: iconColor, size: 21),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2.5,
                    ),
                    decoration: BoxDecoration(
                      color: iconColor.withAlpha(24),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        color: iconColor,
                      ),
                    ),
                  ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(fontSize: 13.5),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium?.copyWith(
                      fontSize: 11,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OfflineToolTile extends StatelessWidget {
  const _OfflineToolTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: iconColor.withAlpha(26),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: iconColor, size: 19),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(fontSize: 13.5),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium?.copyWith(fontSize: 11),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.textSecondary, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
