import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/theme/app_theme.dart';
import '../documents/models/aura_document.dart';
import '../documents/providers/documents_provider.dart';
import 'models/radar_alert.dart';
import 'providers/radar_provider.dart';

class RadarScreen extends ConsumerStatefulWidget {
  const RadarScreen({super.key});

  @override
  ConsumerState<RadarScreen> createState() => _RadarScreenState();
}

class _RadarScreenState extends ConsumerState<RadarScreen> {
  static const List<String> _radarCategories = [
    'Recibos',
    'Facturas',
    'Identidad',
    'Contratos',
    'Garantía',
    'Seguro',
    'Otros',
  ];

  RadarUrgency? _selectedFilter;

  AuraDocument? _findLinkedDoc(List<AuraDocument> docs, String? docId) {
    if (docId == null) return null;
    for (final d in docs) {
      if (d.id == docId) return d;
    }
    return null;
  }

  Color _colorForUrgency(RadarUrgency urgency, AuraColorsExtension colors) {
    return switch (urgency) {
      RadarUrgency.urgent => colors.danger,
      RadarUrgency.upcoming => colors.warning,
      RadarUrgency.renewal => colors.accent,
      RadarUrgency.valid => colors.success,
      RadarUrgency.completed => colors.textSecondary,
    };
  }

  String _labelForUrgency(RadarUrgency urgency) {
    return switch (urgency) {
      RadarUrgency.urgent => 'Urgente',
      RadarUrgency.upcoming => 'Próximo',
      RadarUrgency.renewal => 'Renovación',
      RadarUrgency.valid => 'Vigente',
      RadarUrgency.completed => 'Completado',
    };
  }

  Future<void> _openCreateAlertModal() async {
    final titleCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    var category = _radarCategories.first;
    var dueDate = DateTime.now().add(const Duration(days: 7));
    final selectedOffsets = <int>{30, 7, 1};

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.auraColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (modalContext) {
        return StatefulBuilder(
          builder: (modalContext, setModalState) {
            final colors = modalContext.auraColors;
            final bottomInset = MediaQuery.of(modalContext).viewInsets.bottom;
            final d = dueDate.day.toString().padLeft(2, '0');
            final m = dueDate.month.toString().padLeft(2, '0');
            final formatted = '$d/$m/${dueDate.year}';

            return Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Nuevo recordatorio en Radar',
                    style: Theme.of(modalContext).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: titleCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Documento o compromiso (ej. Recibo de luz, SOAT)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: category,
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Tipo',
                          ),
                          items: _radarCategories
                              .map(
                                (c) => DropdownMenuItem(
                                  value: c,
                                  child: Text(c, overflow: TextOverflow.ellipsis),
                                ),
                              )
                              .toList(),
                          onChanged: (v) {
                            if (v != null) setModalState(() => category = v);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                          ),
                          onPressed: () async {
                            final picked = await showDatePicker(
                              context: modalContext,
                              initialDate: dueDate,
                              firstDate: DateTime(2020),
                              lastDate: DateTime(2040),
                            );
                            if (picked != null) {
                              setModalState(() => dueDate = picked);
                            }
                          },
                          icon: const Icon(Icons.event_outlined, size: 18),
                          label: Text(formatted),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Notificaciones locales (antes del vencimiento)',
                    style: Theme.of(modalContext).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: const [30, 7, 1].map((days) {
                      final active = selectedOffsets.contains(days);
                      return FilterChip(
                        label: Text(
                          days == 1 ? '1 día antes' : '$days días antes',
                        ),
                        selected: active,
                        onSelected: (v) {
                          setModalState(() {
                            if (v) {
                              selectedOffsets.add(days);
                            } else {
                              selectedOffsets.remove(days);
                            }
                          });
                        },
                        selectedColor: colors.accent,
                        backgroundColor: colors.background,
                        labelStyle: TextStyle(
                          color: active ? colors.onAccent : colors.textPrimary,
                          fontSize: 12,
                        ),
                        showCheckmark: false,
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: notesCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Nota (opcional)',
                    ),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: () async {
                      await ref.read(radarProvider.notifier).addAlert(
                            title: titleCtrl.text.trim().isEmpty
                                ? 'Vencimiento $category'
                                : titleCtrl.text.trim(),
                            category: category,
                            dueDate: dueDate,
                            remindDays: selectedOffsets.toList(),
                            notes: notesCtrl.text.trim(),
                          );
                      if (!modalContext.mounted) return;
                      Navigator.pop(modalContext);
                    },
                    icon: const Icon(Icons.notifications_active_outlined),
                    label: const Text('Programar alerta local'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    titleCtrl.dispose();
    notesCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final alerts = ref.watch(radarProvider);
    final docs = ref.watch(documentsProvider);

    final urgentCount =
        alerts.where((a) => a.urgency == RadarUrgency.urgent).length;
    final upcomingCount =
        alerts.where((a) => a.urgency == RadarUrgency.upcoming).length;
    final renewalCount =
        alerts.where((a) => a.urgency == RadarUrgency.renewal).length;
    final validCount =
        alerts.where((a) => a.urgency == RadarUrgency.valid).length;

    final filtered = _selectedFilter == null
        ? alerts
        : alerts.where((a) => a.urgency == _selectedFilter).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('AURA RADAR'),
        actions: [
          IconButton(
            tooltip: 'Agregar recordatorio',
            onPressed: _openCreateAlertModal,
            icon: const Icon(Icons.add_alert_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
        children: [
          Text(
            'Control local de vencimientos, renovaciones y garantías sin enviar documentos a la nube.',
            style: textTheme.bodyMedium?.copyWith(color: colors.textSecondary),
          ),
          const SizedBox(height: 14),

          // Semáforo de 4 estados
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            childAspectRatio: 2.25,
            children: [
              _SemaphoreCard(
                label: 'Urgentes',
                count: urgentCount,
                color: colors.danger,
                selected: _selectedFilter == RadarUrgency.urgent,
                onTap: () => setState(() {
                  _selectedFilter = _selectedFilter == RadarUrgency.urgent
                      ? null
                      : RadarUrgency.urgent;
                }),
              ),
              _SemaphoreCard(
                label: 'Próximos',
                count: upcomingCount,
                color: colors.warning,
                selected: _selectedFilter == RadarUrgency.upcoming,
                onTap: () => setState(() {
                  _selectedFilter = _selectedFilter == RadarUrgency.upcoming
                      ? null
                      : RadarUrgency.upcoming;
                }),
              ),
              _SemaphoreCard(
                label: 'Renovaciones',
                count: renewalCount,
                color: colors.accent,
                selected: _selectedFilter == RadarUrgency.renewal,
                onTap: () => setState(() {
                  _selectedFilter = _selectedFilter == RadarUrgency.renewal
                      ? null
                      : RadarUrgency.renewal;
                }),
              ),
              _SemaphoreCard(
                label: 'Vigentes',
                count: validCount,
                color: colors.success,
                selected: _selectedFilter == RadarUrgency.valid,
                onTap: () => setState(() {
                  _selectedFilter = _selectedFilter == RadarUrgency.valid
                      ? null
                      : RadarUrgency.valid;
                }),
              ),
            ],
          ),
          const SizedBox(height: 16),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _selectedFilter == null
                    ? 'Todos los recordatorios (${filtered.length})'
                    : '${_labelForUrgency(_selectedFilter!)} (${filtered.length})',
                style: textTheme.titleMedium,
              ),
              if (_selectedFilter != null)
                TextButton(
                  onPressed: () => setState(() => _selectedFilter = null),
                  child: const Text('Ver todos'),
                ),
            ],
          ),
          const SizedBox(height: 8),

          if (filtered.isEmpty)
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
                    Icons.radar_rounded,
                    size: 40,
                    color: colors.textSecondary,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Sin alertas en esta vista',
                    style: textTheme.titleMedium?.copyWith(fontSize: 15),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Escanea un recibo, DNI o contrato para detectar su vencimiento automáticamente, o crea una alerta manual.',
                    textAlign: TextAlign.center,
                    style: textTheme.labelMedium,
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: 220,
                    child: ElevatedButton.icon(
                      onPressed: _openCreateAlertModal,
                      icon: const Icon(Icons.add_alert_outlined, size: 19),
                      label: const Text('Crear recordatorio'),
                    ),
                  ),
                ],
              ),
            )
          else
            Column(
              children: filtered.map((alert) {
                final badgeColor = _colorForUrgency(alert.urgency, colors);
                final linked = _findLinkedDoc(docs, alert.documentId);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: alert.urgency == RadarUrgency.urgent
                            ? colors.danger.withAlpha(140)
                            : colors.border,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Checkbox(
                          value: alert.isCompleted,
                          activeColor: colors.success,
                          onChanged: (_) => ref
                              .read(radarProvider.notifier)
                              .toggleCompleted(alert),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      alert.title,
                                      style: textTheme.titleMedium?.copyWith(
                                        fontSize: 14,
                                        decoration: alert.isCompleted
                                            ? TextDecoration.lineThrough
                                            : null,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withAlpha(26),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      alert.statusLabel,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: badgeColor,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${alert.category} • Fecha: ${alert.formattedDueDate}',
                                style: textTheme.labelMedium,
                              ),
                              if (alert.notes.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  alert.notes,
                                  style: textTheme.labelMedium?.copyWith(
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                              if (linked != null)
                                GestureDetector(
                                  onTap: () => context.push(
                                    '/documents/view',
                                    extra: linked,
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 5),
                                    child: Text(
                                      'Abrir documento adjunto →',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: colors.accent,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: 'Eliminar',
                          onPressed: () =>
                              ref.read(radarProvider.notifier).deleteAlert(alert),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

class _SemaphoreCard extends StatelessWidget {
  const _SemaphoreCard({
    required this.label,
    required this.count,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final Color color;
  final bool selected;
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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? color : colors.border,
              width: selected ? 1.8 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$count',
                      style: textTheme.titleLarge?.copyWith(fontSize: 18),
                    ),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
