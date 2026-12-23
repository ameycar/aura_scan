import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config/aura_cloud_defaults.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import 'package:go_router/go_router.dart';
import '../count/providers/count_history_provider.dart';
import '../inventory/providers/inventory_provider.dart';
import '../signature/providers/signature_provider.dart';
import '../documents/providers/documents_provider.dart';
import '../finance/providers/finance_provider.dart';
import '../security/biometric_service.dart';
import 'providers/preferences_provider.dart';
import 'services/backup_service.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _busyBackup = false;
  bool _biometricAvailable = false;

  @override
  void initState() {
    super.initState();
    _checkBiometrics();
  }

  Future<void> _checkBiometrics() async {
    final available = await BiometricService.isAvailable();
    if (!mounted) return;
    setState(() => _biometricAvailable = available);
  }

  Future<void> _toggleBiometric(bool value) async {
    final prefs = ref.read(preferencesProvider);
    if (!prefs.isVaultLockEnabled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Activa primero el PIN de 4 dígitos como respaldo.'),
        ),
      );
      await _configureVaultPin();
      return;
    }

    if (!value) {
      await ref.read(preferencesProvider.notifier).setBiometricEnabled(false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Desbloqueo biométrico desactivado.')),
      );
      return;
    }

    final ok = await BiometricService.authenticate(
      reason: 'Confirma tu huella o rostro para activar el desbloqueo biométrico',
    );
    if (!mounted) return;

    if (ok) {
      await ref.read(preferencesProvider.notifier).setBiometricEnabled(true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Huella / Face ID activado. Pruébalo con "Bloquear bóveda ahora".'),
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo verificar tu huella o rostro.'),
        ),
      );
    }
  }

  Future<void> _toggleOnlineAi(bool value) async {
    if (!value) {
      await ref.read(preferencesProvider.notifier).setOnlineAiEnabled(false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Modo 100 % Offline activo. Ninguna consulta saldrá del dispositivo.'),
        ),
      );
      return;
    }

    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (modalContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: colors.accent),
                  const SizedBox(width: 10),
                  Text('Activar IA Online (Opcional)', style: textTheme.titleLarge),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '• Escaneo, recorte, OCR, AURA PRIVACY, AURA RADAR, EXTRACT y COMPARE siguen ejecutándose 100 % locales.\n'
                '• El modo Online solo se usará cuando tú pulses explícitamente una herramienta avanzada en la nube (como traducción avanzada o conteo visual IA).\n'
                '• Puedes desactivarlo en cualquier momento con un toque.',
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: () => Navigator.pop(modalContext, true),
                child: const Text('Autorizar modo híbrido (Local + Online)'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.pop(modalContext, false),
                child: const Text('Seguir 100 % Offline'),
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    await ref.read(preferencesProvider.notifier).setOnlineAiEnabled(true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Modo IA Online (Opcional) habilitado bajo demanda.'),
      ),
    );
  }

  Future<void> _configureGeminiVisionKey() async {
    final prefs = ref.read(preferencesProvider);
    final keyCtrl = TextEditingController(text: prefs.geminiApiKey);
    var selectedModel = prefs.geminiVisionModel;
    var obscure = true;

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setModalState) => AlertDialog(
          title: const Text('Motor Visión IA (AURA COUNT)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Conecta tu clave de Google AI Studio (gratis en aistudio.google.com/apikey) para contar piezas, frascos, cajas o maderas con precisión profesional ignorando el fondo.',
                  style: TextStyle(fontSize: 12.5, height: 1.35),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: keyCtrl,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: 'Gemini API Key',
                    hintText: 'AIzaSy...',
                    suffixIcon: IconButton(
                      onPressed: () =>
                          setModalState(() => obscure = !obscure),
                      icon: Icon(
                        obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 19,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'Modelo de visión:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('gemini-2.5-flash (Rápido)'),
                      selected: selectedModel == 'gemini-2.5-flash',
                      onSelected: (_) => setModalState(
                        () => selectedModel = 'gemini-2.5-flash',
                      ),
                    ),
                    ChoiceChip(
                      label: const Text('gemini-2.5-pro (Ultra preciso)'),
                      selected: selectedModel == 'gemini-2.5-pro',
                      onSelected: (_) => setModalState(
                        () => selectedModel = 'gemini-2.5-pro',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            if (prefs.hasGeminiApiKey)
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, 'CLEAR'),
                child: Text(
                  'Quitar',
                  style: TextStyle(color: context.auraColors.danger),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, 'SAVE'),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );

    if (action == 'SAVE' && mounted) {
      await ref.read(preferencesProvider.notifier).setGeminiVisionConfig(
            apiKey: keyCtrl.text,
            model: selectedModel,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            keyCtrl.text.trim().isNotEmpty
                ? 'Visión IA configurada ($selectedModel). Lista para AURA COUNT.'
                : 'Clave de Visión IA vacía.',
          ),
        ),
      );
    } else if (action == 'CLEAR' && mounted) {
      await ref.read(preferencesProvider.notifier).setGeminiVisionConfig(
            apiKey: '',
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Clave de Visión IA eliminada.')),
      );
    }

    keyCtrl.dispose();
  }

  Future<void> _editBusinessProfile() async {
    final prefs = ref.read(preferencesProvider);
    final nameCtrl = TextEditingController(text: prefs.businessName);
    final taxCtrl = TextEditingController(text: prefs.businessTaxId);

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Perfil AURA BUSINESS'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Estos datos se incluirán como encabezado en tus exportaciones contables (.xlsx y PDF).',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'Nombre del negocio / Razón social',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: taxCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'RUC / NIT / ID Fiscal',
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
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );

    if (saved == true && mounted) {
      await ref.read(preferencesProvider.notifier).setBusinessProfile(
            name: nameCtrl.text,
            taxId: taxCtrl.text,
          );
    }

    nameCtrl.dispose();
    taxCtrl.dispose();
  }

  Future<void> _selectExecutiveGold() async {
    final prefs = ref.read(preferencesProvider);
    if (prefs.isAuraPlusUnlocked) {
      await ref
          .read(themeControllerProvider.notifier)
          .setTheme(AuraThemeMode.executiveGold);
      return;
    }

    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final activate = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (modalContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.workspace_premium_rounded,
                    color: AppColors.goldAccent,
                    size: 26,
                  ),
                  const SizedBox(width: 10),
                  Text('AURA PLUS', style: textTheme.titleLarge),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Desbloquea el tema Executive Gold (Obsidiana y oro champán) junto con herramientas avanzadas de respaldo y exportación.',
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.goldAccent,
                  foregroundColor: const Color(0xFF080C14),
                ),
                onPressed: () => Navigator.pop(modalContext, true),
                child: const Text('Activar vista previa AURA PLUS (Gratis)'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.pop(modalContext, false),
                child: const Text('Ahora no'),
              ),
            ],
          ),
        ),
      ),
    );

    if (activate != true || !mounted) return;
    await ref.read(preferencesProvider.notifier).setAuraPlusUnlocked(true);
    await ref
        .read(themeControllerProvider.notifier)
        .setTheme(AuraThemeMode.executiveGold);
  }

  Future<void> _configureVaultPin() async {
    final prefs = ref.read(preferencesProvider);
    final pinCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();

    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          prefs.isVaultLockEnabled
              ? 'Administrar PIN de Bóveda'
              : 'Activar PIN de Bóveda',
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Protege tus documentos y finanzas con un PIN local de 4 dígitos.',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: pinCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 4,
              decoration: const InputDecoration(
                labelText: 'Nuevo PIN (4 dígitos)',
                counterText: '',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: confirmCtrl,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 4,
              decoration: const InputDecoration(
                labelText: 'Confirmar PIN',
                counterText: '',
              ),
            ),
          ],
        ),
        actions: [
          if (prefs.isVaultLockEnabled)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'REMOVE'),
              child: Text(
                'Desactivar',
                style: TextStyle(color: context.auraColors.danger),
              ),
            ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () {
              final p1 = pinCtrl.text.trim();
              final p2 = confirmCtrl.text.trim();
              if (!RegExp(r'^\d{4}$').hasMatch(p1)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('El PIN debe tener exactamente 4 números.'),
                  ),
                );
                return;
              }
              if (p1 != p2) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Los PIN no coinciden.')),
                );
                return;
              }
              Navigator.pop(dialogContext, p1);
            },
            child: const Text('Guardar PIN'),
          ),
        ],
      ),
    );

    pinCtrl.dispose();
    confirmCtrl.dispose();

    if (result == null || !mounted) return;
    if (result == 'REMOVE') {
      await ref.read(preferencesProvider.notifier).clearVaultPin();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Bloqueo de bóveda desactivado.')),
      );
    } else {
      await ref.read(preferencesProvider.notifier).setVaultPin(result);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'PIN de bóveda activado. Puedes probarlo con "Bloquear ahora".',
          ),
        ),
      );
    }
  }

  Future<void> _selectCurrency() async {
    final prefs = ref.read(preferencesProvider);
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (modalContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Text(
              'Moneda principal',
              style: Theme.of(modalContext).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            for (final item in const [
              ('PEN', 'Español • Sol peruano (S/)'),
              ('USD', 'Español • Dólar estadounidense (US\$)'),
              ('EUR', 'Español • Euro (€)'),
            ])
              ListTile(
                title: Text(item.$2),
                trailing: prefs.currency == item.$1
                    ? Icon(Icons.check_rounded, color: context.auraColors.accent)
                    : null,
                onTap: () => Navigator.pop(modalContext, item.$1),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (selected != null) {
      await ref.read(preferencesProvider.notifier).setCurrency(selected);
    }
  }

  Future<void> _exportBackup() async {
    if (_busyBackup) return;
    final docs = ref.read(documentsProvider);
    final txs = ref.read(financeProvider);
    final inv = ref.read(inventoryProvider);
    final kardex = ref.read(kardexProvider);
    final counts = ref.read(countHistoryProvider);
    final sig = ref.read(signatureProvider);
    final prefs = ref.read(preferencesProvider);

    if (docs.isEmpty && txs.isEmpty && inv.isEmpty && counts.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No tienes documentos, finanzas ni inventario para respaldar todavía.',
          ),
        ),
      );
      return;
    }

    setState(() => _busyBackup = true);
    try {
      await BackupService.exportAndShare(
        documents: docs,
        transactions: txs,
        preferences: prefs,
        inventoryItems: inv,
        kardexMovements: kardex,
        countRecords: counts,
        signatureAssets: sig,
      );
      await ref.read(preferencesProvider.notifier).markBackupCompleted();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Respaldo integral listo (Bóveda, Finanzas, Inventario, Kardex, AURA COUNT y Firma).',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al crear respaldo: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyBackup = false);
    }
  }

  Future<void> _restoreBackup() async {
    if (_busyBackup) return;
    setState(() => _busyBackup = true);
    try {
      final parsed = await BackupService.pickAndParseBackup();
      if (parsed == null || !mounted) return;

      final addedDocs = await ref
          .read(documentsProvider.notifier)
          .restoreDocuments(parsed.documents);
      final addedTxs = await ref
          .read(financeProvider.notifier)
          .restoreTransactions(parsed.transactions);
      final addedInv = await ref
          .read(inventoryProvider.notifier)
          .restoreItems(parsed.inventoryItems);
      final addedKardex = await ref
          .read(kardexProvider.notifier)
          .restoreMovements(parsed.kardexMovements);
      final addedCounts = await ref
          .read(countHistoryProvider.notifier)
          .restoreRecords(parsed.countRecords);
      await ref.read(signatureProvider.notifier).restoreAssets(
            signatureBase64: parsed.signatureBase64,
            stampBase64: parsed.stampBase64,
          );

      if (parsed.currency != null) {
        await ref
            .read(preferencesProvider.notifier)
            .setCurrency(parsed.currency!);
      }
      if ((parsed.businessName ?? '').isNotEmpty ||
          (parsed.businessTaxId ?? '').isNotEmpty) {
        await ref.read(preferencesProvider.notifier).setBusinessProfile(
              name: parsed.businessName ?? '',
              taxId: parsed.businessTaxId ?? '',
            );
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Restaurado: +$addedDocs docs, +$addedTxs fin., +$addedInv inv., +$addedKardex kardex y +$addedCounts conteos.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo restaurar el respaldo: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyBackup = false);
    }
  }

  void _showPrivacyPolicy() {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (modalContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.shield_outlined, color: colors.success),
                  const SizedBox(width: 10),
                  Text('Privacidad y almacenamiento', style: textTheme.titleLarge),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '• Escaneo, recorte, OCR, AURA PRIVACY, AURA RADAR, EXTRACT y COMPARE se ejecutan 100 % en este dispositivo.\n'
                '• Ningún documento ni dato financiero se envía automáticamente a servidores externos.\n'
                '• El modo IA Online es estrictamente opcional y solo actúa cuando tú lo habilitas y solicitas una acción avanzada.\n'
                '• Si activas el respaldo opcional, tú eliges cuándo guardar tu archivo .aurabackup en tu propio Google Drive o PC.',
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 18),
              ElevatedButton(
                onPressed: () => Navigator.pop(modalContext),
                child: const Text('Entendido'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentMode = ref.watch(themeControllerProvider);
    final prefs = ref.watch(preferencesProvider);
    final docs = ref.watch(documentsProvider);
    final txs = ref.watch(financeProvider);
    final inv = ref.watch(inventoryProvider);
    final sigAssets = ref.watch(signatureProvider);
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ajustes'),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        children: [
          Text(
            'AURA BUSINESS E IA HÍBRIDA',
            style: textTheme.labelMedium?.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  secondary: Icon(
                    Icons.business_center_outlined,
                    color: prefs.businessModeEnabled
                        ? colors.accent
                        : colors.textSecondary,
                  ),
                  title: const Text('Modo AURA BUSINESS'),
                  subtitle: Text(
                    prefs.businessModeEnabled
                        ? 'Activo • Herramientas para negocios, Excel contable y comparador'
                        : 'Activa perfil comercial, RUC en informes y gestión de proveedores',
                  ),
                  value: prefs.businessModeEnabled,
                  onChanged: (value) => ref
                      .read(preferencesProvider.notifier)
                      .setBusinessModeEnabled(value),
                ),
                if (prefs.businessModeEnabled) ...[
                  const Divider(),
                  ListTile(
                    leading: Icon(Icons.storefront_outlined, color: colors.accent),
                    title: const Text('Datos del negocio'),
                    subtitle: Text(
                      prefs.businessName.isNotEmpty
                          ? '${prefs.businessName}${prefs.businessTaxId.isNotEmpty ? ' • RUC ${prefs.businessTaxId}' : ''}'
                          : 'Configurar nombre comercial y RUC para encabezados',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: _editBusinessProfile,
                  ),
                ],
                const Divider(),
                SwitchListTile(
                  secondary: Icon(
                    prefs.onlineAiEnabled
                        ? Icons.cloud_sync_outlined
                        : Icons.shield_outlined,
                    color: prefs.onlineAiEnabled
                        ? colors.accent
                        : colors.success,
                  ),
                  title: const Text('IA Online (Opcional)'),
                  subtitle: Text(
                    prefs.onlineAiEnabled
                        ? 'Híbrido • Local por defecto + funciones avanzadas bajo demanda'
                        : '100 % Offline • Máxima privacidad en tu dispositivo',
                  ),
                  value: prefs.onlineAiEnabled,
                  onChanged: _toggleOnlineAi,
                ),
                const Divider(),
                ListTile(
                  leading: Icon(
                    Icons.visibility_rounded,
                    color: prefs.hasGeminiApiKey
                        ? colors.success
                        : colors.accent,
                  ),
                  title: const Text('Motor Visión IA (AURA COUNT)'),
                  subtitle: Text(
                    prefs.hasGeminiApiKey
                        ? 'Conectado • ${prefs.geminiVisionModel}'
                        : 'Configura tu clave Gemini (gratis) para conteo visual preciso',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _configureGeminiVisionKey,
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),
          Text(
            'APARIENCIA Y TEMAS',
            style: textTheme.labelMedium?.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          _ThemeOptionCard(
            title: 'Modern Light',
            subtitle: 'Claro, nítido y óptimo para leer recibos de día',
            previewBackground: AppColors.lightBackground,
            previewAccent: AppColors.primaryBlue,
            badgeText: 'Gratis',
            isSelected: currentMode == AuraThemeMode.modernLight,
            onTap: () => ref
                .read(themeControllerProvider.notifier)
                .setTheme(AuraThemeMode.modernLight),
          ),
          const SizedBox(height: 10),
          _ThemeOptionCard(
            title: 'Modern Dark',
            subtitle: 'Azul noche elegante con acentos tecnológicos',
            previewBackground: AppColors.darkBackground,
            previewAccent: AppColors.primaryBlue,
            badgeText: 'Gratis',
            isSelected: currentMode == AuraThemeMode.modernDark,
            onTap: () => ref
                .read(themeControllerProvider.notifier)
                .setTheme(AuraThemeMode.modernDark),
          ),
          const SizedBox(height: 10),
          _ThemeOptionCard(
            title: 'Executive Gold',
            subtitle: 'Obsidiana y oro champán minimalista',
            previewBackground: AppColors.goldBackground,
            previewAccent: AppColors.goldAccent,
            badgeText: prefs.isAuraPlusUnlocked ? 'PLUS ACTIVO' : 'AURA PLUS',
            isGoldBadge: true,
            isSelected: currentMode == AuraThemeMode.executiveGold,
            onTap: _selectExecutiveGold,
          ),

          const SizedBox(height: 24),
          Text(
            'SEGURIDAD DE BÓVEDA',
            style: textTheme.labelMedium?.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(
                    prefs.isVaultLockEnabled
                        ? Icons.lock_rounded
                        : Icons.lock_open_rounded,
                    color: prefs.isVaultLockEnabled
                        ? colors.success
                        : colors.accent,
                  ),
                  title: const Text('Bloqueo de Bóveda (PIN)'),
                  subtitle: Text(
                    prefs.isVaultLockEnabled
                        ? 'Activo (4 dígitos) • Toca para cambiar o desactivar'
                        : 'Desactivado • Protege tus archivos al abrir la app',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _configureVaultPin,
                ),
                const Divider(),
                SwitchListTile(
                  secondary: Icon(
                    Icons.fingerprint_rounded,
                    color: (prefs.biometricEnabled && _biometricAvailable)
                        ? colors.success
                        : colors.accent,
                  ),
                  title: const Text('Huella digital / Face ID'),
                  subtitle: Text(
                    !_biometricAvailable
                        ? 'Disponible en celulares con biometría configurada'
                        : (prefs.isVaultLockEnabled
                            ? (prefs.biometricEnabled
                                ? 'Activo • Desbloqueo rápido con tu sensor'
                                : 'Actívalo para desbloquear sin escribir el PIN')
                            : 'Activa primero el PIN de 4 dígitos como respaldo'),
                  ),
                  value: prefs.biometricEnabled &&
                      prefs.isVaultLockEnabled &&
                      _biometricAvailable,
                  onChanged: _biometricAvailable ? _toggleBiometric : null,
                ),
                if (prefs.isVaultLockEnabled) ...[
                  const Divider(),
                  ListTile(
                    leading: Icon(
                      Icons.phonelink_lock_rounded,
                      color: colors.accent,
                    ),
                    title: const Text('Bloquear bóveda ahora'),
                    subtitle: const Text(
                      'Solicitar huella o PIN inmediatamente',
                    ),
                    onTap: () => ref.read(vaultLockProvider.notifier).lock(),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 24),
          Text(
            'ALMACENAMIENTO Y RESPALDO (LOCAL / NUBE)',
            style: textTheme.labelMedium?.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              children: [
                SwitchListTile(
                  secondary: Icon(
                    prefs.cloudSyncEnabled
                        ? Icons.cloud_done_outlined
                        : Icons.cloud_off_rounded,
                    color: prefs.cloudSyncEnabled
                        ? colors.accent
                        : colors.success,
                  ),
                  title: const Text('Respaldo en Nube (Opcional)'),
                  subtitle: Text(
                    prefs.cloudSyncEnabled
                        ? 'Local + exportación manual a tu Google Drive personal'
                        : 'Modo 100 % Local • Ningún archivo sale del dispositivo',
                  ),
                  value: prefs.cloudSyncEnabled,
                  onChanged: (value) => ref
                      .read(preferencesProvider.notifier)
                      .setCloudSyncEnabled(value),
                ),
                const Divider(),
                ListTile(
                  leading: _busyBackup
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(Icons.backup_outlined, color: colors.accent),
                  title: const Text('Exportar respaldo completo'),
                  subtitle: Text(
                    prefs.formattedLastBackup != null
                        ? 'Último: ${prefs.formattedLastBackup} • ${docs.length} docs, ${txs.length} fin., ${inv.length} inv.'
                        : '${docs.length} docs, ${txs.length} fin. y ${inv.length} ítems de inventario (.aurabackup)',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _busyBackup ? null : _exportBackup,
                ),
                const Divider(),
                ListTile(
                  leading: Icon(Icons.restore_rounded, color: colors.accent),
                  title: const Text('Restaurar desde respaldo'),
                  subtitle: const Text(
                    'Recupera documentos y finanzas desde un archivo .aurabackup',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _busyBackup ? null : _restoreBackup,
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),
          Text(
            'PREFERENCIAS Y PRIVACIDAD',
            style: textTheme.labelMedium?.copyWith(
              letterSpacing: 0.8,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.border),
            ),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.draw_rounded, color: colors.accent),
                  title: const Text('Mi Firma y Sello (PDF)'),
                  subtitle: Text(
                    sigAssets.hasSignature || sigAssets.hasStamp
                        ? '${sigAssets.hasSignature ? 'Firma lista' : 'Sin firma'} • ${sigAssets.hasStamp ? 'Sello listo' : 'Sin sello'}'
                        : 'Dibuja o recorta tu firma y sello con fondo transparente',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/signatures'),
                ),
                const Divider(),
                ListTile(
                  leading: Icon(Icons.public_rounded, color: colors.accent),
                  title: const Text('Idioma y moneda'),
                  subtitle: Text('Español • ${prefs.currencyLabel}'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _selectCurrency,
                ),
                const Divider(),
                ListTile(
                  leading: Icon(
                    Icons.workspace_premium_rounded,
                    color: prefs.isAuraPlusUnlocked
                        ? AppColors.goldAccent
                        : colors.accent,
                  ),
                  title: Text(
                    prefs.isAuraPlusUnlocked
                        ? 'Plan AURA PLUS (Ilimitado)'
                        : 'Cuota IA diaria (Plan Gratis)',
                  ),
                  subtitle: Text(
                    prefs.isAuraPlusUnlocked
                        ? 'IA en la nube sin límite diario y tema Executive Gold'
                        : '${prefs.todayAiUsed} de ${AppPreferences.dailyFreeAiLimit} usos IA hoy • Funciones locales ilimitadas',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _selectExecutiveGold,
                ),
                const Divider(),
                ListTile(
                  leading: Icon(Icons.shield_outlined, color: colors.success),
                  title: const Text('Política de privacidad y permisos'),
                  subtitle: const Text(
                    'Procesamiento local transparente y enlace público Play Store',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    final url = AuraCloudDefaults.resolvedPrivacyUrl;
                    if (url.isNotEmpty) {
                      final uri = Uri.tryParse(url);
                      if (uri != null &&
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          )) {
                        return;
                      }
                    }
                    if (mounted) _showPrivacyPolicy();
                  },
                ),
                const Divider(),
                ListTile(
                  leading: Icon(Icons.slideshow_rounded, color: colors.accent),
                  title: const Text('Ver guía de bienvenida'),
                  subtitle: const Text('Repasar funciones principales de AURA SCAN'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => context.push('/onboarding'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _ThemeOptionCard extends StatelessWidget {
  const _ThemeOptionCard({
    required this.title,
    required this.subtitle,
    required this.previewBackground,
    required this.previewAccent,
    required this.badgeText,
    required this.isSelected,
    required this.onTap,
    this.isGoldBadge = false,
  });

  final String title;
  final String subtitle;
  final Color previewBackground;
  final Color previewAccent;
  final String badgeText;
  final bool isSelected;
  final bool isGoldBadge;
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
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? colors.accent : colors.border,
              width: isSelected ? 1.6 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: previewBackground,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.border),
                ),
                child: Center(
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: previewAccent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          title,
                          style: textTheme.titleMedium?.copyWith(fontSize: 15),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isGoldBadge
                                ? AppColors.goldAccent.withAlpha(36)
                                : colors.border.withAlpha(140),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badgeText,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: isGoldBadge
                                  ? AppColors.goldAccent
                                  : colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
              Icon(
                isSelected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: isSelected ? colors.accent : colors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
