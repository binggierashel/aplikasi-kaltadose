import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/utils/rational_calibration.dart';
import '../core/widgets/device_selector.dart';
import '../core/widgets/kalta_card.dart';
import '../core/widgets/notice_banner.dart';
import '../core/widgets/status_badge.dart';
import '../models/calibration_model.dart';
import '../models/device_model.dart';
import '../state/app_state_scope.dart';

enum _CalWizardMode { rational4, factor1 }

class CalibrationTdsScreen extends StatefulWidget {
  const CalibrationTdsScreen({
    super.key,
    required this.onBack,
  });

  final VoidCallback onBack;

  @override
  State<CalibrationTdsScreen> createState() => _CalibrationTdsScreenState();
}

class _CalibrationTdsScreenState extends State<CalibrationTdsScreen> {
  final _referenceCtrl = TextEditingController();
  _CalWizardMode _wizardMode = _CalWizardMode.rational4;
  String _scale = '500';
  bool _probeReady = false;
  String? _error;
  String? _syncedDeviceId;
  final List<CalibrationPoint> _recordedPoints = [];

  static const List<int> _presetPpms = [500, 1000, 1500, 2000];

  @override
  void dispose() {
    _referenceCtrl.dispose();
    super.dispose();
  }

  void _syncDraftFields(IoTDevice? device) {
    if (device == null) return;
    if (_syncedDeviceId != device.id) {
      _syncedDeviceId = device.id;
      _recordedPoints.clear();
      final candidate = device.calibration.draft?.value ??
          device.calibration.pending?.value;
      if (candidate != null) {
        _referenceCtrl.text = candidate.reference.toString();
        _scale = candidate.scale.isNotEmpty ? candidate.scale : '500';
        _probeReady = true;
        _wizardMode = candidate.isRational
            ? _CalWizardMode.rational4
            : _CalWizardMode.factor1;
        if (candidate.points.isNotEmpty) {
          _recordedPoints.addAll(candidate.points);
        }
      } else {
        _referenceCtrl.clear();
        _scale = '500';
        _probeReady = false;
      }
      _error = null;
    }
  }

  /// Hitung V25 dari VA0 & suhu jika telemetry belum mengirim tdsV25 terpisah.
  double _resolveV25(IoTDevice device) {
    if (device.tdsV25 > 0) return device.tdsV25;
    if (device.tdsVoltage > 0) {
      final t = device.temp > 0 ? device.temp : 25.0;
      final coeff = 1.0 + 0.02 * (t - 25.0);
      return coeff > 0.1 ? device.tdsVoltage / coeff : device.tdsVoltage;
    }
    return 0.0;
  }

  void _recordRationalPoint(IoTDevice device) {
    FocusScope.of(context).unfocus();
    final ref = double.tryParse(_referenceCtrl.text.trim().replaceAll(',', '.'));
    if (ref == null || ref <= 0 || ref > 10000) {
      setState(() =>
          _error = 'Masukkan nilai larutan standar yang valid (0,01–10.000 ppm).');
      return;
    }
    if (!_probeReady) {
      setState(() => _error =
          'Centang konfirmasi probe sudah bersih & pembacaan live sudah stabil.');
      return;
    }
    final state = AppStateScope.read(context);
    final isDummy = state.isDummyDevice(device.id);
    final va0Live = device.tdsVoltage;
    final v25Live = _resolveV25(device);
    final tempLive = device.temp > 0 ? device.temp : 25.0;
    final livePpm = device.ppm.toDouble();

    if (!isDummy && (va0Live <= 0 || v25Live <= 0)) {
      setState(() => _error =
          'Data tegangan live (VA0/V25) dari ESP32-S3 belum masuk. Pastikan firmware terbaru sudah terpasang & online.');
      return;
    }

    // Jika perangkat dummy belum mengirim tegangan, turunkan contoh V25 realistis
    final finalVa0 = va0Live > 0
        ? va0Live
        : ((ref / 500.0).clamp(0.1, 2.24));
    final finalV25 = v25Live > 0
        ? v25Live
        : (finalVa0 / (1.0 + 0.02 * (tempLive - 25.0)));

    final point = CalibrationPoint(
      referencePpm: ref,
      livePpm: livePpm,
      va0: finalVa0,
      v25: finalV25,
      tempC: tempLive,
      recordedAt: DateTime.now(),
    );

    setState(() {
      _recordedPoints.add(point);
      _error = null;
      _probeReady = false;
      // Isi saran preset titik berikutnya secara otomatis agar alur cepat
      if (_recordedPoints.length < _presetPpms.length) {
        _referenceCtrl.text = _presetPpms[_recordedPoints.length].toString();
      } else {
        _referenceCtrl.clear();
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Titik ${_recordedPoints.length} terekam: Acuan ${ref.toStringAsFixed(0)} ppm · Live ${livePpm.toStringAsFixed(0)} ppm · V25 ${finalV25.toStringAsFixed(4)} V',
        ),
      ),
    );
  }

  void _prepareRationalDraft(IoTDevice device) {
    FocusScope.of(context).unfocus();
    final state = AppStateScope.read(context);
    final res = state.captureRationalCalibrationDraft(
      deviceId: device.id,
      points: _recordedPoints,
      scale: _scale,
    );
    if (!res.ok) {
      setState(() => _error = res.message);
      return;
    }
    setState(() => _error = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(res.message)),
    );
  }

  void _captureFactorSample(IoTDevice device) {
    FocusScope.of(context).unfocus();
    final ref = double.tryParse(_referenceCtrl.text.trim().replaceAll(',', '.'));
    if (ref == null) {
      setState(() => _error = 'Masukkan angka nilai larutan standar yang valid.');
      return;
    }
    final state = AppStateScope.read(context);
    final res = state.captureCalibrationSample(
      deviceId: device.id,
      referencePpm: ref,
      scale: _scale,
      probeReady: _probeReady,
    );
    if (!res.ok) {
      setState(() => _error = res.message);
      return;
    }
    setState(() => _error = null);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(res.message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateScope.of(context);
    final device = state.selectedDevice;
    _syncDraftFields(device);

    if (device == null) {
      return const KaltaEmptyState(
        title: 'Belum ada perangkat',
        message: 'Pilih perangkat terlebih dahulu.',
      );
    }

    final cal = device.calibration;
    final guardBlocked = !device.online ||
        !device.maintenance ||
        cal.pending != null ||
        cal.draft != null;
    final theme = Theme.of(context);
    final v25Live = _resolveV25(device);

    final reqNotice = !device.online
        ? const NoticeBanner(
            text: 'ESP offline. Proses kalibrasi diblokir.',
            tone: NoticeTone.warning,
          )
        : !device.maintenance
            ? const NoticeBanner(
                text:
                    'Aktifkan mode perawatan terlebih dahulu. Pengukuran kalibrasi tidak boleh memicu dosing otomatis.',
                tone: NoticeTone.warning,
              )
            : const NoticeBanner(
                text:
                    'Mode perawatan aktif. Pantau pembacaan live di bawah hingga stabil sebelum merekam tiap titik.',
              );

    // Hitung preview regresi langsung jika sudah ada >= 3 titik
    final RationalFitResult? liveFit =
        _recordedPoints.length >= 3 ? fitRationalModel(_recordedPoints) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KaltaBackLink(label: 'Perawatan & kalibrasi', onTap: widget.onBack),
        const SizedBox(height: 10),
        KaltaPageHeader(
          title: 'Kalibrasi sensor TDS',
          subtitle:
              'Kalibrasi 4-titik (Model Rasional) atau koreksi cepat 1-titik dengan pembacaan live ESP32-S3.',
          action: DeviceSelectorRow(
            devices: state.devices,
            selectedId: device.id,
            onChanged: (id) {
              state.selectDevice(id);
              setState(() => _syncedDeviceId = null);
            },
          ),
        ),
        const SizedBox(height: 16),

        reqNotice,
        const SizedBox(height: 14),

        // ---------------------------------------------------------
        // LIVE SENSOR CARD (muncul terus & update otomatis dari ESP)
        // ---------------------------------------------------------
        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Pembacaan live sensor', style: theme.textTheme.titleLarge),
                  StatusBadge(
                    label: device.calMode == 'rational'
                        ? 'Model Rasional'
                        : 'DFRobot',
                    tone: BadgeTone.mint,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    device.online ? '${device.ppm}' : '—',
                    style: AppFonts.manrope(
                      fontSize: 38,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.0,
                      color: AppColors.forest,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Text(
                      'ppm (live)',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _LiveMetricBox(
                      label: 'Suhu DS18B20',
                      value: device.online
                          ? '${AppFormatters.decimal(device.temp)} °C'
                          : '—',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _LiveMetricBox(
                      label: 'VA0 (Mentah)',
                      value: device.online && device.tdsVoltage > 0
                          ? '${device.tdsVoltage.toStringAsFixed(4)} V'
                          : '—',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _LiveMetricBox(
                      label: 'V25 (Terkoreksi)',
                      value: device.online && v25Live > 0
                          ? '${v25Live.toStringAsFixed(4)} V'
                          : '—',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                device.calMode == 'rational'
                    ? 'Aktif di ESP: a=${device.ratA.toStringAsFixed(2)} · b=${device.ratB.toStringAsFixed(2)} · c=${device.ratC.toStringAsFixed(5)} · faktor=${device.tdsFactor.toStringAsFixed(3)}'
                    : 'Aktif di ESP: DFRobot bawaan · faktor=${device.tdsFactor.toStringAsFixed(3)}',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ---------------------------------------------------------
        // MODE SELECTOR: 4-Titik (Model Rasional) vs 1-Titik Cepat
        // ---------------------------------------------------------
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: AppColors.paper,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: AppColors.line),
          ),
          child: Row(
            children: [
              Expanded(
                child: _ModeTabButton(
                  label: '4-Titik (Model Rasional)',
                  selected: _wizardMode == _CalWizardMode.rational4,
                  onTap: guardBlocked
                      ? null
                      : () => setState(() {
                            _wizardMode = _CalWizardMode.rational4;
                            _error = null;
                          }),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: _ModeTabButton(
                  label: '1-Titik (Faktor Cepat)',
                  selected: _wizardMode == _CalWizardMode.factor1,
                  onTap: guardBlocked
                      ? null
                      : () => setState(() {
                            _wizardMode = _CalWizardMode.factor1;
                            _error = null;
                          }),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ---------------------------------------------------------
        // FORM KALIBRASI
        // ---------------------------------------------------------
        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _wizardMode == _CalWizardMode.rational4
                    ? 'Wizard Kalibrasi 4-Titik (Model Rasional)'
                    : 'Kalibrasi Cepat 1-Titik (tdsCalFactor)',
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 10),
              if (_wizardMode == _CalWizardMode.rational4) ...[
                const _NumberedStep(
                  index: '1.',
                  text:
                      'Celupkan probe ke larutan 1 (mis. 500 ppm), tunggu PPM & V25 live stabil, lalu tekan Rekam Titik.',
                ),
                const SizedBox(height: 6),
                const _NumberedStep(
                  index: '2.',
                  text:
                      'Bilas probe dan ulangi sampai 4 titik lengkap (mis. 500 → 1000 → 1500 → 2000 ppm).',
                ),
                const SizedBox(height: 6),
                const _NumberedStep(
                  index: '3.',
                  text:
                      'Setelah 4 titik terkumpul, tekan Hitung & Siapkan Model Rasional lalu kirim ke ESP32-S3.',
                ),
                const SizedBox(height: 14),
                Text(
                  'Pilih cepat atau ketik nilai acuan (ppm):',
                  style: theme.textTheme.labelSmall,
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: _presetPpms.map((p) {
                    return InkWell(
                      onTap: guardBlocked
                          ? null
                          : () => setState(() {
                                _referenceCtrl.text = p.toString();
                                _error = null;
                              }),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: _referenceCtrl.text.trim() == p.toString()
                              ? AppColors.mint
                              : AppColors.paper,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: _referenceCtrl.text.trim() == p.toString()
                                ? AppColors.forest
                                : AppColors.inputBorder,
                          ),
                        ),
                        child: Text(
                          '$p ppm',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _referenceCtrl.text.trim() == p.toString()
                                ? AppColors.forest
                                : AppColors.ink,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
              ] else ...[
                const _NumberedStep(
                  index: '1.',
                  text:
                      'Celupkan probe ke 1 larutan standar, tunggu angka PPM live stabil, lalu tekan Ambil pembacaan live.',
                ),
                const SizedBox(height: 12),
              ],

              Text(
                'Nilai larutan standar (ppm)',
                style: theme.textTheme.labelLarge,
              ),
              const SizedBox(height: 7),
              TextField(
                controller: _referenceCtrl,
                enabled: !guardBlocked,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  hintText: _wizardMode == _CalWizardMode.rational4
                      ? 'Contoh: 500, 1000, 1500, atau 2000'
                      : 'Contoh: 1000 atau 1413',
                  fillColor: guardBlocked ? AppColors.paper : AppColors.white,
                ),
              ),
              const SizedBox(height: 14),

              Text('Skala konversi PPM', style: theme.textTheme.labelLarge),
              const SizedBox(height: 7),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: guardBlocked ? AppColors.paper : AppColors.white,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: AppColors.inputBorder),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _scale,
                    isExpanded: true,
                    items: const [
                      DropdownMenuItem(value: '500', child: Text('500 (NaCl — Standar DFRobot)')),
                      DropdownMenuItem(value: '700', child: Text('700 (KCl)')),
                    ],
                    onChanged: guardBlocked
                        ? null
                        : (v) => setState(() => _scale = v ?? '500'),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              InkWell(
                onTap: guardBlocked
                    ? null
                    : () => setState(() => _probeReady = !_probeReady),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: Checkbox(
                          value: _probeReady,
                          activeColor: AppColors.forest,
                          onChanged: guardBlocked
                              ? null
                              : (v) => setState(() => _probeReady = v ?? false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text(
                          'Probe sudah bersih/dibilas dan pembacaan live sudah stabil.',
                          style: TextStyle(fontSize: 12, height: 1.5),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(fontSize: 12, color: AppColors.red),
                ),
              ],

              const SizedBox(height: 16),
              const Divider(),
              const SizedBox(height: 14),

              if (_wizardMode == _CalWizardMode.rational4)
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed:
                        guardBlocked ? null : () => _recordRationalPoint(device),
                    icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                    label: Text(
                      'Rekam Titik ${_recordedPoints.length + 1} (Live: ${device.online ? "${device.ppm} ppm" : "—"})',
                    ),
                  ),
                )
              else
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed:
                        guardBlocked ? null : () => _captureFactorSample(device),
                    child: Text(
                      'Ambil pembacaan live (${device.online ? "${device.ppm} ppm" : "—"})',
                    ),
                  ),
                ),
            ],
          ),
        ),

        // ---------------------------------------------------------
        // DAFTAR TITIK TEREKAM (langsung tampil tiap rekam 1 titik!)
        // ---------------------------------------------------------
        if (_wizardMode == _CalWizardMode.rational4 &&
            _recordedPoints.isNotEmpty) ...[
          const SizedBox(height: 14),
          KaltaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KaltaSectionHead(
                  title: 'Titik Kalibrasi Terekam (${_recordedPoints.length}/4)',
                  subtitle:
                      'Setiap titik langsung menyimpan snapshot PPM live, suhu, VA0, dan V25.',
                  trailing: !guardBlocked
                      ? TextButton(
                          onPressed: () => setState(() {
                            _recordedPoints.clear();
                            _error = null;
                          }),
                          child: const Text(
                            'Reset',
                            style: TextStyle(color: AppColors.red, fontSize: 12),
                          ),
                        )
                      : null,
                ),
                const SizedBox(height: 10),
                ...List.generate(_recordedPoints.length, (idx) {
                  final p = _recordedPoints[idx];
                  final errLive = p.referencePpm > 0
                      ? ((p.livePpm - p.referencePpm).abs() / p.referencePpm) * 100
                      : 0.0;
                  final predTxt = (liveFit != null &&
                          liveFit.ok &&
                          idx < liveFit.predicted.length)
                      ? ' · Prediksi baru: ${liveFit.predicted[idx].toStringAsFixed(1)} ppm (${liveFit.errorsPct[idx].toStringAsFixed(2)}%)'
                      : '';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: AppColors.paper,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.line),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Titik ${idx + 1} · Acuan ${p.referencePpm.toStringAsFixed(0)} ppm  |  Live saat rekam: ${p.livePpm.toStringAsFixed(0)} ppm (selisih ${errLive.toStringAsFixed(1)}%)',
                                style: const TextStyle(
                                  fontSize: 12.2,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'VA0: ${p.va0.toStringAsFixed(4)} V · V25: ${p.v25.toStringAsFixed(4)} V · Suhu: ${p.tempC.toStringAsFixed(1)} °C$predTxt',
                                style: const TextStyle(
                                  fontSize: 11.2,
                                  color: AppColors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!guardBlocked)
                          IconButton(
                            onPressed: () => setState(() {
                              _recordedPoints.removeAt(idx);
                              _error = null;
                            }),
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: AppColors.red,
                            ),
                            tooltip: 'Hapus titik',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                      ],
                    ),
                  );
                }),

                // Live Preview Hasil Regresi Model Rasional
                if (liveFit != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: liveFit.ok ? AppColors.mint : AppColors.redBg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      liveFit.ok
                          ? 'Preview Model Rasional (${_recordedPoints.length}-titik):\n'
                              'a = ${liveFit.a.toStringAsFixed(4)} · b = ${liveFit.b.toStringAsFixed(4)} · c = ${liveFit.c.toStringAsFixed(6)}\n'
                              'R² = ${liveFit.rSquared.toStringAsFixed(4)} · MAPE fitting = ${liveFit.mape.toStringAsFixed(2)}%'
                          : liveFit.error,
                      style: TextStyle(
                        fontSize: 11.8,
                        height: 1.45,
                        fontWeight: FontWeight.w600,
                        color: liveFit.ok ? AppColors.forest : AppColors.red,
                      ),
                    ),
                  ),
                ],

                if (_recordedPoints.length < 3) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Rekam minimal ${4 - _recordedPoints.length} titik lagi agar 4 titik lengkap (minimal 3 titik untuk menghitung a, b, c).',
                    style: theme.textTheme.labelSmall,
                  ),
                ],

                if (!guardBlocked && _recordedPoints.length >= 3) ...[
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: (liveFit != null && liveFit.ok)
                        ? () => _prepareRationalDraft(device)
                        : null,
                    icon: const Icon(Icons.functions_rounded, size: 18),
                    label: Text(
                      _recordedPoints.length >= 4
                          ? 'Hitung & Siapkan Model Rasional (${_recordedPoints.length} titik)'
                          : 'Hitung dengan ${_recordedPoints.length} titik (disarankan 4)',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],

        const SizedBox(height: 14),

        // Workflow panel: Pending / Draft / Result
        if (cal.pending != null)
          KaltaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: StatusBadge(
                    label: 'Menunggu konfirmasi ESP',
                    tone: BadgeTone.warning,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Belum dinyatakan tersimpan',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  'Sensor TDS · ${cal.pending!.requestId}',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  cal.pending!.value.formattedSummary,
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                OutlinedButton(
                  onPressed: () {
                    final res = state.settleCalibration(device.id, 'timeout');
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(res.message)),
                    );
                  },
                  child: const Text('Batalkan / Tandai timeout'),
                ),
              ],
            ),
          )
        else if (cal.draft != null)
          KaltaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: StatusBadge(
                    label: 'Hasil siap dikirim',
                    tone: BadgeTone.mint,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  cal.draft!.value.isRational
                      ? 'Model Rasional siap dikirim ke ESP32-S3'
                      : 'Faktor kalibrasi siap dikirim',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  cal.draft!.value.formattedSummary,
                  style: theme.textTheme.bodySmall,
                ),
                if (cal.draft!.value.isRational) ...[
                  const SizedBox(height: 6),
                  Text(
                    'a = ${cal.draft!.value.ratA!.toStringAsFixed(4)} · b = ${cal.draft!.value.ratB!.toStringAsFixed(4)} · c = ${cal.draft!.value.ratC!.toStringAsFixed(6)}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.forest,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: () {
                    final res = state.sendCalibrationToEsp(device.id);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(res.message)),
                    );
                  },
                  icon: const Icon(Icons.memory_rounded, size: 17),
                  label: const Text('Kalibrasi & simpan ke ESP'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () {
                    final res = state.discardCalibrationDraft(device.id);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(res.message)),
                    );
                  },
                  child: const Text('Batalkan hasil'),
                ),
                const SizedBox(height: 12),
                Text(
                  'Nilai ini belum menjadi parameter aktif sampai ESP memberikan konfirmasi penyimpanan NVS.',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          )
        else if (cal.result != null)
          NoticeBanner(
            text: cal.result!.text,
            tone: cal.result!.ok ? NoticeTone.success : NoticeTone.warning,
          ),

        // Verification panel
        if (cal.activeTds != null &&
            cal.pending == null &&
            cal.draft == null) ...[
          const SizedBox(height: 14),
          KaltaCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KaltaSectionHead(
                  title: 'Verifikasi sensor TDS',
                  subtitle: 'Versi parameter ${cal.activeTds!.requestId}',
                  trailing: StatusBadge(
                    label: cal.activeTds!.verified
                        ? 'Terverifikasi'
                        : 'Perlu verifikasi',
                    tone: cal.activeTds!.verified
                        ? BadgeTone.mint
                        : BadgeTone.warning,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Ukur larutan standar acuan baru, periksa kestabilan pembacaan live, lalu catat hasil verifikasi di bawah.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: (!device.online || !device.maintenance)
                      ? null
                      : () {
                          final res = state.verifyActiveCalibration(
                            device.id,
                            true,
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(res.message)),
                          );
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.mint,
                    foregroundColor: AppColors.forest,
                  ),
                  icon: const Icon(Icons.check_rounded, size: 17),
                  label: const Text('Verifikasi lulus'),
                ),
                const SizedBox(height: 8),
                ElevatedButton(
                  onPressed: (!device.online || !device.maintenance)
                      ? null
                      : () {
                          final res = state.verifyActiveCalibration(
                            device.id,
                            false,
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(res.message)),
                          );
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.redBg,
                    foregroundColor: AppColors.red,
                  ),
                  child: const Text('Verifikasi gagal'),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _LiveMetricBox extends StatelessWidget {
  const _LiveMetricBox({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    required this.label,
    required this.selected,
    this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: selected ? Border.all(color: AppColors.line) : null,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11.8,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? AppColors.forest : AppColors.muted,
          ),
        ),
      ),
    );
  }
}

class _NumberedStep extends StatelessWidget {
  const _NumberedStep({required this.index, required this.text});

  final String index;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 22,
          child: Text(
            index,
            style: const TextStyle(
              fontSize: 12.5,
              color: AppColors.muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(
              fontSize: 12.2,
              color: AppColors.muted,
              height: 1.5,
            ),
          ),
        ),
      ],
    );
  }
}
