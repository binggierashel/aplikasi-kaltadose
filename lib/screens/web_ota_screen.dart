import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/widgets/confirm_dialog.dart';
import '../core/widgets/device_selector.dart';
import '../core/widgets/kalta_card.dart';
import '../core/widgets/notice_banner.dart';
import '../core/widgets/status_badge.dart';
import '../services/web_ota_service.dart';
import '../state/app_state_scope.dart';

class WebOtaScreen extends StatefulWidget {
  const WebOtaScreen({
    super.key,
    required this.onBack,
  });

  final VoidCallback onBack;

  @override
  State<WebOtaScreen> createState() => _WebOtaScreenState();
}

class _WebOtaScreenState extends State<WebOtaScreen> {
  final _urlCtrl = TextEditingController();
  final _otaUserCtrl = TextEditingController(text: 'admin');
  final _otaPassCtrl = TextEditingController();
  final _manualPathCtrl = TextEditingController();
  final _wifiSsidCtrl = TextEditingController();
  final _wifiPassCtrl = TextEditingController();
  final _wifiBackupSsidCtrl = TextEditingController();
  final _wifiBackupPassCtrl = TextEditingController();

  String? _lastDeviceId;
  bool _checking = false;
  bool _uploading = false;
  bool _savingWifi = false;
  bool _obscureOtaPass = true;
  bool _obscureWifiPass = true;
  bool _obscureBackupPass = true;
  double _uploadProgress = 0.0;
  OtaDeviceStatus? _deviceStatus;
  String? _statusNote;
  bool _statusOk = false;

  PickedFirmwareFile? _selectedFile;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _otaUserCtrl.dispose();
    _otaPassCtrl.dispose();
    _manualPathCtrl.dispose();
    _wifiSsidCtrl.dispose();
    _wifiPassCtrl.dispose();
    _wifiBackupSsidCtrl.dispose();
    _wifiBackupPassCtrl.dispose();
    super.dispose();
  }

  void _syncUrlFromDevice(String? deviceId, String? ip, String? otaUrl) {
    if (deviceId == _lastDeviceId) return;
    _lastDeviceId = deviceId;
    final candidate = (otaUrl != null && otaUrl.trim().isNotEmpty)
        ? otaUrl.trim()
        : (ip != null && ip.trim().isNotEmpty && ip != '0.0.0.0'
            ? 'http://${ip.trim()}'
            : '');
    if (candidate.isNotEmpty) {
      _urlCtrl.text = candidate;
    } else if (_urlCtrl.text.isEmpty) {
      _urlCtrl.text = 'http://192.168.4.1';
    }
    _deviceStatus = null;
    _statusNote = null;
  }

  Future<void> _checkDevice() async {
    final user = _otaUserCtrl.text.trim();
    final pass = _otaPassCtrl.text;
    if (user.isEmpty || pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Isi username dan password Web OTA terlebih dahulu.'),
        ),
      );
      return;
    }

    setState(() {
      _checking = true;
      _statusNote = null;
    });
    final (status, msg) = await WebOtaService.checkStatus(
      _urlCtrl.text,
      username: user,
      password: pass,
    );
    if (!mounted) return;
    setState(() {
      _checking = false;
      _deviceStatus = status;
      _statusOk = status != null;
      _statusNote = msg;
      if (status != null) {
        if (_wifiSsidCtrl.text.trim().isEmpty && status.wifiSsid.isNotEmpty) {
          _wifiSsidCtrl.text = status.wifiSsid;
        }
        if (_wifiBackupSsidCtrl.text.trim().isEmpty &&
            status.wifiBackupSsid.isNotEmpty) {
          _wifiBackupSsidCtrl.text = status.wifiBackupSsid;
        }
      }
    });
  }

  Future<void> _saveWifiConfig() async {
    final user = _otaUserCtrl.text.trim();
    final pass = _otaPassCtrl.text;
    if (user.isEmpty || pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Isi username dan password Web OTA terlebih dahulu.'),
        ),
      );
      return;
    }

    final ssid = _wifiSsidCtrl.text.trim();
    if (ssid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Masukkan SSID WiFi utama terlebih dahulu.')),
      );
      return;
    }

    final confirmed = await showKaltaConfirmDialog(
      context: context,
      title: 'Simpan WiFi ke ESP32-S3?',
      message:
          'ESP32-S3 akan menyimpan WiFi "$ssid" ke memori dan langsung restart untuk menyambung ke WiFi tersebut.',
      confirmLabel: 'Simpan & Restart',
      isDanger: false,
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _savingWifi = true;
      _statusNote = null;
    });

    final result = await WebOtaService.saveWifiConfig(
      rawBaseUrl: _urlCtrl.text,
      ssid: ssid,
      pass: _wifiPassCtrl.text,
      backupSsid: _wifiBackupSsidCtrl.text.trim(),
      backupPass: _wifiBackupPassCtrl.text,
      username: user,
      password: pass,
    );

    if (!mounted) return;
    setState(() {
      _savingWifi = false;
      _statusOk = result.ok;
      _statusNote = result.message;
    });
  }

  Future<void> _pickFile() async {
    try {
      final picked = await WebOtaService.pickBinFile();
      if (!mounted) return;
      if (picked != null) {
        if (!picked.name.toLowerCase().endsWith('.bin')) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Pilih file firmware berekstensi .bin dari Arduino IDE.'),
            ),
          );
          return;
        }
        setState(() {
          _selectedFile = picked;
          _manualPathCtrl.text = picked.path;
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membuka pemilih file: $e')),
      );
    }
  }

  Future<void> _startUpload() async {
    final state = AppStateScope.read(context);
    final device = state.selectedDevice;

    String filePath = _selectedFile?.path ?? _manualPathCtrl.text.trim();
    String fileName = _selectedFile?.name ??
        (filePath.isNotEmpty
            ? filePath.split(Platform.pathSeparator).last
            : 'firmware.bin');

    final user = _otaUserCtrl.text.trim();
    final pass = _otaPassCtrl.text;
    if (user.isEmpty || pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Isi username dan password Web OTA terlebih dahulu.'),
        ),
      );
      return;
    }

    if (filePath.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih file firmware .bin terlebih dahulu.')),
      );
      return;
    }

    final targetUrl = WebOtaService.normalizeBaseUrl(_urlCtrl.text);
    final confirmed = await showKaltaConfirmDialog(
      context: context,
      title: 'Mulai Web OTA Update?',
      message:
          'File "$fileName" akan diunggah ke $targetUrl. Seluruh pompa dan solenoid pada ESP32-S3 akan dimatikan otomatis selama proses pembaruan.',
      confirmLabel: 'Upload & Update',
      isDanger: false,
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _uploading = true;
      _uploadProgress = 0.0;
      _statusNote = 'Mengunggah firmware ke ESP32-S3...';
      _statusOk = true;
    });

    final result = await WebOtaService.uploadFirmware(
      rawBaseUrl: targetUrl,
      filePath: filePath,
      fileName: fileName,
      username: user,
      password: pass,
      onProgress: (p) {
        if (mounted) {
          setState(() => _uploadProgress = p);
        }
      },
    );

    if (!mounted) return;
    setState(() {
      _uploading = false;
      _statusOk = result.ok;
      _statusNote = result.message;
    });

    if (device != null) {
      state.recordWebOtaActivity(
        deviceId: device.id,
        fileName: fileName,
        targetUrl: targetUrl,
        success: result.ok,
      );
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(result.message)),
    );
  }

  Future<void> _openBrowser() async {
    final url = WebOtaService.normalizeBaseUrl(_urlCtrl.text);
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Masukkan IP Address ESP32-S3 terlebih dahulu.')),
      );
      return;
    }
    try {
      final ok = await WebOtaService.openInBrowser(url);
      if (!mounted) return;
      if (!ok) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Salin URL ini ke browser Anda: $url')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Gagal membuka browser: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateScope.of(context);
    final device = state.selectedDevice;
    _syncUrlFromDevice(device?.id, device?.ipAddress, device?.otaUrl);

    final sizeKb = _selectedFile != null
        ? (_selectedFile!.size / 1024).toStringAsFixed(1)
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KaltaBackLink(label: 'Kembali', onTap: widget.onBack),
        const SizedBox(height: 10),
        KaltaPageHeader(
          title: 'Web OTA Firmware',
          subtitle:
              'Perbarui firmware ESP32-S3 secara nirkabel melalui WiFi lokal.',
          action: device != null
              ? DeviceSelectorRow(
                  devices: state.devices,
                  selectedId: device.id,
                  onChanged: (id) {
                    state.selectDevice(id);
                    _lastDeviceId = null;
                  },
                )
              : null,
        ),
        const SizedBox(height: 14),

        const NoticeBanner(
          tone: NoticeTone.info,
          text:
              'Pastikan HP dan ESP32-S3 terhubung ke jaringan WiFi yang sama (atau sambungkan HP ke AP "KaltaFarm-OTA" jika mode AP aktif). Akses Web OTA dilindungi username & password sesuai config.h (baik dari aplikasi maupun browser). Semua pompa otomatis dimatikan saat update berlangsung.',
        ),
        const SizedBox(height: 14),

        // Koneksi ESP32-S3
        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Alamat Web OTA ESP32-S3',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (_deviceStatus != null)
                    const StatusBadge(
                      label: 'Terjangkau',
                      tone: BadgeTone.mint,
                      showDot: true,
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'IP Address otomatis terisi dari Firebase jika perangkat sudah online, atau lihat pojok kiri atas layar TFT ESP32-S3.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _urlCtrl,
                enabled: !_uploading,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: 'URL / IP Address ESP32-S3',
                  hintText: 'http://192.168.1.100',
                  prefixIcon: const Icon(Icons.wifi_tethering_rounded, size: 19),
                  suffixIcon: IconButton(
                    tooltip: 'Salin URL',
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    onPressed: () {
                      final url = WebOtaService.normalizeBaseUrl(_urlCtrl.text);
                      Clipboard.setData(ClipboardData(text: url));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('URL disalin: $url')),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _otaUserCtrl,
                enabled: !_uploading,
                decoration: const InputDecoration(
                  labelText: 'Username Web OTA',
                  hintText: 'admin',
                  prefixIcon: Icon(Icons.person_outline_rounded, size: 19),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _otaPassCtrl,
                enabled: !_uploading,
                obscureText: _obscureOtaPass,
                decoration: InputDecoration(
                  labelText: 'Password Web OTA',
                  hintText: 'Masukkan password OTA (config.h)',
                  prefixIcon: const Icon(Icons.lock_outline_rounded, size: 19),
                  suffixIcon: IconButton(
                    tooltip: _obscureOtaPass ? 'Tampilkan' : 'Sembunyikan',
                    icon: Icon(
                      _obscureOtaPass
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                    ),
                    onPressed: () {
                      setState(() => _obscureOtaPass = !_obscureOtaPass);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _checking || _uploading ? null : _checkDevice,
                      icon: _checking
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.network_check_rounded, size: 18),
                      label: Text(_checking ? 'Mengecek...' : 'Cek Koneksi'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _uploading ? null : _openBrowser,
                      icon: const Icon(Icons.open_in_browser_rounded, size: 18),
                      label: const Text('Buka Browser'),
                    ),
                  ),
                ],
              ),
              if (_deviceStatus != null) ...[
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 6),
                KaltaDetailRow(
                  label: 'Device ID',
                  value: _deviceStatus!.deviceId,
                ),
                KaltaDetailRow(
                  label: 'Versi Firmware Aktif',
                  value: _deviceStatus!.firmware,
                ),
                KaltaDetailRow(
                  label: 'Mode WiFi',
                  value: _deviceStatus!.wifiMode,
                ),
                KaltaDetailRow(
                  label: 'Status Firebase ESP32',
                  value: _deviceStatus!.firebaseConnected
                      ? 'Terhubung'
                      : 'Tidak terhubung',
                ),
                KaltaDetailRow(
                  label: 'Free Heap',
                  value: '${(_deviceStatus!.freeHeap / 1024).toStringAsFixed(0)} KB',
                  showDivider: false,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Pengaturan WiFi ESP32-S3 (disimpan ke NVS tanpa edit kode)
        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Pengaturan WiFi ESP32-S3',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Ubah SSID & password WiFi utama maupun cadangan langsung ke memori ESP32-S3 (tanpa edit kode). Sambungkan HP ke AP "KaltaFarm-OTA" (http://192.168.4.1) atau WiFi yang sama.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _wifiSsidCtrl,
                enabled: !_uploading && !_savingWifi,
                decoration: const InputDecoration(
                  labelText: 'SSID WiFi Utama (2.4 GHz)',
                  hintText: 'Contoh: NamaWiFiKebun',
                  prefixIcon: Icon(Icons.wifi_rounded, size: 19),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _wifiPassCtrl,
                enabled: !_uploading && !_savingWifi,
                obscureText: _obscureWifiPass,
                decoration: InputDecoration(
                  labelText: 'Password WiFi Utama',
                  hintText: 'Kosongkan jika WiFi tanpa password',
                  prefixIcon: const Icon(Icons.key_rounded, size: 19),
                  suffixIcon: IconButton(
                    tooltip: _obscureWifiPass ? 'Tampilkan' : 'Sembunyikan',
                    icon: Icon(
                      _obscureWifiPass
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                    ),
                    onPressed: () {
                      setState(() => _obscureWifiPass = !_obscureWifiPass);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _wifiBackupSsidCtrl,
                enabled: !_uploading && !_savingWifi,
                decoration: const InputDecoration(
                  labelText: 'SSID WiFi Cadangan (Opsional)',
                  hintText: 'Contoh: HotspotHP (kosongkan jika tidak dipakai)',
                  prefixIcon: Icon(Icons.wifi_find_rounded, size: 19),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _wifiBackupPassCtrl,
                enabled: !_uploading && !_savingWifi,
                obscureText: _obscureBackupPass,
                decoration: InputDecoration(
                  labelText: 'Password WiFi Cadangan',
                  hintText: 'Password hotspot / router cadangan',
                  prefixIcon: const Icon(Icons.key_outlined, size: 19),
                  suffixIcon: IconButton(
                    tooltip: _obscureBackupPass ? 'Tampilkan' : 'Sembunyikan',
                    icon: Icon(
                      _obscureBackupPass
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                    ),
                    onPressed: () {
                      setState(() => _obscureBackupPass = !_obscureBackupPass);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _uploading || _savingWifi ? null : _saveWifiConfig,
                icon: _savingWifi
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.save_rounded, size: 18),
                label: Text(
                  _savingWifi
                      ? 'Menyimpan WiFi...'
                      : 'Simpan WiFi & Restart ESP32',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Upload Firmware .bin Langsung
        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Upload Firmware (.bin)',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 6),
              Text(
                'Pilih file hasil Arduino IDE (Sketch → Export Compiled Binary → file .ino.bin).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),

              if (Platform.isAndroid) ...[
                OutlinedButton.icon(
                  onPressed: _uploading ? null : _pickFile,
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: Text(
                    _selectedFile != null
                        ? 'Ganti File (${_selectedFile!.name})'
                        : 'Pilih File Firmware (.bin)',
                  ),
                ),
                if (_selectedFile != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.softSurface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.memory_rounded,
                          size: 20,
                          color: AppColors.forest,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _selectedFile!.name,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                ),
                              ),
                              Text(
                                'Ukuran: $sizeKb KB',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ] else ...[
                TextField(
                  controller: _manualPathCtrl,
                  enabled: !_uploading,
                  decoration: const InputDecoration(
                    labelText: 'Path File Firmware (.bin)',
                    hintText: r'D:\...\kalta_farm_iot.ino.bin',
                    prefixIcon: Icon(Icons.folder_open_rounded, size: 19),
                  ),
                ),
              ],

              const SizedBox(height: 16),

              if (_uploading) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: _uploadProgress,
                    minHeight: 10,
                    backgroundColor: AppColors.barTrack,
                    valueColor:
                        const AlwaysStoppedAnimation<Color>(AppColors.green),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Mengunggah firmware: ${(_uploadProgress * 100).round()}%',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.forest,
                  ),
                ),
                const SizedBox(height: 12),
              ],

              ElevatedButton.icon(
                onPressed: _uploading ? null : _startUpload,
                icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                label: Text(
                  _uploading
                      ? 'Sedang Mengunggah...'
                      : 'Upload & Update Firmware',
                ),
              ),
            ],
          ),
        ),

        if (_statusNote != null) ...[
          const SizedBox(height: 14),
          NoticeBanner(
            tone: _statusOk ? NoticeTone.success : NoticeTone.error,
            text: _statusNote!,
          ),
        ],
      ],
    );
  }
}
