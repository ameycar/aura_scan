import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/models/aura_document.dart';
import '../documents/providers/documents_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'models/converted_document.dart';
import 'services/aura_converter_service.dart';
import 'services/comic_to_pdf_service.dart';

const String _defaultAuraCloudUrl =
    'https://aurascanoficial.netlify.app/.netlify/functions/aura-count';
const String _envAuraCloudUrl =
    String.fromEnvironment('AURA_COUNT_URL', defaultValue: '');
const String _envAuraCloudToken =
    String.fromEnvironment('AURA_APP_TOKEN', defaultValue: '');

class ConverterScreen extends ConsumerStatefulWidget {
  const ConverterScreen({super.key});

  @override
  ConsumerState<ConverterScreen> createState() => _ConverterScreenState();
}

class _ConverterScreenState extends ConsumerState<ConverterScreen> {
  final ImagePicker _picker = ImagePicker();
  bool _processing = false;
  bool _savingToPhone = false;
  bool _savingToVault = false;
  bool _savedToVault = false;
  String _statusMessage = '';
  ConversionJobResult? _lastResult;
  ComicPdfResult? _lastComicResult;

  String _effectiveCloudUrl(AppPreferences prefs) {
    final fromPrefs = prefs.auraCloudUrl.trim();
    if (fromPrefs.isNotEmpty) return fromPrefs;
    final fromEnv = _envAuraCloudUrl.trim();
    if (fromEnv.isNotEmpty) return fromEnv;
    return _defaultAuraCloudUrl;
  }

  String _effectiveCloudToken(AppPreferences prefs) {
    final fromPrefs = prefs.auraCloudToken.trim();
    return fromPrefs.isNotEmpty ? fromPrefs : _envAuraCloudToken.trim();
  }

  String _formatCodeFromFile(ConvertedOutputFile file) {
    final lower = file.filename.toLowerCase();
    if (lower.endsWith('.docx')) return 'DOCX';
    if (lower.endsWith('.xlsx')) return 'XLSX';
    if (lower.endsWith('.pptx')) return 'PPTX';
    if (lower.endsWith('.pdf')) return 'PDF';
    if (lower.endsWith('.png')) return 'PNG';
    return 'JPG';
  }

  Future<bool> _openCloudConfigDialog() async {
    final prefs = ref.read(preferencesProvider);
    final cloudUrlCtrl = TextEditingController(
      text: _effectiveCloudUrl(prefs),
    );
    final cloudTokenCtrl = TextEditingController(text: prefs.auraCloudToken);
    var selectedModel = prefs.geminiVisionModel.contains('2.5-pro')
        ? 'gemini-3.8-flash'
        : prefs.geminiVisionModel;
    var obscureToken = true;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Motor AURA Cloud'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Se comparte entre Conversor Pro y AURA COUNT. Configura tu URL y App Token una sola vez.',
                  style: TextStyle(fontSize: 12, height: 1.35),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: cloudUrlCtrl,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'URL AURA Cloud (Netlify)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: cloudTokenCtrl,
                  obscureText: obscureToken,
                  decoration: InputDecoration(
                    labelText: 'App Token (AURA_APP_TOKEN)',
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setModalState(() => obscureToken = !obscureToken),
                      icon: Icon(
                        obscureToken
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 19,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Modelo primario:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('3.8 Flash'),
                      selected: selectedModel == 'gemini-3.8-flash',
                      onSelected: (_) => setModalState(
                        () => selectedModel = 'gemini-3.8-flash',
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('4 Hydrogen'),
                      selected: selectedModel == 'gemini-4-hydrogen',
                      onSelected: (_) => setModalState(
                        () => selectedModel = 'gemini-4-hydrogen',
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('2.5 Flash'),
                      selected: selectedModel == 'gemini-2.5-flash',
                      onSelected: (_) => setModalState(
                        () => selectedModel = 'gemini-2.5-flash',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );

    final trimmedUrl = cloudUrlCtrl.text.trim();
    final trimmedToken = cloudTokenCtrl.text.trim();
    cloudUrlCtrl.dispose();
    cloudTokenCtrl.dispose();

    if (saved == true && mounted) {
      await ref.read(preferencesProvider.notifier).setAuraCloudConfig(
            url: trimmedUrl.isNotEmpty ? trimmedUrl : _defaultAuraCloudUrl,
            token: trimmedToken,
          );
      await ref.read(preferencesProvider.notifier).setGeminiVisionConfig(
            apiKey: '',
            model: selectedModel,
          );
      return true;
    }
    return false;
  }

  Future<void> _handleError(Object e) async {
    final msg = e.toString().replaceFirst('Exception: ', '');
    if (msg.contains('401') || msg.toLowerCase().contains('token')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Token inválido. Configura tu App Token en la nube superior.'),
        ),
      );
      await _openCloudConfigDialog();
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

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
        convertUrl:
            AuraConverterService.deriveConvertUrl(_effectiveCloudUrl(prefs)),
        cloudToken: _effectiveCloudToken(prefs),
        preferredModel: prefs.geminiVisionModel,
        onProgress: (msg) {
          if (mounted) setState(() => _statusMessage = msg);
        },
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _lastResult = result;
        _lastComicResult = null;
        _savedToVault = false;
        _processing = false;
        _statusMessage = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _statusMessage = '';
      });
      await _handleError(e);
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
        convertUrl:
            AuraConverterService.deriveConvertUrl(_effectiveCloudUrl(prefs)),
        cloudToken: _effectiveCloudToken(prefs),
        preferredModel: prefs.geminiVisionModel,
        onProgress: (msg) {
          if (mounted) setState(() => _statusMessage = msg);
        },
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _lastResult = result;
        _lastComicResult = null;
        _savedToVault = false;
        _processing = false;
        _statusMessage = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _processing = false;
        _statusMessage = '';
      });
      await _handleError(e);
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
        _lastComicResult = null;
        _savedToVault = false;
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
        _lastComicResult = null;
        _savedToVault = false;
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

  Future<void> _runComicToPdf() async {
    if (_processing) return;
    var selectedMode = ComicPageSizeMode.original;
    Uint8List? customCoverBytes;
    String coverName = '';
    final dedTitleCtrl = TextEditingController();
    final dedBodyCtrl = TextEditingController();
    final dedFooterCtrl = TextEditingController();

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final colors = ctx.auraColors;
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                16,
                18,
                MediaQuery.of(ctx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.menu_book_rounded, color: colors.accent),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Manga / Cómic → PDF sin pérdida',
                            style: Theme.of(ctx).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Incrusta las imágenes originales sin recomprimir. Agrega portada y dedicatoria para regalar.',
                      style: Theme.of(ctx).textTheme.labelMedium,
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Tamaño de página:',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Original (0 % pérdida)'),
                          selected: selectedMode == ComicPageSizeMode.original,
                          onSelected: (_) => setModalState(
                            () => selectedMode = ComicPageSizeMode.original,
                          ),
                        ),
                        ChoiceChip(
                          label: const Text('A5 (Manga)'),
                          selected: selectedMode == ComicPageSizeMode.a5,
                          onSelected: (_) => setModalState(
                            () => selectedMode = ComicPageSizeMode.a5,
                          ),
                        ),
                        ChoiceChip(
                          label: const Text('A4'),
                          selected: selectedMode == ComicPageSizeMode.a4,
                          onSelected: (_) => setModalState(
                            () => selectedMode = ComicPageSizeMode.a4,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final picked = await _picker.pickImage(
                          source: ImageSource.gallery,
                        );
                        if (picked == null) return;
                        final bytes = await picked.readAsBytes();
                        setModalState(() {
                          customCoverBytes = bytes;
                          coverName = picked.name;
                        });
                      },
                      icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                      label: Text(
                        coverName.isEmpty
                            ? 'Añadir portada personalizada (opcional)'
                            : 'Portada: $coverName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'Hoja de dedicatoria (opcional):',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: dedTitleCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Título (ej: Para ti, con mucho cariño)',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: dedBodyCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Mensaje / Dedicatoria',
                        hintText: 'Escribe unas palabras que irán antes de la página 1...',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: dedFooterCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        labelText: 'Firma y fecha (ej: Con amor, Papá • 2026)',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(46),
                        ),
                        onPressed: () => Navigator.pop(sheetCtx, true),
                        icon: const Icon(Icons.folder_open_rounded, size: 19),
                        label: const Text('Elegir archivo .cbz / .zip / .cbr'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );

    final dedTitle = dedTitleCtrl.text.trim();
    final dedBody = dedBodyCtrl.text.trim();
    final dedFooter = dedFooterCtrl.text.trim();
    dedTitleCtrl.dispose();
    dedBodyCtrl.dispose();
    dedFooterCtrl.dispose();

    if (confirmed != true || !mounted) return;

    try {
      // FileType.any evita que Android bloquee archivos .cbz/.zip en Drive o sin extensión
      final res = await FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: kIsWeb,
      );
      final file = res?.files.first;
      if (file == null) return;

      setState(() {
        _processing = true;
        _statusMessage = 'Leyendo ${file.name}...';
      });

      Uint8List? archiveBytes = file.bytes;
      if ((archiveBytes == null || archiveBytes.isEmpty) &&
          !kIsWeb &&
          file.path != null &&
          file.path!.isNotEmpty) {
        archiveBytes = await XFile(file.path!).readAsBytes();
      }

      if (archiveBytes == null || archiveBytes.isEmpty) {
        throw Exception('No se pudo leer el archivo seleccionado.');
      }

      final comicResult = await ComicToPdfService.convertArchiveToPdf(
        archiveBytes: archiveBytes,
        originalName: file.name,
        pageMode: selectedMode,
        customCoverBytes: customCoverBytes,
        dedicationTitle: dedTitle,
        dedicationText: dedBody,
        dedicationFooter: dedFooter,
        onProgress: (msg) {
          if (mounted) setState(() => _statusMessage = msg);
        },
      );

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _lastComicResult = comicResult;
        _lastResult = null;
        _savedToVault = false;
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
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text(e.toString().replaceFirst('Exception: ', '')),
        ),
      );
    }
  }

  Future<void> _saveComicToPhone(ComicPdfResult result) async {
    if (_savingToPhone) return;
    setState(() => _savingToPhone = true);
    try {
      final savedPath = await FilePicker.platform.saveFile(
        dialogTitle: 'Guardar PDF en el teléfono',
        fileName: result.filename,
        bytes: result.bytes,
      );
      if (!mounted) return;
      if (kIsWeb || (savedPath != null && savedPath.isNotEmpty)) {
        HapticFeedback.lightImpact();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Guardado: ${result.filename}')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar: $e')),
      );
    } finally {
      if (mounted) setState(() => _savingToPhone = false);
    }
  }

  Future<void> _saveComicToVault(ComicPdfResult result) async {
    if (_savingToVault || _savedToVault) return;
    setState(() => _savingToVault = true);
    try {
      final saved = await ref.read(documentsProvider.notifier).saveNewDocument(
            title: result.title,
            category: 'Documentos',
            format: 'PDF',
            pageCount: result.pageCount,
            fileBytes: result.bytes,
          );
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _savedToVault = true);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Manga PDF archivado en tu Bóveda (${result.pageCount} pág.).'),
          action: SnackBarAction(
            label: 'Ver',
            onPressed: () {
              if (!mounted) return;
              context.push('/documents/view', extra: saved);
            },
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar en la Bóveda: $e')),
      );
    } finally {
      if (mounted) setState(() => _savingToVault = false);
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
        _lastComicResult = null;
        _savedToVault = false;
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

  Future<void> _saveToPhone(ConversionJobResult result) async {
    if (_savingToPhone) return;
    setState(() => _savingToPhone = true);
    try {
      var savedCount = 0;
      for (final file in result.files) {
        final savedPath = await FilePicker.platform.saveFile(
          dialogTitle: 'Guardar en el teléfono',
          fileName: file.filename,
          bytes: file.bytes,
        );
        if (kIsWeb || (savedPath != null && savedPath.isNotEmpty)) {
          savedCount++;
        } else {
          break;
        }
      }
      if (!mounted) return;
      if (savedCount > 0) {
        HapticFeedback.lightImpact();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              savedCount == 1
                  ? 'Guardado en tu teléfono: ${result.primaryFile.filename}'
                  : 'Se guardaron $savedCount archivos en tu teléfono.',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar en el teléfono: $e')),
      );
    } finally {
      if (mounted) setState(() => _savingToPhone = false);
    }
  }

  Future<void> _saveToVault(ConversionJobResult result) async {
    if (_savingToVault || _savedToVault) return;
    setState(() => _savingToVault = true);
    try {
      AuraDocument? firstSaved;
      for (var i = 0; i < result.files.length; i++) {
        final file = result.files[i];
        final fmt = _formatCodeFromFile(file);
        final docTitle = result.files.length == 1
            ? result.title
            : '${result.title} (Pág. ${i + 1})';
        final saved = await ref.read(documentsProvider.notifier).saveNewDocument(
              title: docTitle,
              category: 'Documentos',
              format: fmt,
              pageCount: result.files.length == 1
                  ? (result.blocksCount > 0 && result.isPdf
                      ? result.blocksCount
                      : 1)
                  : 1,
              fileBytes: file.bytes,
            );
        firstSaved ??= saved;
      }

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _savedToVault = true);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.files.length == 1
                ? 'Archivado en tu Bóveda (${result.formatLabel}).'
                : 'Se archivaron ${result.files.length} archivos en tu Bóveda.',
          ),
          action: firstSaved == null
              ? null
              : SnackBarAction(
                  label: 'Ver',
                  onPressed: () {
                    if (!mounted) return;
                    context.push('/documents/view', extra: firstSaved);
                  },
                ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo guardar en la Bóveda: $e')),
      );
    } finally {
      if (mounted) setState(() => _savingToVault = false);
    }
  }

  Future<void> _shareResult(
    ConversionJobResult result, {
    bool forCanva = false,
  }) async {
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
    final prefs = ref.watch(preferencesProvider);
    final hasToken = _effectiveCloudToken(prefs).isNotEmpty;
    final result = _lastResult;
    final comicResult = _lastComicResult;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Conversor Pro'),
        actions: [
          IconButton(
            tooltip: 'Configurar AURA Cloud',
            onPressed: _openCloudConfigDialog,
            icon: Icon(
              Icons.cloud_done_outlined,
              color: hasToken ? const Color(0xFF10B981) : Colors.amber,
            ),
          ),
          if (result != null || comicResult != null)
            IconButton(
              tooltip: 'Limpiar resultado',
              onPressed: () => setState(() {
                _lastResult = null;
                _lastComicResult = null;
                _savedToVault = false;
              }),
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
            children: [
              if (comicResult != null) ...[
                _ComicResultCard(
                  result: comicResult,
                  sizeLabel: _formatSize(comicResult.bytes.length),
                  savingToPhone: _savingToPhone,
                  savingToVault: _savingToVault,
                  savedToVault: _savedToVault,
                  onSavePhone: () => _saveComicToPhone(comicResult),
                  onSaveVault: () => _saveComicToVault(comicResult),
                  onShare: () => Printing.sharePdf(
                    bytes: comicResult.bytes,
                    filename: comicResult.filename,
                  ),
                ),
                const SizedBox(height: 18),
              ],

              if (result != null) ...[
                _ResultCard(
                  result: result,
                  sizeLabel: _formatSize(
                    result.files.fold<int>(0, (s, f) => s + f.bytes.length),
                  ),
                  savingToPhone: _savingToPhone,
                  savingToVault: _savingToVault,
                  savedToVault: _savedToVault,
                  onSavePhone: () => _saveToPhone(result),
                  onSaveVault: () => _saveToVault(result),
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
                icon: Icons.menu_book_rounded,
                iconColor: const Color(0xFFEC4899),
                title: 'Manga / Cómic (CBZ / ZIP) → PDF',
                subtitle: 'Sin pérdida • Portada, dedicatoria y A5/A4 para imprimir',
                onTap: _runComicToPdf,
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

class _ComicResultCard extends StatelessWidget {
  const _ComicResultCard({
    required this.result,
    required this.sizeLabel,
    required this.savingToPhone,
    required this.savingToVault,
    required this.savedToVault,
    required this.onSavePhone,
    required this.onSaveVault,
    required this.onShare,
  });

  final ComicPdfResult result;
  final String sizeLabel;
  final bool savingToPhone;
  final bool savingToVault;
  final bool savedToVault;
  final VoidCallback onSavePhone;
  final VoidCallback onSaveVault;
  final VoidCallback onShare;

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
              Icon(Icons.menu_book_rounded, color: colors.success, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Manga PDF imprimible listo',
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
            result.filename,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            '${result.pageCount} páginas • ${result.pageModeLabel}',
            style: textTheme.labelMedium,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size.fromHeight(42),
                  ),
                  onPressed: savingToPhone ? null : onSavePhone,
                  icon: savingToPhone
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onAccent,
                          ),
                        )
                      : const Icon(Icons.download_rounded, size: 18),
                  label: Text(
                    savingToPhone ? 'Guardando...' : 'En teléfono',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size.fromHeight(42),
                    foregroundColor: savedToVault ? colors.success : null,
                    side: savedToVault
                        ? BorderSide(color: colors.success)
                        : null,
                  ),
                  onPressed:
                      (savingToVault || savedToVault) ? null : onSaveVault,
                  icon: savingToVault
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          savedToVault
                              ? Icons.check_circle_outline_rounded
                              : Icons.folder_special_outlined,
                          size: 18,
                        ),
                  label: Text(
                    savedToVault ? 'En Bóveda ✓' : 'En Bóveda',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(40),
              ),
              onPressed: onShare,
              icon: const Icon(Icons.ios_share_rounded, size: 17),
              label: const Text('Abrir / Compartir PDF'),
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
    required this.savingToPhone,
    required this.savingToVault,
    required this.savedToVault,
    required this.onSavePhone,
    required this.onSaveVault,
    required this.onShare,
    this.onOpenCanva,
  });

  final ConversionJobResult result;
  final String sizeLabel;
  final bool savingToPhone;
  final bool savingToVault;
  final bool savedToVault;
  final VoidCallback onSavePhone;
  final VoidCallback onSaveVault;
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
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size.fromHeight(42),
                  ),
                  onPressed: savingToPhone ? null : onSavePhone,
                  icon: savingToPhone
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onAccent,
                          ),
                        )
                      : const Icon(Icons.download_rounded, size: 18),
                  label: Text(
                    savingToPhone ? 'Guardando...' : 'En teléfono',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size.fromHeight(42),
                    foregroundColor: savedToVault ? colors.success : null,
                    side: savedToVault
                        ? BorderSide(color: colors.success)
                        : null,
                  ),
                  onPressed:
                      (savingToVault || savedToVault) ? null : onSaveVault,
                  icon: savingToVault
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          savedToVault
                              ? Icons.check_circle_outline_rounded
                              : Icons.folder_special_outlined,
                          size: 18,
                        ),
                  label: Text(
                    savedToVault ? 'En Bóveda ✓' : 'En Bóveda',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size.fromHeight(40),
                  ),
                  onPressed: onShare,
                  icon: const Icon(Icons.ios_share_rounded, size: 17),
                  label: Text(
                    result.isPdf ? 'Abrir / Compartir' : 'Compartir',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (onOpenCanva != null) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF8B5CF6),
                      side: const BorderSide(color: Color(0xFF8B5CF6)),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size.fromHeight(40),
                    ),
                    onPressed: onOpenCanva,
                    icon: const Icon(Icons.brush_outlined, size: 17),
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
              'Tip Canva: pulsa "Editar en Canva" y elige la app de Canva (o impórtalo en canva.com) para mover cada texto y logo por separado.',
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
