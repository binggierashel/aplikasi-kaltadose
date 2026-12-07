/// Konfigurasi default Firebase Realtime Database untuk Kalta Farm.
///
/// Anda dapat mengisi URL di sini sebelum build APK, ATAU langsung
/// mengubahnya di dalam aplikasi melalui menu "Integrasi Firebase".
class FirebaseConfig {
  static const String defaultDatabaseUrl =
      'https://kalta-farm-iot-default-rtdb.asia-southeast1.firebasedatabase.app';

  /// Kosongkan di source code agar aman di repo Git.
  /// Dapat diisi saat build via `--dart-define=FIREBASE_AUTH=<DATABASE_SECRET>`
  /// atau langsung lewat menu "Integrasi Firebase" di dalam aplikasi.
  static const String defaultAuthToken = String.fromEnvironment(
    'FIREBASE_AUTH',
    defaultValue: '',
  );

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
