class BiometricService {
  static Future<bool> isAvailable() async => false;

  static Future<bool> authenticate({
    String reason = 'Verifica tu identidad para acceder a AURA SCAN',
  }) async {
    return false;
  }
}
