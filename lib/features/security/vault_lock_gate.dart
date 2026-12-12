import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../settings/providers/preferences_provider.dart';

class VaultLockGate extends ConsumerStatefulWidget {
  const VaultLockGate({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  ConsumerState<VaultLockGate> createState() => _VaultLockGateState();
}

class _VaultLockGateState extends ConsumerState<VaultLockGate>
    with WidgetsBindingObserver {
  String _enteredPin = '';
  String? _errorText;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed && _pausedAt != null) {
      final elapsed = DateTime.now().difference(_pausedAt!);
      _pausedAt = null;
      // Bloquear solo tras 2 minutos fuera para no interrumpir la cámara ni compartir
      if (elapsed >= const Duration(minutes: 2)) {
        ref.read(vaultLockProvider.notifier).lock();
      }
    }
  }

  void _appendDigit(String digit) {
    if (_enteredPin.length >= 4) return;
    final next = '$_enteredPin$digit';
    setState(() {
      _enteredPin = next;
      _errorText = null;
    });

    if (next.length == 4) {
      final expected = ref.read(preferencesProvider).vaultPin;
      if (next == expected) {
        setState(() {
          _enteredPin = '';
          _errorText = null;
        });
        ref.read(vaultLockProvider.notifier).unlock();
      } else {
        setState(() {
          _enteredPin = '';
          _errorText = 'PIN incorrecto. Inténtalo nuevamente.';
        });
      }
    }
  }

  void _backspace() {
    if (_enteredPin.isEmpty) return;
    setState(() {
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
      _errorText = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(preferencesProvider);
    final isLocked = ref.watch(vaultLockProvider);

    if (!prefs.isVaultLockEnabled || !isLocked) {
      return widget.child;
    }

    final colors = context.auraColors;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset(
                  'assets/images/app_icon.png',
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: colors.accent.withAlpha(28),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.lock_outline_rounded,
                      size: 32,
                      color: colors.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text('Bóveda protegida', style: textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                'Ingresa tu PIN de 4 dígitos para acceder a AURA SCAN',
                textAlign: TextAlign.center,
                style: textTheme.labelMedium?.copyWith(fontSize: 13),
              ),
              const SizedBox(height: 24),

              // Indicadores de los 4 dígitos
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(4, (index) {
                  final filled = index < _enteredPin.length;
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    width: 16,
                    height: 16,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: filled ? colors.accent : Colors.transparent,
                      border: Border.all(
                        color: filled ? colors.accent : colors.border,
                        width: 2,
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 20,
                child: _errorText != null
                    ? Text(
                        _errorText!,
                        style: TextStyle(
                          color: colors.danger,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 16),

              // Teclado numérico minimalista
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 270),
                child: Column(
                  children: [
                    _PinRow(
                      digits: const ['1', '2', '3'],
                      onDigit: _appendDigit,
                    ),
                    const SizedBox(height: 12),
                    _PinRow(
                      digits: const ['4', '5', '6'],
                      onDigit: _appendDigit,
                    ),
                    const SizedBox(height: 12),
                    _PinRow(
                      digits: const ['7', '8', '9'],
                      onDigit: _appendDigit,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const SizedBox(width: 72, height: 58),
                        _PinKey(
                          label: '0',
                          onTap: () => _appendDigit('0'),
                        ),
                        SizedBox(
                          width: 72,
                          height: 58,
                          child: IconButton(
                            tooltip: 'Borrar',
                            onPressed: _backspace,
                            icon: Icon(
                              Icons.backspace_outlined,
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                      ],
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

class _PinRow extends StatelessWidget {
  const _PinRow({
    required this.digits,
    required this.onDigit,
  });

  final List<String> digits;
  final ValueChanged<String> onDigit;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: digits
          .map(
            (d) => _PinKey(
              label: d,
              onTap: () => onDigit(d),
            ),
          )
          .toList(),
    );
  }
}

class _PinKey extends StatelessWidget {
  const _PinKey({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.auraColors;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 72,
          height: 58,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colors.border),
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
