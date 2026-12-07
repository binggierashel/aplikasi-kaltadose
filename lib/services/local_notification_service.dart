import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Bridge ke notifikasi sistem Android & foreground monitoring service
/// di MainActivity.kt / KaltaMonitorService.kt.
class LocalNotificationService {
  static const MethodChannel _channel =
      MethodChannel('com.kaltafarm.kalta_farm/native');

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  static Future<bool> requestPermission() async {
    if (!_supported) return false;
    try {
      final res =
          await _channel.invokeMethod<bool>('requestNotificationPermission');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> showNotification({
    required int id,
    required String title,
    required String body,
    required bool isCritical,
  }) async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('showNotification', {
        'id': id,
        'title': title,
        'body': body,
        'isCritical': isCritical,
      });
    } catch (_) {}
  }

  static Future<void> startBackgroundMonitor({
    required String firebaseUrl,
    required String firebaseAuth,
  }) async {
    if (!_supported || firebaseUrl.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<bool>('startBackgroundMonitor', {
        'firebaseUrl': firebaseUrl,
        'firebaseAuth': firebaseAuth,
      });
    } catch (_) {}
  }

  static Future<void> stopBackgroundMonitor() async {
    if (!_supported) return;
    try {
      await _channel.invokeMethod<bool>('stopBackgroundMonitor');
    } catch (_) {}
  }

  static Future<void> syncIncidentState(
    String deviceId,
    String incidentCode,
  ) async {
    if (!_supported || deviceId.isEmpty) return;
    try {
      await _channel.invokeMethod<bool>('syncIncidentState', {
        'deviceId': deviceId,
        'incidentCode': incidentCode,
      });
    } catch (_) {}
  }

  /// Menarik riwayat notifikasi yang sempat muncul di latar belakang saat app tertutup.
  static Future<List<Map<String, dynamic>>> drainBackgroundNotifications() async {
    if (!_supported) return const [];
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'drainBackgroundNotifications',
      );
      if (raw == null || raw.isEmpty) return const [];
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
