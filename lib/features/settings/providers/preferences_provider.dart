import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/config/aura_cloud_defaults.dart';
import '../../../core/theme/app_theme.dart';

String _todayQuotaKey() {
  final now = DateTime.now();
  final m = now.month.toString().padLeft(2, '0');
  final d = now.day.toString().padLeft(2, '0');
  return '${now.year}-$m-$d';
}

class AppPreferences {
  const AppPreferences({
    this.currency = 'PEN',
    this.languageCode = 'es',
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
    this.geminiVisionModel = 'gemini-2.5-flash',
    this.auraCloudUrl = '',
    this.auraCloudToken = '',
    this.onboardingCompleted = false,
    this.aiQuotaDate = '',
    this.aiQuotaUsed = 0,
  });

  static const int dailyFreeAiLimit = 5;

  final String currency; // PEN, USD, EUR
  final String languageCode; // es, en, pt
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
  final bool onboardingCompleted;
  final String aiQuotaDate;
  final int aiQuotaUsed;

  bool get isVaultLockEnabled => vaultPin != null && vaultPin!.length == 4;
  bool get hasGeminiApiKey => geminiApiKey.trim().isNotEmpty;
  bool get hasAuraCloudServer => auraCloudUrl.trim().isNotEmpty;
  bool get hasAnyVisionBackend => hasAuraCloudServer || hasGeminiApiKey;

  int get todayAiUsed => aiQuotaDate == _todayQuotaKey() ? aiQuotaUsed : 0;

  int get remainingFreeAiUses {
    if (isAuraPlusUnlocked) return 999;
    final left = dailyFreeAiLimit - todayAiUsed;
    return left < 0 ? 0 : left;
  }

  bool get canUseCloudAi => isAuraPlusUnlocked || remainingFreeAiUses > 0;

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

  String get languageLabel => switch (languageCode) {
        'en' => 'English',
        'pt' => 'Português',
        _ => 'Español',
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
    String? languageCode,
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
    bool? onboardingCompleted,
    String? aiQuotaDate,
    int? aiQuotaUsed,
  }) {
    return AppPreferences(
      currency: currency ?? this.currency,
      languageCode: languageCode ?? this.languageCode,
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
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      aiQuotaDate: aiQuotaDate ?? this.aiQuotaDate,
      aiQuotaUsed: aiQuotaUsed ?? this.aiQuotaUsed,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'currency': currency,
      'languageCode': languageCode,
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
      'onboardingCompleted': onboardingCompleted,
      'aiQuotaDate': aiQuotaDate,
      'aiQuotaUsed': aiQuotaUsed,
    };
  }

  factory AppPreferences.fromJson(Map<String, dynamic> json) {
    final model = (json['geminiVisionModel'] as String?)?.trim() ?? '';
    final savedUrl = (json['auraCloudUrl'] as String?)?.trim() ?? '';
    final savedToken = (json['auraCloudToken'] as String?)?.trim() ?? '';
    final effectiveUrl =
        savedUrl.isNotEmpty ? savedUrl : AuraCloudDefaults.url.trim();
    final effectiveToken =
        savedToken.isNotEmpty ? savedToken : AuraCloudDefaults.token.trim();

    return AppPreferences(
      currency: json['currency'] as String? ?? 'PEN',
      languageCode: json['languageCode'] as String? ?? 'es',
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
      geminiVisionModel: model.isNotEmpty ? model : 'gemini-2.5-flash',
      auraCloudUrl: effectiveUrl,
      auraCloudToken: effectiveToken,
      onboardingCompleted: json['onboardingCompleted'] as bool? ?? false,
      aiQuotaDate: json['aiQuotaDate'] as String? ?? '',
      aiQuotaUsed: (json['aiQuotaUsed'] as num?)?.toInt() ?? 0,
    );
  }
}

class PreferencesController extends Notifier<AppPreferences> {
  static const String _storageKey = 'aura_scan_preferences_v1';

  @override
  AppPreferences build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      return AppPreferences(
        auraCloudUrl: AuraCloudDefaults.url.trim(),
        auraCloudToken: AuraCloudDefaults.token.trim(),
        onlineAiEnabled: AuraCloudDefaults.isConfigured,
      );
    }
    try {
      return AppPreferences.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return AppPreferences(
        auraCloudUrl: AuraCloudDefaults.url.trim(),
        auraCloudToken: AuraCloudDefaults.token.trim(),
        onlineAiEnabled: AuraCloudDefaults.isConfigured,
      );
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

  Future<void> setLanguage(String code) async {
    await _save(state.copyWith(languageCode: code));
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
        auraCloudUrl:
            cleanedUrl.isNotEmpty ? cleanedUrl : AuraCloudDefaults.url.trim(),
        auraCloudToken: cleanedToken.isNotEmpty
            ? cleanedToken
            : AuraCloudDefaults.token.trim(),
        onlineAiEnabled:
            cleanedUrl.isNotEmpty ? true : state.onlineAiEnabled,
      ),
    );
  }

  Future<void> markOnboardingCompleted() async {
    if (state.onboardingCompleted) return;
    await _save(state.copyWith(onboardingCompleted: true));
  }

  Future<bool> consumeCloudAiQuota() async {
    if (state.isAuraPlusUnlocked) return true;
    final today = _todayQuotaKey();
    final used = state.aiQuotaDate == today ? state.aiQuotaUsed : 0;
    if (used >= AppPreferences.dailyFreeAiLimit) return false;
    await _save(
      state.copyWith(
        aiQuotaDate: today,
        aiQuotaUsed: used + 1,
      ),
    );
    return true;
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