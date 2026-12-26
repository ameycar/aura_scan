import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../settings/providers/preferences_provider.dart';
import 'aura_billing_service.dart';

Future<bool> showAuraPlusPaywall(
  BuildContext context, {
  String? reason,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.auraColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _AuraPlusPaywallSheet(reason: reason),
  );
  return result == true;
}

class _AuraPlusPaywallSheet extends ConsumerStatefulWidget {
  const _AuraPlusPaywallSheet({this.reason});

  final String? reason;

  @override
  ConsumerState<_AuraPlusPaywallSheet> createState() =>
      _AuraPlusPaywallSheetState();
}

class _AuraPlusPaywallSheetState extends ConsumerState<_AuraPlusPaywallSheet> {
  bool _selectAnnual = true;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;
    final billing = ref.watch(auraBillingProvider);
    final prefs = ref.watch(preferencesProvider);

    if (prefs.isAuraPlusUnlocked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context, true);
      });
    }

    final annual = billing.annualProduct;
    final monthly = billing.monthlyProduct;
    final selectedProduct = _selectAnnual ? annual : monthly;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.workspace_premium_rounded,
                  color: AppColors.goldAccent,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'AURA PLUS',
                    style: textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context, false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (widget.reason != null && widget.reason!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                widget.reason!,
                style: textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 14),
            _BenefitRow(text: 'IA en la nube sin límite diario (Conversor Pro, AURA COUNT y AURA AI)'),
            _BenefitRow(text: 'Tema exclusivo Executive Gold'),
            _BenefitRow(text: '100 % sin anuncios • Cancela cuando quieras en Google Play'),
            const SizedBox(height: 16),

            // Plan Anual (Destacado)
            _PlanOptionCard(
              selected: _selectAnnual,
              title: 'Plan Anual',
              subtitle: 'Ahorra más del 40 % • Pago anual',
              badge: 'MÁS POPULAR',
              price: annual?.price ?? 'S/ 69.90 / año',
              onTap: () => setState(() => _selectAnnual = true),
            ),
            const SizedBox(height: 10),

            // Plan Mensual
            _PlanOptionCard(
              selected: !_selectAnnual,
              title: 'Plan Mensual',
              subtitle: 'Flexible • Renovación mensual',
              price: monthly?.price ?? 'S/ 9.90 / mes',
              onTap: () => setState(() => _selectAnnual = false),
            ),

            if (billing.errorMessage != null &&
                billing.errorMessage!.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                billing.errorMessage!,
                style: const TextStyle(color: Colors.amber, fontSize: 12),
              ),
            ],
            const SizedBox(height: 16),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.goldAccent,
                  foregroundColor: const Color(0xFF080C14),
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: billing.loading || billing.purchasing
                    ? null
                    : () async {
                        if (selectedProduct == null) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Plan en preparación en Google Play. Reintenta en unos minutos.',
                              ),
                            ),
                          );
                          await ref
                              .read(auraBillingProvider.notifier)
                              .initialize();
                          return;
                        }
                        await ref
                            .read(auraBillingProvider.notifier)
                            .buyProduct(selectedProduct);
                      },
                child: billing.purchasing || billing.loading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF080C14),
                        ),
                      )
                    : Text(
                        _selectAnnual
                            ? 'Suscribirme al Plan Anual'
                            : 'Suscribirme al Plan Mensual',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Center(
              child: TextButton(
                onPressed: billing.purchasing
                    ? null
                    : () => ref
                        .read(auraBillingProvider.notifier)
                        .restorePurchases(),
                child: const Text('Restaurar compra anterior'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BenefitRow extends StatelessWidget {
  const _BenefitRow({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.check_circle_rounded,
            size: 17,
            color: context.auraColors.success,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanOptionCard extends StatelessWidget {
  const _PlanOptionCard({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.price,
    required this.onTap,
    this.badge,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final String price;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected ? AppColors.goldAccent.withAlpha(24) : colors.background,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? AppColors.goldAccent : colors.border,
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              color: selected ? AppColors.goldAccent : colors.textSecondary,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.goldAccent,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badge!,
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF080C14),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              price,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
