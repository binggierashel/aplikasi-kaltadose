import 'dart:convert';
import 'dart:io';

import '../config/firebase_config.dart';
import '../models/device_model.dart';
import '../models/user_model.dart';

class FirebaseResponse {
  const FirebaseResponse({
    required this.ok,
    this.statusCode = 0,
    this.data,
    this.error = '',
  });

  final bool ok;
  final int statusCode;
  final dynamic data;
  final String error;
}

/// Client ringan untuk Firebase Realtime Database menggunakan REST API HTTPS.
/// Tidak memerlukan plugin native tambahan sehingga langsung berjalan di Android,
/// Windows, maupun test environment.
class FirebaseRtdbService {
  FirebaseRtdbService({
    required String databaseUrl,
    this.authToken = '',
  }) : databaseUrl = FirebaseConfig.normalizeUrl(databaseUrl);

  final String databaseUrl;
  final String authToken;

  bool get isConfigured => FirebaseConfig.isConfiguredUrl(databaseUrl);

  Uri _buildUri(String path, {Map<String, String>? queryParams}) {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final base = '$databaseUrl$cleanPath.json';
    final params = <String, String>{};
    if (authToken.trim().isNotEmpty) {
      params['auth'] = authToken.trim();
    }
    if (queryParams != null) {
      params.addAll(queryParams);
    }
    if (params.isEmpty) {
      return Uri.parse(base);
    }
    return Uri.parse(base).replace(queryParameters: params);
  }

  Future<FirebaseResponse> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParams,
    Duration timeout = const Duration(seconds: 7),
  }) async {
    if (!isConfigured) {
      return const FirebaseResponse(
        ok: false,
        error: 'URL Firebase Realtime Database belum dikonfigurasi.',
      );
    }

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = _buildUri(path, queryParams: queryParams);
      final HttpClientRequest req;
      switch (method) {
        case 'GET':
          req = await client.getUrl(uri).timeout(timeout);
        case 'PUT':
          req = await client.putUrl(uri).timeout(timeout);
        case 'PATCH':
          req = await client.patchUrl(uri).timeout(timeout);
        case 'DELETE':
          req = await client.deleteUrl(uri).timeout(timeout);
        default:
          req = await client.getUrl(uri).timeout(timeout);
      }

      req.headers.contentType = ContentType.json;
      if (body != null) {
        req.add(utf8.encode(jsonEncode(body)));
      }

      final resp = await req.close().timeout(timeout);
      final raw = await resp.transform(utf8.decoder).join().timeout(timeout);

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final decoded = raw.trim().isEmpty || raw.trim() == 'null'
            ? null
            : jsonDecode(raw);
        return FirebaseResponse(
          ok: true,
          statusCode: resp.statusCode,
          data: decoded,
        );
      }

      return FirebaseResponse(
        ok: false,
        statusCode: resp.statusCode,
        error: 'HTTP ${resp.statusCode}: $raw',
      );
    } catch (e) {
      return FirebaseResponse(
        ok: false,
        error: 'Gagal terhubung ke Firebase: $e',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<FirebaseResponse> testConnection() =>
      _request('GET', '/devices', queryParams: const {'shallow': 'true'});

  /// Mengambil data live setiap perangkat (info, telemetry, config, command,
  /// calibration) TANPA mengunduh node /history 30 hari agar polling 2 detik
  /// tetap ringan dan hemat kuota bandwidth Firebase.
  Future<FirebaseResponse> fetchDevices() async {
    final shallow = await _request(
      'GET',
      '/devices',
      queryParams: const {'shallow': 'true'},
    );
    if (!shallow.ok) return shallow;
    if (shallow.data == null) {
      return const FirebaseResponse(ok: true, statusCode: 200, data: null);
    }
    if (shallow.data is! Map<String, dynamic>) return shallow;

    final ids = (shallow.data as Map<String, dynamic>).keys.toList();
    final result = <String, dynamic>{};

    await Future.wait(ids.map((devId) async {
      final parts = await Future.wait([
        _request('GET', '/devices/$devId/info'),
        _request('GET', '/devices/$devId/telemetry'),
        _request('GET', '/devices/$devId/config'),
        _request('GET', '/devices/$devId/command'),
        _request('GET', '/devices/$devId/calibration'),
      ]);
      if (parts.any((p) => p.ok && p.data != null)) {
        result[devId] = <String, dynamic>{
          if (parts[0].data is Map<String, dynamic>) 'info': parts[0].data,
          if (parts[1].data is Map<String, dynamic>) 'telemetry': parts[1].data,
          if (parts[2].data is Map<String, dynamic>) 'config': parts[2].data,
          if (parts[3].data is Map<String, dynamic>) 'command': parts[3].data,
          if (parts[4].data is Map<String, dynamic>) 'calibration': parts[4].data,
        };
      }
    }));

    return FirebaseResponse(ok: true, statusCode: 200, data: result);
  }

  /// Mengambil daftar key tanggal (YYYY-MM-DD) yang tersimpan di /history.
  Future<FirebaseResponse> fetchDeviceHistoryDates(String deviceId) {
    return _request(
      'GET',
      '/devices/$deviceId/history',
      queryParams: const {'shallow': 'true'},
    );
  }

  /// Mengambil seluruh bacaan 5-menit pada satu tanggal (YYYY-MM-DD).
  Future<FirebaseResponse> fetchDeviceHistoryByDate(
    String deviceId,
    String dateIso,
  ) {
    return _request(
      'GET',
      '/devices/$deviceId/history/$dateIso',
      timeout: const Duration(seconds: 12),
    );
  }

  /// Menghapus node riwayat tanggal tertentu (untuk pembersihan > 30 hari).
  Future<FirebaseResponse> deleteDeviceHistoryDate(
    String deviceId,
    String dateIso,
  ) {
    return _request('DELETE', '/devices/$deviceId/history/$dateIso');
  }

  /// Menghapus seluruh riwayat sensor milik satu perangkat di Firebase.
  Future<FirebaseResponse> deleteDeviceHistoryAll(String deviceId) {
    return _request('DELETE', '/devices/$deviceId/history');
  }

  /// Menghapus satu entri pembacaan sensor tertentu di Firebase.
  Future<FirebaseResponse> deleteDeviceHistoryEntry(
    String deviceId,
    String dateIso,
    int timeMs,
  ) {
    return _request('DELETE', '/devices/$deviceId/history/$dateIso/$timeMs');
  }

  Future<FirebaseResponse> pushDeviceInfo(IoTDevice device) {
    return _request('PATCH', '/devices/${device.id}/info', body: {
      'name': device.name,
      'location': device.location,
      'plantType': device.plantType,
      'tankVolumeLiters': device.tankVolumeLiters,
      'firmware': device.firmware,
      if (device.ipAddress != null && device.ipAddress!.isNotEmpty)
        'ipAddress': device.ipAddress,
      if (device.otaUrl != null && device.otaUrl!.isNotEmpty)
        'otaUrl': device.otaUrl,
    });
  }

  Future<FirebaseResponse> pushConfig({
    required IoTDevice device,
    required int manualDurationSec,
  }) {
    return _request('PATCH', '/devices/${device.id}/config', body: {
      'mode': device.mode.code,
      'maintenance': device.maintenance,
      'manualDurationSec': manualDurationSec,
      'limits': device.limits.toJson(),
    });
  }

  Future<FirebaseResponse> pushManualCommand({
    required String deviceId,
    required List<bool> actuators,
    required int seq,
    required int durationSec,
    String type = 'manual_actuator',
  }) {
    return _request('PUT', '/devices/$deviceId/command', body: {
      'seq': seq,
      'type': type,
      'pumpA': actuators.isNotEmpty ? actuators[0] : false,
      'pumpB': actuators.length > 1 ? actuators[1] : false,
      'solenoidFill': actuators.length > 2 ? actuators[2] : false,
      'solenoidDist': actuators.length > 3 ? actuators[3] : false,
      'durationSec': durationSec,
    });
  }

  /// Mengirim konfigurasi SSID & Password WiFi baru ke ESP32-S3 lewat Firebase
  /// (tanpa perlu Web OTA / satu jaringan lokal).
  Future<FirebaseResponse> pushWifiCommand({
    required String deviceId,
    required int seq,
    required String ssid,
    required String pass,
    String backupSsid = '',
    String backupPass = '',
  }) {
    return _request('PUT', '/devices/$deviceId/command', body: {
      'seq': seq,
      'type': 'update_wifi',
      'ssid': ssid.trim(),
      'pass': pass,
      'backupSsid': backupSsid.trim(),
      'backupPass': backupPass,
    });
  }

  Future<FirebaseResponse> pushCalibration({
    required String deviceId,
    required String requestId,
    required double factor,
    required double reference,
    required String scale,
    String mode = 'factor',
    double? ratA,
    double? ratB,
    double? ratC,
    double? rSquared,
  }) {
    final body = <String, dynamic>{
      'requestId': requestId,
      'status': 'pending',
      'mode': mode,
      'factor': factor,
      'reference': reference,
      'scale': scale,
      'ackRequestId': '',
      'ackStatus': '',
    };
    if (mode == 'rational' && ratA != null && ratB != null && ratC != null) {
      body['ratA'] = double.parse(ratA.toStringAsFixed(6));
      body['ratB'] = double.parse(ratB.toStringAsFixed(6));
      body['ratC'] = double.parse(ratC.toStringAsFixed(8));
      if (rSquared != null) {
        body['rSquared'] = double.parse(rSquared.toStringAsFixed(6));
      }
    }
    return _request('PATCH', '/devices/$deviceId/calibration', body: body);
  }

  Future<FirebaseResponse> pushTelemetry(IoTDevice device) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    return _request('PATCH', '/devices/${device.id}/telemetry', body: {
      'ppm': device.ppm,
      'temp': double.parse(device.temp.toStringAsFixed(1)),
      'water': device.water,
      'online': device.online,
      'lastUpdateMs': nowMs,
      'mode': device.mode.code,
      'maintenance': device.maintenance,
      'actuators': {
        'pumpA': device.actuators.isNotEmpty ? device.actuators[0] : false,
        'pumpB': device.actuators.length > 1 ? device.actuators[1] : false,
        'solenoidFill': device.actuators.length > 2 ? device.actuators[2] : false,
        'solenoidDist': device.actuators.length > 3 ? device.actuators[3] : false,
      },
      'lastAck': device.lastAckText ?? '',
      'firmware': device.firmware,
      if (device.ipAddress != null && device.ipAddress!.isNotEmpty)
        'ipAddress': device.ipAddress,
      if (device.otaUrl != null && device.otaUrl!.isNotEmpty)
        'otaUrl': device.otaUrl,
    });
  }

  Future<FirebaseResponse> deleteDevice(String deviceId) {
    return _request('DELETE', '/devices/$deviceId');
  }

  // ---- Sinkronisasi Akun Owner & Petani (/users) ----
  Future<FirebaseResponse> fetchUsers() => _request('GET', '/users');

  Future<FirebaseResponse> pushUser(AppUser user) {
    return _request('PUT', '/users/u${user.id}', body: user.toJson());
  }

  Future<FirebaseResponse> pushAllUsers(List<AppUser> users) {
    final map = <String, dynamic>{
      for (final u in users) 'u${u.id}': u.toJson(),
    };
    return _request('PUT', '/users', body: map);
  }

  Future<FirebaseResponse> deleteUser(int userId) {
    return _request('DELETE', '/users/u$userId');
  }
}
