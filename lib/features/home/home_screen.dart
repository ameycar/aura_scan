import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../core/theme/app_theme.dart';
import '../documents/models/aura_document.dart';
import '../documents/providers/documents_provider.dart';
import '../scanner/scan_review_screen.dart';
import '../scanner/services/scanner_engine.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _quickImport() async {
    try {
      final pages = await ScannerEngine.importFromGallery();
      if (!mounted || pages.isEmpty) return;
      context.push(
        '/scanner/review',
        extra: ScanReviewArgs(initialPages: pages),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo importar: $e')),
      );
    }
  }

  void _openAssistantSheet() {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (context) => SafeArea(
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
                  Text('AURA Assistant', style: textTheme.titleLarge),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Tu asistente documental y financiero responderá preguntas sobre tus facturas y archivos con fuentes verificables y control total de privacidad.',
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: [
                    Icon(Icons.shield_outlined,
                        size: 18, color: colors.success),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Ningún documento se envía a servicios externos sin tu autorización expresa. Motor OCR local en Sprint 3.',
                        style: textTheme.labelMedium,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => Navigator.pop(context),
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
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final documents = ref.watch(documentsProvider);
    final recentDocs = documents.take(4).toList();
    final totalStorage = formatTotalStorage(documents);

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          children: [
            // Cabecera de marca con ícono oficial + acceso visible a AURA AI
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset(
                    'assets/images/app_icon.png',
                    width: 36,
                    height: 36,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: colors.accent.withAlpha(28),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: colors.accent.withAlpha(90),
                        ),
                      ),
                      child: Icon(
                        Icons.crop_free_rounded,
                        size: 20,
                        color: colors.accent,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                RichText(
                  text: TextSpan(
                    style: textTheme.titleMedium?.copyWith(
                      fontSize: 18,
                      letterSpacing: 0.4,
                    ),
                    children: [
                      TextSpan(
                        text: 'AURA ',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      TextSpan(
                        text: 'SCAN',
                        style: TextStyle(
                          fontWeight: FontWeight.w500,
                          color: colors.accent,
                        ),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                InkWell(
                  onTap: _openAssistantSheet,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: colors.accent.withAlpha(22),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: colors.accent.withAlpha(80)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.auto_awesome_rounded,
                          size: 14,
                          color: colors.accent,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          'AURA AI',
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.accent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.shield_outlined,
                        size: 14,
                        color: colors.success,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        'Local',
                        style: textTheme.labelMedium?.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),

            Text(
              'Tu asistente documental',
              style: textTheme.headlineMedium?.copyWith(fontSize: 24),
            ),
            const SizedBox(height: 4),
            Text(
              'Escanea, organiza y convierte tus documentos. Funciones esenciales disponibles sin conexión.',
              style: textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: 16),

            // Buscador global rápido (nombre, tipo, fecha, contenido OCR)
            TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: (value) {
                ref
                    .read(documentsSearchQueryProvider.notifier)
                    .setQuery(value.trim());
                context.go('/documents');
              },
              decoration: InputDecoration(
                hintText: 'Buscar por nombre, tipo, fecha o texto...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: IconButton(
                  tooltip: 'Ir a búsqueda',
                  onPressed: () {
                    ref
                        .read(documentsSearchQueryProvider.notifier)
                        .setQuery(_searchController.text.trim());
                    context.go('/documents');
                  },
                  icon: const Icon(Icons.arrow_forward_rounded, size: 20),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // CTA Principal + Acceso rápido a Importar
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Material(
                    color: colors.accent,
                    borderRadius: BorderRadius.circular(14),
                    child: InkWell(
                      onTap: () => context.push('/scanner'),
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: colors.onAccent.withAlpha(36),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                Icons.document_scanner_rounded,
                                color: colors.onAccent,
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Escanear documento',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleMedium?.copyWith(
                                      color: colors.onAccent,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Factura, recibo, contrato o DNI',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodyMedium?.copyWith(
                                      fontSize: 12,
                                      color: colors.onAccent.withAlpha(220),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Material(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    onTap: _quickImport,
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      width: 82,
                      height: 80,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colors.border),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.upload_file_outlined,
                            color: colors.accent,
                            size: 24,
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Importar',
                            style: textTheme.labelMedium?.copyWith(
                              color: colors.textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // 4 Módulos rápidos (texto ajustado sin recortes)
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.6,
              children: [
                _QuickModuleCard(
                  icon: Icons.badge_outlined,
                  title: 'Modo DNI',
                  subtitle: 'Doble cara en 1 hoja',
                  onTap: () => context.push('/scanner?mode=2'),
                ),
                _QuickModuleCard(
                  icon: Icons.transform_rounded,
                  title: 'Conversor',
                  subtitle: 'PDF, JPG y < 2 MB',
                  onTap: _quickImport,
                ),
                _QuickModuleCard(
                  icon: Icons.receipt_long_outlined,
                  title: 'Finanzas',
                  subtitle: 'Gastos e informes',
                  onTap: () => context.go('/finance'),
                ),
                _QuickModuleCard(
                  icon: Icons.folder_copy_outlined,
                  title: 'Bóveda',
                  subtitle: 'Carpetas y OCR',
                  onTap: () => context.go('/documents'),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Resumen financiero compacto + estado de almacenamiento local
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.border),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _MiniMetric(
                          label: 'Gastos mes',
                          value: 'S/ 0.00',
                          valueColor: colors.textPrimary,
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 28,
                        color: colors.border,
                      ),
                      Expanded(
                        child: _MiniMetric(
                          label: 'Ingresos',
                          value: 'S/ 0.00',
                          valueColor: colors.success,
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 28,
                        color: colors.border,
                      ),
                      Expanded(
                        child: _MiniMetric(
                          label: 'Balance',
                          value: 'S/ 0.00',
                          valueColor: colors.accent,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Divider(),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.storage_rounded,
                        size: 16,
                        color: colors.textSecondary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Almacenamiento local: $totalStorage utilizados • ${documents.length} ${documents.length == 1 ? 'documento' : 'documentos'}',
                          style: textTheme.labelMedium,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Sección Documentos recientes (conectada a la bóveda real)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Documentos recientes', style: textTheme.titleMedium),
                TextButton(
                  onPressed: () => context.go('/documents'),
                  child: const Text('Ver todos'),
                ),
              ],
            ),
            const SizedBox(height: 6),

            if (recentDocs.isEmpty)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.inventory_2_outlined,
                      size: 36,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Aún no tienes documentos',
                      style: textTheme.titleMedium?.copyWith(fontSize: 15),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Tus escaneos se guardarán de forma privada únicamente en este dispositivo.',
                      textAlign: TextAlign.center,
                      style: textTheme.labelMedium?.copyWith(fontSize: 13),
                    ),
                  ],
                ),
              )
            else
              Column(
                children: recentDocs
                    .map(
                      (doc) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _RecentDocumentTile(
                          document: doc,
                          onTap: () =>
                              context.push('/documents/view', extra: doc),
                        ),
                      ),
                    )
                    .toList(),
              ),
          ],
        ),
      ),
    );
  }
}

class _QuickModuleCard extends StatelessWidget {
  const _QuickModuleCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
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
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Icon(icon, size: 22, color: colors.accent),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(fontSize: 14),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.labelMedium,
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

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      children: [
        Text(label, style: textTheme.labelMedium),
        const SizedBox(height: 3),
        Text(
          value,
          style: GoogleFonts.robotoMono(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

class _RecentDocumentTile extends StatelessWidget {
  const _RecentDocumentTile({
    required this.document,
    required this.onTap,
  });

  final AuraDocument document;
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
            border: Border.all(color: colors.border),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: colors.accent.withAlpha(24),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: Text(
                    document.format,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: colors.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium?.copyWith(fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${document.category} • ${document.pageCount} pág • ${document.formattedSize}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.textSecondary),
            ],
          ),
        ),
      ),
    );
  }
}
