import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../inventory/models/inventory_item.dart';
import '../inventory/providers/inventory_provider.dart';
import '../settings/providers/preferences_provider.dart';
import 'models/count_record.dart';
import 'providers/count_history_provider.dart';
import 'services/gemini_vision_counter.dart';
import 'services/object_counter_engine.dart';

const String _defaultAuraCloudUrl =
    'https://aurascanoficial.netlify.app/.netlify/functions/aura-count';
const String _envAuraCloudUrl =
    String.fromEnvironment('AURA_COUNT_URL', defaultValue: '');
const String _envAuraCloudToken =
    String.fromEnvironment('AURA_APP_TOKEN', defaultValue: '');

const List<String> _quickMaterialChips = [
  'Madera',
  'Tubos',
  'Burbujeros',
  'Frascos',
  'Cajas',
  'Lapiceros',
  'Caramelos',
];

enum _CountToolMode {
  touch,
  zone,
  manual,
}

class CountScreen extends ConsumerStatefulWidget {
  const CountScreen({
    super.key,
    this.initialRecoveredBytes,
  });

  final Uint8List? initialRecoveredBytes;

  @override
  ConsumerState<CountScreen> createState() => _CountScreenState();
}

class _CountScreenState extends ConsumerState<CountScreen>
    with WidgetsBindingObserver {
  final ImagePicker _picker = ImagePicker();
  final TransformationController _transformController =
      TransformationController();
  final TextEditingController _targetController = TextEditingController();

  Uint8List? _imageBytes;
  ui.Image? _decodedImage;
  List<CountPin> _pins = const [];
  final List<List<CountPin>> _history = [];

  _CountToolMode _mode = _CountToolMode.touch;
  bool _massiveMode = false;
  Offset? _lastSampleNorm;
  Rect? _zoneNorm;
  Offset? _dragStartNorm;

  String _detectedLabel = '';
  String _aiNotes = '';
  String _lastEngineLabel = '';
  int _lastElapsedMs = 0;
  int _activeRequestId = 0;
  bool _detecting = false;
  bool _exporting = false;
  bool _savingRecord = false;
  bool _checkingLostData = false;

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _targetController.addListener(_onTargetChanged);
    final initial = widget.initialRecoveredBytes;
    if (initial != null && initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _applyPickedBytes(initial);
      });
    } else {
      _recoverLostCameraImage();
    }
  }

  void _onTargetChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _imageBytes == null) {
      _recoverLostCameraImage();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _targetController.removeListener(_onTargetChanged);
    _decodedImage?.dispose();
    _transformController.dispose();
    _targetController.dispose();
    super.dispose();
  }

  Future<void> _recoverLostCameraImage() async {
    if (kIsWeb || _checkingLostData) return;
    _checkingLostData = true;
    try {
      final lost = await _picker.retrieveLostData();
      if (!mounted || lost.isEmpty) return;
      final file = lost.file;
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      await _applyPickedBytes(bytes);
    } catch (_) {
    } finally {
      _checkingLostData = false;
    }
  }

  Future<void> _applyPickedBytes(Uint8List bytes) async {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(bytes, completer.complete);
    final img = await completer.future;
    if (!mounted) {
      img.dispose();
      return;
    }

    _activeRequestId++;
    _decodedImage?.dispose();
    _transformController.value = Matrix4.identity();
    setState(() {
      _imageBytes = bytes;
      _decodedImage = img;
      _mode = _CountToolMode.touch;
      _pins = const [];
      _history.clear();
      _lastSampleNorm = null;
      _zoneNorm = null;
      _dragStartNorm = null;
      _detectedLabel = '';
      _aiNotes = '';
      _lastEngineLabel = '';
      _lastElapsedMs = 0;
      _detecting = false;
    });
  }

  void _pushHistory() {
    _history.add(List<CountPin>.from(_pins));
    if (_history.length > 25) _history.removeAt(0);
  }

  void _cancelActiveDetection() {
    _activeRequestId++;
    if (mounted) setState(() => _detecting = false);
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
          title: const Text('Motor AURA Cloud v5'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Motor 100 % online por puntos rápidos + cuadrícula masiva 2×2. Si no tienes señal, la app te ofrece conteo Offline automático.',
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

  Future<void> _pickPhoto({required bool fromCamera}) async {
    try {
      final picked = await _picker.pickImage(
        source: fromCamera ? ImageSource.camera : ImageSource.gallery,
        imageQuality: 80,
        maxWidth: 1400,
        maxHeight: 1400,
      );
      if (picked == null) {
        if (fromCamera) await _recoverLostCameraImage();
        return;
      }
      final bytes = await picked.readAsBytes();
      if (!mounted || bytes.isEmpty) return;
      await _applyPickedBytes(bytes);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo cargar la foto: $e')),
      );
    }
  }

  Future<void> _showOfflineFallbackDialog({Offset? sampleNorm}) async {
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.wifi_off_rounded, color: Color(0xFFF59E0B)),
            SizedBox(width: 8),
            Expanded(child: Text('Sin conexión a internet')),
          ],
        ),
        content: const Text(
          'No se pudo contactar a AURA Cloud. ¿Qué prefieres hacer ahora?\n\n'
          '• Conteo Offline (Local): calcula en tu celular al instante para que afines tocando (+1 / -1).\n'
          '• Guardar pendiente: archiva esta foto en tu historial para contarla con IA apenas vuelva la señal.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'pending'),
            child: const Text('Guardar pendiente'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(dialogContext, 'offline'),
            icon: const Icon(Icons.memory_rounded, size: 18),
            label: const Text('Contar Offline'),
          ),
        ],
      ),
    );

    if (!mounted || action == null) return;
    if (action == 'offline') {
      await _runLocalOfflineCount(sampleNorm: sampleNorm);
    } else if (action == 'pending') {
      final name = _targetController.text.trim().isNotEmpty
          ? '[Pendiente IA] ${_targetController.text.trim()}'
          : '[Pendiente IA] Conteo offline';
      await _saveRecordToHistory(label: name, forceModeLabel: 'Pendiente IA');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Foto guardada en Historial como "$name".')),
      );
    }
  }

  Future<void> _runCloudCount({Offset? sampleNorm}) async {
    final bytes = _imageBytes;
    if (bytes == null || _detecting) return;

    final prefs = ref.read(preferencesProvider);
    final reqId = ++_activeRequestId;

    setState(() {
      _detecting = true;
      if (sampleNorm != null) _lastSampleNorm = sampleNorm;
    });

    try {
      final result = await GeminiVisionCounter.countObjects(
        bytes: bytes,
        cloudUrl: _effectiveCloudUrl(prefs),
        cloudToken: _effectiveCloudToken(prefs),
        model: prefs.geminiVisionModel.contains('2.5-pro')
            ? 'gemini-3.8-flash'
            : prefs.geminiVisionModel,
        targetDescription: _targetController.text.trim(),
        sampleX: sampleNorm?.dx,
        sampleY: sampleNorm?.dy,
        cropRect: _zoneNorm,
        massive: _massiveMode,
      ).timeout(const Duration(seconds: 24));

      if (!mounted || reqId != _activeRequestId) return;
      _pushHistory();
      HapticFeedback.mediumImpact();
      setState(() {
        _pins = result.pins;
        _detectedLabel = result.detectedLabel;
        _aiNotes = result.notes;
        _lastEngineLabel = result.modelUsed;
        _lastElapsedMs = result.elapsedMs;
      });
    } on VisionNetworkException {
      if (!mounted || reqId != _activeRequestId) return;
      setState(() => _detecting = false);
      await _showOfflineFallbackDialog(sampleNorm: sampleNorm);
      return;
    } catch (e) {
      if (!mounted || reqId != _activeRequestId) return;
      final msg = e.toString().replaceFirst('Exception: ', '');
      if (msg.contains('401') || msg.toLowerCase().contains('token')) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Token inválido. Verifica tu App Token en la nube superior.'),
          ),
        );
        setState(() => _detecting = false);
        await _openCloudConfigDialog();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg)),
      );
    } finally {
      if (mounted && reqId == _activeRequestId) {
        setState(() => _detecting = false);
      }
    }
  }

  Future<void> _runLocalOfflineCount({Offset? sampleNorm}) async {
    final bytes = _imageBytes;
    if (bytes == null || _detecting) return;

    final reqId = ++_activeRequestId;
    setState(() {
      _detecting = true;
      if (sampleNorm != null) _lastSampleNorm = sampleNorm;
    });

    try {
      final List<CountPin> detected;
      if (sampleNorm != null) {
        detected = await ObjectCounterEngine.detectSimilarToSample(
          bytes: bytes,
          sampleX: sampleNorm.dx,
          sampleY: sampleNorm.dy,
          sensitivity: 0.48,
        );
      } else {
        detected = await ObjectCounterEngine.autoDetect(
          bytes: bytes,
          sensitivity: 0.45,
        );
      }
      if (!mounted || reqId != _activeRequestId) return;
      final zone = _zoneNorm;
      final scoped = zone == null
          ? detected
          : detected
              .where((p) => zone.contains(Offset(p.x, p.y)))
              .toList();

      _pushHistory();
      HapticFeedback.lightImpact();
      setState(() {
        _pins = scoped;
        _detectedLabel = _targetController.text.trim().isNotEmpty
            ? _targetController.text.trim()
            : 'Conteo Offline';
        _aiNotes = 'Motor local sin internet · Toca para ajustar (+1 / -1).';
        _lastEngineLabel = 'Offline local';
        _lastElapsedMs = 0;
      });
    } finally {
      if (mounted && reqId == _activeRequestId) {
        setState(() => _detecting = false);
      }
    }
  }

  void _handleImageTap(Offset localPos, Size boxSize) {
    if (_detecting || boxSize.width <= 0 || boxSize.height <= 0) return;
    if (_mode == _CountToolMode.zone) return;

    final nx = (localPos.dx / boxSize.width).clamp(0.0, 1.0);
    final ny = (localPos.dy / boxSize.height).clamp(0.0, 1.0);

    // En modo Tocar, el primer toque elige el objeto y dispara el conteo
    if (_mode == _CountToolMode.touch && _lastSampleNorm == null) {
      if (_zoneNorm != null && !_zoneNorm!.contains(Offset(nx, ny))) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Toca un objeto DENTRO del recuadro azul, o borra la zona.'),
          ),
        );
        return;
      }
      HapticFeedback.selectionClick();
      _runCloudCount(sampleNorm: Offset(nx, ny));
      return;
    }

    // Ajuste táctil (+1 / -1)
    final zoom = math.max(1.0, _transformController.value.getMaxScaleOnAxis());
    final hitRadiusPx = 22.0 / zoom;
    int? hitIdx;
    var bestDist = hitRadiusPx;

    for (var i = 0; i < _pins.length; i++) {
      final px = _pins[i].x * boxSize.width;
      final py = _pins[i].y * boxSize.height;
      final d = (Offset(px, py) - localPos).distance;
      if (d < bestDist) {
        bestDist = d;
        hitIdx = i;
      }
    }

    _pushHistory();
    if (hitIdx != null) {
      HapticFeedback.lightImpact();
      final next = List<CountPin>.from(_pins)..removeAt(hitIdx);
      setState(() => _pins = next);
    } else {
      HapticFeedback.selectionClick();
      final next = List<CountPin>.from(_pins)
        ..add(CountPin(x: nx, y: ny, isAuto: false));
      setState(() => _pins = next);
    }
  }

  void _onZonePanStart(DragStartDetails details, Size size) {
    if (_mode != _CountToolMode.zone || _detecting) return;
    final p = Offset(
      (details.localPosition.dx / size.width).clamp(0.0, 1.0),
      (details.localPosition.dy / size.height).clamp(0.0, 1.0),
    );
    setState(() {
      _dragStartNorm = p;
      _zoneNorm = Rect.fromPoints(p, p);
      _lastSampleNorm = null;
    });
  }

  void _onZonePanUpdate(DragUpdateDetails details, Size size) {
    if (_mode != _CountToolMode.zone || _dragStartNorm == null || _detecting) {
      return;
    }
    final cur = Offset(
      (details.localPosition.dx / size.width).clamp(0.0, 1.0),
      (details.localPosition.dy / size.height).clamp(0.0, 1.0),
    );
    setState(() {
      _zoneNorm = Rect.fromPoints(_dragStartNorm!, cur);
    });
  }

  void _onZonePanEnd(DragEndDetails details) {
    if (_mode != _CountToolMode.zone) return;
    final z = _zoneNorm;
    _dragStartNorm = null;
    if (z == null || z.width < 0.06 || z.height < 0.06) {
      setState(() => _zoneNorm = null);
      return;
    }
    HapticFeedback.selectionClick();
    // Pasa automáticamente a modo Tocar para que el usuario elija un objeto adentro o pulse Contar zona
    setState(() => _mode = _CountToolMode.touch);
  }

  void _resetForNewTouch() {
    HapticFeedback.selectionClick();
    if (_pins.isNotEmpty) _pushHistory();
    setState(() {
      _mode = _CountToolMode.touch;
      _lastSampleNorm = null;
      _pins = const [];
      _detectedLabel = '';
      _aiNotes = '';
      _lastElapsedMs = 0;
    });
  }

  void _undo() {
    if (_history.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _pins = _history.removeLast());
  }

  void _clearPins() {
    if (_pins.isEmpty && _lastSampleNorm == null && _zoneNorm == null) return;
    _pushHistory();
    HapticFeedback.mediumImpact();
    setState(() {
      _pins = const [];
      _lastSampleNorm = null;
      _zoneNorm = null;
      _detectedLabel = '';
      _aiNotes = '';
      _lastElapsedMs = 0;
    });
  }

  Future<CountRecord> _saveRecordToHistory({
    required String label,
    String linkedInventoryId = '',
    String linkedInventoryName = '',
    String? forceModeLabel,
  }) async {
    final bytes = _imageBytes;
    var thumbB64 = '';
    if (bytes != null) {
      try {
        thumbB64 = await GeminiVisionCounter.buildThumbnailBase64(bytes);
      } catch (_) {}
    }

    final now = DateTime.now();
    final record = CountRecord(
      id: 'cnt_${now.microsecondsSinceEpoch}',
      label: label.trim().isNotEmpty ? label.trim() : 'Conteo visual',
      totalCount: _pins.length,
      modeLabel: forceModeLabel ??
          (_lastEngineLabel.isNotEmpty
              ? _lastEngineLabel
              : (_mode == _CountToolMode.manual ? 'Manual' : 'AURA COUNT v5')),
      pins: List<CountPin>.from(_pins),
      createdAt: now,
      linkedInventoryId: linkedInventoryId,
      linkedInventoryName: linkedInventoryName,
      thumbnailBase64: thumbB64,
    );

    return ref.read(countHistoryProvider.notifier).saveRecord(record);
  }

  Future<void> _quickSaveOnlyToHistory() async {
    if (_savingRecord || _pins.isEmpty) return;
    final defaultLabel = _detectedLabel.isNotEmpty
        ? _detectedLabel
        : (_targetController.text.trim().isNotEmpty
            ? _targetController.text.trim()
            : 'Conteo de objetos');
    final labelCtrl = TextEditingController(text: defaultLabel);

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Guardar en Historial de Conteos'),
        content: TextField(
          controller: labelCtrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Nombre o referencia del conteo',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Guardar (${_pins.length})'),
          ),
        ],
      ),
    );

    final label = labelCtrl.text.trim();
    labelCtrl.dispose();

    if (ok != true || !mounted) return;
    setState(() => _savingRecord = true);
    try {
      await _saveRecordToHistory(label: label);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Conteo "${label.isEmpty ? defaultLabel : label}" (${_pins.length}) guardado.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _savingRecord = false);
    }
  }

  Future<void> _showInventorySavedDialog({
    required String itemName,
    required int finalQty,
    required String unit,
  }) async {
    final openInventory = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.check_circle_rounded, color: Color(0xFF10B981)),
            SizedBox(width: 8),
            Expanded(child: Text('Guardado en Inventario')),
          ],
        ),
        content: Text(
          'Producto: $itemName\n'
          'Stock registrado: $finalQty $unit\n\n'
          'El registro también quedó archivado en tu Historial de Conteos.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Seguir contando'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.inventory_2_outlined, size: 18),
            label: const Text('Ver en Inventario'),
          ),
        ],
      ),
    );

    if (openInventory == true && mounted) {
      context.push('/inventory');
    }
  }

  Future<void> _sendToInventory() async {
    final count = _pins.length;
    if (count == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Marca al menos 1 objeto antes de enviar al inventario.'),
        ),
      );
      return;
    }

    final items = ref.read(inventoryProvider);
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        final colors = sheetContext.auraColors;
        final textTheme = Theme.of(sheetContext).textTheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.inventory_2_outlined, color: colors.accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Enviar $count unidades a AURA INVENTORY',
                        style: textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: colors.accent.withAlpha(26),
                    child: Icon(Icons.add_box_outlined, color: colors.accent),
                  ),
                  title: const Text('Crear nuevo producto con este conteo'),
                  subtitle: Text('Stock inicial: $count unidades'),
                  onTap: () => Navigator.pop(sheetContext, '__new__'),
                ),
                if (items.isNotEmpty) ...[
                  const Divider(height: 16),
                  Text(
                    'O actualizar un producto existente:',
                    style: textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: items.length,
                      itemBuilder: (_, index) {
                        final item = items[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.widgets_outlined),
                          title: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            'Stock actual: ${item.quantity} ${item.unit}',
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: colors.textSecondary,
                          ),
                          onTap: () => Navigator.pop(sheetContext, item.id),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );

    if (choice == null || !mounted) return;
    if (choice == '__new__') {
      await _createNewInventoryFromCount(count);
      return;
    }

    InventoryItem? target;
    for (final it in items) {
      if (it.id == choice) {
        target = it;
        break;
      }
    }
    if (target == null) return;

    final mode = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(target!.name),
        content: Text(
          'Stock actual: ${target.quantity} ${target.unit}.\n'
          'Conteo visual detectado: $count ${target.unit}.\n\n'
          '¿Cómo deseas aplicar este conteo?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'add'),
            child: Text('Sumar (+$count)'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, 'replace'),
            child: Text('Fijar en $count'),
          ),
        ],
      ),
    );

    if (mode == null || !mounted) return;
    final finalQty = mode == 'add' ? (target.quantity + count) : count;

    if (mode == 'add') {
      await ref.read(inventoryProvider.notifier).adjustQuantity(target.id, count);
    } else if (mode == 'replace') {
      await ref.read(inventoryProvider.notifier).saveItem(
            existingId: target.id,
            code: target.code,
            name: target.name,
            category: target.category,
            quantity: count,
            minStock: target.minStock,
            unitPrice: target.unitPrice,
            unit: target.unit,
            notes: target.notes,
          );
    }

    await _saveRecordToHistory(
      label: target.name,
      linkedInventoryId: target.id,
      linkedInventoryName: target.name,
    );

    if (!mounted) return;
    await _showInventorySavedDialog(
      itemName: target.name,
      finalQty: finalQty,
      unit: target.unit,
    );
  }

  Future<void> _createNewInventoryFromCount(int count) async {
    final defaultName = _detectedLabel.isNotEmpty
        ? _detectedLabel
        : _targetController.text.trim();
    final nameCtrl = TextEditingController(text: defaultName);
    final codeCtrl = TextEditingController();
    final priceCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Nuevo ítem desde AURA COUNT'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Nombre del producto / insumo *',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: codeCtrl,
              decoration: const InputDecoration(
                labelText: 'Código / SKU (opcional)',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: priceCtrl,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Precio unitario (opcional)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(dialogContext, true);
            },
            child: Text('Guardar ($count und)'),
          ),
        ],
      ),
    );

    final nameText = nameCtrl.text.trim();
    final codeText = codeCtrl.text.trim();
    final priceText = priceCtrl.text.trim();
    nameCtrl.dispose();
    codeCtrl.dispose();
    priceCtrl.dispose();

    if (confirmed == true && nameText.isNotEmpty && mounted) {
      final price = double.tryParse(priceText.replaceAll(',', '.')) ?? 0.0;
      final created = await ref.read(inventoryProvider.notifier).saveItem(
            code: codeText,
            name: nameText,
            category: 'Productos',
            quantity: count,
            minStock: 5,
            unitPrice: price,
            unit: 'und',
            notes: 'Contabilizado con AURA COUNT',
          );
      await _saveRecordToHistory(
        label: created.name,
        linkedInventoryId: created.id,
        linkedInventoryName: created.name,
      );
      if (!mounted) return;
      await _showInventorySavedDialog(
        itemName: created.name,
        finalQty: created.quantity,
        unit: created.unit,
      );
    }
  }

  Future<Uint8List?> _renderAnnotatedPng() async {
    final img = _decodedImage;
    if (img == null) return null;

    final imgW = img.width.toDouble();
    final imgH = img.height.toDouble();
    const maxOut = 1600.0;
    final scale = math.min(1.0, maxOut / math.max(imgW, imgH));
    final drawW = (imgW * scale).round();
    final drawH = (imgH * scale).round();
    final footerH = math.max(58, (drawW * 0.065).round());
    final totalH = drawH + footerH;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, imgW, imgH),
      Rect.fromLTWH(0, 0, drawW.toDouble(), drawH.toDouble()),
      Paint()..filterQuality = FilterQuality.high,
    );

    if (_zoneNorm != null) {
      final zr = Rect.fromLTRB(
        _zoneNorm!.left * drawW,
        _zoneNorm!.top * drawH,
        _zoneNorm!.right * drawW,
        _zoneNorm!.bottom * drawH,
      );
      canvas.drawRect(
        zr,
        Paint()
          ..color = const Color(0xFF00A8FF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0,
      );
    }

    final radius = (math.min(drawW, drawH) * 0.020).clamp(11.0, 24.0);
    for (var i = 0; i < _pins.length; i++) {
      final pin = _pins[i];
      final center = Offset(pin.x * drawW, pin.y * drawH);
      final fillColor =
          pin.isAuto ? const Color(0xFF00A8FF) : const Color(0xFF10B981);

      canvas.drawCircle(
        center + const Offset(0, 2),
        radius + 1.5,
        Paint()..color = Colors.black.withAlpha(130),
      );
      canvas.drawCircle(center, radius, Paint()..color = fillColor);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2.0, radius * 0.14),
      );

      final tp = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            color: Colors.white,
            fontSize: radius * 0.92,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5),
      );
    }

    final footerRect = Rect.fromLTWH(
      0,
      drawH.toDouble(),
      drawW.toDouble(),
      footerH.toDouble(),
    );
    canvas.drawRect(footerRect, Paint()..color = const Color(0xFF0B1220));

    final now = DateTime.now();
    final stamp =
        '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    final titleLabel = _detectedLabel.isNotEmpty
        ? 'AURA COUNT • $_detectedLabel: ${_pins.length} und'
        : 'AURA COUNT • TOTAL: ${_pins.length} unidades';

    final titlePainter = TextPainter(
      text: TextSpan(
        text: titleLabel,
        style: TextStyle(
          color: Colors.white,
          fontSize: footerH * 0.32,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    titlePainter.paint(
      canvas,
      Offset(20, drawH + (footerH - titlePainter.height) * 0.5),
    );

    final datePainter = TextPainter(
      text: TextSpan(
        text: stamp,
        style: TextStyle(
          color: Colors.white70,
          fontSize: footerH * 0.25,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    datePainter.paint(
      canvas,
      Offset(
        drawW - datePainter.width - 20,
        drawH + (footerH - datePainter.height) * 0.5,
      ),
    );

    final picture = recorder.endRecording();
    final rendered = await picture.toImage(drawW, totalH);
    try {
      final byteData = await rendered.toByteData(
        format: ui.ImageByteFormat.png,
      );
      return byteData?.buffer.asUint8List();
    } finally {
      rendered.dispose();
    }
  }

  Future<void> _exportEvidence({required bool asPdf}) async {
    if (_exporting || _decodedImage == null) return;
    setState(() => _exporting = true);
    try {
      final pngBytes = await _renderAnnotatedPng();
      if (pngBytes == null) return;

      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';

      if (asPdf) {
        final doc = pw.Document(
          title: 'AURA COUNT Evidencia',
          creator: 'AURA SCAN',
        );
        final memImg = pw.MemoryImage(pngBytes);
        doc.addPage(
          pw.Page(
            pageFormat: PdfPageFormat.a4,
            margin: const pw.EdgeInsets.all(24),
            build: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'AURA COUNT — Evidencia auditada de conteo',
                  style: pw.TextStyle(
                    fontSize: 15,
                    fontWeight: pw.FontWeight.bold,
                    color: PdfColors.blue900,
                  ),
                ),
                pw.SizedBox(height: 4),
                pw.Text(
                  '${_detectedLabel.isNotEmpty ? '$_detectedLabel • ' : ''}Total contabilizado: ${_pins.length} unidades',
                  style: const pw.TextStyle(fontSize: 12),
                ),
                pw.SizedBox(height: 14),
                pw.Expanded(
                  child: pw.Center(
                    child: pw.Image(memImg, fit: pw.BoxFit.contain),
                  ),
                ),
              ],
            ),
          ),
        );
        final pdfBytes = await doc.save();
        await Printing.sharePdf(
          bytes: pdfBytes,
          filename: 'AURA_COUNT_$stamp.pdf',
        );
      } else {
        await Share.shareXFiles(
          [
            XFile.fromData(
              pngBytes,
              mimeType: 'image/png',
              name: 'AURA_COUNT_$stamp.png',
            ),
          ],
          text: 'Conteo AURA COUNT: ${_pins.length} unidades',
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al exportar evidencia: $e')),
      );
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _buildLandingView(
    AppPreferences prefs,
    List<CountRecord> records,
    Color accent,
  ) {
    final hasToken = _effectiveCloudToken(prefs).isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
      children: [
        Material(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: _openCloudConfigDialog,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (hasToken ? const Color(0xFF10B981) : accent)
                      .withAlpha(150),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: (hasToken ? const Color(0xFF10B981) : accent)
                          .withAlpha(32),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.cloud_done_rounded,
                      color: hasToken ? const Color(0xFF34D399) : accent,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hasToken
                              ? 'AURA Cloud v5 · Rápido + Masivo'
                              : 'AURA Cloud v5 listo (agrega tu App Token)',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Puntos rápidos 2–4s, recorte de zona, cuadrícula 2×2 y respaldo Offline.',
                          style: TextStyle(color: Colors.white70, fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: Colors.white54),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF0B1220),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF1E293B)),
          ),
          child: Column(
            children: [
              Container(
                width: 62,
                height: 62,
                decoration: BoxDecoration(
                  color: accent.withAlpha(28),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: accent.withAlpha(110)),
                ),
                child: Icon(Icons.grid_view_rounded, size: 32, color: accent),
              ),
              const SizedBox(height: 14),
              const Text(
                'Conteo rápido y masivo',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Toma la foto, encierra la pila (madera, tubos, cajas) o toca 1 unidad. Activa "Masivo" para lotes grandes de 50+ piezas.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),
              if (!kIsWeb) ...[
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                    onPressed: () => _pickPhoto(fromCamera: true),
                    icon: const Icon(Icons.camera_alt_rounded),
                    label: const Text('Tomar foto para contar'),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white24),
                        minimumSize: const Size.fromHeight(44),
                      ),
                      onPressed: () => _pickPhoto(fromCamera: false),
                      icon: const Icon(Icons.photo_library_outlined, size: 18),
                      label: const Text('Galería', maxLines: 1),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: accent,
                        side: BorderSide(color: accent.withAlpha(130)),
                        minimumSize: const Size.fromHeight(44),
                      ),
                      onPressed: () => context.push('/inventory'),
                      icon: const Icon(Icons.inventory_2_outlined, size: 18),
                      label: const Text(
                        'Ir a Inventario',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Historial de conteos',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '${records.length} ${records.length == 1 ? 'registro' : 'registros'}',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (records.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF0B1220),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF1E293B)),
            ),
            child: const Text(
              'Aquí aparecerán tus conteos guardados y fotos pendientes offline.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white60, fontSize: 12.5),
            ),
          )
        else
          Column(
            children: records.map((rec) {
              Uint8List? thumbBytes;
              if (rec.thumbnailBase64.isNotEmpty) {
                try {
                  thumbBytes = base64Decode(rec.thumbnailBase64);
                } catch (_) {}
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B1220),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF1E293B)),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: thumbBytes != null
                            ? Image.memory(
                                thumbBytes,
                                width: 52,
                                height: 52,
                                fit: BoxFit.cover,
                              )
                            : Container(
                                width: 52,
                                height: 52,
                                color: const Color(0xFF162033),
                                child: Icon(Icons.image_outlined, color: accent),
                              ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rec.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${rec.formattedDate} • ${rec.modeLabel}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 11,
                              ),
                            ),
                            if (rec.isLinkedToInventory) ...[
                              const SizedBox(height: 4),
                              GestureDetector(
                                onTap: () => context.push('/inventory'),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color:
                                        const Color(0xFF10B981).withAlpha(32),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'En Inventario: ${rec.linkedInventoryName} →',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Color(0xFF34D399),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withAlpha(30),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: accent.withAlpha(140)),
                        ),
                        child: Text(
                          '${rec.totalCount}',
                          style: GoogleFonts.robotoMono(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Eliminar registro',
                        onPressed: () => ref
                            .read(countHistoryProvider.notifier)
                            .deleteRecord(rec.id),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          color: Colors.white38,
                          size: 19,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final prefs = ref.watch(preferencesProvider);
    final records = ref.watch(countHistoryProvider);
    final accent =
        colors.isExecutiveGold ? colors.accent : const Color(0xFF00A8FF);
    final img = _decodedImage;
    final targetText = _targetController.text.trim();
    final elapsedText =
        _lastElapsedMs > 0 ? '${(_lastElapsedMs / 1000).toStringAsFixed(1)}s' : '';

    final bannerTitle = switch (_mode) {
      _CountToolMode.zone => 'Dibuja un recuadro sobre la pila que quieres contar',
      _CountToolMode.touch => _zoneNorm != null
          ? 'Zona aislada · Toca 1 objeto adentro o pulsa "Contar"'
          : (targetText.isNotEmpty
              ? 'Toca 1 "$targetText" en la foto para contar'
              : 'Toca el objeto que quieres contar'),
      _CountToolMode.manual => 'Manual · Toca cada unidad (+1) o un pin (-1)',
    };

    final showFloatingGuide =
        !_detecting &&
        ((_mode == _CountToolMode.zone) ||
            (_mode == _CountToolMode.touch && _lastSampleNorm == null && _pins.isEmpty));

    return Scaffold(
      backgroundColor: const Color(0xFF070B12),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0B1220),
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        title: const Text('AURA COUNT'),
        actions: [
          IconButton(
            tooltip: 'Configurar AURA Cloud',
            onPressed: _openCloudConfigDialog,
            icon: Icon(
              Icons.cloud_done_outlined,
              color: _effectiveCloudToken(prefs).isNotEmpty
                  ? const Color(0xFF34D399)
                  : Colors.amberAccent,
            ),
          ),
          if (_imageBytes != null) ...[
            IconButton(
              tooltip: 'Deshacer',
              onPressed: _history.isEmpty ? null : _undo,
              icon: const Icon(Icons.undo_rounded),
            ),
            IconButton(
              tooltip: 'Limpiar todo',
              onPressed: (_pins.isEmpty && _zoneNorm == null && _lastSampleNorm == null)
                  ? null
                  : _clearPins,
              icon: const Icon(Icons.cleaning_services_outlined),
            ),
            PopupMenuButton<String>(
              tooltip: 'Más opciones',
              icon: _exporting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.more_vert_rounded),
              onSelected: (value) {
                if (value == 'offline_now') {
                  _runLocalOfflineCount(sampleNorm: _lastSampleNorm);
                }
                if (value == 'png') _exportEvidence(asPdf: false);
                if (value == 'pdf') _exportEvidence(asPdf: true);
                if (value == 'inventory') context.push('/inventory');
                if (value == 'camera') _pickPhoto(fromCamera: true);
                if (value == 'gallery') _pickPhoto(fromCamera: false);
                if (value == 'close_photo') {
                  _activeRequestId++;
                  setState(() {
                    _detecting = false;
                    _imageBytes = null;
                    _decodedImage?.dispose();
                    _decodedImage = null;
                    _pins = const [];
                    _zoneNorm = null;
                    _lastSampleNorm = null;
                    _detectedLabel = '';
                    _aiNotes = '';
                    _lastElapsedMs = 0;
                  });
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(
                  value: 'offline_now',
                  child: Text('Contar sin internet (Motor Offline)'),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'png',
                  child: Text('Compartir foto con números (PNG)'),
                ),
                const PopupMenuItem(
                  value: 'pdf',
                  child: Text('Exportar informe (PDF)'),
                ),
                const PopupMenuItem(
                  value: 'inventory',
                  child: Text('Abrir AURA INVENTORY'),
                ),
                const PopupMenuDivider(),
                if (!kIsWeb)
                  const PopupMenuItem(
                    value: 'camera',
                    child: Text('Tomar otra foto'),
                  ),
                const PopupMenuItem(
                  value: 'gallery',
                  child: Text('Cargar foto de galería'),
                ),
                const PopupMenuItem(
                  value: 'close_photo',
                  child: Text('Volver al historial'),
                ),
              ],
            ),
          ],
        ],
      ),
      body: img == null
          ? _buildLandingView(prefs, records, accent)
          : Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  color: const Color(0xFF0B1220),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withAlpha(32),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: accent),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${_pins.length}',
                              style: GoogleFonts.robotoMono(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              _pins.length == 1 ? 'unidad' : 'unidades',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_detectedLabel.isNotEmpty)
                              Wrap(
                                spacing: 6,
                                runSpacing: 3,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Text(
                                    _detectedLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (elapsedText.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF10B981).withAlpha(38),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        elapsedText,
                                        style: const TextStyle(
                                          color: Color(0xFF34D399),
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  if (_massiveMode)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF59E0B).withAlpha(38),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: const Text(
                                        'MASIVO 2×2',
                                        style: TextStyle(
                                          color: Color(0xFFFBBF24),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            Text(
                              _aiNotes.isNotEmpty
                                  ? _aiNotes
                                  : 'Toca la foto para sumar (+1) o sobre un número para quitar (-1).',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                                height: 1.25,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: InteractiveViewer(
                          transformationController: _transformController,
                          panEnabled: _mode != _CountToolMode.zone,
                          scaleEnabled: _mode != _CountToolMode.zone,
                          minScale: 1.0,
                          maxScale: 5.0,
                          boundaryMargin: const EdgeInsets.all(24),
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: AspectRatio(
                                aspectRatio: img.width / img.height,
                                child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final size = Size(
                                      constraints.maxWidth,
                                      constraints.maxHeight,
                                    );
                                    return GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTapUp: (details) => _handleImageTap(
                                        details.localPosition,
                                        size,
                                      ),
                                      onPanStart: _mode == _CountToolMode.zone
                                          ? (d) => _onZonePanStart(d, size)
                                          : null,
                                      onPanUpdate: _mode == _CountToolMode.zone
                                          ? (d) => _onZonePanUpdate(d, size)
                                          : null,
                                      onPanEnd: _mode == _CountToolMode.zone
                                          ? _onZonePanEnd
                                          : null,
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Image.memory(
                                            _imageBytes!,
                                            fit: BoxFit.fill,
                                          ),
                                          CustomPaint(
                                            painter: _CountPinsPainter(
                                              pins: _pins,
                                              autoColor: accent,
                                              sampleNorm: _lastSampleNorm,
                                              zoneNorm: _zoneNorm,
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),

                      if (showFloatingGuide)
                        Positioned(
                          top: 10,
                          left: 14,
                          right: 14,
                          child: IgnorePointer(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xE80B1220),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: (_mode == _CountToolMode.zone
                                          ? const Color(0xFFF59E0B)
                                          : accent)
                                      .withAlpha(190),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    _mode == _CountToolMode.zone
                                        ? Icons.crop_free_rounded
                                        : Icons.touch_app_rounded,
                                    color: _mode == _CountToolMode.zone
                                        ? const Color(0xFFFBBF24)
                                        : accent,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      bannerTitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                      if (_zoneNorm != null && !_detecting)
                        Positioned(
                          bottom: 10,
                          right: 14,
                          child: Material(
                            color: const Color(0xE60B1220),
                            borderRadius: BorderRadius.circular(20),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () => setState(() => _zoneNorm = null),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.close_rounded,
                                      size: 14,
                                      color: Colors.white70,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      'Quitar zona',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                      if (_detecting)
                        Positioned.fill(
                          child: Container(
                            color: Colors.black.withAlpha(160),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircularProgressIndicator(
                                    color: _massiveMode
                                        ? const Color(0xFFF59E0B)
                                        : accent,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    _massiveMode
                                        ? 'Conteo Masivo 2×2 en paralelo...'
                                        : (targetText.isNotEmpty
                                            ? 'Contando "$targetText"...'
                                            : 'Contando piezas con IA rápida...'),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      foregroundColor: Colors.white70,
                                    ),
                                    onPressed: _cancelActiveDetection,
                                    icon: const Icon(Icons.close_rounded, size: 18),
                                    label: const Text('Cancelar'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                Container(
                  padding: const EdgeInsets.fromLTRB(12, 9, 12, 12),
                  decoration: const BoxDecoration(
                    color: Color(0xFF0B1220),
                    border: Border(top: BorderSide(color: Color(0xFF1E293B))),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            _CountModePill(
                              label: _lastSampleNorm == null ? 'Tocar' : 'Cambiar',
                              icon: Icons.touch_app_rounded,
                              selected: _mode == _CountToolMode.touch,
                              accent: accent,
                              onTap: _resetForNewTouch,
                            ),
                            const SizedBox(width: 6),
                            _CountModePill(
                              label: _zoneNorm == null ? 'Zona' : 'Redibujar',
                              icon: Icons.crop_free_rounded,
                              selected: _mode == _CountToolMode.zone,
                              accent: const Color(0xFFF59E0B),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _mode = _CountToolMode.zone);
                              },
                            ),
                            const SizedBox(width: 6),
                            _CountModePill(
                              label: 'Masivo',
                              icon: Icons.grid_view_rounded,
                              selected: _massiveMode,
                              accent: const Color(0xFFF59E0B),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _massiveMode = !_massiveMode);
                              },
                            ),
                            const SizedBox(width: 6),
                            _CountModePill(
                              label: 'Manual',
                              icon: Icons.add_circle_outline_rounded,
                              selected: _mode == _CountToolMode.manual,
                              accent: const Color(0xFF10B981),
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _mode = _CountToolMode.manual);
                              },
                            ),
                          ],
                        ),

                        if (_mode != _CountToolMode.manual) ...[
                          const SizedBox(height: 8),
                          SizedBox(
                            height: 28,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              itemCount: _quickMaterialChips.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 6),
                              itemBuilder: (_, index) {
                                final chipLabel = _quickMaterialChips[index];
                                final isSelected = targetText.toLowerCase() ==
                                    chipLabel.toLowerCase();
                                return GestureDetector(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    _targetController.text =
                                        isSelected ? '' : chipLabel;
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? accent.withAlpha(42)
                                          : const Color(0xFF162033),
                                      borderRadius: BorderRadius.circular(99),
                                      border: Border.all(
                                        color: isSelected
                                            ? accent
                                            : const Color(0xFF283548),
                                      ),
                                    ),
                                    child: Text(
                                      chipLabel,
                                      style: TextStyle(
                                        color:
                                            isSelected ? accent : Colors.white70,
                                        fontSize: 11,
                                        fontWeight: isSelected
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _targetController,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12.5,
                                  ),
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: (_) => _runCloudCount(
                                    sampleNorm: _lastSampleNorm,
                                  ),
                                  decoration: InputDecoration(
                                    hintText: '¿Qué cuentas? (ej: madera, tubos)',
                                    hintStyle: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: 11.5,
                                    ),
                                    suffixIcon: targetText.isNotEmpty
                                        ? IconButton(
                                            icon: const Icon(
                                              Icons.close_rounded,
                                              size: 16,
                                              color: Colors.white54,
                                            ),
                                            onPressed: _targetController.clear,
                                          )
                                        : null,
                                    filled: true,
                                    fillColor: const Color(0xFF162033),
                                    isDense: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 9,
                                    ),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: const BorderSide(
                                        color: Color(0xFF283548),
                                      ),
                                    ),
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: const BorderSide(
                                        color: Color(0xFF283548),
                                      ),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      borderSide: BorderSide(color: accent),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                height: 38,
                                child: ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                    ),
                                  ),
                                  onPressed: _detecting
                                      ? null
                                      : () => _runCloudCount(
                                            sampleNorm: _lastSampleNorm,
                                          ),
                                  child: Text(
                                    _zoneNorm != null
                                        ? 'Contar zona'
                                        : (_massiveMode ? 'Masivo' : 'Contar'),
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 9),

                        Row(
                          children: [
                            SizedBox(
                              width: 44,
                              height: 42,
                              child: OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(color: Colors.white24),
                                  padding: EdgeInsets.zero,
                                ),
                                onPressed: (_savingRecord || _pins.isEmpty)
                                    ? null
                                    : _quickSaveOnlyToHistory,
                                child: _savingRecord
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.bookmark_add_outlined,
                                        size: 19,
                                      ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  side: const BorderSide(color: Colors.white24),
                                  minimumSize: const Size.fromHeight(42),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                onPressed: _exporting
                                    ? null
                                    : () => _exportEvidence(asPdf: false),
                                icon:
                                    const Icon(Icons.share_outlined, size: 17),
                                label: const Text(
                                  'Evidencia',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  minimumSize: const Size.fromHeight(42),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                ),
                                onPressed: _sendToInventory,
                                icon: const Icon(
                                  Icons.inventory_2_outlined,
                                  size: 18,
                                ),
                                label: Text(
                                  'A Inventario (${_pins.length})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _CountModePill extends StatelessWidget {
  const _CountModePill({
    required this.label,
    required this.icon,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: selected ? accent.withAlpha(38) : const Color(0xFF162033),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? accent : const Color(0xFF283548),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: selected ? accent : Colors.white70),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? accent : Colors.white,
                    fontSize: 10.8,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CountPinsPainter extends CustomPainter {
  const _CountPinsPainter({
    required this.pins,
    required this.autoColor,
    this.sampleNorm,
    this.zoneNorm,
  });

  final List<CountPin> pins;
  final Color autoColor;
  final Offset? sampleNorm;
  final Rect? zoneNorm;

  @override
  void paint(Canvas canvas, Size size) {
    if (zoneNorm != null) {
      final zr = Rect.fromLTRB(
        zoneNorm!.left * size.width,
        zoneNorm!.top * size.height,
        zoneNorm!.right * size.width,
        zoneNorm!.bottom * size.height,
      );
      final dimPaint = Paint()..color = Colors.black.withAlpha(115);
      canvas.drawRect(Rect.fromLTRB(0, 0, size.width, zr.top), dimPaint);
      canvas.drawRect(Rect.fromLTRB(0, zr.bottom, size.width, size.height), dimPaint);
      canvas.drawRect(Rect.fromLTRB(0, zr.top, zr.left, zr.bottom), dimPaint);
      canvas.drawRect(Rect.fromLTRB(zr.right, zr.top, size.width, zr.bottom), dimPaint);

      canvas.drawRect(
        zr,
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0,
      );
    }

    final radius = (math.min(size.width, size.height) *
            (pins.length > 35 ? 0.021 : 0.028))
        .clamp(7.5, 14.0);

    if (sampleNorm != null) {
      final sc = Offset(
        sampleNorm!.dx * size.width,
        sampleNorm!.dy * size.height,
      );
      canvas.drawCircle(
        sc,
        radius + 4,
        Paint()
          ..color = const Color(0xFFF59E0B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    }

    for (var i = 0; i < pins.length; i++) {
      final pin = pins[i];
      final center = Offset(pin.x * size.width, pin.y * size.height);
      final fill = pin.isAuto ? autoColor : const Color(0xFF10B981);

      canvas.drawCircle(
        center + const Offset(0, 1.2),
        radius + 0.8,
        Paint()..color = Colors.black.withAlpha(140),
      );
      canvas.drawCircle(center, radius, Paint()..color = fill);
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );

      final tp = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            color: Colors.white,
            fontSize: radius * 0.88,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(center.dx - tp.width * 0.5, center.dy - tp.height * 0.5),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CountPinsPainter oldDelegate) {
    return oldDelegate.pins != pins ||
        oldDelegate.autoColor != autoColor ||
        oldDelegate.sampleNorm != sampleNorm ||
        oldDelegate.zoneNorm != zoneNorm;
  }
}
