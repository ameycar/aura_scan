import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import '../settings/providers/preferences_provider.dart';

class AuraBillingIds {
  static const String monthly = 'aura_plus_monthly';
  static const String annual = 'aura_plus_annual';
  static const Set<String> all = {monthly, annual};
}

class AuraBillingState {
  const AuraBillingState({
    this.storeAvailable = false,
    this.loading = false,
    this.purchasing = false,
    this.products = const [],
    this.errorMessage,
  });

  final bool storeAvailable;
  final bool loading;
  final bool purchasing;
  final List<ProductDetails> products;
  final String? errorMessage;

  ProductDetails? get monthlyProduct {
    for (final p in products) {
      if (p.id == AuraBillingIds.monthly) return p;
    }
    return null;
  }

  ProductDetails? get annualProduct {
    for (final p in products) {
      if (p.id == AuraBillingIds.annual) return p;
    }
    return null;
  }

  AuraBillingState copyWith({
    bool? storeAvailable,
    bool? loading,
    bool? purchasing,
    List<ProductDetails>? products,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AuraBillingState(
      storeAvailable: storeAvailable ?? this.storeAvailable,
      loading: loading ?? this.loading,
      purchasing: purchasing ?? this.purchasing,
      products: products ?? this.products,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class AuraBillingController extends Notifier<AuraBillingState> {
  final InAppPurchase _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _subscription;
  bool _initialized = false;

  @override
  AuraBillingState build() {
    ref.onDispose(() {
      _subscription?.cancel();
    });
    if (!_initialized) {
      _initialized = true;
      Future.microtask(initialize);
    }
    return const AuraBillingState(loading: true);
  }

  Future<void> initialize() async {
    if (kIsWeb) {
      state = const AuraBillingState(
        storeAvailable: false,
        loading: false,
        errorMessage: 'Los pagos con Google Play están disponibles en la app Android.',
      );
      return;
    }

    state = state.copyWith(loading: true, clearError: true);
    try {
      final available = await _iap.isAvailable();
      if (!available) {
        state = state.copyWith(
          storeAvailable: false,
          loading: false,
          errorMessage: 'Google Play Billing no está disponible en este dispositivo.',
        );
        return;
      }

      _subscription ??= _iap.purchaseStream.listen(
        _onPurchaseUpdates,
        onError: (Object err) {
          state = state.copyWith(
            purchasing: false,
            errorMessage: 'Error en Google Play: $err',
          );
        },
      );

      final response = await _iap.queryProductDetails(AuraBillingIds.all);
      state = state.copyWith(
        storeAvailable: true,
        loading: false,
        products: response.productDetails,
        errorMessage: response.error?.message,
      );
    } catch (e) {
      state = state.copyWith(
        storeAvailable: false,
        loading: false,
        errorMessage: 'No se pudo conectar con Google Play: $e',
      );
    }
  }

  Future<bool> buyProduct(ProductDetails product) async {
    if (kIsWeb || !state.storeAvailable || state.purchasing) return false;
    state = state.copyWith(purchasing: true, clearError: true);
    try {
      final param = PurchaseParam(productDetails: product);
      // En Google Play Billing, las suscripciones usan buyNonConsumable
      final started = await _iap.buyNonConsumable(purchaseParam: param);
      if (!started) {
        state = state.copyWith(
          purchasing: false,
          errorMessage: 'No se pudo abrir la ventana de pago de Google Play.',
        );
      }
      return started;
    } catch (e) {
      state = state.copyWith(
        purchasing: false,
        errorMessage: 'Error al iniciar la compra: $e',
      );
      return false;
    }
  }

  Future<void> restorePurchases() async {
    if (kIsWeb || !state.storeAvailable) return;
    state = state.copyWith(purchasing: true, clearError: true);
    try {
      await _iap.restorePurchases();
      // Si no llega ningún evento en 3s, liberamos el indicador
      Future.delayed(const Duration(seconds: 3), () {
        if (state.purchasing) {
          state = state.copyWith(purchasing: false);
        }
      });
    } catch (e) {
      state = state.copyWith(
        purchasing: false,
        errorMessage: 'No se pudieron restaurar compras: $e',
      );
    }
  }

  Future<void> _onPurchaseUpdates(List<PurchaseDetails> purchases) async {
    for (final purchase in purchases) {
      if (purchase.status == PurchaseStatus.pending) {
        state = state.copyWith(purchasing: true, clearError: true);
      } else if (purchase.status == PurchaseStatus.error) {
        state = state.copyWith(
          purchasing: false,
          errorMessage:
              purchase.error?.message ?? 'La compra fue cancelada o falló.',
        );
      } else if (purchase.status == PurchaseStatus.canceled) {
        state = state.copyWith(purchasing: false, clearError: true);
      } else if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        if (AuraBillingIds.all.contains(purchase.productID)) {
          await ref
              .read(preferencesProvider.notifier)
              .setAuraPlusUnlocked(true);
        }
        state = state.copyWith(purchasing: false, clearError: true);
      }

      if (purchase.pendingCompletePurchase) {
        await _iap.completePurchase(purchase);
      }
    }
  }
}

final auraBillingProvider =
    NotifierProvider<AuraBillingController, AuraBillingState>(
  AuraBillingController.new,
);
