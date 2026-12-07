import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../models/melon_ml_models.dart';

/// Layanan komunikasi HTTP (FastAPI) & pemilih foto/kamera native untuk fitur ML Melon.
class MelonMlService {
  static const MethodChannel _channel =
      MethodChannel('com.kaltafarm.kalta_farm/native');

  static String normalizeBaseUrl(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = s.contains('.onrender.com') ||
              s.contains('.hf.space') ||
              s.contains('huggingface.co')
          ? 'https://$s'
          : 'http://$s';
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }

    // Konversi otomatis jika pengguna menempel URL halaman HF Space
    // (https://huggingface.co/spaces/<user>/<space> -> https://<user>-<space>.hf.space)
    final uri = Uri.tryParse(s);
    if (uri != null &&
        (uri.host == 'huggingface.co' || uri.host == 'www.huggingface.co') &&
        uri.pathSegments.length >= 3 &&
        uri.pathSegments[0] == 'spaces') {
      final owner = uri.pathSegments[1].toLowerCase().replaceAll('_', '-');
      final space = uri.pathSegments[2].toLowerCase().replaceAll('_', '-');
      return 'https://$owner-$space.hf.space';
    }
    return s;
  }

  /// Ambil foto langsung dari kamera HP (Android).
  static Future<PickedImageFile?> capturePhoto() async {
    if (!Platform.isAndroid) return null;
    final res = await _channel.invokeMapMethod<String, dynamic>('capturePhoto');
    if (res == null) return null;
    return PickedImageFile(
      path: res['path'] as String,
      name: res['name'] as String? ?? 'kamera_melon.jpg',
      size: (res['size'] as num?)?.toInt() ?? 0,
    );
  }

  /// Pilih 1 atau banyak gambar dari galeri / file manager.
  static Future<List<PickedImageFile>> pickImages({
    bool allowMultiple = false,
  }) async {
    if (Platform.isAndroid) {
      final raw = await _channel.invokeListMethod<dynamic>('pickImages', {
        'allowMultiple': allowMultiple,
      });
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (m) => PickedImageFile(
              path: m['path'] as String,
              name: m['name'] as String? ?? 'gambar.jpg',
              size: (m['size'] as num?)?.toInt() ?? 0,
            ),
          )
          .toList();
    }

    if (Platform.isWindows) {
      final multiFlag = allowMultiple ? r'$dlg.Multiselect = $true;' : '';
      final script =
          'Add-Type -AssemblyName System.Windows.Forms; '
          r'$dlg = New-Object System.Windows.Forms.OpenFileDialog; '
          r'$dlg.Filter = "Gambar (*.jpg;*.jpeg;*.png;*.webp;*.bmp)|*.jpg;*.jpeg;*.png;*.webp;*.bmp"; '
          '$multiFlag '
          r'if ($dlg.ShowDialog() -eq "OK") { $dlg.FileNames -join "`n" }';
      final proc = await Process.run(
        'powershell',
        ['-NoProfile', '-STA', '-Command', script],
      );
      if (proc.exitCode != 0) return const [];
      final lines = (proc.stdout as String)
          .split(RegExp(r'\r?\n'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      final out = <PickedImageFile>[];
      for (final p in lines) {
        final f = File(p);
        if (await f.exists()) {
          out.add(
            PickedImageFile(
              path: f.path,
              name: f.uri.pathSegments.isNotEmpty
                  ? f.uri.pathSegments.last
                  : 'gambar.jpg',
              size: await f.length(),
            ),
          );
        }
      }
      return out;
    }

    return const [];
  }

  /// Cek status koneksi ke server FastAPI ML (`GET /health`).
  static Future<(MlHealthStatus?, String)> checkHealth(String rawBaseUrl) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) {
      return (
        null,
        'Masukkan URL Server ML (contoh: https://kalta-farm-melon-ml.onrender.com).',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final req = await client
          .getUrl(Uri.parse('$baseUrl/health'))
          .timeout(const Duration(seconds: 50));
      final resp = await req.close().timeout(const Duration(seconds: 50));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        return (MlHealthStatus.fromJson(json), 'Server ML Kalta Farm terhubung.');
      }
      return (null, 'Server ML merespons HTTP ${resp.statusCode}.');
    } catch (_) {
      return (
        null,
        'Tidak dapat menjangkau $baseUrl. Jika memakai Render gratis, tunggu 30–50 detik saat server bangun lalu coba lagi.',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Prediksi fase pertumbuhan &/atau penyakit daun melon (`POST /predict`).
  static Future<(MlPredictionResponse?, String)> predict({
    required String rawBaseUrl,
    required PickedImageFile image,
    required List<String> tasks,
    String mode = 'auto',
    bool validateObject = true,
  }) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) {
      return (null, 'URL Server ML belum diatur.');
    }
    final file = File(image.path);
    if (!await file.exists()) {
      return (null, 'File gambar tidak ditemukan di perangkat.');
    }

    final boundary = '----KaltaMelonML${DateTime.now().millisecondsSinceEpoch}';
    final builder = BytesBuilder(copy: false);

    void addField(String name, String value) {
      builder.add(utf8.encode(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="$name"\r\n\r\n'
        '$value\r\n',
      ));
    }

    addField('tasks', tasks.join(','));
    addField('mode', mode);
    addField('validate_object', validateObject ? 'true' : 'false');

    final fileBytes = await file.readAsBytes();
    final safeName = image.name.replaceAll('"', '_');
    builder.add(utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="file"; filename="$safeName"\r\n'
      'Content-Type: image/jpeg\r\n\r\n',
    ));
    builder.add(fileBytes);
    builder.add(utf8.encode('\r\n--$boundary--\r\n'));

    final payload = builder.takeBytes();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client
          .postUrl(Uri.parse('$baseUrl/predict'))
          .timeout(const Duration(seconds: 15));
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/form-data; boundary=$boundary',
      );
      req.contentLength = payload.length;
      req.add(payload);
      await req.flush();

      // CLIP pertama kali di-load bisa memakan waktu lebih lama
      final resp = await req.close().timeout(const Duration(seconds: 90));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        return (MlPredictionResponse.fromJson(json), 'Analisis selesai.');
      }
      return (null, _extractError(body, resp.statusCode));
    } catch (e) {
      return (null, 'Gagal memproses prediksi di server ML: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// Ambil ringkasan jumlah foto dataset kebun sendiri (`GET /dataset/summary`).
  static Future<(MlDatasetSummary?, String)> fetchDatasetSummary(
    String rawBaseUrl,
  ) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) {
      return (null, 'URL Server ML belum diatur.');
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client
          .getUrl(Uri.parse('$baseUrl/dataset/summary'))
          .timeout(const Duration(seconds: 25));
      final resp = await req.close().timeout(const Duration(seconds: 25));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        return (MlDatasetSummary.fromJson(json), 'Ringkasan dataset diperbarui.');
      }
      return (null, _extractError(body, resp.statusCode));
    } catch (e) {
      return (null, 'Gagal memuat ringkasan dataset: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// Unggah 1 atau beberapa foto kebun ke folder dataset server (`POST /dataset/upload`).
  static Future<MlDatasetUploadResult> uploadDatasetImages({
    required String rawBaseUrl,
    required String task,
    required String label,
    required List<PickedImageFile> images,
  }) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) {
      return const MlDatasetUploadResult(
        ok: false,
        message: 'URL Server ML belum diatur.',
      );
    }
    if (images.isEmpty) {
      return const MlDatasetUploadResult(
        ok: false,
        message: 'Pilih atau ambil minimal 1 foto terlebih dahulu.',
      );
    }

    final boundary = '----KaltaDataset${DateTime.now().millisecondsSinceEpoch}';
    final builder = BytesBuilder(copy: false);

    void addField(String name, String value) {
      builder.add(utf8.encode(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="$name"\r\n\r\n'
        '$value\r\n',
      ));
    }

    addField('task', task);
    addField('label', label);

    int attached = 0;
    for (final img in images) {
      final f = File(img.path);
      if (!await f.exists()) continue;
      final bytes = await f.readAsBytes();
      final safeName = img.name.replaceAll('"', '_');
      builder.add(utf8.encode(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="files"; filename="$safeName"\r\n'
        'Content-Type: image/jpeg\r\n\r\n',
      ));
      builder.add(bytes);
      builder.add(utf8.encode('\r\n'));
      attached++;
    }

    if (attached == 0) {
      return const MlDatasetUploadResult(
        ok: false,
        message: 'File gambar tidak ditemukan di perangkat.',
      );
    }
    builder.add(utf8.encode('--$boundary--\r\n'));

    final payload = builder.takeBytes();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client
          .postUrl(Uri.parse('$baseUrl/dataset/upload'))
          .timeout(const Duration(seconds: 15));
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'multipart/form-data; boundary=$boundary',
      );
      req.contentLength = payload.length;
      req.add(payload);
      await req.flush();

      final resp = await req.close().timeout(const Duration(seconds: 60));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        final saved = (json['saved_count'] as num?)?.toInt() ?? attached;
        final summaryMap = json['summary'] as Map<String, dynamic>?;
        return MlDatasetUploadResult(
          ok: true,
          savedCount: saved,
          message: '$saved foto berhasil ditambahkan ke dataset kebun.',
          summary: summaryMap != null
              ? MlDatasetSummary.fromJson(summaryMap)
              : null,
        );
      }
      return MlDatasetUploadResult(
        ok: false,
        message: _extractError(body, resp.statusCode),
      );
    } catch (e) {
      return MlDatasetUploadResult(
        ok: false,
        message: 'Gagal mengunggah dataset ke server ML: $e',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Mulai training Model Kebun Sendiri di server (`POST /train`).
  static Future<(MlTrainingStatus?, String)> startTraining({
    required String rawBaseUrl,
    required String task,
    String arch = 'mobilenet_v3_small',
    int epochs = 10,
  }) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) {
      return (null, 'URL Server ML belum diatur.');
    }

    final bodyStr =
        'task=${Uri.encodeQueryComponent(task)}'
        '&arch=${Uri.encodeQueryComponent(arch)}'
        '&epochs=$epochs';
    final payload = utf8.encode(bodyStr);

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client
          .postUrl(Uri.parse('$baseUrl/train'))
          .timeout(const Duration(seconds: 10));
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/x-www-form-urlencoded',
      );
      req.contentLength = payload.length;
      req.add(payload);
      await req.flush();

      final resp = await req.close().timeout(const Duration(seconds: 15));
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 200) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        final tr = MlTrainingStatus.fromJson(
          json['training'] as Map<String, dynamic>? ?? const {},
        );
        return (tr, tr.message.isNotEmpty ? tr.message : 'Training dimulai.');
      }
      return (null, _extractError(body, resp.statusCode));
    } catch (e) {
      return (null, 'Gagal memulai training di server ML: $e');
    } finally {
      client.close(force: true);
    }
  }

  /// Cek progres training model kebun (`GET /train/status`).
  static Future<MlTrainingStatus?> fetchTrainingStatus(
    String rawBaseUrl,
  ) async {
    final baseUrl = normalizeBaseUrl(rawBaseUrl);
    if (baseUrl.isEmpty) return null;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client
          .getUrl(Uri.parse('$baseUrl/train/status'))
          .timeout(const Duration(seconds: 6));
      final resp = await req.close().timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final body = await resp.transform(utf8.decoder).join();
      return MlTrainingStatus.fromJson(jsonDecode(body) as Map<String, dynamic>);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String _extractError(String body, int statusCode) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map<String, dynamic> && parsed['detail'] != null) {
        return parsed['detail'].toString();
      }
    } catch (_) {}
    return 'Server ML merespons HTTP $statusCode.';
  }
}
