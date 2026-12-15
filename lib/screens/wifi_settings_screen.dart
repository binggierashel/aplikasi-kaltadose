import 'package:material_ui/material_ui.dart';

import '../core/widgets/confirm_dialog.dart';
import '../core/widgets/device_selector.dart';
import '../core/widgets/kalta_card.dart';
import '../core/widgets/notice_banner.dart';
import '../core/widgets/status_badge.dart';
import '../state/app_state_scope.dart';

class WifiSettingsScreen extends StatefulWidget {
  const WifiSettingsScreen({
    super.key,
    required this.onBack,
  });

  final VoidCallback onBack;

  @override
  State<WifiSettingsScreen> createState() => _WifiSettingsScreenState();
}

class _WifiSettingsScreenState extends State<WifiSettingsScreen> {
  final _ssidCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _backupSsidCtrl = TextEditingController();
  final _backupPassCtrl = TextEditingController();

  bool _saving = false;
  bool _obscurePass = true;
  bool _obscureBackupPass = true;
  String? _statusMsg;
  bool _statusOk = false;

  @override
  void dispose() {
    _ssidCtrl.dispose();
    _passCtrl.dispose();
    _backupSsidCtrl.dispose();
    _backupPassCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final state = AppStateScope.read(context);
    final device = state.selectedDevice;
    if (device == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih perangkat terlebih dahulu.')),
      );
      return;
    }

    final ssid = _ssidCtrl.text.trim();
    if (ssid.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Isi SSID WiFi utama terlebih dahulu.')),
      );
      return;
    }

    final confirmed = await showKaltaConfirmDialog(
      context: context,
      title: 'Ganti WiFi Perangkat?',
      message:
          'ESP32-S3 (${device.id}) akan menyimpan WiFi "$ssid" ke memori dan langsung restart untuk menyambung ke jaringan baru. Pastikan nama & password sudah benar (2.4 GHz).',
      confirmLabel: 'Kirim & Restart ESP32',
      isDanger: false,
    );
    if (!confirmed || !mounted) return;

    setState(() {
      _saving = true;
      _statusMsg = null;
    });

    final res = await state.updateDeviceWifiViaFirebase(
      deviceId: device.id,
      ssid: ssid,
      pass: _passCtrl.text,
      backupSsid: _backupSsidCtrl.text.trim(),
      backupPass: _backupPassCtrl.text,
    );

    if (!mounted) return;
    setState(() {
      _saving = false;
      _statusOk = res.ok;
      _statusMsg = res.message;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateScope.of(context);
    final device = state.selectedDevice;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KaltaBackLink(label: 'Kembali', onTap: widget.onBack),
        const SizedBox(height: 10),
        KaltaPageHeader(
          title: 'Pengaturan WiFi Alat',
          subtitle: 'Ganti SSID & password ESP32-S3 langsung dari aplikasi via Firebase (tanpa Web OTA).',
          action: device != null
              ? DeviceSelectorRow(
                  devices: state.devices,
                  selectedId: device.id,
                  onChanged: state.selectDevice,
                )
              : null,
        ),
        const SizedBox(height: 14),

        const NoticeBanner(
          tone: NoticeTone.info,
          text:
              'Pengaturan dikirim langsung lewat Firebase tanpa perlu Web OTA atau satu jaringan WiFi dengan alat. Cukup pastikan ESP32-S3 sedang online. Setelah disimpan ke memori alat, password otomatis dihapus dari Firebase dan ESP32 langsung restart ke WiFi baru.',
        ),
        const SizedBox(height: 14),

        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Konfigurasi WiFi Baru',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (device != null)
                    StatusBadge(
                      label: device.online ? 'Online' : 'Offline',
                      tone: device.online ? BadgeTone.mint : BadgeTone.offline,
                      showDot: true,
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'ESP32-S3 hanya mendukung WiFi 2.4 GHz (WPA2-Personal). Penulisan SSID & password sensitif huruf besar-kecil.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _ssidCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'SSID WiFi Utama (2.4 GHz)',
                  hintText: 'Contoh: NamaWiFiKebun',
                  prefixIcon: Icon(Icons.wifi_rounded, size: 19),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passCtrl,
                enabled: !_saving,
                obscureText: _obscurePass,
                decoration: InputDecoration(
                  labelText: 'Password WiFi Utama',
                  hintText: 'Kosongkan jika WiFi tanpa password',
                  prefixIcon: const Icon(Icons.key_rounded, size: 19),
                  suffixIcon: IconButton(
                    tooltip: _obscurePass ? 'Tampilkan' : 'Sembunyikan',
                    icon: Icon(
                      _obscurePass
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                    ),
                    onPressed: () {
                      setState(() => _obscurePass = !_obscurePass);
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _backupSsidCtrl,
                enabled: !_saving,
                decoration: const InputDecoration(
                  labelText: 'SSID WiFi Cadangan (Opsional)',
                  hintText: 'Contoh: HotspotHP (kosongkan jika tidak dipakai)',
                  prefixIcon: Icon(Icons.wifi_find_rounded, size: 19),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _backupPassCtrl,
                enabled: !_saving,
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
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _saving ? null : _submit,
                icon: _saving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.cloud_upload_rounded, size: 18),
                label: Text(
                  _saving
                      ? 'Mengirim ke ESP32-S3...'
                      : 'Simpan WiFi & Restart ESP32',
                ),
              ),
            ],
          ),
        ),

        if (_statusMsg != null) ...[
          const SizedBox(height: 14),
          NoticeBanner(
            tone: _statusOk ? NoticeTone.success : NoticeTone.error,
            text: _statusMsg!,
          ),
        ],
      ],
    );
  }
}
