class AuraCloudDefaults {
  static const String url = String.fromEnvironment(
    'AURA_CLOUD_URL',
    defaultValue: '',
  );

  static const String token = String.fromEnvironment(
    'AURA_CLOUD_TOKEN',
    defaultValue: '',
  );

  static const String privacyPolicyUrl = String.fromEnvironment(
    'AURA_PRIVACY_URL',
    defaultValue: '',
  );

  static bool get isConfigured => url.trim().isNotEmpty;

  static String get resolvedPrivacyUrl {
    final explicit = privacyPolicyUrl.trim();
    if (explicit.isNotEmpty) return explicit;
    var base = url.trim();
    if (base.isEmpty) return '';
    final idx = base.indexOf('/.netlify/');
    if (idx > 0) base = base.substring(0, idx);
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return '$base/privacy.html';
  }
}
