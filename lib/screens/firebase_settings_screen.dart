import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/widgets/kalta_card.dart';
import '../core/widgets/notice_banner.dart';
import '../core/widgets/status_badge.dart';
import '../state/app_state_scope.dart';

class FirebaseSettingsScreen extends StatefulWidget {
  const FirebaseSettingsScreen({
    super.key,
    required this.onBack,
  });

  final VoidCallback onBack;

  @override
  State<FirebaseSettingsScreen> createState() => _FirebaseSettingsScreenState();
}

class _FirebaseSettingsScreenState extends State<FirebaseSettingsScreen> {
  final _urlCtrl = TextEditingController();
  final _authCtrl = TextEditingController();
  bool _enabled = false;
  bool _initializedFields = false;
  bool _testing = false;
  String? _feedback;
  bool _feedbackOk = false;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _authCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateScope.of(context);
    if (!_initializedFields) {
      _urlCtrl.text = state.firebaseUrl;
      _authCtrl.text = state.firebaseAuth;
      _enabled = state.firebaseEnabled;
      _initializedFields = true;
    }

    Future<void> saveAndTest() async {
      setState(() {
        _testing = true;
        _feedback = null;
      });

      final res = await state.configureFirebase(
        enabled: _enabled,
        url: _urlCtrl.text,
        auth: _authCtrl.text,
      );

      if (!context.mounted) return;
      setState(() {
        _testing = false;
        _feedbackOk = res.ok;
        _feedback = res.message;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message)),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KaltaBackLink(label: 'Kembali ke Menu', onTap: widget.onBack),
        const SizedBox(height: 10),
        const KaltaPageHeader(
          title: 'Integrasi Firebase',
          subtitle:
              'Hubungkan aplikasi dengan Firebase Realtime Database agar tersinkronisasi real-time dengan ESP32-S3.',
        ),
        const SizedBox(height: 14),

        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Status Sinkronisasi',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  StatusBadge(
                    label: state.firebaseEnabled
                        ? (state.firebaseConnected ? 'Terhubung' : 'Menghubungkan')
                        : 'Mode Simulasi',
                    tone: state.firebaseEnabled
                        ? (state.firebaseConnected
                            ? BadgeTone.mint
                            : BadgeTone.warning)
                        : BadgeTone.offline,
                    showDot: true,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              KaltaDetailRow(
                label: 'Mode Aktif',
                value: state.firebaseEnabled
                    ? 'Firebase Realtime Database'
                    : 'Simulasi Lokal',
              ),
              KaltaDetailRow(
                label: 'Sinkronisasi Terakhir',
                value: state.lastFirebaseSync != null
                    ? AppFormatters.dateTimeShort(state.lastFirebaseSync!)
                    : 'Belum pernah',
              ),
              KaltaDetailRow(
                label: 'Status',
                value: state.firebaseStatusMessage,
                showDivider: false,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Aktifkan Sinkronisasi Firebase',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Matikan jika hanya ingin mencoba mode simulasi lokal tanpa perangkat.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _enabled,
                    activeTrackColor: AppColors.green,
                    onChanged: (v) => setState(() => _enabled = v),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _urlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Firebase Realtime Database URL',
                  hintText:
                      'https://kalta-farm-iot-default-rtdb.asia-southeast1.firebasedatabase.app',
                  prefixIcon: Icon(Icons.cloud_outlined, size: 19),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _authCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Auth Token / Database Secret (Opsional)',
                  hintText: 'Kosongkan jika Security Rules mode dev',
                  prefixIcon: Icon(Icons.vpn_key_outlined, size: 19),
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _testing ? null : saveAndTest,
                icon: _testing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.sync_rounded, size: 18),
                label: Text(
                  _testing
                      ? 'Menguji Koneksi...'
                      : 'Simpan & Tes Koneksi Firebase',
                ),
              ),
            ],
          ),
        ),

        if (_feedback != null) ...[
          const SizedBox(height: 14),
          NoticeBanner(
            tone: _feedbackOk ? NoticeTone.success : NoticeTone.error,
            text: _feedback!,
          ),
        ],
      ],
    );
  }
}
