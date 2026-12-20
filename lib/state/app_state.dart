import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../config/firebase_config.dart';
import '../core/utils/formatters.dart';
import '../core/utils/rational_calibration.dart';
import '../models/activity_log.dart';
import '../models/calibration_model.dart';
import '../models/device_model.dart';
import '../models/notification_item.dart';
import '../models/sensor_reading.dart';
import '../models/user_model.dart';
import '../services/firebase_rtdb_service.dart';
import '../services/local_notification_service.dart';

class ActionResult {
  const ActionResult.ok([this.message = '']) : ok = true;
  const ActionResult.err(this.message) : ok = false;

  final bool ok;
  final String message;
}

class HistoryRetentionStatus {
  const HistoryRetentionStatus({
    required this.deviceId,
    required this.deviceName,
    required this.oldestDate,
    required this.spanDays,
    required this.storedDaysCount,
    required this.daysRemaining,
  });

  final String deviceId;
  final String deviceName;
  final DateTime oldestDate;
  final int spanDays;
  final int storedDaysCount;
  final int daysRemaining;

  bool get isNearLimit => spanDays >= AppState.historyAlertThresholdDays;
  bool get isAtLimit => spanDays >= AppState.historyRetentionDays;

  String get alertKey =>
      '$deviceId-${oldestDate.year}-${oldestDate.month}-${oldestDate.day}-$spanDays';
}

class AppState extends ChangeNotifier {
  static const int historyRetentionDays = 30;
  static const int historyAlertThresholdDays = 25;
  static const int _maxInMemoryReadings = 10000;
  static const String _storageFileName = 'kalta_dose_state_v3.json';
  static const Duration _inactivityTimeout = Duration(minutes: 30);
  static const Duration _notifCooldown = Duration(minutes: 15);
  static bool disableDiskPersistenceForTests = false;
  static const Set<String> _legacyDummyDeviceIds = {
    'ESP32S3-01',
    'ESP32S3-02',
    'ESP32S3-03',
    FirebaseConfig.dummyDeviceId,
  };

  File get _stateFile => File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}$_storageFileName',
      );

  List<AppUser> _users = [];
  List<IoTDevice> _devices = [];
  List<SensorReading> _readings = [];
  List<AppNotification> _notifications = [];
  List<ActivityLog> _logs = [];

  int? _currentUserId;
  String _selectedDeviceId = '';
  int _commandSequence = 0;
  int _nextNotificationId = 10;
  int _manualDurationSeconds = 10;
  bool _liveSimulationEnabled = false;
  bool _initialized = false;
  String? _sessionExpiredBanner;

  Timer? _telemetryTimer;
  Timer? _inactivityTimer;
  Timer? _firebasePollTimer;
  Timer? _connectivityTimer;
  bool _firebasePollingBusy = false;
  bool _isPhoneOffline = false;
  final Map<String, DateTime> _localControlHoldUntil = {};
  final Map<String, List<String>> _historyDatesByDevice = {};
  final Set<String> _notifiedRetentionKeys = {};
  String? _dismissedRetentionAlertKey;
  bool _loadingCloudHistory = false;
  DateTime? _lastHistoryDatesCheck;
  final math.Random _rng = math.Random();

  // Firebase Realtime Database state
  bool _firebaseEnabled = !disableDiskPersistenceForTests &&
      FirebaseConfig.isConfiguredUrl(FirebaseConfig.defaultDatabaseUrl);
  String _firebaseUrl = FirebaseConfig.defaultDatabaseUrl;
  String _firebaseAuth = FirebaseConfig.defaultAuthToken;
  String _mlServerUrl = 'http://192.168.1.100:8000';
  bool _firebaseConnected = false;
  String _firebaseStatusMessage = 'Mode simulasi lokal';
  DateTime? _lastFirebaseSync;

  FirebaseRtdbService get _rtdb => FirebaseRtdbService(
        databaseUrl: _firebaseUrl,
        authToken: _firebaseAuth,
      );

  // Getters
  bool get initialized => _initialized;
  bool get isPhoneOffline => _isPhoneOffline;
  bool get isDummyTestMode => false;
  bool isDummyDevice(String deviceId) => false;
  bool get firebaseEnabled => _firebaseEnabled;
  String get firebaseUrl => _firebaseUrl;
  String get firebaseAuth => _firebaseAuth;
  String get mlServerUrl => _mlServerUrl;
  bool get firebaseConnected => _firebaseConnected;
  String get firebaseStatusMessage => _firebaseStatusMessage;
  DateTime? get lastFirebaseSync => _lastFirebaseSync;
  bool get loadingCloudHistory => _loadingCloudHistory;
  List<AppUser> get users => List.unmodifiable(_users);
  List<IoTDevice> get devices => List.unmodifiable(_devices);
  List<SensorReading> get readings => List.unmodifiable(_readings);
  List<AppNotification> get notifications => List.unmodifiable(_notifications);
  List<ActivityLog> get logs => List.unmodifiable(_logs);

  AppUser? get currentUser {
    if (_currentUserId == null) return null;
    for (final u in _users) {
      if (u.id == _currentUserId) return u;
    }
    return null;
  }

  bool get isLoggedIn => currentUser != null;
  bool get isOwner => currentUser?.isOwner ?? false;
  String get selectedDeviceId => _selectedDeviceId;
  int get manualDurationSeconds => _manualDurationSeconds;
  bool get liveSimulationEnabled => _liveSimulationEnabled;
  String? get sessionExpiredBanner => _sessionExpiredBanner;

  IoTDevice? get selectedDevice {
    if (_devices.isEmpty) return null;
    for (final d in _devices) {
      if (d.id == _selectedDeviceId) return d;
    }
    return _devices.first;
  }

  IoTDevice? deviceById(String id) {
    for (final d in _devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  String deviceNameById(String id) => deviceById(id)?.name ?? id;

  List<IoTDevice> get maintenanceDevices =>
      _devices.where((d) => d.maintenance).toList();

  int get unreadNotificationCount =>
      _notifications.where((n) => !n.read).length;

  int get activeOwnerCount =>
      _users.where((u) => u.active && u.role == UserRole.owner).length;

  int get activePetaniCount =>
      _users.where((u) => u.active && u.role == UserRole.petani).length;

  bool isLastActiveOwner(AppUser user) =>
      user.active && user.role == UserRole.owner && activeOwnerCount <= 1;

  // Initialization & Persistence
  Future<void> init() async {
    try {
      if (!disableDiskPersistenceForTests && await _stateFile.exists()) {
        final raw = await _stateFile.readAsString();
        if (raw.isNotEmpty) {
          _restoreFromJson(jsonDecode(raw) as Map<String, dynamic>);
        } else {
          _seedDefaults();
        }
      } else {
        _seedDefaults();
      }
    } catch (_) {
      _seedDefaults();
    }
    _initialized = true;
    if (!disableDiskPersistenceForTests) {
      _startConnectivityMonitor();
      unawaited(LocalNotificationService.requestPermission());
      unawaited(syncBackgroundNotifications());
      if (_firebaseEnabled) {
        _startFirebasePolling();
        unawaited(
          LocalNotificationService.startBackgroundMonitor(
            firebaseUrl: _firebaseUrl,
            firebaseAuth: _firebaseAuth,
          ),
        );
      }
    }
    notifyListeners();
  }

  void _seedDefaults() {
    if (disableDiskPersistenceForTests) {
      _seedTestFixtures();
      return;
    }

    _users = [
      const AppUser(
        id: 1,
        name: 'Pemilik Kalta Farm',
        username: 'owner',
        role: UserRole.owner,
        active: true,
        phone: '',
        password: 'owner123',
      ),
      const AppUser(
        id: 2,
        name: 'Petani Kalta Farm',
        username: 'petani',
        role: UserRole.petani,
        active: true,
        phone: '',
        password: 'petani123',
      ),
    ];

    _devices = [];
    _selectedDeviceId = '';
    _readings = [];
    _logs = [];
    _notifications = [];
    _commandSequence = 0;
    _nextNotificationId = 1;
    _currentUserId = null;
  }

  void _seedTestFixtures() {
    final now = DateTime.now();
    _users = [
      const AppUser(
        id: 1,
        name: 'Pemilik Kalta Farm',
        username: 'owner',
        role: UserRole.owner,
        active: true,
        phone: '0812 3456 7890',
        password: 'owner123',
      ),
      const AppUser(
        id: 2,
        name: 'Petani Kalta Farm',
        username: 'petani',
        role: UserRole.petani,
        active: true,
        phone: '0813 9876 5432',
        password: 'petani123',
      ),
      const AppUser(
        id: 3,
        name: 'Dewi Lestari',
        username: 'dewi',
        role: UserRole.petani,
        active: true,
        phone: '0812 1111 2222',
        password: 'demo12345',
      ),
      const AppUser(
        id: 4,
        name: 'Ahmad Fauzi',
        username: 'ahmad',
        role: UserRole.petani,
        active: false,
        phone: '0812 3333 4444',
        password: 'demo12345',
      ),
    ];

    _devices = [
      IoTDevice(
        id: 'ESP32S3-01',
        name: 'Greenhouse Melon 01',
        location: 'Blok A · Kalta Farm',
        online: true,
        ppm: 1985,
        temp: 26.5,
        water: 100, // Air Penuh
        firmware: 'v1.0.0',
        lastUpdate: now.subtract(const Duration(seconds: 12)),
        mode: DeviceMode.auto,
        actuators: const [false, false, false, false],
        limits: SensorLimits.defaults(),
        maintenance: false,
        calibration: const DeviceCalibration(),
        plantType: 'Melon Inthanon',
        tankVolumeLiters: 250,
      ),
      IoTDevice(
        id: 'ESP32S3-02',
        name: 'Greenhouse Melon 02',
        location: 'Blok B · Kalta Farm',
        online: true,
        ppm: 1920,
        temp: 26.2,
        water: 100, // Air Penuh
        firmware: 'v1.0.0',
        lastUpdate: now.subtract(const Duration(seconds: 18)),
        mode: DeviceMode.auto,
        actuators: const [false, false, false, false],
        limits: SensorLimits.defaults(),
        maintenance: false,
        calibration: const DeviceCalibration(),
        plantType: 'Melon Golden',
        tankVolumeLiters: 200,
      ),
      IoTDevice(
        id: 'ESP32S3-03',
        name: 'Pembibitan Melon',
        location: 'Blok C · Kalta Farm',
        online: false,
        ppm: 1850,
        temp: 25.9,
        water: 0, // Air Mau Habis
        firmware: 'v1.0.0',
        lastUpdate: now.subtract(const Duration(hours: 1)),
        mode: DeviceMode.auto,
        actuators: const [false, false, false, false],
        limits: SensorLimits.defaults(),
        maintenance: false,
        calibration: const DeviceCalibration(),
        plantType: 'Bibit Melon',
        tankVolumeLiters: 120,
      ),
    ];

    _selectedDeviceId = _devices.first.id;
    _readings = [];
    for (int di = 0; di < _devices.length; di++) {
      final d = _devices[di];
      for (int i = 0; i < 72; i++) {
        final t = now.subtract(Duration(hours: 71 - i));
        final ppmVal = (d.ppm + math.sin(i * 0.7 + di) * 72).round();
        final tempVal = double.parse(
          (26.5 + math.sin(i * 0.3 + di) * 1.1).toStringAsFixed(1),
        );
        final waterVal = (i % 19 == 0) ? 0 : 100;
        _readings.add(
          SensorReading(
            deviceId: d.id,
            time: t,
            ppm: ppmVal,
            temp: tempVal,
            water: waterVal,
          ),
        );
      }
    }

    _logs = [
      ActivityLog(
        time: now.subtract(const Duration(minutes: 2)),
        deviceId: 'ESP32S3-01',
        userName: 'Pemilik Kalta Farm',
        category: 'Mode',
        text: 'Mode otomatis diaktifkan',
      ),
      ActivityLog(
        time: now.subtract(const Duration(minutes: 15)),
        deviceId: 'ESP32S3-02',
        userName: 'Petani Kalta Farm',
        category: 'Ambang batas',
        text: 'Target nutrisi diubah menjadi 2.000 ppm',
      ),
      ActivityLog(
        time: now.subtract(const Duration(minutes: 30)),
        deviceId: 'ESP32S3-01',
        userName: 'Petani Kalta Farm',
        category: 'Kontrol',
        text: 'Pompa nutrisi A dimatikan',
      ),
    ];

    _notifications = [
      AppNotification(
        id: 1,
        deviceId: 'ESP32S3-03',
        title: 'Perangkat tidak terhubung',
        text:
            'Pembibitan Melon tidak mengirim data. Periksa daya dan koneksi jaringan.',
        time: now.subtract(const Duration(hours: 1)),
        read: false,
        type: NotificationType.offline,
        severity: NotificationSeverity.critical,
      ),
      AppNotification(
        id: 2,
        deviceId: 'ESP32S3-02',
        title: 'Nutrisi sempat di bawah batas',
        text:
            'Greenhouse Melon 02: pembacaan 1.750 ppm, di bawah batas 1.800 ppm. Ini contoh peringatan historis.',
        time: now.subtract(const Duration(hours: 2)),
        read: false,
        type: NotificationType.sensor,
        severity: NotificationSeverity.warning,
      ),
      AppNotification(
        id: 3,
        deviceId: 'ESP32S3-01',
        title: 'Level air kembali normal',
        text:
            'Greenhouse Melon 01: level air kembali ke rentang pengaturan.',
        time: now.subtract(const Duration(hours: 4)),
        read: true,
        type: NotificationType.sensor,
        severity: NotificationSeverity.info,
      ),
    ];

    _commandSequence = 0;
    _nextNotificationId = 10;
    _currentUserId = null;
  }

  void _restoreFromJson(Map<String, dynamic> data) {
    _users = (data['users'] as List<dynamic>)
        .map((e) => AppUser.fromJson(e as Map<String, dynamic>))
        .toList();
    _devices = (data['devices'] as List<dynamic>)
        .map((e) => IoTDevice.fromJson(e as Map<String, dynamic>))
        .toList();
    _readings = (data['readings'] as List<dynamic>)
        .map((e) => SensorReading.fromJson(e as Map<String, dynamic>))
        .toList();
    _notifications = (data['notifications'] as List<dynamic>)
        .map((e) => AppNotification.fromJson(e as Map<String, dynamic>))
        .toList();
    _logs = (data['logs'] as List<dynamic>)
        .map((e) => ActivityLog.fromJson(e as Map<String, dynamic>))
        .toList();
    _selectedDeviceId =
        (data['selectedDeviceId'] as String?) ??
        (_devices.isNotEmpty ? _devices.first.id : '');
    _commandSequence = (data['commandSequence'] as num?)?.toInt() ?? 0;
    _nextNotificationId = (data['nextNotificationId'] as num?)?.toInt() ?? 10;
    _currentUserId = (data['currentUserId'] as num?)?.toInt();
    _firebaseEnabled = data['firebaseEnabled'] as bool? ??
        FirebaseConfig.isConfiguredUrl(FirebaseConfig.defaultDatabaseUrl);
    _firebaseUrl =
        (data['firebaseUrl'] as String?) ?? FirebaseConfig.defaultDatabaseUrl;
    _firebaseAuth =
        (data['firebaseAuth'] as String?) ?? FirebaseConfig.defaultAuthToken;
    _mlServerUrl =
        (data['mlServerUrl'] as String?) ?? 'http://192.168.1.100:8000';

    _lastIncidentByDevice.clear();
    final savedInc = data['lastIncidentByDevice'];
    if (savedInc is Map) {
      savedInc.forEach((k, v) {
        if (k is String && v is String) _lastIncidentByDevice[k] = v;
      });
    }
    _lastNotifTimeByKey.clear();
    final savedNotifCd = data['lastNotifTimeByKey'];
    if (savedNotifCd is Map) {
      savedNotifCd.forEach((k, v) {
        if (k is String && v is num) {
          _lastNotifTimeByKey[k] =
              DateTime.fromMillisecondsSinceEpoch(v.toInt());
        }
      });
    }

    if (!disableDiskPersistenceForTests) {
      _devices.removeWhere((d) => _legacyDummyDeviceIds.contains(d.id));
      _readings.removeWhere((r) => _legacyDummyDeviceIds.contains(r.deviceId));
      _notifications.removeWhere(
        (n) => _legacyDummyDeviceIds.contains(n.deviceId),
      );
      _logs.removeWhere((l) => _legacyDummyDeviceIds.contains(l.deviceId));
      if (!_devices.any((d) => d.id == _selectedDeviceId)) {
        _selectedDeviceId = _devices.isNotEmpty ? _devices.first.id : '';
      }
    }

    if (_users.isEmpty) {
      _seedDefaults();
    } else if (_currentUserId != null && currentUser == null) {
      _currentUserId = null;
    }
    if (_currentUserId != null) {
      _resetInactivityTimer();
    }
  }

  Future<void> _persist() async {
    if (disableDiskPersistenceForTests) return;
    try {
      final payload = jsonEncode({
        'users': _users.map((e) => e.toJson()).toList(),
        'devices': _devices.map((e) => e.toJson()).toList(),
        'readings': _readings.length > 150
            ? _readings
                .sublist(_readings.length - 150)
                .map((e) => e.toJson())
                .toList()
            : _readings.map((e) => e.toJson()).toList(),
        'notifications': _notifications.take(50).map((e) => e.toJson()).toList(),
        'logs': _logs.take(100).map((e) => e.toJson()).toList(),
        'selectedDeviceId': _selectedDeviceId,
        'commandSequence': _commandSequence,
        'nextNotificationId': _nextNotificationId,
        'currentUserId': _currentUserId,
        'firebaseEnabled': _firebaseEnabled,
        'firebaseUrl': _firebaseUrl,
        'firebaseAuth': _firebaseAuth,
        'mlServerUrl': _mlServerUrl,
        'lastIncidentByDevice': _lastIncidentByDevice,
        'lastNotifTimeByKey': _lastNotifTimeByKey.map(
          (k, v) => MapEntry(k, v.millisecondsSinceEpoch),
        ),
      });
      await _stateFile.writeAsString(payload, flush: true);
    } catch (_) {
      // Safe fallback in restricted environments
    }
  }

  Future<void> resetDemoData() async {
    final currentRole = currentUser?.role;
    stopLiveSimulation();
    _seedDefaults();
    if (currentRole != null) {
      final match = _users.where((u) => u.role == currentRole && u.active);
      if (match.isNotEmpty) {
        _currentUserId = match.first.id;
      }
    }
    await _persist();
    notifyListeners();
  }

  void _record(String category, String text, [String? deviceId]) {
    _logs.insert(
      0,
      ActivityLog(
        time: DateTime.now(),
        deviceId: deviceId ?? _selectedDeviceId,
        userName: currentUser?.name ?? 'Sistem',
        category: category,
        text: text,
      ),
    );
  }

  void _pushNotification({
    required String deviceId,
    required String title,
    required String text,
    required NotificationType type,
    required NotificationSeverity severity,
    String? dedupKey,
    bool showSystemBanner = true,
  }) {
    final now = DateTime.now();
    final key = dedupKey ?? '$deviceId|${title.toLowerCase()}';
    if (!disableDiskPersistenceForTests) {
      final lastSent = _lastNotifTimeByKey[key];
      if (lastSent != null && now.difference(lastSent) < _notifCooldown) {
        return;
      }
      _lastNotifTimeByKey[key] = now;
    }

    final id = ++_nextNotificationId;
    _notifications.insert(
      0,
      AppNotification(
        id: id,
        deviceId: deviceId,
        title: title,
        text: text,
        time: now,
        read: false,
        type: type,
        severity: severity,
      ),
    );
    if (_notifications.length > 50) {
      _notifications.removeRange(50, _notifications.length);
    }
    if (!disableDiskPersistenceForTests && showSystemBanner) {
      final stableId = 10000 + (key.hashCode & 0x3FFF);
      unawaited(
        LocalNotificationService.showNotification(
          id: stableId,
          title: title,
          body: text,
          isCritical: severity == NotificationSeverity.critical,
        ),
      );
    }
  }

  /// Sinkronisasi antrean notifikasi yang muncul saat aplikasi tertutup/background.
  Future<void> syncBackgroundNotifications() async {
    if (disableDiskPersistenceForTests) return;
    final items = await LocalNotificationService.drainBackgroundNotifications();
    if (items.isEmpty) return;

    for (final item in items) {
      final deviceId = (item['deviceId'] as String?) ?? '';
      final title = (item['title'] as String?) ?? 'Peringatan Kalta Dose';
      final text = (item['text'] as String?) ?? '';
      final typeCode = (item['type'] as String?) ?? 'sensor';
      final sevCode = (item['severity'] as String?) ?? 'warning';
      final timeMs = (item['timeMs'] as num?)?.toInt();
      final time = timeMs != null && timeMs > 1700000000000
          ? DateTime.fromMillisecondsSinceEpoch(timeMs)
          : DateTime.now();

      final type = typeCode == 'offline'
          ? NotificationType.offline
          : NotificationType.sensor;
      final severity = NotificationSeverityExt.fromCode(sevCode);

      _notifications.insert(
        0,
        AppNotification(
          id: ++_nextNotificationId,
          deviceId: deviceId,
          title: title,
          text: text,
          time: time,
          read: false,
          type: type,
          severity: severity,
        ),
      );
    }
    _notifications.sort((a, b) => b.time.compareTo(a.time));
    await _persist();
    notifyListeners();
  }

  bool _isValidPhone(String phone) {
    final digits = phone.replaceAll(RegExp(r'[\s-]+'), '');
    return RegExp(r'^(08|62)[0-9]{8,13}$').hasMatch(digits);
  }

  void _replaceDevice(IoTDevice updated) {
    final idx = _devices.indexWhere((d) => d.id == updated.id);
    if (idx != -1) {
      _devices[idx] = updated;
    }
  }

  // Inactivity auto-logout (SKPL 5.2: 30 minutes)
  void recordUserInteraction() {
    if (!isLoggedIn) return;
    _resetInactivityTimer();
  }

  void _resetInactivityTimer() {
    _inactivityTimer?.cancel();
    _inactivityTimer = Timer(_inactivityTimeout, () {
      if (isLoggedIn) {
        _sessionExpiredBanner =
            'Sesi berakhir otomatis setelah 30 menit tidak aktif. Silakan masuk kembali.';
        logout();
      }
    });
  }

  void clearSessionExpiredBanner() {
    if (_sessionExpiredBanner != null) {
      _sessionExpiredBanner = null;
      notifyListeners();
    }
  }

  // KF-01: Authentication
  ActionResult login(String username, String password) {
    final trimmedUser = username.trim();
    if (trimmedUser.isEmpty || password.isEmpty) {
      return const ActionResult.err('Username dan password wajib diisi.');
    }
    final candidates = _users.where(
      (u) => u.username.toLowerCase() == trimmedUser.toLowerCase(),
    );
    if (candidates.isEmpty || candidates.first.password != password) {
      return const ActionResult.err(
        'Username atau password salah, atau akun tidak aktif.',
      );
    }
    final user = candidates.first;
    if (!user.active) {
      return const ActionResult.err(
        'Akun Anda nonaktif. Hubungi Owner untuk mengaktifkan kembali akun.',
      );
    }
    _currentUserId = user.id;
    _sessionExpiredBanner = null;
    _record('Profil', 'Login ke aplikasi (${user.role.label})', '—');
    _resetInactivityTimer();
    _persist();
    notifyListeners();
    return ActionResult.ok('Selamat datang, ${user.name}');
  }

  void logout() {
    _inactivityTimer?.cancel();
    stopLiveSimulation();
    if (currentUser != null) {
      _record('Profil', 'Logout dari aplikasi', '—');
    }
    _currentUserId = null;
    // Note per SKPL KF-12 & B06: logout does NOT cancel device maintenance locks!
    _persist();
    notifyListeners();
  }

  ActionResult previewRole(UserRole role) {
    final preferredUsername = role.code;
    final exact = _users.where(
      (u) => u.username == preferredUsername && u.active && u.role == role,
    );
    final fallback = _users.where((u) => u.active && u.role == role);
    final target = exact.isNotEmpty
        ? exact.first
        : (fallback.isNotEmpty ? fallback.first : null);
    if (target == null) {
      return const ActionResult.err('Tidak ada akun aktif untuk peran ini.');
    }
    _currentUserId = target.id;
    _resetInactivityTimer();
    _persist();
    notifyListeners();
    return ActionResult.ok('Pratinjau sebagai ${role.label}');
  }

  // KF-03: Device Selection
  void selectDevice(String id) {
    if (_devices.any((d) => d.id == id)) {
      _selectedDeviceId = id;
      _persist();
      notifyListeners();
    }
  }

  // KF-04: Device Management (Owner only)
  ActionResult addDevice({
    required String id,
    required String name,
    required String location,
    required String plantType,
    required int tankVolumeLiters,
  }) {
    if (!isOwner) {
      return const ActionResult.err('Fitur ini hanya untuk Owner.');
    }
    final cleanId = id.trim();
    final cleanName = name.trim();
    final cleanLoc = location.trim();
    final cleanPlant = plantType.trim().isEmpty ? 'Melon' : plantType.trim();

    if (cleanName.isEmpty || cleanLoc.isEmpty) {
      return const ActionResult.err('Nama dan lokasi tidak boleh kosong.');
    }
    if (!RegExp(r'^[a-zA-Z0-9_-]{3,40}$').hasMatch(cleanId)) {
      return const ActionResult.err(
        'ID perangkat minimal 3 karakter (huruf, angka, tanda hubung, garis bawah).',
      );
    }
    if (_devices.any((d) => d.id.toLowerCase() == cleanId.toLowerCase())) {
      return const ActionResult.err(
        'ID perangkat sudah digunakan. Gunakan ID yang berbeda.',
      );
    }

    final newDevice = IoTDevice(
      id: cleanId,
      name: cleanName,
      location: cleanLoc,
      online: false,
      ppm: 0,
      temp: 0,
      water: 0,
      firmware: 'v1.0.0',
      lastUpdate: DateTime.now(),
      mode: DeviceMode.auto,
      actuators: const [false, false, false, false],
      limits: SensorLimits.defaults(),
      maintenance: false,
      calibration: const DeviceCalibration(),
      plantType: cleanPlant,
      tankVolumeLiters: tankVolumeLiters > 0 ? tankVolumeLiters : 200,
    );
    _devices.add(newDevice);
    if (_selectedDeviceId.isEmpty) {
      _selectedDeviceId = newDevice.id;
    }
    _record('Perangkat', 'Menambahkan perangkat $cleanName', newDevice.id);
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushDeviceInfo(newDevice));
      unawaited(_rtdb.pushConfig(
        device: newDevice,
        manualDurationSec: _manualDurationSeconds,
      ));
    }
    _persist();
    notifyListeners();
    return ActionResult.ok(
      _firebaseEnabled
          ? 'Perangkat disimpan & disinkronkan ke Firebase'
          : 'Perangkat simulasi disimpan',
    );
  }

  ActionResult updateDevice({
    required String id,
    required String name,
    required String location,
    required String plantType,
    required int tankVolumeLiters,
  }) {
    if (!isOwner) {
      return const ActionResult.err('Fitur ini hanya untuk Owner.');
    }
    final existing = deviceById(id);
    if (existing == null) {
      return const ActionResult.err('Perangkat tidak ditemukan.');
    }
    final cleanName = name.trim();
    final cleanLoc = location.trim();
    if (cleanName.isEmpty || cleanLoc.isEmpty) {
      return const ActionResult.err('Nama dan lokasi tidak boleh kosong.');
    }
    final updated = existing.copyWith(
      name: cleanName,
      location: cleanLoc,
      plantType: plantType.trim().isEmpty ? 'Melon' : plantType.trim(),
      tankVolumeLiters:
          tankVolumeLiters > 0 ? tankVolumeLiters : existing.tankVolumeLiters,
    );
    _replaceDevice(updated);
    _record('Perangkat', 'Memperbarui informasi ${updated.name}', updated.id);
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushDeviceInfo(updated));
    }
    _persist();
    notifyListeners();
    return ActionResult.ok(
      _firebaseEnabled
          ? 'Perangkat diperbarui di Firebase'
          : 'Perangkat simulasi disimpan',
    );
  }

  ActionResult deleteDevice(String id) {
    if (!isOwner) {
      return const ActionResult.err('Fitur ini hanya untuk Owner.');
    }
    final existing = deviceById(id);
    if (existing == null) {
      return const ActionResult.err('Perangkat tidak ditemukan.');
    }
    if (existing.maintenance) {
      return const ActionResult.err(
        'Selesaikan mode perawatan sebelum menghapus perangkat.',
      );
    }
    _record('Perangkat', 'Menghapus perangkat ${existing.name}', existing.id);
    _devices.removeWhere((d) => d.id == id);
    _readings.removeWhere((r) => r.deviceId == id);
    _notifications.removeWhere((n) => n.deviceId == id);
    if (_selectedDeviceId == id) {
      _selectedDeviceId = _devices.isNotEmpty ? _devices.first.id : '';
    }
    if (_firebaseEnabled) {
      unawaited(_rtdb.deleteDevice(id));
    }
    _persist();
    notifyListeners();
    return const ActionResult.ok('Perangkat dihapus');
  }

  // Connection simulation (Detail Perangkat)
  ActionResult toggleDeviceOnline(String id) {
    final dev = deviceById(id);
    if (dev == null) {
      return const ActionResult.err('Perangkat tidak ditemukan.');
    }
    final nextOnline = !dev.online;
    var updated = dev.copyWith(
      online: nextOnline,
      actuators: const [false, false, false, false],
      lastUpdate: nextOnline ? DateTime.now() : dev.lastUpdate,
      ppm: nextOnline && dev.ppm == 0 ? 1900 : dev.ppm,
      temp: nextOnline && dev.temp == 0 ? 26.2 : dev.temp,
      water: nextOnline && dev.water == 0 ? 70 : dev.water,
    );

    // Per calibration.js: going offline clears draft and settles pending as timeout
    if (!nextOnline) {
      var cal = updated.calibration.copyWith(clearDraft: true);
      if (cal.pending != null) {
        final pending = cal.pending!;
        final entry = CalibrationRecord(
          time: DateTime.now(),
          requestId: pending.requestId,
          status: 'Timeout',
          value: pending.value,
          previous: pending.previous,
          userName: pending.userName,
          userRoleCode: pending.userRoleCode,
          note:
              'Koneksi perangkat terputus saat menunggu konfirmasi; status perangkat perlu diperiksa ulang. Parameter terakhir yang dikonfirmasi tetap ditampilkan.',
        );
        cal = cal.copyWith(
          clearPending: true,
          history: [entry, ...cal.history],
          result: CalibrationBannerResult(ok: false, text: entry.note),
        );
      }
      updated = updated.copyWith(calibration: cal);
      _pushNotification(
        deviceId: updated.id,
        title: 'Perangkat tidak terhubung',
        text:
            '${updated.name} terputus dalam simulasi. Kontrol dan perubahan pengaturan dinonaktifkan.',
        type: NotificationType.offline,
        severity: NotificationSeverity.critical,
      );
    }

    _replaceDevice(updated);
    if (_firebaseEnabled && isDummyDevice(updated.id)) {
      unawaited(_rtdb.pushTelemetry(updated));
    }
    _record(
      'Perangkat',
      'Koneksi disimulasikan ${nextOnline ? 'online' : 'offline'}',
      updated.id,
    );
    _persist();
    notifyListeners();
    return const ActionResult.ok('Status koneksi simulasi diperbarui');
  }

  // KF-05: Mode & Actuator Controls
  void setManualDurationSeconds(int seconds) {
    _manualDurationSeconds = seconds.clamp(1, 60);
    _persist();
    notifyListeners();
  }

  ActionResult changeDeviceMode(String id, DeviceMode nextMode) {
    final dev = deviceById(id);
    if (dev == null) return const ActionResult.err('Perangkat tidak ditemukan.');
    if (!dev.online) {
      return const ActionResult.err(
        'Perangkat offline. Mode tidak dapat diubah.',
      );
    }
    if (dev.maintenance) {
      return const ActionResult.err(
        'Perangkat sedang dalam mode perawatan. Perpindahan mode dikunci.',
      );
    }
    if (dev.mode == nextMode) {
      return const ActionResult.ok();
    }
    final updated = dev.copyWith(
      mode: nextMode,
      actuators: const [false, false, false, false],
      lastAckText:
          'ACK ESP (${AppFormatters.timeHm(DateTime.now())}): Mode ${nextMode.label} aktif, seluruh aktuator dimatikan.',
    );
    _replaceDevice(updated);
    _localControlHoldUntil[updated.id] =
        DateTime.now().add(const Duration(seconds: 4));
    _record(
      'Mode',
      'Mode ${nextMode == DeviceMode.auto ? 'otomatis' : 'manual'} diaktifkan',
      updated.id,
    );
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushConfig(
        device: updated,
        manualDurationSec: _manualDurationSeconds,
      ));
      if (isDummyDevice(updated.id)) {
        unawaited(_rtdb.pushTelemetry(updated));
      }
    }
    _persist();
    notifyListeners();
    return ActionResult.ok(
      _firebaseEnabled
          ? 'Perintah mode dikirim ke ESP32-S3 via Firebase'
          : 'Mode diperbarui dalam simulasi',
    );
  }

  ActionResult toggleActuator(String id, int index) {
    final dev = deviceById(id);
    if (dev == null) return const ActionResult.err('Perangkat tidak ditemukan.');
    if (!dev.online) {
      return const ActionResult.err(
        'Perangkat offline. Kontrol tidak dapat dikirim.',
      );
    }
    if (dev.maintenance) {
      return const ActionResult.err(
        'Perangkat sedang dalam mode perawatan. Kontrol manual dikunci.',
      );
    }
    if (index < 0 || index >= 4) {
      return const ActionResult.err('Aktuator tidak valid.');
    }
    final isAutoFillOverride = dev.mode == DeviceMode.auto && index == 2;
    final isAutoDistOverride = dev.mode == DeviceMode.auto && index == 3;
    if (dev.mode != DeviceMode.manual &&
        !isAutoFillOverride &&
        !isAutoDistOverride) {
      return const ActionResult.err(
        'Kontrol manual Pompa A & B dikunci saat mode otomatis. Pilih mode Manual terlebih dahulu.',
      );
    }

    final turningOn = !dev.actuators[index];
    // Saat mode AUTO dan air habis, interlock tetap membuka solenoid pengisian
    if (isAutoFillOverride && !turningOn && dev.isWaterLow) {
      return const ActionResult.err(
        'Air tandon sedang habis; solenoid pengisian tetap dibuka otomatis oleh interlock.',
      );
    }
    // Water-level safety interlock (DPPL KF-05): block Pompa A/B & Solenoid distribusi if water low
    if (turningOn && dev.isWaterLow && index != 2) {
      return const ActionResult.err(
        'Kontrol ditolak (Interlock): Level air tandon rendah! Buka Solenoid pengisian terlebih dahulu.',
      );
    }

    final nextActuators = List<bool>.from(dev.actuators);
    nextActuators[index] = turningOn;
    if (isAutoFillOverride && turningOn) {
      nextActuators[0] = false;
      nextActuators[1] = false;
    }
    final verb = index < 2
        ? (turningOn ? 'dinyalakan' : 'dimatikan')
        : (turningOn ? 'dibuka' : 'ditutup');
    final suffix = isAutoFillOverride
        ? (turningOn ? ' (override mode otomatis)' : ' (kembali otomatis)')
        : (isAutoDistOverride ? ' (mode otomatis)' : '');

    final updated = dev.copyWith(
      actuators: nextActuators,
      lastAckText:
          'ACK ESP (${AppFormatters.timeHm(DateTime.now())}): ${IoTDevice.actuatorNames[index]} $verb$suffix.',
    );
    _replaceDevice(updated);
    _localControlHoldUntil[updated.id] =
        DateTime.now().add(const Duration(seconds: 4));
    _record(
      'Kontrol',
      '${IoTDevice.actuatorNames[index]} $verb$suffix',
      updated.id,
    );
    if (_firebaseEnabled) {
      final seq = ++_commandSequence;
      unawaited(_rtdb.pushManualCommand(
        deviceId: updated.id,
        actuators: nextActuators,
        seq: seq,
        durationSec: 0,
        type: isAutoFillOverride
            ? 'manual_fill_override'
            : (isAutoDistOverride
                ? 'manual_dist_override'
                : 'manual_actuator'),
      ));
      if (isDummyDevice(updated.id)) {
        unawaited(_rtdb.pushTelemetry(updated));
      }
    }
    _persist();
    notifyListeners();
    return ActionResult.ok(
      _firebaseEnabled
          ? 'Perintah aktuator dikirim ke ESP32-S3 via Firebase'
          : 'Status aktuator simulasi diperbarui',
    );
  }

  // KF-06: Thresholds / Setpoints
  ActionResult saveThresholds(String id, SensorLimits limits) {
    final dev = deviceById(id);
    if (dev == null) return const ActionResult.err('Perangkat tidak ditemukan.');
    if (!dev.online) {
      return const ActionResult.err(
        'Perangkat offline. Hubungkan kembali sebelum menyimpan pengaturan.',
      );
    }
    if (dev.maintenance) {
      return const ActionResult.err(
        'Perangkat sedang dalam mode perawatan. Perubahan ambang batas dikunci.',
      );
    }
    if (limits.minPpm < 0 ||
        limits.maxPpm > 5000 ||
        limits.minPpm >= limits.maxPpm ||
        limits.targetPpm < limits.minPpm ||
        limits.targetPpm > limits.maxPpm) {
      return const ActionResult.err(
        'Periksa rentang nutrisi: batas bawah < batas atas dan target harus di dalam rentang.',
      );
    }
    if (limits.tolerancePpm < 1 || limits.tolerancePpm > 500) {
      return const ActionResult.err(
        'Toleransi histeresis harus antara 1 sampai 500 ppm.',
      );
    }
    if (limits.tempMin < 0 ||
        limits.tempMax > 60 ||
        limits.tempMin >= limits.tempMax) {
      return const ActionResult.err(
        'Periksa rentang suhu: batas bawah harus lebih kecil dari batas atas (0–60 °C).',
      );
    }
    if (limits.waterMin < 0 ||
        limits.waterMax > 100 ||
        limits.waterMin >= limits.waterMax) {
      return const ActionResult.err(
        'Periksa level air: batas pengisian harus lebih rendah dari batas berhenti mengisi (0–100%).',
      );
    }
    if (limits.dosingPulseSec < 1 || limits.dosingPulseSec > 60) {
      return const ActionResult.err(
        'Durasi pulse nutrisi A & B harus antara 1 sampai 60 detik.',
      );
    }
    if (limits.dosingGapSec < 0 || limits.dosingGapSec > 60) {
      return const ActionResult.err(
        'Jeda antara nutrisi A dan B harus antara 0 sampai 60 detik.',
      );
    }
    if (limits.dilutePulseSec < 1 || limits.dilutePulseSec > 120) {
      return const ActionResult.err(
        'Durasi pulse pengenceran air harus antara 1 sampai 120 detik.',
      );
    }
    if (limits.mixingWaitSec < 5 || limits.mixingWaitSec > 600) {
      return const ActionResult.err(
        'Jeda pengadukan harus antara 5 sampai 600 detik.',
      );
    }

    final updated = dev.copyWith(limits: limits);
    _replaceDevice(updated);
    _record(
      'Ambang batas',
      'Mengubah pengaturan sensor; target ${AppFormatters.integer(limits.targetPpm)} ppm, pulse A/B ${limits.dosingPulseSec} dtk, encer ${limits.dilutePulseSec} dtk, aduk ${limits.mixingWaitSec} dtk',
      updated.id,
    );
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushConfig(
        device: updated,
        manualDurationSec: _manualDurationSeconds,
      ));
    }
    _persist();
    notifyListeners();
    return ActionResult.ok(
      _firebaseEnabled
          ? 'Ambang batas dikirim ke ESP32-S3 via Firebase'
          : 'Pengaturan simulasi disimpan',
    );
  }

  // KF-07 & KF-08: Maintenance & TDS Calibration
  ActionResult enterMaintenance(String id) {
    final dev = deviceById(id);
    if (dev == null) return const ActionResult.err('Perangkat tidak ditemukan.');
    if (!dev.online) {
      return const ActionResult.err(
        'Perangkat offline. Mode perawatan tidak dapat dikonfirmasi.',
      );
    }
    if (dev.maintenance) return const ActionResult.ok();

    final updated = dev.copyWith(
      maintenance: true,
      actuators: const [false, false, false, false],
      calibration: dev.calibration.copyWith(clearResult: true),
    );
    _replaceDevice(updated);
    _localControlHoldUntil[updated.id] =
        DateTime.now().add(const Duration(seconds: 4));
    _record(
      'Kalibrasi',
      _firebaseEnabled
          ? 'Memulai perawatan perangkat (Firebase)'
          : 'Memulai perawatan perangkat (simulasi)',
      updated.id,
    );
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushConfig(
        device: updated,
        manualDurationSec: _manualDurationSeconds,
      ));
      if (isDummyDevice(updated.id)) {
        unawaited(_rtdb.pushTelemetry(updated));
      }
    }
    _persist();
    notifyListeners();
    return const ActionResult.ok('Mode perawatan aktif; seluruh aktuator dimatikan');
  }

  ActionResult exitMaintenance(String id) {
    final dev = deviceById(id);
    if (dev == null) return const ActionResult.err('Perangkat tidak ditemukan.');
    if (!dev.online) {
      return const ActionResult.err(
        'Perangkat offline. Penyelesaian perawatan tidak dapat dikonfirmasi.',
      );
    }
    if (!dev.maintenance) return const ActionResult.ok();
    if (dev.calibration.pending != null || dev.calibration.draft != null) {
      return const ActionResult.err(
        'Selesaikan atau batalkan draf/perintah kalibrasi yang masih tertunda terlebih dahulu.',
      );
    }
    final active = dev.calibration.activeTds;
    if (active != null && !active.verified) {
      return const ActionResult.err(
        'Verifikasi parameter aktif terlebih dahulu; jika gagal, lakukan kalibrasi ulang.',
      );
    }

    // Per SKPL KF-07 & B08: returns to MANUAL mode with all actuators OFF
    final updated = dev.copyWith(
      maintenance: false,
      mode: DeviceMode.manual,
      actuators: const [false, false, false, false],
    );
    _replaceDevice(updated);
    _localControlHoldUntil[updated.id] =
        DateTime.now().add(const Duration(seconds: 4));
    _record(
      'Kalibrasi',
      _firebaseEnabled
          ? 'Menyelesaikan perawatan; kembali ke mode manual aman'
          : 'Menyelesaikan perawatan; kembali ke mode manual aman (simulasi)',
      updated.id,
    );
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushConfig(
        device: updated,
        manualDurationSec: _manualDurationSeconds,
      ));
      if (isDummyDevice(updated.id)) {
        unawaited(_rtdb.pushTelemetry(updated));
      }
    }
    _persist();
    notifyListeners();
    return const ActionResult.ok(
      'Perawatan selesai; perangkat dalam mode manual aman',
    );
  }

  ActionResult captureCalibrationSample({
    required String deviceId,
    required double referencePpm,
    required String scale,
    required bool probeReady,
  }) {
    final dev = deviceById(deviceId);
    final user = currentUser;
    if (dev == null || user == null) {
      return const ActionResult.err('Perangkat atau sesi tidak valid.');
    }
    if (!dev.online || !dev.maintenance) {
      return const ActionResult.err(
        'Aktifkan mode perawatan pada perangkat online terlebih dahulu.',
      );
    }
    if (dev.calibration.pending != null || dev.calibration.draft != null) {
      return const ActionResult.err(
        'Masih ada draf atau perintah kalibrasi yang menunggu.',
      );
    }
    if (!probeReady) {
      return const ActionResult.err(
        'Konfirmasikan persiapan pengukuran terlebih dahulu.',
      );
    }
    if (referencePpm <= 0 ||
        referencePpm > 10000 ||
        (scale != '500' && scale != '700')) {
      return const ActionResult.err(
        'Isi nilai standar positif (0,01–10.000) dan pilih skala PPM yang sesuai.',
      );
    }

    // Gunakan pembacaan live asli dari ESP32-S3 (fallback ke estimasi hanya jika perangkat dummy)
    final isDummy = isDummyDevice(dev.id);
    final double observed;
    final double tempC;
    final double adcMv;
    if (isDummy && dev.tdsVoltage <= 0) {
      observed = (referencePpm * 0.96 * 100).round() / 100.0;
      tempC = dev.temp > 0 ? dev.temp : 26.5;
      adcMv = ((referencePpm * 1.15).clamp(180.0, 2650.0) * 10).round() / 10.0;
    } else {
      if (dev.ppm <= 0) {
        return const ActionResult.err(
          'Pembacaan live TDS masih 0 ppm. Pastikan probe tercelup dan ESP mengirim data live.',
        );
      }
      observed = dev.ppm.toDouble();
      tempC = dev.temp > 0 ? dev.temp : 25.0;
      adcMv = dev.tdsVoltage * 1000.0;
    }

    final prevFactor = dev.tdsFactor > 0
        ? dev.tdsFactor
        : (dev.calibration.activeTds?.value.factor ?? 1.0);
    final rawFactor = (referencePpm / observed) * prevFactor;
    final newFactor = (rawFactor.clamp(0.1, 10.0) * 1000).round() / 1000.0;

    final calVal = CalibrationValue(
      reference: referencePpm,
      scale: scale,
      observed: observed,
      token: 'Faktor ${newFactor.toStringAsFixed(3)} · live ESP',
      adcMv: adcMv,
      tempC: tempC,
      factor: newFactor,
      mode: 'factor',
    );

    final draft = CalibrationDraft(
      value: calVal,
      previous: dev.calibration.activeTds?.value,
      userName: user.name,
      userRoleCode: user.role.code,
    );

    _replaceDevice(
      dev.copyWith(
        calibration: dev.calibration.copyWith(
          draft: draft,
          clearResult: true,
        ),
      ),
    );
    _persist();
    notifyListeners();
    return const ActionResult.ok('Pembacaan kalibrasi live siap dikirim');
  }

  /// Menghitung & menyiapkan draf kalibrasi 4-titik Model Rasional dari titik live yang direkam pengguna.
  ActionResult captureRationalCalibrationDraft({
    required String deviceId,
    required List<CalibrationPoint> points,
    required String scale,
  }) {
    final dev = deviceById(deviceId);
    final user = currentUser;
    if (dev == null || user == null) {
      return const ActionResult.err('Perangkat atau sesi tidak valid.');
    }
    if (!dev.online || !dev.maintenance) {
      return const ActionResult.err(
        'Aktifkan mode perawatan pada perangkat online terlebih dahulu.',
      );
    }
    if (dev.calibration.pending != null || dev.calibration.draft != null) {
      return const ActionResult.err(
        'Masih ada draf atau perintah kalibrasi yang menunggu.',
      );
    }
    if (scale != '500' && scale != '700') {
      return const ActionResult.err('Pilih skala konversi PPM (500 atau 700).');
    }

    final fit = fitRationalModel(points);
    if (!fit.ok) {
      return ActionResult.err(fit.error);
    }

    final lastPt = points.last;
    final calVal = CalibrationValue(
      reference: lastPt.referencePpm,
      scale: scale,
      observed: fit.predicted.last,
      token:
          'R² ${fit.rSquared.toStringAsFixed(4)} · MAPE ${fit.mape.toStringAsFixed(2)}%',
      adcMv: lastPt.va0 * 1000.0,
      tempC: lastPt.tempC,
      factor: 1.0,
      mode: 'rational',
      ratA: fit.a,
      ratB: fit.b,
      ratC: fit.c,
      rSquared: fit.rSquared,
      mape: fit.mape,
      points: List<CalibrationPoint>.from(points),
    );

    final draft = CalibrationDraft(
      value: calVal,
      previous: dev.calibration.activeTds?.value,
      userName: user.name,
      userRoleCode: user.role.code,
    );

    _replaceDevice(
      dev.copyWith(
        calibration: dev.calibration.copyWith(
          draft: draft,
          clearResult: true,
        ),
      ),
    );
    _persist();
    notifyListeners();
    return ActionResult.ok(
      'Model Rasional siap dikirim (R² ${fit.rSquared.toStringAsFixed(4)}, MAPE ${fit.mape.toStringAsFixed(2)}%)',
    );
  }

  ActionResult discardCalibrationDraft(String deviceId) {
    final dev = deviceById(deviceId);
    if (dev == null || dev.calibration.draft == null) {
      return const ActionResult.err('Tidak ada draf kalibrasi.');
    }
    final draft = dev.calibration.draft!;
    final entry = CalibrationRecord(
      time: DateTime.now(),
      requestId: 'Belum dikirim',
      status: 'Dibatalkan',
      value: draft.value,
      previous: draft.previous,
      userName: draft.userName,
      userRoleCode: draft.userRoleCode,
      note: 'Hasil belum dikirim; parameter sebelumnya tidak berubah.',
    );

    _replaceDevice(
      dev.copyWith(
        calibration: dev.calibration.copyWith(
          clearDraft: true,
          history: [entry, ...dev.calibration.history],
          result: const CalibrationBannerResult(
            ok: false,
            text: 'Hasil dibatalkan. Parameter aktif tidak berubah.',
          ),
        ),
      ),
    );
    _persist();
    notifyListeners();
    return const ActionResult.ok('Draf kalibrasi dibatalkan');
  }

  ActionResult sendCalibrationToEsp(String deviceId) {
    final dev = deviceById(deviceId);
    if (dev == null || dev.calibration.draft == null) {
      return const ActionResult.err('Tidak ada draf untuk dikirim.');
    }
    if (!dev.online || !dev.maintenance || dev.calibration.pending != null) {
      return const ActionResult.err('Tidak dapat mengirim kalibrasi saat ini.');
    }
    final draft = dev.calibration.draft!;
    final reqId =
        'CAL-${DateTime.now().millisecondsSinceEpoch}-${++_commandSequence}';
    final pending = CalibrationPending(
      requestId: reqId,
      deviceId: dev.id,
      value: draft.value,
      previous: draft.previous,
      userName: draft.userName,
      userRoleCode: draft.userRoleCode,
    );

    _replaceDevice(
      dev.copyWith(
        calibration: dev.calibration.copyWith(
          clearDraft: true,
          pending: pending,
          clearResult: true,
        ),
      ),
    );
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushCalibration(
        deviceId: dev.id,
        requestId: reqId,
        factor: draft.value.factor,
        reference: draft.value.reference,
        scale: draft.value.scale,
        mode: draft.value.mode,
        ratA: draft.value.ratA,
        ratB: draft.value.ratB,
        ratC: draft.value.ratC,
        rSquared: draft.value.rSquared,
      ));
    }
    if (isDummyDevice(dev.id)) {
      Timer(const Duration(milliseconds: 1200), () {
        final cur = deviceById(dev.id);
        if (cur?.calibration.pending?.requestId == reqId) {
          settleCalibration(dev.id, 'ack');
        }
      });
    }
    _persist();
    notifyListeners();
    return ActionResult.ok('Perintah $reqId dikirim; menunggu konfirmasi ESP');
  }

  /// outcome: 'ack' | 'reject' | 'timeout'
  ActionResult settleCalibration(String deviceId, String outcome) {
    final dev = deviceById(deviceId);
    if (dev == null || dev.calibration.pending == null) {
      return const ActionResult.err('Tidak ada perintah menunggu.');
    }
    final pending = dev.calibration.pending!;
    if (pending.deviceId != dev.id) {
      return const ActionResult.err('ID perangkat tidak sesuai.');
    }
    if (outcome == 'ack' && (!dev.online || !dev.maintenance)) {
      return const ActionResult.err(
        'Perangkat offline atau tidak dalam perawatan; ACK ditolak.',
      );
    }

    final now = DateTime.now();
    final (status, note) = switch (outcome) {
      'ack' => (
          'Tersimpan',
          'ESP32-S3 mengonfirmasi penyimpanan ke NVS. Lakukan verifikasi sebelum keluar dari perawatan.',
        ),
      'reject' => (
          'Ditolak',
          'ESP32-S3 menolak penyimpanan; parameter lama dipertahankan.',
        ),
      _ => (
          'Timeout',
          'Tidak ada konfirmasi penyimpanan; status perangkat perlu diperiksa ulang. Parameter terakhir yang dikonfirmasi tetap ditampilkan.',
        ),
    };

    final entry = CalibrationRecord(
      time: now,
      requestId: pending.requestId,
      status: status,
      value: pending.value,
      previous: pending.previous,
      userName: pending.userName,
      userRoleCode: pending.userRoleCode,
      note: note,
    );

    final nextActive = outcome == 'ack'
        ? ActiveCalibration(
            value: pending.value,
            time: now,
            requestId: pending.requestId,
            verified: false,
          )
        : dev.calibration.activeTds;

    final isAckRat = outcome == 'ack' && pending.value.isRational;
    _replaceDevice(
      dev.copyWith(
        calMode: isAckRat ? 'rational' : dev.calMode,
        ratA: isAckRat ? pending.value.ratA : dev.ratA,
        ratB: isAckRat ? pending.value.ratB : dev.ratB,
        ratC: isAckRat ? pending.value.ratC : dev.ratC,
        tdsFactor: outcome == 'ack' ? pending.value.factor : dev.tdsFactor,
        calibration: dev.calibration.copyWith(
          activeTds: nextActive,
          clearPending: true,
          history: [entry, ...dev.calibration.history],
          result: CalibrationBannerResult(ok: outcome == 'ack', text: note),
        ),
      ),
    );
    _record(
      'Kalibrasi',
      'Sensor TDS: ${status.toLowerCase()}',
      dev.id,
    );
    _persist();
    notifyListeners();
    return ActionResult.ok(note);
  }

  ActionResult verifyActiveCalibration(String deviceId, bool passed) {
    final dev = deviceById(deviceId);
    if (dev == null) return const ActionResult.err('Perangkat tidak ditemukan.');
    final active = dev.calibration.activeTds;
    if (!dev.online ||
        !dev.maintenance ||
        dev.calibration.pending != null ||
        dev.calibration.draft != null ||
        active == null) {
      return const ActionResult.err('Verifikasi tidak dapat dilakukan saat ini.');
    }

    final updatedActive = active.copyWith(verified: passed);
    final updatedHistory = dev.calibration.history.map((r) {
      if (r.requestId == active.requestId) {
        return r.copyWith(verified: passed);
      }
      return r;
    }).toList();

    _replaceDevice(
      dev.copyWith(
        calibration: dev.calibration.copyWith(
          activeTds: updatedActive,
          history: updatedHistory,
        ),
      ),
    );
    _record(
      'Kalibrasi',
      'Verifikasi Sensor TDS ${passed ? 'lulus' : 'gagal'}',
      dev.id,
    );
    _persist();
    notifyListeners();
    return ActionResult.ok(
      passed
          ? 'Verifikasi kalibrasi lulus'
          : 'Verifikasi gagal. Lakukan kalibrasi ulang.',
    );
  }

  // KF-09: History Filtering, 30-Day Cloud Archive, Retention Alerts & Logging
  static final RegExp _isoDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  DateTime? _parseIsoDate(String raw) {
    if (!_isoDatePattern.hasMatch(raw)) return null;
    final parts = raw.split('-');
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  List<String> historyDatesFor(String deviceId) =>
      List.unmodifiable(_historyDatesByDevice[deviceId] ?? const []);

  HistoryRetentionStatus? retentionStatusFor(String deviceId) {
    final dev = deviceById(deviceId);
    if (dev == null) return null;

    final uniqueDates = <String>{};
    DateTime? oldest;

    void considerDate(DateTime dt) {
      final d = DateTime(dt.year, dt.month, dt.day);
      final iso = AppFormatters.dateIso(d);
      uniqueDates.add(iso);
      if (oldest == null || d.isBefore(oldest!)) {
        oldest = d;
      }
    }

    final cloudDates = _historyDatesByDevice[deviceId];
    if (cloudDates != null) {
      for (final raw in cloudDates) {
        final parsed = _parseIsoDate(raw);
        if (parsed != null) considerDate(parsed);
      }
    }
    for (final r in _readings) {
      if (r.deviceId == deviceId) {
        considerDate(r.time);
      }
    }

    if (oldest == null) return null;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rawSpan = today.difference(oldest!).inDays + 1;
    final spanDays = rawSpan < 1 ? 1 : rawSpan;
    final daysRemaining =
        (historyRetentionDays - spanDays).clamp(0, historyRetentionDays);

    return HistoryRetentionStatus(
      deviceId: dev.id,
      deviceName: dev.name,
      oldestDate: oldest!,
      spanDays: spanDays,
      storedDaysCount: uniqueDates.length,
      daysRemaining: daysRemaining,
    );
  }

  HistoryRetentionStatus? get activeRetentionAlert {
    HistoryRetentionStatus? best;
    for (final d in _devices) {
      final st = retentionStatusFor(d.id);
      if (st == null || !st.isNearLimit) continue;
      if (best == null ||
          st.spanDays > best.spanDays ||
          (st.spanDays == best.spanDays && d.id == _selectedDeviceId)) {
        best = st;
      }
    }
    return best;
  }

  bool get shouldShowRetentionPopup {
    final alert = activeRetentionAlert;
    return alert != null && _dismissedRetentionAlertKey != alert.alertKey;
  }

  void dismissRetentionAlert() {
    final alert = activeRetentionAlert;
    if (alert == null) return;
    _dismissedRetentionAlertKey = alert.alertKey;
    notifyListeners();
  }

  void checkHistoryRetentionAlerts({bool notify = true}) {
    final now = DateTime.now();
    final todayStamp = '${now.year}-${now.month}-${now.day}';
    bool pushed = false;

    for (final d in _devices) {
      final st = retentionStatusFor(d.id);
      if (st == null || !st.isNearLimit) continue;
      final dedupeKey = '${d.id}-$todayStamp';
      if (_notifiedRetentionKeys.contains(dedupeKey)) continue;
      _notifiedRetentionKeys.add(dedupeKey);

      final title = st.isAtLimit
          ? 'Data riwayat mencapai batas 30 hari'
          : 'Data riwayat mendekati 30 hari (${st.spanDays}/30 hari)';
      final text = st.isAtLimit
          ? '${d.name}: Arsip data sejak ${AppFormatters.dateIso(st.oldestDate)} sudah mencapai ${st.spanDays} hari. Data terlama akan terhapus otomatis. Segera unduh backup CSV di menu Riwayat.'
          : '${d.name}: Arsip data sejak ${AppFormatters.dateIso(st.oldestDate)} sudah berumur ${st.spanDays} hari (sisa ${st.daysRemaining} hari sebelum terhapus otomatis). Segera unduh CSV di menu Riwayat.';

      _pushNotification(
        deviceId: d.id,
        title: title,
        text: text,
        type: NotificationType.sensor,
        severity: st.daysRemaining <= 1
            ? NotificationSeverity.critical
            : NotificationSeverity.warning,
      );
      pushed = true;
    }

    if (pushed && notify) {
      _persist();
      notifyListeners();
    }
  }

  /// Menambahkan pembacaan (misal untuk pengujian retensi 30 hari) lalu mengecek alert.
  void seedReadingsForTest(List<SensorReading> items) {
    _readings.addAll(items);
    _readings.sort((a, b) => a.time.compareTo(b.time));
    checkHistoryRetentionAlerts(notify: false);
    notifyListeners();
  }

  Future<void> refreshHistoryDatesFromFirebase({bool force = false}) async {
    if (!_firebaseEnabled || _devices.isEmpty) return;
    final now = DateTime.now();
    if (!force &&
        _lastHistoryDatesCheck != null &&
        now.difference(_lastHistoryDatesCheck!).inSeconds < 60) {
      return;
    }
    _lastHistoryDatesCheck = now;

    final today = DateTime(now.year, now.month, now.day);
    final devList = List<IoTDevice>.from(_devices);
    await Future.wait(devList.map((dev) async {
      final resp = await _rtdb.fetchDeviceHistoryDates(dev.id);
      if (!resp.ok || resp.data is! Map<String, dynamic>) return;
      final map = resp.data as Map<String, dynamic>;
      final validDates = <String>[];
      for (final key in map.keys) {
        final dt = _parseIsoDate(key);
        if (dt == null) continue;
        final ageDays = today.difference(dt).inDays;
        if (ageDays > historyRetentionDays) {
          unawaited(_rtdb.deleteDeviceHistoryDate(dev.id, key));
        } else {
          validDates.add(key);
        }
      }
      validDates.sort();
      _historyDatesByDevice[dev.id] = validDates;
    }));

    checkHistoryRetentionAlerts(notify: false);
  }

  Future<void> loadHistoryFromFirebase({
    String deviceFilter = 'all',
    String range = 'month',
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    if (!_firebaseEnabled || _loadingCloudHistory) {
      checkHistoryRetentionAlerts();
      return;
    }
    _loadingCloudHistory = true;
    notifyListeners();

    try {
      await refreshHistoryDatesFromFirebase(force: true);
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);

      final DateTime startDay = dateFrom != null
          ? DateTime(dateFrom.year, dateFrom.month, dateFrom.day)
          : switch (range) {
              'day' => today.subtract(const Duration(days: 1)),
              'three' => today.subtract(const Duration(days: 3)),
              'week' => today.subtract(const Duration(days: 7)),
              _ => today.subtract(const Duration(days: historyRetentionDays)),
            };
      final DateTime endDay = dateTo != null
          ? DateTime(dateTo.year, dateTo.month, dateTo.day)
          : today;

      final targetIds = deviceFilter == 'all'
          ? _devices.map((d) => d.id).toList()
          : [deviceFilter];

      final existingByKey = <String, SensorReading>{
        for (final r in _readings)
          '${r.deviceId}:${r.time.millisecondsSinceEpoch}': r,
      };

      for (final devId in targetIds) {
        final storedDates = _historyDatesByDevice[devId] ?? const <String>[];
        final datesToFetch = storedDates.where((iso) {
          final dt = _parseIsoDate(iso);
          if (dt == null) return false;
          return !dt.isBefore(startDay) && !dt.isAfter(endDay);
        }).toList();

        // Ambil dalam batch 6 tanggal agar koneksi stabil & cepat
        for (int i = 0; i < datesToFetch.length; i += 6) {
          final batch = datesToFetch.sublist(
            i,
            (i + 6 > datesToFetch.length) ? datesToFetch.length : i + 6,
          );
          final responses = await Future.wait(
            batch.map((iso) => _rtdb.fetchDeviceHistoryByDate(devId, iso)),
          );
          for (final resp in responses) {
            if (!resp.ok || resp.data is! Map<String, dynamic>) continue;
            final dayMap = resp.data as Map<String, dynamic>;
            for (final entry in dayMap.values) {
              if (entry is! Map<String, dynamic>) continue;
              final timeMs = (entry['timeMs'] as num?)?.toInt();
              if (timeMs == null || timeMs <= 0) continue;
              final ppm = (entry['ppm'] as num?)?.toInt() ?? 0;
              final temp = (entry['temp'] as num?)?.toDouble() ?? 0.0;
              final rawWater = (entry['water'] as num?)?.toInt() ?? 100;
              final water = rawWater < 50 ? 0 : 100;
              final reading = SensorReading(
                deviceId: devId,
                time: DateTime.fromMillisecondsSinceEpoch(timeMs),
                ppm: ppm,
                temp: temp,
                water: water,
              );
              existingByKey['$devId:$timeMs'] = reading;
            }
          }
        }
      }

      final merged = existingByKey.values.toList()
        ..sort((a, b) => a.time.compareTo(b.time));
      if (merged.length > _maxInMemoryReadings) {
        _readings = merged.sublist(merged.length - _maxInMemoryReadings);
      } else {
        _readings = merged;
      }
      checkHistoryRetentionAlerts(notify: false);
    } finally {
      _loadingCloudHistory = false;
      notifyListeners();
    }
  }

  List<SensorReading> filteredReadings({
    required String deviceFilter,
    required String range, // day | three | week | month | all
    DateTime? dateFrom,
    DateTime? dateTo,
  }) {
    final now = DateTime.now();
    return _readings.where((r) {
      if (deviceFilter != 'all' && r.deviceId != deviceFilter) return false;
      if (dateFrom == null && dateTo == null) {
        if (range == 'day' &&
            r.time.isBefore(now.subtract(const Duration(hours: 24)))) {
          return false;
        }
        if (range == 'three' &&
            r.time.isBefore(now.subtract(const Duration(days: 3)))) {
          return false;
        }
        if (range == 'week' &&
            r.time.isBefore(now.subtract(const Duration(days: 7)))) {
          return false;
        }
        if (range == 'month' &&
            r.time.isBefore(
              now.subtract(const Duration(days: historyRetentionDays)),
            )) {
          return false;
        }
      }
      if (dateFrom != null) {
        final start = DateTime(dateFrom.year, dateFrom.month, dateFrom.day);
        if (r.time.isBefore(start)) return false;
      }
      if (dateTo != null) {
        final end = DateTime(
          dateTo.year,
          dateTo.month,
          dateTo.day,
          23,
          59,
          59,
          999,
        );
        if (r.time.isAfter(end)) return false;
      }
      return true;
    }).toList();
  }

  void logExport(String formatLabel, int rowCount, String deviceFilter) {
    _record(
      'Riwayat',
      'Mengunduh $formatLabel riwayat sensor ($rowCount baris)',
      deviceFilter == 'all' ? _selectedDeviceId : deviceFilter,
    );
    final alert = activeRetentionAlert;
    if (alert != null) {
      _dismissedRetentionAlertKey = alert.alertKey;
    }
    _persist();
    notifyListeners();
  }

  Future<ActionResult> deleteSingleSensorReading(SensorReading reading) async {
    final removed = _readings.remove(reading);
    if (!removed) {
      final idx = _readings.indexWhere(
        (r) =>
            r.deviceId == reading.deviceId &&
            r.time.millisecondsSinceEpoch ==
                reading.time.millisecondsSinceEpoch,
      );
      if (idx == -1) {
        return const ActionResult.err('Data riwayat tidak ditemukan.');
      }
      _readings.removeAt(idx);
    }

    if (_firebaseEnabled) {
      final dateIso = AppFormatters.dateIso(reading.time);
      unawaited(
        _rtdb.deleteDeviceHistoryEntry(
          reading.deviceId,
          dateIso,
          reading.time.millisecondsSinceEpoch,
        ),
      );
    }

    _record(
      'Riwayat',
      'Menghapus 1 data riwayat sensor (${AppFormatters.dateTimeShort(reading.time)})',
      reading.deviceId,
    );
    await _persist();
    notifyListeners();
    return const ActionResult.ok('1 data riwayat sensor dihapus.');
  }

  Future<ActionResult> deleteSensorHistory({
    required String deviceFilter,
    required String range,
    DateTime? dateFrom,
    DateTime? dateTo,
  }) async {
    final targetRows = filteredReadings(
      deviceFilter: deviceFilter,
      range: range,
      dateFrom: dateFrom,
      dateTo: dateTo,
    );
    final isFullRange =
        range == 'all' && dateFrom == null && dateTo == null;

    if (targetRows.isEmpty && !isFullRange) {
      return const ActionResult.err('Tidak ada data riwayat pada filter ini.');
    }

    final targetKeys = targetRows
        .map((r) => '${r.deviceId}|${r.time.millisecondsSinceEpoch}')
        .toSet();
    final affectedDeviceIds = <String>{
      ...targetRows.map((r) => r.deviceId),
      if (isFullRange)
        ...(deviceFilter == 'all'
            ? _devices.map((d) => d.id)
            : <String>[deviceFilter]),
    };

    final removedCount = targetRows.length;
    _readings.removeWhere(
      (r) => targetKeys.contains('${r.deviceId}|${r.time.millisecondsSinceEpoch}'),
    );

    if (_firebaseEnabled) {
      if (isFullRange) {
        for (final devId in affectedDeviceIds) {
          _historyDatesByDevice.remove(devId);
          unawaited(_rtdb.deleteDeviceHistoryAll(devId));
        }
      } else {
        // Kelompokkan penghapusan cloud per perangkat & tanggal
        final byDevDate = <String, Set<int>>{};
        for (final r in targetRows) {
          final key = '${r.deviceId}|${AppFormatters.dateIso(r.time)}';
          byDevDate.putIfAbsent(key, () => <int>{}).add(
                r.time.millisecondsSinceEpoch,
              );
        }
        for (final entry in byDevDate.entries) {
          final parts = entry.key.split('|');
          final devId = parts[0];
          final dateIso = parts[1];
          final stillHasDateLocally = _readings.any(
            (r) =>
                r.deviceId == devId &&
                AppFormatters.dateIso(r.time) == dateIso,
          );
          if (!stillHasDateLocally) {
            _historyDatesByDevice[devId]?.remove(dateIso);
            unawaited(_rtdb.deleteDeviceHistoryDate(devId, dateIso));
          } else {
            for (final ts in entry.value) {
              unawaited(_rtdb.deleteDeviceHistoryEntry(devId, dateIso, ts));
            }
          }
        }
      }
    } else if (isFullRange) {
      for (final devId in affectedDeviceIds) {
        _historyDatesByDevice.remove(devId);
      }
    }

    final scopeLabel = deviceFilter == 'all'
        ? 'semua perangkat'
        : deviceNameById(deviceFilter);
    _record(
      'Riwayat',
      isFullRange
          ? 'Menghapus seluruh riwayat sensor ($scopeLabel, $removedCount data)'
          : 'Menghapus $removedCount data riwayat sensor ($scopeLabel)',
      deviceFilter == 'all' ? _selectedDeviceId : deviceFilter,
    );
    await _persist();
    notifyListeners();
    return ActionResult.ok(
      removedCount > 0
          ? '$removedCount data riwayat sensor berhasil dihapus.'
          : 'Riwayat sensor berhasil dibersihkan.',
    );
  }

  ActionResult clearActivityLogs({String category = 'Semua'}) {
    final before = _logs.length;
    if (category == 'Semua') {
      _logs.clear();
    } else {
      _logs.removeWhere((l) => l.category == category);
    }
    final removed = before - _logs.length;
    if (removed == 0) {
      return const ActionResult.err('Tidak ada riwayat aktivitas untuk dihapus.');
    }
    _persist();
    notifyListeners();
    return ActionResult.ok(
      category == 'Semua'
          ? 'Seluruh riwayat aktivitas ($removed log) dihapus.'
          : '$removed log kategori $category dihapus.',
    );
  }

  ActionResult deleteSingleActivityLog(ActivityLog log) {
    final removed = _logs.remove(log);
    if (!removed) {
      return const ActionResult.err('Log aktivitas tidak ditemukan.');
    }
    _persist();
    notifyListeners();
    return const ActionResult.ok('1 log aktivitas dihapus.');
  }

  // KF-10: Notifications
  void markNotificationRead(int id) {
    final idx = _notifications.indexWhere((n) => n.id == id);
    if (idx != -1 && !_notifications[idx].read) {
      _notifications[idx] = _notifications[idx].copyWith(read: true);
      _persist();
      notifyListeners();
    }
  }

  void markAllNotificationsRead() {
    _notifications = _notifications.map((n) => n.copyWith(read: true)).toList();
    _persist();
    notifyListeners();
  }

  // KF-12: Profile & Password
  ActionResult updateOwnProfile({
    required String name,
    required String username,
    required String phone,
  }) {
    final user = currentUser;
    if (user == null) return const ActionResult.err('Sesi tidak aktif.');
    final cleanName = name.trim();
    final cleanUser = username.trim();
    final cleanPhone = phone.trim();
    if (cleanName.isEmpty || cleanPhone.isEmpty) {
      return const ActionResult.err('Nama dan nomor telepon tidak boleh kosong.');
    }
    if (!_isValidPhone(cleanPhone)) {
      return const ActionResult.err(
        'Format nomor telepon tidak valid (diawali 08 atau 62, 10–15 digit).',
      );
    }
    if (!RegExp(r'^[a-zA-Z0-9_.-]{3,30}$').hasMatch(cleanUser)) {
      return const ActionResult.err(
        'Username harus 3–30 karakter (huruf, angka, titik, garis bawah, tanda hubung).',
      );
    }
    if (_users.any(
      (u) =>
          u.username.toLowerCase() == cleanUser.toLowerCase() &&
          u.id != user.id,
    )) {
      return const ActionResult.err('Username sudah digunakan.');
    }

    final idx = _users.indexWhere((u) => u.id == user.id);
    final updated = user.copyWith(
      name: cleanName,
      username: cleanUser,
      phone: cleanPhone,
    );
    _users[idx] = updated;
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushUser(updated));
    }
    _record('Profil', 'Memperbarui profil sendiri', '—');
    _persist();
    notifyListeners();
    return const ActionResult.ok('Profil diperbarui');
  }

  ActionResult changeOwnPassword({
    required String currentPassword,
    required String newPassword,
    required String confirmPassword,
  }) {
    final user = currentUser;
    if (user == null) return const ActionResult.err('Sesi tidak aktif.');
    if (currentPassword != user.password) {
      return const ActionResult.err('Password saat ini tidak sesuai.');
    }
    if (newPassword.length < 6) {
      return const ActionResult.err('Password baru minimal 6 karakter.');
    }
    if (newPassword != confirmPassword) {
      return const ActionResult.err('Konfirmasi password baru tidak sama.');
    }
    if (newPassword == currentPassword) {
      return const ActionResult.err(
        'Password baru harus berbeda dari password saat ini.',
      );
    }
    final idx = _users.indexWhere((u) => u.id == user.id);
    final updated = user.copyWith(password: newPassword);
    _users[idx] = updated;
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushUser(updated));
    }
    _record('Profil', 'Mengubah password akun sendiri', '—');
    _persist();
    notifyListeners();
    return const ActionResult.ok('Password berhasil diperbarui');
  }

  // KF-13: User Management (Owner only)
  ActionResult addUser({
    required String name,
    required String username,
    required String phone,
    required UserRole role,
    required bool active,
    required String password,
  }) {
    if (!isOwner) return const ActionResult.err('Fitur ini hanya untuk Owner.');
    final cleanName = name.trim();
    final cleanUser = username.trim();
    final cleanPhone = phone.trim();

    if (cleanName.isEmpty || cleanPhone.isEmpty) {
      return const ActionResult.err('Nama dan nomor telepon tidak boleh kosong.');
    }
    if (!_isValidPhone(cleanPhone)) {
      return const ActionResult.err(
        'Format nomor telepon tidak valid (diawali 08 atau 62, 10–15 digit).',
      );
    }
    if (!RegExp(r'^[a-zA-Z0-9_.-]{3,30}$').hasMatch(cleanUser)) {
      return const ActionResult.err(
        'Username harus 3–30 karakter (huruf, angka, titik, garis bawah, tanda hubung).',
      );
    }
    if (_users.any(
      (u) => u.username.toLowerCase() == cleanUser.toLowerCase(),
    )) {
      return const ActionResult.err(
        'Username sudah digunakan. Pilih username lain.',
      );
    }
    if (password.length < 6) {
      return const ActionResult.err('Password awal minimal 6 karakter.');
    }

    final nextId =
        _users.isEmpty ? 1 : (_users.map((u) => u.id).reduce(math.max) + 1);
    final newUser = AppUser(
      id: nextId,
      name: cleanName,
      username: cleanUser,
      role: role,
      active: active,
      phone: cleanPhone,
      password: password,
    );
    _users.add(newUser);
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushUser(newUser));
    }
    _record('Pengguna', 'Menambahkan akun $cleanName', '—');
    _persist();
    notifyListeners();
    return ActionResult.ok(
      _firebaseEnabled
          ? 'Akun $cleanName disimpan ke Firebase'
          : 'Data pengguna simulasi disimpan',
    );
  }

  ActionResult updateUser({
    required int id,
    required String name,
    required String username,
    required String phone,
    required UserRole role,
    required bool active,
  }) {
    if (!isOwner) return const ActionResult.err('Fitur ini hanya untuk Owner.');
    final idx = _users.indexWhere((u) => u.id == id);
    if (idx == -1) return const ActionResult.err('Pengguna tidak ditemukan.');
    final existing = _users[idx];

    final cleanName = name.trim();
    final cleanUser = username.trim();
    final cleanPhone = phone.trim();

    if (cleanName.isEmpty || cleanPhone.isEmpty) {
      return const ActionResult.err('Nama dan nomor telepon tidak boleh kosong.');
    }
    if (!_isValidPhone(cleanPhone)) {
      return const ActionResult.err(
        'Format nomor telepon tidak valid (diawali 08 atau 62, 10–15 digit).',
      );
    }
    if (!RegExp(r'^[a-zA-Z0-9_.-]{3,30}$').hasMatch(cleanUser)) {
      return const ActionResult.err(
        'Username harus 3–30 karakter (huruf, angka, titik, garis bawah, tanda hubung).',
      );
    }
    if (_users.any(
      (u) => u.username.toLowerCase() == cleanUser.toLowerCase() && u.id != id,
    )) {
      return const ActionResult.err(
        'Username sudah digunakan. Pilih username lain.',
      );
    }
    if (isLastActiveOwner(existing) && (role != UserRole.owner || !active)) {
      return const ActionResult.err(
        'Owner aktif terakhir harus tetap aktif dengan peran Owner.',
      );
    }

    final updatedUser = existing.copyWith(
      name: cleanName,
      username: cleanUser,
      phone: cleanPhone,
      role: role,
      active: active,
    );
    _users[idx] = updatedUser;
    if (_firebaseEnabled) {
      unawaited(_rtdb.pushUser(updatedUser));
    }
    _record('Pengguna', 'Memperbarui akun $cleanName', '—');
    if (_currentUserId == id && !active) {
      _currentUserId = null;
    }
    _persist();
    notifyListeners();
    return ActionResult.ok(
      _firebaseEnabled
          ? 'Data pengguna diperbarui di Firebase'
          : 'Data pengguna simulasi disimpan',
    );
  }

  ActionResult deleteUser(int id) {
    if (!isOwner) return const ActionResult.err('Fitur ini hanya untuk Owner.');
    final idx = _users.indexWhere((u) => u.id == id);
    if (idx == -1) return const ActionResult.err('Pengguna tidak ditemukan.');
    final target = _users[idx];
    if (isLastActiveOwner(target)) {
      return const ActionResult.err('Owner aktif terakhir tidak dapat dihapus.');
    }
    _record('Pengguna', 'Menghapus akun ${target.name}', '—');
    _users.removeAt(idx);
    if (_firebaseEnabled) {
      unawaited(_rtdb.deleteUser(id));
    }
    if (_currentUserId == id) {
      _currentUserId = null;
    }
    _persist();
    notifyListeners();
    return const ActionResult.ok('Pengguna dihapus');
  }

  // Live Telemetry & Autodosing Simulator + Random Dummy Data Button
  ActionResult randomizeDummyData({String? deviceId}) {
    final targetId = deviceId ?? _selectedDeviceId;
    final dev = deviceById(targetId);
    if (dev == null) {
      return const ActionResult.err('Perangkat tidak ditemukan.');
    }

    final now = DateTime.now();
    // Generate realistic random PPM (1550 .. 2350), Temp (23.0 .. 31.8), and discrete Water (Air Penuh vs Air Mau Habis)
    final randomPpm = 1550 + _rng.nextInt(801);
    final randomTemp = double.parse(
      (23.0 + _rng.nextDouble() * 8.8).toStringAsFixed(1),
    );
    // 70% Air Penuh (100), 30% Air Mau Habis (0) — or flip occasionally so user sees both states easily
    final randomWater = _rng.nextInt(10) < 3 ? 0 : 100;

    final nextAct = List<bool>.from(dev.actuators);
    if (dev.online && !dev.maintenance && dev.mode == DeviceMode.auto) {
      if (randomWater < 50) {
        // Air Mau Habis -> Interlock shuts off dosing pumps, opens refill solenoid
        nextAct[0] = false;
        nextAct[1] = false;
        nextAct[2] = true;
        nextAct[3] = false;
      } else {
        nextAct[2] = false;
        if (randomPpm < dev.limits.targetPpm - dev.limits.tolerancePpm) {
          nextAct[0] = true;
          nextAct[1] = true;
        } else {
          nextAct[0] = false;
          nextAct[1] = false;
        }
      }
    }

    final updated = dev.copyWith(
      online: true,
      ppm: randomPpm,
      temp: randomTemp,
      water: randomWater,
      actuators: nextAct,
      lastUpdate: now,
    );
    _replaceDevice(updated);

    _readings.add(
      SensorReading(
        deviceId: updated.id,
        time: now,
        ppm: randomPpm,
        temp: randomTemp,
        water: randomWater,
      ),
    );

    if (updated.isWaterLow) {
      _pushNotification(
        deviceId: updated.id,
        title: 'Peringatan: Air Habis',
        text:
            '${updated.name}: Sensor pelampung mendeteksi Air Habis (nilai 1). Pompa dosing dikunci otomatis.',
        type: NotificationType.sensor,
        severity: NotificationSeverity.critical,
      );
    } else if (updated.isPpmLow) {
      _pushNotification(
        deviceId: updated.id,
        title: 'Nutrisi di bawah batas',
        text:
            '${updated.name}: Pembacaan ${AppFormatters.integer(randomPpm)} ppm di bawah batas ${AppFormatters.integer(updated.limits.minPpm)} ppm.',
        type: NotificationType.sensor,
        severity: NotificationSeverity.warning,
      );
    } else if (updated.isPpmHigh) {
      _pushNotification(
        deviceId: updated.id,
        title: 'Nutrisi melebihi batas atas',
        text:
            '${updated.name}: Pembacaan ${AppFormatters.integer(randomPpm)} ppm melebihi batas ${AppFormatters.integer(updated.limits.maxPpm)} ppm.',
        type: NotificationType.sensor,
        severity: NotificationSeverity.critical,
      );
    } else if (randomTemp < updated.limits.tempMin ||
        randomTemp > updated.limits.tempMax) {
      _pushNotification(
        deviceId: updated.id,
        title: 'Suhu larutan di luar ambang batas',
        text:
            '${updated.name}: Suhu ${AppFormatters.decimal(randomTemp)} °C berada di luar rentang ${AppFormatters.decimal(updated.limits.tempMin)}–${AppFormatters.decimal(updated.limits.tempMax)} °C.',
        type: NotificationType.sensor,
        severity: NotificationSeverity.warning,
      );
    }

    _record(
      'Kontrol',
      'Simulasi data dummy: ${AppFormatters.integer(randomPpm)} ppm, ${AppFormatters.decimal(randomTemp)} °C, ${updated.waterStatusLabel}',
      updated.id,
    );
    if (_firebaseEnabled && isDummyDevice(updated.id)) {
      unawaited(_rtdb.pushTelemetry(updated));
    }
    _persist();
    notifyListeners();
    return ActionResult.ok(
      'Data dummy baru: ${AppFormatters.integer(randomPpm)} ppm · ${AppFormatters.decimal(randomTemp)} °C · ${updated.waterStatusLabel}',
    );
  }

  ActionResult toggleWaterLevelStatus(String deviceId) {
    final dev = deviceById(deviceId);
    if (dev == null) return const ActionResult.err('Perangkat tidak ditemukan.');
    final nextWater = dev.isWaterLow ? 100 : 0;
    final nextAct = List<bool>.from(dev.actuators);
    if (nextWater < 50) {
      // Air Mau Habis -> turn off pumps & distribution solenoid for safety
      nextAct[0] = false;
      nextAct[1] = false;
      nextAct[3] = false;
      if (dev.mode == DeviceMode.auto && dev.online && !dev.maintenance) {
        nextAct[2] = true;
      }
    } else if (dev.mode == DeviceMode.auto) {
      nextAct[2] = false;
    }

    final now = DateTime.now();
    final updated = dev.copyWith(
      water: nextWater,
      actuators: nextAct,
      lastUpdate: now,
    );
    _replaceDevice(updated);
    _readings.add(
      SensorReading(
        deviceId: updated.id,
        time: now,
        ppm: updated.ppm,
        temp: updated.temp,
        water: nextWater,
      ),
    );
    _record(
      'Kontrol',
      'Status level air disimulasikan menjadi ${updated.waterStatusLabel}',
      updated.id,
    );
    if (_firebaseEnabled && isDummyDevice(updated.id)) {
      unawaited(_rtdb.pushTelemetry(updated));
    }
    _persist();
    notifyListeners();
    return ActionResult.ok('Status level air: ${updated.waterStatusLabel}');
  }

  void toggleLiveSimulation() {
    if (_liveSimulationEnabled) {
      stopLiveSimulation();
    } else {
      _liveSimulationEnabled = true;
      _telemetryTimer?.cancel();
      _telemetryTimer = Timer.periodic(
        const Duration(seconds: 4),
        (_) => _tickSimulation(),
      );
      notifyListeners();
    }
  }

  void stopLiveSimulation() {
    _liveSimulationEnabled = false;
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
    notifyListeners();
  }

  void _tickSimulation() {
    final now = DateTime.now();
    bool changed = false;

    for (int i = 0; i < _devices.length; i++) {
      final d = _devices[i];
      if (!d.online || d.maintenance) continue;

      int nextPpm = d.ppm + (_rng.nextInt(45) - 22);
      double nextTemp = double.parse(
        (d.temp + (_rng.nextDouble() * 0.5 - 0.25))
            .clamp(22.0, 33.5)
            .toStringAsFixed(1),
      );
      // Discrete float switch: Air Penuh (100) or Air Mau Habis (0)
      int nextWater = d.isWaterLow
          ? (_rng.nextInt(10) < 6 ? 100 : 0)
          : (_rng.nextInt(10) < 2 ? 0 : 100);
      final nextAct = List<bool>.from(d.actuators);

      if (d.mode == DeviceMode.auto) {
        if (nextWater < 50) {
          nextAct[0] = false;
          nextAct[1] = false;
          nextAct[2] = true; // Auto refill solenoid ON
          nextAct[3] = false;
        } else {
          nextAct[2] = false;
          if (nextPpm < d.limits.targetPpm - d.limits.tolerancePpm) {
            nextAct[0] = true;
            nextAct[1] = true;
            nextPpm += 35;
          } else if (nextPpm >= d.limits.targetPpm) {
            nextAct[0] = false;
            nextAct[1] = false;
          }
        }
      }

      nextPpm = nextPpm.clamp(1200, 2600);
      _devices[i] = d.copyWith(
        ppm: nextPpm,
        temp: nextTemp,
        water: nextWater,
        actuators: nextAct,
        lastUpdate: now,
      );

      _readings.add(
        SensorReading(
          deviceId: d.id,
          time: now,
          ppm: nextPpm,
          temp: nextTemp,
          water: nextWater,
        ),
      );
      changed = true;
    }

    if (changed) {
      notifyListeners();
    }
  }

  // =====================================================
  // FIREBASE REALTIME DATABASE SYNC & WEB OTA LOGGING
  // =====================================================
  Future<ActionResult> configureFirebase({
    required bool enabled,
    required String url,
    required String auth,
  }) async {
    if (isLoggedIn && !isOwner) {
      return const ActionResult.err(
        'Pengaturan integrasi Firebase hanya dapat diubah oleh Owner.',
      );
    }
    final normalizedUrl = FirebaseConfig.normalizeUrl(url);
    final trimmedAuth = auth.trim();

    if (enabled && !FirebaseConfig.isConfiguredUrl(normalizedUrl)) {
      return const ActionResult.err(
        'URL Firebase Realtime Database tidak valid. Pastikan diawali https:// dan bukan URL contoh.',
      );
    }

    _firebaseEnabled = enabled;
    _firebaseUrl = normalizedUrl.isEmpty
        ? FirebaseConfig.defaultDatabaseUrl
        : normalizedUrl;
    _firebaseAuth = trimmedAuth;

    if (!_firebaseEnabled) {
      _stopFirebasePolling();
      if (!disableDiskPersistenceForTests) {
        unawaited(LocalNotificationService.stopBackgroundMonitor());
      }
      _firebaseConnected = false;
      _firebaseStatusMessage = 'Mode simulasi lokal';
      await _persist();
      notifyListeners();
      return const ActionResult.ok(
        'Sinkronisasi Firebase dimatikan. Aplikasi kembali ke mode simulasi lokal.',
      );
    }

    stopLiveSimulation();
    final test = await _rtdb.testConnection();
    if (!test.ok) {
      _firebaseConnected = false;
      _firebaseStatusMessage = test.error;
      _startFirebasePolling();
      await _persist();
      notifyListeners();
      return ActionResult.err(
        'Pengaturan disimpan, tetapi koneksi gagal: ${test.error}',
      );
    }

    _firebaseConnected = true;
    _firebaseStatusMessage = 'Terhubung ke Firebase Realtime Database';
    _lastFirebaseSync = DateTime.now();
    if (test.data is Map<String, dynamic>) {
      _applyFirebaseDevicesSnapshot(test.data as Map<String, dynamic>);
    }
    _startFirebasePolling();
    if (!disableDiskPersistenceForTests) {
      unawaited(
        LocalNotificationService.startBackgroundMonitor(
          firebaseUrl: _firebaseUrl,
          firebaseAuth: _firebaseAuth,
        ),
      );
    }
    _record('Sistem', 'Integrasi Firebase Realtime Database diaktifkan', '—');
    await _persist();
    notifyListeners();
    return const ActionResult.ok(
      'Berhasil terhubung ke Firebase Realtime Database!',
    );
  }

  void _startFirebasePolling() {
    _firebasePollTimer?.cancel();
    _firebasePollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollFirebaseOnce(),
    );
    unawaited(_pollFirebaseOnce());
  }

  void _stopFirebasePolling() {
    _firebasePollTimer?.cancel();
    _firebasePollTimer = null;
  }

  void _startConnectivityMonitor() {
    _connectivityTimer?.cancel();
    _connectivityTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(checkPhoneConnectivity()),
    );
    unawaited(checkPhoneConnectivity());
  }

  /// Mengecek apakah HP/perangkat sedang memiliki akses internet.
  Future<bool> checkPhoneConnectivity() async {
    if (disableDiskPersistenceForTests) return true;
    bool onlineNow = false;
    try {
      final result = await InternetAddress.lookup('dns.google')
          .timeout(const Duration(seconds: 3));
      onlineNow = result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      onlineNow = false;
    }
    final nextOffline = !onlineNow;
    if (_isPhoneOffline != nextOffline) {
      _isPhoneOffline = nextOffline;
      notifyListeners();
    }
    if (onlineNow && _firebaseEnabled) {
      unawaited(_pollFirebaseOnce());
    }
    return onlineNow;
  }

  Future<void> _pollFirebaseOnce() async {
    if (!_firebaseEnabled || _firebasePollingBusy) return;
    _firebasePollingBusy = true;
    try {
      final resp = await _rtdb.fetchDevices();
      if (!resp.ok) {
        _firebaseConnected = false;
        _firebaseStatusMessage = resp.error;
        if (resp.statusCode == 0) {
          // Tidak ada respons HTTP -> cek apakah HP offline
          unawaited(checkPhoneConnectivity());
        }
        notifyListeners();
        return;
      }
      if (_isPhoneOffline) {
        _isPhoneOffline = false;
      }
      _firebaseConnected = true;
      _firebaseStatusMessage = 'Tersinkronisasi dengan ESP32-S3';
      _lastFirebaseSync = DateTime.now();
      if (resp.data is Map<String, dynamic>) {
        _applyFirebaseDevicesSnapshot(resp.data as Map<String, dynamic>);
      } else if (resp.data == null) {
        _devices = [];
        _selectedDeviceId = '';
      }
      await _syncUsersWithFirebase();
      await refreshHistoryDatesFromFirebase();
      unawaited(_persist());
      notifyListeners();
    } catch (e) {
      _firebaseConnected = false;
      _firebaseStatusMessage = 'Gagal membaca data Firebase: $e';
      unawaited(checkPhoneConnectivity());
      notifyListeners();
    } finally {
      _firebasePollingBusy = false;
    }
  }

  bool _usersSeededToFirebase = false;
  final Map<String, int> _lastSeenTelemetryMs = {};
  final Map<String, DateTime> _lastSeenTelemetryLocal = {};
  final Map<String, String> _lastIncidentByDevice = {};
  final Map<String, DateTime> _lastSpikeNotifByDevice = {};
  final Map<String, DateTime> _lastNotifTimeByKey = {};

  Future<void> _syncUsersWithFirebase() async {
    final resp = await _rtdb.fetchUsers();
    if (!resp.ok) return;

    if (resp.data == null) {
      // Auto-seed akun default Owner & Petani ke Firebase jika /users masih kosong
      if (!_usersSeededToFirebase && _users.isNotEmpty) {
        _usersSeededToFirebase = true;
        await _rtdb.pushAllUsers(_users);
      }
      return;
    }

    if (resp.data is Map<String, dynamic>) {
      final rawUsers = resp.data as Map<String, dynamic>;
      final parsed = <AppUser>[];
      for (final entry in rawUsers.entries) {
        final v = entry.value;
        if (v is Map<String, dynamic>) {
          try {
            parsed.add(AppUser.fromJson(v));
          } catch (_) {}
        }
      }
      if (parsed.isNotEmpty) {
        parsed.sort((a, b) => a.id.compareTo(b.id));
        _users = parsed;
        // Jika akun yang sedang login dinonaktifkan atau dihapus oleh Owner, logout otomatis
        if (_currentUserId != null) {
          final activeMe = currentUser;
          if (activeMe == null || !activeMe.active) {
            _currentUserId = null;
            _sessionExpiredBanner =
                'Akun Anda telah dinonaktifkan atau dihapus oleh Owner.';
          }
        }
      }
    }
  }

  void _applyFirebaseDevicesSnapshot(Map<String, dynamic> rawDevices) {
    final now = DateTime.now();
    final remoteIds = <String>{};
    for (final entry in rawDevices.entries) {
      final devId = entry.key;
      if (devId == FirebaseConfig.dummyDeviceId) {
        continue;
      }
      final devMap = entry.value;
      if (devMap is! Map<String, dynamic>) continue;
      remoteIds.add(devId);

      final info = devMap['info'] as Map<String, dynamic>? ?? const {};
      final tele = devMap['telemetry'] as Map<String, dynamic>? ?? const {};
      final cfg = devMap['config'] as Map<String, dynamic>? ?? const {};
      final cmd = devMap['command'] as Map<String, dynamic>? ?? const {};
      final cal = devMap['calibration'] as Map<String, dynamic>? ?? const {};
      final actMap = tele['actuators'] as Map<String, dynamic>? ?? const {};
      final limitsMap = cfg['limits'] as Map<String, dynamic>?;

      final fbSeq = (cmd['seq'] as num?)?.toInt() ?? 0;
      if (fbSeq > _commandSequence) {
        _commandSequence = fbSeq;
      }

      final existing = deviceById(devId);
      final lastUpdateMs = (tele['lastUpdateMs'] as num?)?.toInt() ?? 0;
      final lastUpdate = lastUpdateMs > 1700000000000
          ? DateTime.fromMillisecondsSinceEpoch(lastUpdateMs)
          : (existing?.lastUpdate ?? now);

      // Deteksi online berbasis perubahan heartbeat (kebal perbedaan jam emulator/HP vs NTP ESP32)
      final teleOnline = tele['online'] as bool? ?? false;
      final prevSeenMs = _lastSeenTelemetryMs[devId];
      if (teleOnline && lastUpdateMs > 0) {
        if (prevSeenMs == null || lastUpdateMs != prevSeenMs) {
          _lastSeenTelemetryMs[devId] = lastUpdateMs;
          _lastSeenTelemetryLocal[devId] = now;
        }
      }
      final lastLocalSeen = _lastSeenTelemetryLocal[devId];
      final isFreshByHeartbeat =
          lastLocalSeen != null && now.difference(lastLocalSeen).inSeconds <= 35;
      final isFreshByClock = lastUpdateMs > 1700000000000 &&
          now.difference(lastUpdate).inSeconds.abs() <= 60;
      final isOnline = teleOnline && (isFreshByHeartbeat || isFreshByClock);

      final ppm = (tele['ppm'] as num?)?.toInt() ?? existing?.ppm ?? 0;
      final temp = (tele['temp'] as num?)?.toDouble() ?? existing?.temp ?? 0.0;
      final rawWater = (tele['water'] as num?)?.toInt() ?? existing?.water ?? 100;
      final water = rawWater < 50 ? 0 : 100;

      final holdUntil = _localControlHoldUntil[devId];
      final heldExisting =
          (existing != null && holdUntil != null && now.isBefore(holdUntil))
              ? existing
              : null;

      final actuators = heldExisting != null
          ? List<bool>.from(heldExisting.actuators)
          : <bool>[
              actMap['pumpA'] as bool? ?? existing?.actuators[0] ?? false,
              actMap['pumpB'] as bool? ?? existing?.actuators[1] ?? false,
              actMap['solenoidFill'] as bool? ?? existing?.actuators[2] ?? false,
              actMap['solenoidDist'] as bool? ?? existing?.actuators[3] ?? false,
            ];

      final modeStr =
          (tele['mode'] as String?) ?? (cfg['mode'] as String?) ?? existing?.mode.code;
      final maint = heldExisting != null
          ? heldExisting.maintenance
          : ((tele['maintenance'] as bool?) ??
              (cfg['maintenance'] as bool?) ??
              existing?.maintenance ??
              false);

      final updated = IoTDevice(
        id: devId,
        name: (info['name'] as String?) ?? existing?.name ?? devId,
        location: (info['location'] as String?) ??
            existing?.location ??
            'Kalta Farm',
        online: isOnline,
        ppm: ppm,
        temp: temp,
        water: water,
        firmware: (tele['firmware'] as String?) ??
            (info['firmware'] as String?) ??
            existing?.firmware ??
            'v2.0.0',
        lastUpdate: lastUpdate,
        mode: heldExisting != null
            ? heldExisting.mode
            : DeviceModeExt.fromCode(modeStr),
        actuators: actuators,
        limits: limitsMap != null
            ? SensorLimits.fromJson(limitsMap)
            : (existing?.limits ?? SensorLimits.defaults()),
        maintenance: maint,
        calibration: existing?.calibration ?? const DeviceCalibration(),
        plantType: (info['plantType'] as String?) ??
            existing?.plantType ??
            'Melon',
        tankVolumeLiters: (info['tankVolumeLiters'] as num?)?.toInt() ??
            existing?.tankVolumeLiters ??
            200,
        lastAckText: heldExisting != null
            ? heldExisting.lastAckText
            : ((tele['lastAck'] as String?) ?? existing?.lastAckText),
        ipAddress: (tele['ipAddress'] as String?) ??
            (info['ipAddress'] as String?) ??
            existing?.ipAddress,
        otaUrl: (tele['otaUrl'] as String?) ??
            (info['otaUrl'] as String?) ??
            existing?.otaUrl,
        tdsVoltage: (tele['tdsVoltage'] as num?)?.toDouble() ??
            existing?.tdsVoltage ??
            0.0,
        tdsV25: (tele['tdsV25'] as num?)?.toDouble() ??
            existing?.tdsV25 ??
            0.0,
        calMode: (tele['calMode'] as String?) ??
            existing?.calMode ??
            'rational',
        tdsFactor: (tele['tdsFactor'] as num?)?.toDouble() ??
            existing?.tdsFactor ??
            1.0,
        ratA: (tele['ratA'] as num?)?.toDouble() ??
            existing?.ratA ??
            441.427828,
        ratB: (tele['ratB'] as num?)?.toDouble() ??
            existing?.ratB ??
            -192.336753,
        ratC: (tele['ratC'] as num?)?.toDouble() ??
            existing?.ratC ??
            0.440210045,
        wifiMode: (info['wifiMode'] as String?) ?? existing?.wifiMode,
      );

      if (existing == null) {
        _devices.add(updated);
        if (_selectedDeviceId.isEmpty) _selectedDeviceId = updated.id;
      } else {
        _replaceDevice(updated);
      }

      // Deteksi insiden otomatis (KF-10 & DPPL.KF-10.001) dengan deduplikasi per perangkat
      String incidentCode = 'normal';
      if (!isOnline) {
        incidentCode = 'offline';
        if (existing != null &&
            existing.online &&
            _lastIncidentByDevice[devId] != 'offline') {
          _pushNotification(
            deviceId: devId,
            title: 'Perangkat tidak terhubung',
            text:
                '${updated.name} tidak mengirim data lebih dari 60 detik. Periksa daya dan koneksi WiFi.',
            type: NotificationType.offline,
            severity: NotificationSeverity.critical,
          );
        }
      } else {
        if (existing != null &&
            !existing.online &&
            _lastIncidentByDevice[devId] == 'offline') {
          _pushNotification(
            deviceId: devId,
            title: 'Perangkat kembali terhubung',
            text: '${updated.name} kembali online dan mengirim telemetri.',
            type: NotificationType.offline,
            severity: NotificationSeverity.info,
            showSystemBanner: false,
          );
        }
        final dryProbe = tele['dryProbe'] as bool? ?? false;
        final dosingSafetyLocked = tele['dosingSafetyLocked'] as bool? ?? false;
        final ppmSpike = tele['ppmSpike'] as bool? ?? false;
        final ppmSpikeFrom = (tele['ppmSpikeFrom'] as num?)?.toInt() ?? 0;
        final ppmSpikeTo = (tele['ppmSpikeTo'] as num?)?.toInt() ?? 0;

        // Deteksi lonjakan TDS tidak normal (flag dari ESP32 atau lompatan >= 300 ppm antar polling)
        final prevPpm = existing?.ppm ?? 0;
        final suddenJump =
            prevPpm > 0 && ppm > 0 && (ppm - prevPpm).abs() >= 300;
        final lastSpikeAt = _lastSpikeNotifByDevice[devId];
        final spikeCooldownOk = lastSpikeAt == null ||
            now.difference(lastSpikeAt) >= _notifCooldown;
        if ((ppmSpike || suddenJump) && spikeCooldownOk) {
          final fromVal =
              (ppmSpike && ppmSpikeFrom > 0) ? ppmSpikeFrom : prevPpm;
          final toVal = (ppmSpike && (ppmSpikeTo > 0 || ppmSpikeFrom > 0))
              ? ppmSpikeTo
              : ppm;
          final diffVal = (toVal - fromVal).abs();
          _lastSpikeNotifByDevice[devId] = now;
          _pushNotification(
            deviceId: devId,
            title: 'Lonjakan TDS tidak normal',
            text:
                '${updated.name}: Perubahan mendadak dari ${AppFormatters.integer(fromVal)} ppm ke ${AppFormatters.integer(toVal)} ppm (selisih ${AppFormatters.integer(diffVal)} ppm). Periksa sensor TDS atau kondisi larutan.',
            type: NotificationType.sensor,
            severity: NotificationSeverity.critical,
          );
        }

        if (updated.isWaterLow) {
          incidentCode = 'water_low';
          if (_lastIncidentByDevice[devId] != incidentCode) {
            _pushNotification(
              deviceId: devId,
              title: 'Level air tandon RENDAH',
              text:
                  '${updated.name}: Sensor pelampung mendeteksi Air Habis. Pompa autodosing dikunci.',
              type: NotificationType.sensor,
              severity: NotificationSeverity.critical,
            );
          }
        } else if (dryProbe) {
          incidentCode = 'dry_probe';
          if (_lastIncidentByDevice[devId] != incidentCode) {
            _pushNotification(
              deviceId: devId,
              title: 'Probe TDS terangkat / kering',
              text:
                  '${updated.name}: Pembacaan TDS di bawah 20 ppm. Periksa apakah probe terendam di larutan; dosing dijeda.',
              type: NotificationType.sensor,
              severity: NotificationSeverity.critical,
            );
          }
        } else if (dosingSafetyLocked) {
          incidentCode = 'dosing_locked';
          if (_lastIncidentByDevice[devId] != incidentCode) {
            _pushNotification(
              deviceId: devId,
              title: 'Dosing dikunci — cek jerigen A/B',
              text:
                  '${updated.name}: PPM tidak kunjung naik setelah 10 siklus dosing. Periksa stok nutrisi A/B atau pompa peristaltik.',
              type: NotificationType.sensor,
              severity: NotificationSeverity.critical,
            );
          }
        } else if (updated.isPpmHigh) {
          incidentCode = 'ppm_high';
          if (_lastIncidentByDevice[devId] != incidentCode) {
            _pushNotification(
              deviceId: devId,
              title: 'Nutrisi melebihi batas atas',
              text:
                  '${updated.name}: Pembacaan ${AppFormatters.integer(ppm)} ppm melampaui batas ${AppFormatters.integer(updated.limits.maxPpm)} ppm.',
              type: NotificationType.sensor,
              severity: NotificationSeverity.critical,
            );
          }
        } else if (updated.isPpmLow) {
          incidentCode = 'ppm_low';
          if (_lastIncidentByDevice[devId] != incidentCode) {
            _pushNotification(
              deviceId: devId,
              title: 'Nutrisi di bawah batas bawah',
              text:
                  '${updated.name}: Pembacaan ${AppFormatters.integer(ppm)} ppm di bawah batas ${AppFormatters.integer(updated.limits.minPpm)} ppm.',
              type: NotificationType.sensor,
              severity: NotificationSeverity.warning,
            );
          }
        } else if (temp > 0 &&
            (temp < updated.limits.tempMin || temp > updated.limits.tempMax)) {
          incidentCode = 'temp_out';
          if (_lastIncidentByDevice[devId] != incidentCode) {
            _pushNotification(
              deviceId: devId,
              title: 'Suhu larutan di luar ambang batas',
              text:
                  '${updated.name}: Suhu ${AppFormatters.decimal(temp)} °C di luar rentang ${AppFormatters.decimal(updated.limits.tempMin)}–${AppFormatters.decimal(updated.limits.tempMax)} °C.',
              type: NotificationType.sensor,
              severity: NotificationSeverity.warning,
            );
          }
        }
      }
      _lastIncidentByDevice[devId] = incidentCode;
      if (!disableDiskPersistenceForTests) {
        unawaited(
          LocalNotificationService.syncIncidentState(devId, incidentCode),
        );
      }

      // Tambahkan pembacaan baru ke grafik jika ada perubahan waktu/nilai
      if (isOnline && ppm > 0) {
        final devReadings = _readings.where((r) => r.deviceId == devId);
        final lastReading = devReadings.isNotEmpty ? devReadings.last : null;
        if (lastReading == null ||
            now.difference(lastReading.time).inSeconds >= 10) {
          _readings.add(
            SensorReading(
              deviceId: devId,
              time: now,
              ppm: ppm,
              temp: temp,
              water: water,
            ),
          );
          if (_readings.length > _maxInMemoryReadings) {
            _readings.removeRange(0, _readings.length - _maxInMemoryReadings);
          }
        }
      }

      // Auto-settle kalibrasi TDS jika ESP32-S3 mengirim ACK via Firebase
      final pending = updated.calibration.pending;
      final ackReqId = cal['ackRequestId'] as String? ?? '';
      final ackStatus = cal['ackStatus'] as String? ?? '';
      if (pending != null &&
          ackReqId == pending.requestId &&
          (ackStatus == 'ack' || ackStatus == 'reject')) {
        settleCalibration(devId, ackStatus);
      }
    }

    // Hapus perangkat lokal/dummy yang tidak ada di Firebase
    _devices.removeWhere((d) => !remoteIds.contains(d.id));
    if (_devices.isEmpty) {
      _selectedDeviceId = '';
    } else if (!_devices.any((d) => d.id == _selectedDeviceId)) {
      _selectedDeviceId = _devices.first.id;
    }
  }

  void setMlServerUrl(String url) {
    final cleaned = url.trim();
    if (cleaned.isEmpty) return;
    _mlServerUrl = cleaned;
    _persist();
    notifyListeners();
  }

  ActionResult applyPhasePpmToDevice({
    required String deviceId,
    required String phaseName,
    required int minPpm,
    required int maxPpm,
    required int targetPpm,
  }) {
    final dev = deviceById(deviceId);
    if (dev == null) {
      return const ActionResult.err('Perangkat tidak ditemukan.');
    }
    final nextLimits = dev.limits.copyWith(
      minPpm: minPpm,
      maxPpm: maxPpm,
      targetPpm: targetPpm,
    );
    final res = saveThresholds(deviceId, nextLimits);
    if (res.ok) {
      _record(
        'AI Melon',
        'Menerapkan rekomendasi $phaseName (${AppFormatters.integer(targetPpm)} ppm) ke ${dev.name}',
        deviceId,
      );
      _persist();
      notifyListeners();
      return ActionResult.ok(
        'Target ${AppFormatters.integer(targetPpm)} ppm ($phaseName) berhasil diterapkan ke ${dev.name}.',
      );
    }
    return res;
  }

  void recordMelonAiActivity(String detail, [String? deviceId]) {
    _record('AI Melon', detail, deviceId);
    _persist();
    notifyListeners();
  }

  Future<ActionResult> updateDeviceWifiViaFirebase({
    required String deviceId,
    required String ssid,
    required String pass,
    String backupSsid = '',
    String backupPass = '',
  }) async {
    final trimmedSsid = ssid.trim();
    if (trimmedSsid.isEmpty) {
      return const ActionResult.err('SSID WiFi utama wajib diisi.');
    }
    if (!_firebaseEnabled) {
      return const ActionResult.err(
        'Firebase belum diaktifkan. Aktifkan Firebase terlebih dahulu di menu Firebase.',
      );
    }

    final seq = ++_commandSequence;
    final resp = await _rtdb.pushWifiCommand(
      deviceId: deviceId,
      seq: seq,
      ssid: trimmedSsid,
      pass: pass,
      backupSsid: backupSsid.trim(),
      backupPass: backupPass,
    );
    if (!resp.ok) {
      return ActionResult.err(
        resp.error ?? 'Gagal mengirim pengaturan WiFi ke Firebase.',
      );
    }

    _record(
      'WiFi',
      'Kirim pengaturan WiFi baru ($trimmedSsid) ke $deviceId via Firebase',
      deviceId,
    );
    _persist();
    notifyListeners();
    return ActionResult.ok(
      'Pengaturan WiFi ($trimmedSsid) dikirim via Firebase! ESP32-S3 akan otomatis menyimpan dan restart dalam beberapa detik.',
    );
  }

  void recordWebOtaActivity({
    required String deviceId,
    required String fileName,
    required String targetUrl,
    required bool success,
  }) {
    _record(
      'Web OTA',
      success
          ? 'Upload firmware $fileName ke $targetUrl berhasil'
          : 'Upload firmware $fileName ke $targetUrl gagal',
      deviceId,
    );
    _persist();
    notifyListeners();
  }

  @override
  void dispose() {
    _telemetryTimer?.cancel();
    _inactivityTimer?.cancel();
    _firebasePollTimer?.cancel();
    _connectivityTimer?.cancel();
    super.dispose();
  }
}
