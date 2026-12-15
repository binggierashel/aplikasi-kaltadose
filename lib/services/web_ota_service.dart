import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class OtaDeviceStatus {
  const OtaDeviceStatus({
    required this.deviceId,
    required this.firmware,
    required this.ip,
    required this.wifiMode,
    this.wifiSsid = '',
    this.wifiBackupSsid = '',
    required this.firebaseConnected,
    required this.uptimeSec,
    required this.freeHeap,
  });

  final String deviceId;
  final String firmware;
  final String ip;
  final String wifiMode;
  final String wifiSsid;
  final String wifiBackupSsid;
  final bool firebaseConnected;
  final int uptimeSec;
  final int freeHeap;

  factory OtaDeviceStatus.fromJson(Map<String, dynamic> json) =>
      OtaDeviceStatus(
        deviceId: json['deviceId'] as String? ?? '-',
        firmware: json['firmware'] as String? ?? '-',
        ip: json['ip'] as String? ?? '-',
        wifiMode: json['wifiMode'] as String? ?? '-',
        wifiSsid: json['wifiSsid'] as String? ?? '',
        wifiBackupSsid: json['wifiBackupSsid'] as String? ?? '',
        firebaseConnected: json['firebase'] as bool? ?? false,
        uptimeSec: (json['uptimeSec'] as num?)?.toInt() ?? 0,
        freeHeap: (json['freeHeap'] as num?)?.toInt() ?? 0,
      );
}

class PickedFirmwareFile {
  const PickedFirmwareFile({
    required this.path,
    required this.name,
    required this.size,
  });

  final String path;
  final String name;
  final int size;
}

class OtaUploadResult {
  const OtaUploadResult({required this.ok, required this.message});

  final bool ok;
  final String message;
}

/// Layanan Web OTA untuk berkomunikasi langsung dengan WebServer ESP32-S3
/// di jaringan lokal (`GET /status`, `POST /update`, dan buka browser `http://<ip>`).
class WebOtaService {
  static const MethodChannel _channel =
      MethodChannel('com.kaltafarm.kalta_farm/native');

  static String normalizeBaseUrl(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'http://$s';
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  /// Membuka pemilih file Android (SAF) untuk memilih file firmware .bin.
  static Future<PickedFirmwareFile?> pickBinFile() async {
    if (!Platform.isAndroid) return null;
    final res = await _channel.invokeMapMethod<String, dynamic>('pickBinFile');
    if (res == null) return null;
    return PickedFirmwareFile(
      path: res['path'] as String,
      name: res['name'] as String? ?? 'firmware.bin',
      size: (res['size'] as num?)?.toInt() ?? 0,
    );
  }

  /// Membuka URL Web OTA ESP32-S3 di browser perangkat.
  static Future<bool> openInBrowser(String url) async {
    final normalized = normalizeBaseUrl(url);
    if (normalized.isEmpty) return false;
    if (Platform.isAndroid) {
      final ok = await _channel.invokeMethod<bool>('openUrl', {
        'url': normalized,
      });
      return ok ?? false;
    }
    if (Platform.isWindows) {
      await Process.start('cmd', ['/c', 'start', '', normalized]);
      return true;
    }
    return false;
  }

  static String? _buildBasicAuthHeader(String username, String password) {
    final user = username.trim();
    if (user.isEmpty && password.isEmpty) return null;
    final token = base64Encode(utf8.encode('$user:$password'));
    return 'Basic $token';
  }

  /// Mengecek apakah ESP32-S3 terjangkau di jaringan lokal via GET /status.
  static Future<(OtaDeviceStatus?, String)> checkStatus(
    String rawBaseUrl, {
    String username = '',
    String password = '',
  }) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) {
      return (null, 'Masukkan IP Address atau URL ESP32-S3 terlebih dahulu.');
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client
          .getUrl(Uri.parse('$baseUrl/status'))
          .timeout(const Duration(seconds: 5));
      final authHeader = _buildBasicAuthHeader(username, password);
      if (authHeader != null) {
        req.headers.set(HttpHeaders.authorizationHeader, authHeader);
      }
      final resp = await req.close().timeout(const Duration(seconds: 5));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        return (OtaDeviceStatus.fromJson(json), 'ESP32-S3 terhubung dan siap Web OTA.');
      }
      if (resp.statusCode == 401) {
        return (
          null,
          'Login Web OTA gagal (HTTP 401). Periksa username dan password Web OTA.',
        );
      }
      return (null, 'Perangkat merespons HTTP ${resp.statusCode}.');
    } catch (e) {
      return (
        null,
        'Tidak dapat menjangkau $baseUrl. Pastikan HP & ESP32-S3 berada di WiFi yang sama.',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Mengunggah file firmware .bin langsung ke endpoint POST /update ESP32-S3
  /// dengan laporan progres real-time (0.0 sampai 1.0).
  static Future<OtaUploadResult> uploadFirmware({
    required String rawBaseUrl,
    required String filePath,
    required String fileName,
    required ValueChanged<double> onProgress,
    String username = '',
    String password = '',
  }) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) {
      return const OtaUploadResult(
        ok: false,
        message: 'IP Address / URL ESP32-S3 belum diisi.',
      );
    }

    final file = File(filePath);
    if (!await file.exists()) {
      return const OtaUploadResult(
        ok: false,
        message: 'File firmware .bin tidak ditemukan di perangkat.',
      );
    }

    final fileLength = await file.length();
    if (fileLength < 1024) {
      return const OtaUploadResult(
        ok: false,
        message: 'Ukuran file terlalu kecil untuk firmware ESP32-S3.',
      );
    }

    final boundary = '----KaltaFarmOTA${DateTime.now().millisecondsSinceEpoch}';
    final headerBytes = utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="update"; filename="$fileName"\r\n'
      'Content-Type: application/octet-stream\r\n\r\n',
    );
    final footerBytes = utf8.encode('\r\n--$boundary--\r\n');
    final totalLength = headerBytes.length + fileLength + footerBytes.length;

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client
          .postUrl(Uri.parse('$baseUrl/update'))
          .timeout(const Duration(seconds: 15));
      final authHeader = _buildBasicAuthHeader(username, password);
      if (authHeader != null) {
        req.headers.set(HttpHeaders.authorizationHeader, authHeader);
      }
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/form-data; boundary=$boundary',
      );
      req.contentLength = totalLength;

      req.add(headerBytes);
      int sent = headerBytes.length;
      onProgress(0.02);

      await for (final chunk in file.openRead()) {
        req.add(chunk);
        sent += chunk.length;
        onProgress((sent / totalLength).clamp(0.0, 0.98));
        await req.flush();
      }

      req.add(footerBytes);
      await req.flush();

      final resp = await req.close().timeout(const Duration(seconds: 45));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        onProgress(1.0);
        return const OtaUploadResult(
          ok: true,
          message:
              'Firmware berhasil diunggah! ESP32-S3 sedang restart dengan firmware baru.',
        );
      }
      if (resp.statusCode == 401) {
        return const OtaUploadResult(
          ok: false,
          message:
              'Login Web OTA ditolak (HTTP 401). Periksa username dan password Web OTA.',
        );
      }
      return OtaUploadResult(
        ok: false,
        message: 'Update ditolak ESP32-S3 (HTTP ${resp.statusCode}): $body',
      );
    } catch (e) {
      return OtaUploadResult(
        ok: false,
        message: 'Upload firmware gagal: $e',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Menyimpan SSID & Password WiFi utama/cadangan ke NVS ESP32-S3 via POST /wifi.
  static Future<OtaUploadResult> saveWifiConfig({
    required String rawBaseUrl,
    required String ssid,
    required String pass,
    String backupSsid = '',
    String backupPass = '',
    String username = '',
    String password = '',
  }) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) {
      return const OtaUploadResult(
        ok: false,
        message: 'URL/IP Address ESP32-S3 belum diisi.',
      );
    }
    if (ssid.trim().isEmpty) {
      return const OtaUploadResult(
        ok: false,
        message: 'SSID WiFi utama wajib diisi.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .postUrl(Uri.parse('$baseUrl/wifi'))
          .timeout(const Duration(seconds: 6));
      final authHeader = _buildBasicAuthHeader(username, password);
      if (authHeader != null) {
        req.headers.set(HttpHeaders.authorizationHeader, authHeader);
      }
      req.headers.contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
      final formBody = Uri(queryParameters: {
        'ssid': ssid.trim(),
        'pass': pass,
        'backupSsid': backupSsid.trim(),
        'backupPass': backupPass,
      }).query;
      final bytes = utf8.encode(formBody);
      req.headers.contentLength = bytes.length;
      req.add(bytes);

      final resp = await req.close().timeout(const Duration(seconds: 8));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        return const OtaUploadResult(
          ok: true,
          message:
              'WiFi berhasil disimpan ke ESP32-S3! Perangkat sedang restart dan menyambung ke WiFi baru.',
        );
      }
      if (resp.statusCode == 401) {
        return const OtaUploadResult(
          ok: false,
          message:
              'Login Web OTA ditolak (HTTP 401). Periksa username dan password Web OTA.',
        );
      }
      return OtaUploadResult(
        ok: false,
        message: 'Gagal menyimpan WiFi (HTTP ${resp.statusCode}): $body',
      );
    } catch (e) {
      return OtaUploadResult(
        ok: false,
        message: 'Gagal mengirim konfigurasi WiFi: $e',
      );
    } finally {
      client.close(force: true);
    }
  }
}
