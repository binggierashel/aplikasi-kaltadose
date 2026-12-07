/// Konfigurasi default Firebase Realtime Database untuk Kalta Farm.
///
/// Anda dapat mengisi URL di sini sebelum build APK, ATAU langsung
/// mengubahnya di dalam aplikasi melalui menu "Integrasi Firebase".
class FirebaseConfig {
  static const String defaultDatabaseUrl =
      'https://kalta-farm-iot-default-rtdb.asia-southeast1.firebasedatabase.app';

  /// Kosongkan jika Security Rules masih mode dev (.read: true, .write: true).
  /// Isi Database Secret jika Rules memakai auth != null.
  static const String defaultAuthToken = '';

  /// Aktifkan saat build APK uji dummy via `--dart-define=DUMMY_TEST_MODE=true`.
  static const bool dummyTestMode = bool.fromEnvironment(
    'DUMMY_TEST_MODE',
    defaultValue: false,
  );

  static const String dummyDeviceId = 'ESP32S3-DUMMY';

  static bool isConfiguredUrl(String url) {
    final trimmed = url.trim();
    return trimmed.startsWith('https://') &&
        !trimmed.contains('GANTI-DENGAN-PROJECT-ANDA') &&
        trimmed.length > 15;
  }

  static String normalizeUrl(String url) {
    var trimmed = url.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }
}
