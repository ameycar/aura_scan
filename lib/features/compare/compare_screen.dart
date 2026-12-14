import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/theme/app_theme.dart';
import '../documents/models/aura_document.dart';
import '../documents/providers/documents_provider.dart';
import 'services/compare_engine.dart';

class CompareScreen extends ConsumerStatefulWidget {
  const CompareScreen({super.key});

  @override
  ConsumerState<CompareScreen> createState() => _CompareScreenState();
}

class _CompareScreenState extends ConsumerState<CompareScreen> {
  String? _docAId;
  String? _docBId;
  int _diffTab = 0; // 0: Diferencias, 1: Coincidencias

  AuraDocument? _findById(List<AuraDocument> docs, String? id) {
    if (id == null) return null;
    for (final d in docs) {
      if (d.id == id) return d;
    }
    return null;
  }

  Future<void> _pickDocument({required bool forSlotA}) async {
    final docs = ref.read(documentsProvider);
    if (docs.isEmpty) return;

    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    final chosen = await showModalBottomSheet<AuraDocument>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (modalContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                forSlotA ? 'Seleccionar Documento A (Base)' : 'Seleccionar Documento B (Nuevo)',
                style: textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 380),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: docs.length,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (_, index) {
                    final doc = docs[index];
                    final hasOcr = doc.ocrText.trim().isNotEmpty;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: colors.accent.withAlpha(24),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Center(
                          child: Text(
                            doc.format,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: colors.accent,
                            ),
                          ),
                        ),
                      ),
                      title: Text(
                        doc.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${doc.category} • ${doc.formattedDate}${hasOcr ? ' • OCR' : ' • Sin OCR'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () => Navigator.pop(modalContext, doc),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (chosen == null || !mounted) return;
    setState(() {
      if (forSlotA) {
        _docAId = chosen.id;
      } else {
        _docBId = chosen.id;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final docs = ref.watch(documentsProvider);

    // Preselección cómoda si existen al menos 2 documentos
    if (_docAId == null && docs.isNotEmpty) {
      _docAId = docs.first.id;
    }
    if (_docBId == null && docs.length >= 2) {
      _docBId = docs[1].id;
    }

    final docA = _findById(docs, _docAId);
    final docB = _findById(docs, _docBId);

    final DocumentComparisonResult? result =
        (docA != null && docB != null && docA.id != docB.id)
            ? CompareEngine.compare(docA, docB)
            : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('AURA COMPARE'),
        actions: [
          if (result != null)
            IconButton(
              tooltip: 'Compartir informe de comparación',
              onPressed: () => Share.share(result.buildShareReport()),
              icon: const Icon(Icons.share_outlined),
            ),
        ],
      ),
      body: docs.length < 2
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.compare_arrows_rounded,
                      size: 48,
                      color: colors.textSecondary,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Necesitas al menos 2 documentos',
                      style: textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Escanea dos facturas, cotizaciones o recibos para detectar diferencias de precios, fechas y cláusulas automáticamente.',
                      textAlign: TextAlign.center,
                      style: textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                Text(
                  'Compara dos facturas, presupuestos o contratos de tu Bóveda para detectar cambios de montos y condiciones.',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 12),

                // Selector A vs B
                Row(
                  children: [
                    Expanded(
                      child: _DocSlotCard(
                        badge: 'DOC A',
                        doc: docA,
                        onTap: () => _pickDocument(forSlotA: true),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: IconButton(
                        tooltip: 'Intercambiar A y B',
                        onPressed: () {
                          setState(() {
                            final tmp = _docAId;
                            _docAId = _docBId;
                            _docBId = tmp;
                          });
                        },
                        icon: Icon(
                          Icons.swap_horiz_rounded,
                          color: colors.accent,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _DocSlotCard(
                        badge: 'DOC B',
                        doc: docB,
                        onTap: () => _pickDocument(forSlotA: false),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                if (docA != null && docB != null && docA.id == docB.id)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.warning.withAlpha(24),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.warning.withAlpha(110)),
                    ),
                    child: const Text(
                      'Seleccionaste el mismo documento en A y B. Elige un documento diferente para comparar.',
                    ),
                  )
                else if (result != null) ...[
                  // Banner de variación de monto + coincidencia
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Variación de monto (B vs A)',
                                style: textTheme.labelMedium,
                              ),
                              const SizedBox(height: 4),
                              if (result.amountDelta != null)
                                Text(
                                  '${result.amountDelta! >= 0 ? '+' : ''}${result.dataB.currencySymbol} ${result.amountDelta!.toStringAsFixed(2)}'
                                  '${result.amountDeltaPercent != null ? ' (${result.amountDelta! >= 0 ? '+' : ''}${result.amountDeltaPercent!.toStringAsFixed(1)}%)' : ''}',
                                  style: GoogleFonts.robotoMono(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: result.amountDelta == 0
                                        ? colors.success
                                        : (result.amountDelta! > 0
                                            ? colors.danger
                                            : colors.success),
                                  ),
                                )
                              else
                                Text(
                                  'Sin montos comparables',
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: colors.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: colors.accent.withAlpha(24),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Column(
                            children: [
                              Text(
                                '${result.similarityPercent.toStringAsFixed(0)}%',
                                style: GoogleFonts.robotoMono(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: colors.accent,
                                ),
                              ),
                              Text(
                                'Similitud',
                                style: textTheme.labelMedium
                                    ?.copyWith(fontSize: 10),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  Text('Comparación de campos clave', style: textTheme.titleMedium),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: colors.border),
                    ),
                    child: Column(
                      children: [
                        for (var i = 0; i < result.fields.length; i++) ...[
                          if (i > 0) const Divider(),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      result.fields[i].label,
                                      style: textTheme.labelMedium?.copyWith(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: (result.fields[i].isDifferent
                                                ? colors.warning
                                                : colors.success)
                                            .withAlpha(26),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        result.fields[i].isDifferent
                                            ? 'Diferente'
                                            : 'Igual',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: result.fields[i].isDifferent
                                              ? colors.warning
                                              : colors.success,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'A: ${result.fields[i].valueA}',
                                        style: textTheme.bodyMedium
                                            ?.copyWith(fontSize: 13),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'B: ${result.fields[i].valueB}',
                                        style: textTheme.bodyMedium?.copyWith(
                                          fontSize: 13,
                                          fontWeight: result.fields[i].isDifferent
                                              ? FontWeight.w600
                                              : FontWeight.w400,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  Row(
                    children: [
                      ChoiceChip(
                        label: Text(
                          'Diferencias (${result.onlyInA.length + result.onlyInB.length})',
                        ),
                        selected: _diffTab == 0,
                        onSelected: (_) => setState(() => _diffTab = 0),
                        selectedColor: colors.accent,
                        backgroundColor: colors.surface,
                        labelStyle: TextStyle(
                          color: _diffTab == 0
                              ? colors.onAccent
                              : colors.textPrimary,
                          fontSize: 12,
                        ),
                        showCheckmark: false,
                      ),
                      const SizedBox(width: 8),
                      ChoiceChip(
                        label: Text(
                          'Coincidencias (${result.commonLines.length})',
                        ),
                        selected: _diffTab == 1,
                        onSelected: (_) => setState(() => _diffTab = 1),
                        selectedColor: colors.accent,
                        backgroundColor: colors.surface,
                        labelStyle: TextStyle(
                          color: _diffTab == 1
                              ? colors.onAccent
                              : colors.textPrimary,
                          fontSize: 12,
                        ),
                        showCheckmark: false,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  if (_diffTab == 0) ...[
                    if (result.onlyInA.isEmpty && result.onlyInB.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.border),
                        ),
                        child: Text(
                          (docA!.ocrText.trim().isEmpty ||
                                  docB!.ocrText.trim().isEmpty)
                              ? 'Al menos uno de los documentos no tiene texto OCR todavía. Ábrelo en tu Bóveda y extrae el OCR para ver diferencias línea por línea.'
                              : 'No se encontraron diferencias de texto entre ambos documentos.',
                          style: textTheme.labelMedium,
                        ),
                      )
                    else ...[
                      if (result.onlyInA.isNotEmpty) ...[
                        Text(
                          'Solo en Doc A (${result.onlyInA.length})',
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.danger,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        ...result.onlyInA.take(25).map(
                              (line) => _DiffLineTile(
                                prefix: '−',
                                text: line,
                                color: colors.danger,
                              ),
                            ),
                        const SizedBox(height: 10),
                      ],
                      if (result.onlyInB.isNotEmpty) ...[
                        Text(
                          'Solo en Doc B (${result.onlyInB.length})',
                          style: textTheme.labelMedium?.copyWith(
                            color: colors.success,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        ...result.onlyInB.take(25).map(
                              (line) => _DiffLineTile(
                                prefix: '+',
                                text: line,
                                color: colors.success,
                              ),
                            ),
                      ],
                    ],
                  ] else ...[
                    if (result.commonLines.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.border),
                        ),
                        child: Text(
                          'Sin líneas comunes detectadas.',
                          style: textTheme.labelMedium,
                        ),
                      )
                    else
                      ...result.commonLines.take(30).map(
                            (line) => _DiffLineTile(
                              prefix: '=',
                              text: line,
                              color: colors.accent,
                            ),
                          ),
                  ],
                ],
              ],
            ),
    );
  }
}

class _DocSlotCard extends StatelessWidget {
  const _DocSlotCard({
    required this.badge,
    required this.doc,
    required this.onTap,
  });

  final String badge;
  final AuraDocument? doc;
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
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                badge,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: colors.accent,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                doc?.title ?? 'Elegir...',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium?.copyWith(fontSize: 13),
              ),
              const SizedBox(height: 2),
              Text(
                doc != null ? doc!.category : 'Toca para cambiar',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelMedium?.copyWith(fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DiffLineTile extends StatelessWidget {
  const _DiffLineTile({
    required this.prefix,
    required this.text,
    required this.color,
  });

  final String prefix;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withAlpha(18),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withAlpha(70)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            prefix,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: color,
              fontSize: 13,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 12,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
