import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_theme.dart';

class AppPreferences {
  const AppPreferences({
    this.currency = 'PEN',
    this.cloudSyncEnabled = false,
    this.vaultPin,
    this.biometricEnabled = false,
    this.isAuraPlusUnlocked = false,
    this.lastBackupAt,
    this.onlineAiEnabled = false,
    this.businessModeEnabled = false,
    this.businessName = '',
    this.businessTaxId = '',
    this.geminiApiKey = '',
    this.geminiVisionModel = 'gemini-3.8-flash',
    this.auraCloudUrl = '',
    this.auraCloudToken = '',
  });

  final String currency; // PEN, USD, EUR
  final bool cloudSyncEnabled;
  final String? vaultPin;
  final bool biometricEnabled;
  final bool isAuraPlusUnlocked;
  final DateTime? lastBackupAt;
  final bool onlineAiEnabled;
  final bool businessModeEnabled;
  final String businessName;
  final String businessTaxId;
  final String geminiApiKey;
  final String geminiVisionModel;
  final String auraCloudUrl;
  final String auraCloudToken;

  bool get isVaultLockEnabled => vaultPin != null && vaultPin!.length == 4;
  bool get hasGeminiApiKey => geminiApiKey.trim().isNotEmpty;
  bool get hasAuraCloudServer => auraCloudUrl.trim().isNotEmpty;
  bool get hasAnyVisionBackend => hasAuraCloudServer || hasGeminiApiKey;

  String get currencySymbol => switch (currency) {
        'USD' => r'US$',
        'EUR' => '€',
        _ => 'S/',
      };

  String get currencyLabel => switch (currency) {
        'USD' => 'USD (US\$)',
        'EUR' => 'EUR (€)',
        _ => 'PEN (S/)',
      };

  String formatAmount(double amount) {
    return '$currencySymbol ${amount.toStringAsFixed(2)}';
  }

  String? get formattedLastBackup {
    final dt = lastBackupAt;
    if (dt == null) return null;
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$d/$m/${dt.year} • $hh:$mm';
  }

  AppPreferences copyWith({
    String? currency,
    bool? cloudSyncEnabled,
    String? vaultPin,
    bool clearVaultPin = false,
    bool? biometricEnabled,
    bool? isAuraPlusUnlocked,
    DateTime? lastBackupAt,
    bool? onlineAiEnabled,
    bool? businessModeEnabled,
    String? businessName,
    String? businessTaxId,
    String? geminiApiKey,
    String? geminiVisionModel,
    String? auraCloudUrl,
    String? auraCloudToken,
  }) {
    return AppPreferences(
      currency: currency ?? this.currency,
      cloudSyncEnabled: cloudSyncEnabled ?? this.cloudSyncEnabled,
      vaultPin: clearVaultPin ? null : (vaultPin ?? this.vaultPin),
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      isAuraPlusUnlocked: isAuraPlusUnlocked ?? this.isAuraPlusUnlocked,
      lastBackupAt: lastBackupAt ?? this.lastBackupAt,
      onlineAiEnabled: onlineAiEnabled ?? this.onlineAiEnabled,
      businessModeEnabled: businessModeEnabled ?? this.businessModeEnabled,
      businessName: businessName ?? this.businessName,
      businessTaxId: businessTaxId ?? this.businessTaxId,
      geminiApiKey: geminiApiKey ?? this.geminiApiKey,
      geminiVisionModel: geminiVisionModel ?? this.geminiVisionModel,
      auraCloudUrl: auraCloudUrl ?? this.auraCloudUrl,
      auraCloudToken: auraCloudToken ?? this.auraCloudToken,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'currency': currency,
      'cloudSyncEnabled': cloudSyncEnabled,
      'vaultPin': vaultPin,
      'biometricEnabled': biometricEnabled,
      'isAuraPlusUnlocked': isAuraPlusUnlocked,
      'lastBackupAt': lastBackupAt?.toIso8601String(),
      'onlineAiEnabled': onlineAiEnabled,
      'businessModeEnabled': businessModeEnabled,
      'businessName': businessName,
      'businessTaxId': businessTaxId,
      'geminiApiKey': geminiApiKey,
      'geminiVisionModel': geminiVisionModel,
      'auraCloudUrl': auraCloudUrl,
      'auraCloudToken': auraCloudToken,
    };
  }

  factory AppPreferences.fromJson(Map<String, dynamic> json) {
    final model = (json['geminiVisionModel'] as String?)?.trim() ?? '';
    return AppPreferences(
      currency: json['currency'] as String? ?? 'PEN',
      cloudSyncEnabled: json['cloudSyncEnabled'] as bool? ?? false,
      vaultPin: json['vaultPin'] as String?,
      biometricEnabled: json['biometricEnabled'] as bool? ?? false,
      isAuraPlusUnlocked: json['isAuraPlusUnlocked'] as bool? ?? false,
      lastBackupAt: DateTime.tryParse(json['lastBackupAt'] as String? ?? ''),
      onlineAiEnabled: json['onlineAiEnabled'] as bool? ?? false,
      businessModeEnabled: json['businessModeEnabled'] as bool? ?? false,
      businessName: json['businessName'] as String? ?? '',
      businessTaxId: json['businessTaxId'] as String? ?? '',
      geminiApiKey: json['geminiApiKey'] as String? ?? '',
      geminiVisionModel: model.isNotEmpty ? model : 'gemini-3.8-flash',
      auraCloudUrl: json['auraCloudUrl'] as String? ?? '',
      auraCloudToken: json['auraCloudToken'] as String? ?? '',
    );
  }
}

class PreferencesController extends Notifier<AppPreferences> {
  static const String _storageKey = 'aura_scan_preferences_v1';

  @override
  AppPreferences build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return const AppPreferences();
    try {
      return AppPreferences.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const AppPreferences();
    }
  }

  Future<void> _save(AppPreferences next) async {
    state = next;
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_storageKey, jsonEncode(next.toJson()));
  }

  Future<void> setCurrency(String code) async {
    await _save(state.copyWith(currency: code));
  }

  Future<void> setCloudSyncEnabled(bool enabled) async {
    await _save(state.copyWith(cloudSyncEnabled: enabled));
  }

  Future<void> setVaultPin(String pin) async {
    await _save(state.copyWith(vaultPin: pin));
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    await _save(state.copyWith(biometricEnabled: enabled));
  }

  Future<void> clearVaultPin() async {
    await _save(
      state.copyWith(clearVaultPin: true, biometricEnabled: false),
    );
    ref.read(vaultLockProvider.notifier).unlock();
  }

  Future<void> setAuraPlusUnlocked(bool unlocked) async {
    await _save(state.copyWith(isAuraPlusUnlocked: unlocked));
  }

  Future<void> markBackupCompleted() async {
    await _save(state.copyWith(lastBackupAt: DateTime.now()));
  }

  Future<void> setOnlineAiEnabled(bool enabled) async {
    await _save(state.copyWith(onlineAiEnabled: enabled));
  }

  Future<void> setBusinessModeEnabled(bool enabled) async {
    await _save(state.copyWith(businessModeEnabled: enabled));
  }

  Future<void> setBusinessProfile({
    required String name,
    required String taxId,
  }) async {
    await _save(
      state.copyWith(
        businessName: name.trim(),
        businessTaxId: taxId.trim(),
      ),
    );
  }

  Future<void> setGeminiVisionConfig({
    required String apiKey,
    String? model,
  }) async {
    final cleanedKey = apiKey.trim();
    final nextModel = (model != null && model.trim().isNotEmpty)
        ? model.trim()
        : state.geminiVisionModel;
    await _save(
      state.copyWith(
        geminiApiKey: cleanedKey,
        geminiVisionModel: nextModel,
        onlineAiEnabled: cleanedKey.isNotEmpty ? true : state.onlineAiEnabled,
      ),
    );
  }

  Future<void> setAuraCloudConfig({
    required String url,
    required String token,
  }) async {
    final cleanedUrl = url.trim();
    final cleanedToken = token.trim();
    await _save(
      state.copyWith(
        auraCloudUrl: cleanedUrl,
        auraCloudToken: cleanedToken,
        onlineAiEnabled:
            cleanedUrl.isNotEmpty ? true : state.onlineAiEnabled,
      ),
    );
  }
}

final preferencesProvider =
    NotifierProvider<PreferencesController, AppPreferences>(
  PreferencesController.new,
);

class VaultLockController extends Notifier<bool> {
  @override
  bool build() {
    return ref.read(preferencesProvider).isVaultLockEnabled;
  }

  void lock() {
    if (ref.read(preferencesProvider).isVaultLockEnabled) {
      state = true;
    }
  }

  void unlock() {
    state = false;
  }
}

final vaultLockProvider = NotifierProvider<VaultLockController, bool>(
  VaultLockController.new,
);
