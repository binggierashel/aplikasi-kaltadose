import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/widgets/confirm_dialog.dart';
import '../core/widgets/kalta_card.dart';
import '../core/widgets/status_badge.dart';
import '../models/melon_ml_models.dart';
import '../services/melon_ml_service.dart';
import '../state/app_state_scope.dart';

class MelonAiScreen extends StatefulWidget {
  const MelonAiScreen({
    super.key,
    required this.onBack,
  });

  final VoidCallback onBack;

  @override
  State<MelonAiScreen> createState() => _MelonAiScreenState();
}

class _MelonAiScreenState extends State<MelonAiScreen> {
  // 0 = Deteksi AI, 1 = Dataset Kebun
  int _activeTab = 0;

  // Server connection state
  final _urlCtrl = TextEditingController();
  bool _urlInitialized = false;
  bool _showUrlEditor = false;
  bool _checkingServer = false;
  MlHealthStatus? _health;
  String? _serverNote;

  // Tab 1: Detection state
  bool _checkFase = true;
  bool _checkPenyakit = true;
  bool _validateObject = true;
  PickedImageFile? _detectImage;
  bool _predicting = false;
  MlPredictionResponse? _prediction;
  String? _predictError;

  // Tab 2: Farm Dataset & Training state
  String _datasetTask = 'fase'; // fase | penyakit
  String _datasetLabel = '1_semai';
  final List<PickedImageFile> _datasetQueue = [];
  bool _uploadingDataset = false;
  bool _loadingSummary = false;
  MlDatasetSummary? _datasetSummary;
  MlTrainingStatus? _trainingStatus;
  Timer? _trainPollTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_urlInitialized) {
      final state = AppStateScope.read(context);
      _urlCtrl.text = state.mlServerUrl;
      _urlInitialized = true;
      unawaited(_checkServerHealth(silent: true));
    }
  }

  @override
  void dispose() {
    _trainPollTimer?.cancel();
    _urlCtrl.dispose();
    super.dispose();
  }

  String get _serverUrl => _urlCtrl.text.trim();

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _saveServerUrl() async {
    final normalized = MelonMlService.normalizeBaseUrl(_urlCtrl.text);
    if (normalized.isEmpty) {
      _showSnack('Masukkan URL server ML terlebih dahulu.');
      return;
    }
    _urlCtrl.text = normalized;
    AppStateScope.read(context).setMlServerUrl(normalized);
    setState(() => _showUrlEditor = false);
    await _checkServerHealth();
  }

  Future<void> _checkServerHealth({bool silent = false}) async {
    if (_checkingServer) return;
    setState(() {
      _checkingServer = true;
      if (!silent) _serverNote = null;
    });
    final (health, msg) = await MelonMlService.checkHealth(_serverUrl);
    if (!mounted) return;
    setState(() {
      _checkingServer = false;
      _health = health;
      _serverNote = msg;
      if (health != null) {
        _trainingStatus = health.training;
        if (health.training.isRunning) {
          _startTrainPolling();
        }
      }
    });
    if (health != null && _activeTab == 1) {
      unawaited(_refreshDatasetSummary(silent: true));
    }
    if (!silent) _showSnack(msg);
  }

  Future<void> _captureForDetection() async {
    try {
      final picked = await MelonMlService.capturePhoto();
      if (!mounted) return;
      if (picked == null) {
        if (!Platform.isAndroid) {
          _showSnack('Kamera langsung tersedia di Android. Gunakan tombol Upload Gambar.');
        }
        return;
      }
      setState(() {
        _detectImage = picked;
        _prediction = null;
        _predictError = null;
      });
    } catch (e) {
      _showSnack('Gagal membuka kamera: $e');
    }
  }

  Future<void> _pickForDetection() async {
    try {
      final list = await MelonMlService.pickImages(allowMultiple: false);
      if (!mounted || list.isEmpty) return;
      setState(() {
        _detectImage = list.first;
        _prediction = null;
        _predictError = null;
      });
    } catch (e) {
      _showSnack('Gagal memilih gambar: $e');
    }
  }

  Future<void> _runPrediction() async {
    if (_detectImage == null) {
      _showSnack('Ambil foto atau upload gambar tanaman melon terlebih dahulu.');
      return;
    }
    final tasks = <String>[
      if (_checkFase) 'fase',
      if (_checkPenyakit) 'penyakit',
    ];
    if (tasks.isEmpty) {
      _showSnack('Pilih minimal satu jenis analisis (Fase atau Penyakit).');
      return;
    }

    setState(() {
      _predicting = true;
      _predictError = null;
    });

    final (res, msg) = await MelonMlService.predict(
      rawBaseUrl: _serverUrl,
      image: _detectImage!,
      tasks: tasks,
      mode: 'custom',
      validateObject: _validateObject,
    );
    if (!mounted) return;

    setState(() {
      _predicting = false;
      if (res != null) {
        _prediction = res;
        _predictError = null;
      } else {
        _predictError = msg;
      }
    });

    if (res != null) {
      final state = AppStateScope.read(context);
      final parts = <String>[];
      if (res.fase != null) {
        parts.add('Fase: ${res.fase!.topLabel} (${(res.fase!.confidence * 100).toStringAsFixed(0)}%)');
      }
      if (res.penyakit != null) {
        parts.add('Penyakit: ${res.penyakit!.topLabel} (${(res.penyakit!.confidence * 100).toStringAsFixed(0)}%)');
      }
      if (parts.isNotEmpty) {
        state.recordMelonAiActivity(
          'Deteksi AI Melon — ${parts.join(' | ')}',
          state.selectedDevice?.id,
        );
      }
    } else {
      _showSnack(msg);
    }
  }

  Future<void> _applyPhasePpm(MlTaskPrediction fasePred) async {
    final state = AppStateScope.read(context);
    final dev = state.selectedDevice;
    if (dev == null) {
      _showSnack('Belum ada perangkat Kalta Dose yang dipilih.');
      return;
    }

    final fallback = MelonMlCatalog.findOption('fase', fasePred.topClass);
    final minPpm = fasePred.ppmMin ?? fallback?.ppmMin ?? 800;
    final maxPpm = fasePred.ppmMax ?? fallback?.ppmMax ?? 1200;
    final targetPpm = fasePred.ppmTarget ?? fallback?.ppmTarget ?? 1000;

    final confirmed = await showKaltaConfirmDialog(
      context: context,
      title: 'Terapkan Target PPM Fase?',
      message:
          'Atur perangkat "${dev.name}" mengikuti rekomendasi ${fasePred.topLabel}:\n'
          '• Target PPM: ${AppFormatters.integer(targetPpm)} ppm\n'
          '• Rentang: ${AppFormatters.integer(minPpm)} – ${AppFormatters.integer(maxPpm)} ppm',
      confirmLabel: 'Terapkan ke Alat',
      isDanger: false,
    );
    if (!confirmed || !mounted) return;

    final res = state.applyPhasePpmToDevice(
      deviceId: dev.id,
      phaseName: fasePred.topLabel,
      minPpm: minPpm,
      maxPpm: maxPpm,
      targetPpm: targetPpm,
    );
    _showSnack(res.ok ? res.message : res.message);
  }

  void _sendCurrentPhotoToDataset(String task, String labelKey) {
    if (_detectImage == null) return;
    final options = MelonMlCatalog.optionsForTask(task);
    final validKey = options.any((o) => o.key == labelKey)
        ? labelKey
        : options.first.key;
    setState(() {
      _datasetTask = task;
      _datasetLabel = validKey;
      if (!_datasetQueue.any((e) => e.path == _detectImage!.path)) {
        _datasetQueue.add(_detectImage!);
      }
      _activeTab = 1;
    });
    unawaited(_refreshDatasetSummary(silent: true));
    _showSnack('Foto dimasukkan ke antrean Dataset Kebun. Cek label lalu tekan Simpan.');
  }

  Future<void> _captureForDataset() async {
    try {
      final picked = await MelonMlService.capturePhoto();
      if (!mounted) return;
      if (picked == null) {
        if (!Platform.isAndroid) {
          _showSnack('Kamera langsung tersedia di Android. Gunakan tombol Upload Gambar.');
        }
        return;
      }
      setState(() => _datasetQueue.add(picked));
    } catch (e) {
      _showSnack('Gagal membuka kamera: $e');
    }
  }

  Future<void> _pickForDataset() async {
    try {
      final list = await MelonMlService.pickImages(allowMultiple: true);
      if (!mounted || list.isEmpty) return;
      setState(() {
        for (final item in list) {
          if (!_datasetQueue.any((e) => e.path == item.path)) {
            _datasetQueue.add(item);
          }
        }
      });
    } catch (e) {
      _showSnack('Gagal memilih gambar: $e');
    }
  }

  Future<void> _uploadDataset() async {
    if (_datasetQueue.isEmpty || _uploadingDataset) return;
    setState(() => _uploadingDataset = true);

    final res = await MelonMlService.uploadDatasetImages(
      rawBaseUrl: _serverUrl,
      task: _datasetTask,
      label: _datasetLabel,
      images: List<PickedImageFile>.from(_datasetQueue),
    );
    if (!mounted) return;

    setState(() {
      _uploadingDataset = false;
      if (res.ok) {
        _datasetQueue.clear();
        if (res.summary != null) {
          _datasetSummary = res.summary;
          _trainingStatus = res.summary!.training;
        }
      }
    });

    if (res.ok) {
      final opt = MelonMlCatalog.findOption(_datasetTask, _datasetLabel);
      AppStateScope.read(context).recordMelonAiActivity(
        'Tambah ${res.savedCount} foto dataset kebun (${_datasetTask == 'fase' ? 'Fase' : 'Penyakit'}: ${opt?.name ?? _datasetLabel})',
      );
    }
    _showSnack(res.message);
  }

  Future<void> _refreshDatasetSummary({bool silent = false}) async {
    if (_loadingSummary) return;
    setState(() => _loadingSummary = true);
    final (summary, msg) = await MelonMlService.fetchDatasetSummary(_serverUrl);
    if (!mounted) return;
    setState(() {
      _loadingSummary = false;
      if (summary != null) {
        _datasetSummary = summary;
        _trainingStatus = summary.training;
        if (summary.training.isRunning) {
          _startTrainPolling();
        }
      }
    });
    if (!silent) _showSnack(msg);
  }

  Future<void> _startTraining(String task) async {
    final label = task == 'fase' ? 'Fase Pertumbuhan' : 'Penyakit Daun';
    final confirmed = await showKaltaConfirmDialog(
      context: context,
      title: 'Latih Model Kebun ($label)?',
      message:
          'Server ML akan melatih ulang Model Kebun Ringan menggunakan foto dataset kebun Anda (±2–5 detik). '
          'Setelah selesai, prediksi akan otomatis memakai Model Kebun Sendiri.',
      confirmLabel: 'Mulai Latih',
      isDanger: false,
    );
    if (!confirmed || !mounted) return;

    final (status, msg) = await MelonMlService.startTraining(
      rawBaseUrl: _serverUrl,
      task: task,
      arch: 'mobilenet_v3_small',
      epochs: 10,
    );
    if (!mounted) return;
    if (status != null) {
      setState(() => _trainingStatus = status);
      _startTrainPolling();
      AppStateScope.read(context).recordMelonAiActivity(
        'Memulai training Model Kebun Sendiri ($label)',
      );
    }
    _showSnack(msg);
  }

  void _startTrainPolling() {
    _trainPollTimer?.cancel();
    _trainPollTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final st = await MelonMlService.fetchTrainingStatus(_serverUrl);
      if (!mounted || st == null) return;
      setState(() => _trainingStatus = st);
      if (!st.isRunning) {
        _trainPollTimer?.cancel();
        unawaited(_refreshDatasetSummary(silent: true));
        unawaited(_checkServerHealth(silent: true));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final connected = _health?.ok == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            InkWell(
              onTap: widget.onBack,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.line),
                ),
                child: const Icon(
                  Icons.arrow_back_rounded,
                  size: 18,
                  color: AppColors.ink,
                ),
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: KaltaPageHeader(
                title: 'Deteksi Melon',
                subtitle: 'Prediksi fase & penyakit daun melon berbasis dataset kebun.',
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Server connection card
        _buildServerCard(connected),
        const SizedBox(height: 14),

        // Segmented tabs
        _buildTabBar(),
        const SizedBox(height: 16),

        if (_activeTab == 0) _buildDetectionTab() else _buildDatasetTab(),
      ],
    );
  }

  Widget _buildServerCard(bool connected) {
    return KaltaCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: connected ? const Color(0xFF22AD6A) : AppColors.orange,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      connected
                          ? 'Server ML Terhubung'
                          : 'Server ML Belum Terhubung',
                      style: AppFonts.manrope(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      _serverUrl.isEmpty ? 'URL belum diatur' : _serverUrl,
                      style: AppFonts.dmSans(
                        fontSize: 11.5,
                        color: AppColors.muted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _checkingServer ? null : () => _checkServerHealth(),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  _checkingServer ? 'Cek...' : 'Tes',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () =>
                    setState(() => _showUrlEditor = !_showUrlEditor),
                icon: Icon(
                  _showUrlEditor
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.settings_outlined,
                  size: 19,
                  color: AppColors.muted,
                ),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
            ],
          ),
          if (_health != null) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                StatusBadge(
                  label: _health!.faseCustomReady
                      ? 'Fase: Model Aktif'
                      : 'Fase: Belum Dilatih',
                  tone: _health!.faseCustomReady
                      ? BadgeTone.mint
                      : BadgeTone.warning,
                ),
                StatusBadge(
                  label: _health!.penyakitCustomReady
                      ? 'Penyakit: Model Aktif'
                      : 'Penyakit: Belum Dilatih',
                  tone: _health!.penyakitCustomReady
                      ? BadgeTone.mint
                      : BadgeTone.warning,
                ),
                if (_health!.hfSyncEnabled)
                  const StatusBadge(
                    label: 'Cloud Dataset Aktif',
                    tone: BadgeTone.mint,
                  ),
              ],
            ),
          ] else if (_serverNote != null) ...[
            const SizedBox(height: 6),
            Text(
              _serverNote!,
              style: AppFonts.dmSans(fontSize: 11.5, color: AppColors.muted),
            ),
          ],
          if (_showUrlEditor) ...[
            const SizedBox(height: 12),
            const Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(
                labelText: 'Alamat Server ML (Render / LAN)',
                hintText: 'https://kalta-farm-melon-ml.onrender.com',
                helperText: 'Masukkan URL Render.com Anda atau IP LAN lokal.',
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _saveServerUrl,
                icon: const Icon(Icons.save_rounded, size: 16),
                label: const Text('Simpan & Tes Koneksi'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.segmentedBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          _SegmentBtn(
            label: 'Deteksi Melon',
            icon: Icons.document_scanner_rounded,
            active: _activeTab == 0,
            onTap: () => setState(() => _activeTab = 0),
          ),
          _SegmentBtn(
            label: 'Dataset Kebun',
            icon: Icons.collections_bookmark_rounded,
            active: _activeTab == 1,
            onTap: () {
              setState(() => _activeTab = 1);
              if (_datasetSummary == null) {
                unawaited(_refreshDatasetSummary(silent: true));
              }
            },
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // TAB 1: DETEKSI FASE & PENYAKIT MELON
  // ===========================================================================
  Widget _buildDetectionTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '1. Ambil Foto atau Upload Gambar',
                style: AppFonts.manrope(fontSize: 14.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Foto tanaman melon (untuk fase) atau close-up daun melon (untuk deteksi penyakit).',
                style: AppFonts.dmSans(fontSize: 12, color: AppColors.muted),
              ),
              const SizedBox(height: 14),

              // Image preview
              Container(
                width: double.infinity,
                height: 210,
                decoration: BoxDecoration(
                  color: AppColors.paper,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.line),
                ),
                clipBehavior: Clip.antiAlias,
                child: _detectImage != null
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.file(
                            File(_detectImage!.path),
                            fit: BoxFit.cover,
                          ),
                          Positioned(
                            top: 8,
                            right: 8,
                            child: InkWell(
                              onTap: () => setState(() {
                                _detectImage = null;
                                _prediction = null;
                                _predictError = null;
                              }),
                              child: Container(
                                padding: const EdgeInsets.all(6),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.55),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 16,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: const BoxDecoration(
                              color: AppColors.mint,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.add_a_photo_rounded,
                              color: AppColors.forest,
                              size: 24,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Belum ada foto dipilih',
                            style: AppFonts.manrope(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Gunakan kamera atau pilih gambar dari galeri',
                            style: AppFonts.dmSans(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _predicting ? null : _captureForDetection,
                      icon: const Icon(Icons.camera_alt_rounded, size: 17),
                      label: const Text('Ambil Foto'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _predicting ? null : _pickForDetection,
                      icon: const Icon(Icons.photo_library_rounded, size: 17),
                      label: const Text('Upload Gambar'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: AppColors.line),
              const SizedBox(height: 14),

              Text(
                '2. Pilih Target Prediksi',
                style: AppFonts.manrope(fontSize: 13.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilterChip(
                    selected: _checkFase,
                    onSelected: (v) => setState(() => _checkFase = v),
                    label: const Text('🌱 Fase Pertumbuhan'),
                    selectedColor: AppColors.mint,
                    checkmarkColor: AppColors.forest,
                  ),
                  FilterChip(
                    selected: _checkPenyakit,
                    onSelected: (v) => setState(() => _checkPenyakit = v),
                    label: const Text('🩺 Penyakit Daun'),
                    selectedColor: AppColors.mint,
                    checkmarkColor: AppColors.forest,
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SwitchListTile.adaptive(
                value: _validateObject,
                onChanged: (v) => setState(() => _validateObject = v),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  'Validasi objek tanaman melon',
                  style: AppFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  'Cek proporsi warna daun/tanaman (OpenCV) agar foto bukan tanaman ditolak.',
                  style: AppFonts.dmSans(fontSize: 11, color: AppColors.muted),
                ),
              ),
              const SizedBox(height: 10),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: (_detectImage == null || _predicting)
                      ? null
                      : _runPrediction,
                  icon: _predicting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.auto_awesome_rounded, size: 18),
                  label: Text(
                    _predicting ? 'Menganalisis gambar...' : 'Analisis Sekarang',
                  ),
                ),
              ),
            ],
          ),
        ),

        if (_predictError != null) ...[
          const SizedBox(height: 14),
          KaltaCard(
            color: AppColors.redBg,
            borderColor: AppColors.red.withValues(alpha: 0.35),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.error_outline_rounded, color: AppColors.red, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _predictError!,
                    style: AppFonts.dmSans(fontSize: 12.5, color: AppColors.red),
                  ),
                ),
              ],
            ),
          ),
        ],

        if (_prediction != null) ...[
          const SizedBox(height: 16),
          _buildPredictionResults(_prediction!),
        ],
      ],
    );
  }

  Widget _buildPredictionResults(MlPredictionResponse res) {
    final obj = res.objectCheck;
    final qual = res.quality;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Object & Quality Validation Card
        KaltaCard(
          color: obj.isMelon
              ? (qual.ok ? AppColors.mint : AppColors.warningBg)
              : AppColors.redBg,
          borderColor: obj.isMelon
              ? (qual.ok
                  ? AppColors.green.withValues(alpha: 0.3)
                  : AppColors.warningBorder)
              : AppColors.red.withValues(alpha: 0.35),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    obj.isMelon
                        ? (qual.ok
                            ? Icons.verified_rounded
                            : Icons.warning_amber_rounded)
                        : Icons.block_rounded,
                    size: 20,
                    color: obj.isMelon
                        ? (qual.ok ? AppColors.forest : AppColors.warningText)
                        : AppColors.red,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      obj.isMelon
                          ? 'Terdeteksi: ${obj.detectedName} (${(obj.melonScore * 100).toStringAsFixed(0)}%)'
                          : 'Bukan Tanaman Melon (${obj.detectedName})',
                      style: AppFonts.manrope(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: obj.isMelon ? AppColors.ink : AppColors.red,
                      ),
                    ),
                  ),
                ],
              ),
              if (!obj.isMelon) ...[
                const SizedBox(height: 6),
                Text(
                  'Arahkan kamera langsung ke tanaman atau daun melon agar prediksi fase & penyakit akurat.',
                  style: AppFonts.dmSans(fontSize: 12, color: AppColors.ink),
                ),
              ],
              if (qual.issues.isNotEmpty) ...[
                const SizedBox(height: 8),
                for (final issue in qual.issues)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      '• $issue',
                      style: AppFonts.dmSans(
                        fontSize: 11.5,
                        color: AppColors.warningText,
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),

        if (res.fase != null) ...[
          const SizedBox(height: 14),
          _buildFaseResultCard(res.fase!),
        ],

        if (res.penyakit != null) ...[
          const SizedBox(height: 14),
          _buildPenyakitResultCard(res.penyakit!),
        ],
      ],
    );
  }

  Widget _buildFaseResultCard(MlTaskPrediction pred) {
    final state = AppStateScope.of(context);
    final selectedDevice = state.selectedDevice;

    return KaltaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Hasil Fase Pertumbuhan',
                  style: AppFonts.manrope(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
              const StatusBadge(
                label: 'Model Kebun',
                tone: BadgeTone.mint,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.mint,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tahap ${pred.faseOrder} dari 5 • Keyakinan ${(pred.confidence * 100).toStringAsFixed(1)}%',
                  style: AppFonts.dmSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.forest,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  pred.topLabel,
                  style: AppFonts.manrope(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppColors.forest,
                  ),
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: (pred.fasePercent / 100.0).clamp(0.0, 1.0),
                    minHeight: 7,
                    backgroundColor: AppColors.white,
                    valueColor: const AlwaysStoppedAnimation(AppColors.forest),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Recommended EC / PPM / pH pills
          Row(
            children: [
              _MetricMiniTile(label: 'Anjuran PPM', value: pred.ppmText),
              const SizedBox(width: 8),
              _MetricMiniTile(label: 'Anjuran EC', value: pred.ecText),
              const SizedBox(width: 8),
              _MetricMiniTile(label: 'Anjuran pH', value: pred.phText),
            ],
          ),
          const SizedBox(height: 12),

          // Quick Apply PPM to Device (Autodosing Integration)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.paper,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sinkronisasi Autodosing Kalta Dose',
                  style: AppFonts.manrope(fontSize: 12.5, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  selectedDevice != null
                      ? 'Terapkan target ${AppFormatters.integer(pred.ppmTarget ?? 1000)} ppm ke perangkat "${selectedDevice.name}".'
                      : 'Pilih perangkat online terlebih dahulu untuk menerapkan target PPM.',
                  style: AppFonts.dmSans(fontSize: 11.5, color: AppColors.muted),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: selectedDevice == null
                        ? null
                        : () => _applyPhasePpm(pred),
                    icon: const Icon(Icons.water_drop_rounded, size: 16),
                    label: Text(
                      'Terapkan ${AppFormatters.integer(pred.ppmTarget ?? 1000)} ppm ke Alat',
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (pred.ciriText.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Ciri Tahap Ini',
              style: AppFonts.manrope(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 3),
            Text(
              pred.ciriText,
              style: AppFonts.dmSans(fontSize: 12, color: AppColors.ink),
            ),
          ],

          if (pred.actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Rekomendasi Perawatan',
              style: AppFonts.manrope(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            for (final act in pred.actions)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• $act',
                  style: AppFonts.dmSans(fontSize: 12, color: AppColors.ink),
                ),
              ),
          ],

          const SizedBox(height: 10),
          _buildProbBars(pred.probabilities.take(3).toList()),
          const SizedBox(height: 10),

          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () =>
                  _sendCurrentPhotoToDataset('fase', pred.topClass),
              icon: const Icon(Icons.add_photo_alternate_rounded, size: 16),
              label: const Text('Simpan Foto Ini ke Dataset Fase'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPenyakitResultCard(MlTaskPrediction pred) {
    final isHealthy = pred.topClass == 'sehat' || pred.levelText == 'aman';
    final isHigh = pred.levelText == 'tinggi';
    final bg = isHealthy
        ? AppColors.mint
        : (isHigh ? AppColors.redBg : AppColors.warningBg);
    final fg = isHealthy
        ? AppColors.forest
        : (isHigh ? AppColors.red : AppColors.warningText);

    return KaltaCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Hasil Deteksi Penyakit Daun',
                  style: AppFonts.manrope(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
              const StatusBadge(
                label: 'Model Kebun',
                tone: BadgeTone.mint,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Keyakinan ${(pred.confidence * 100).toStringAsFixed(1)}% • Tingkat risiko: ${pred.levelText.toUpperCase()}',
                  style: AppFonts.dmSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  pred.topLabel,
                  style: AppFonts.manrope(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),

          if (!isHealthy && pred.penyebabText.isNotEmpty && pred.penyebabText != '-') ...[
            const SizedBox(height: 10),
            Text(
              'Kemungkinan Penyebab',
              style: AppFonts.manrope(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 2),
            Text(
              pred.penyebabText,
              style: AppFonts.dmSans(fontSize: 12, color: AppColors.ink),
            ),
          ],

          if (pred.gejalaText.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Ciri / Gejala Visual',
              style: AppFonts.manrope(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 2),
            Text(
              pred.gejalaText,
              style: AppFonts.dmSans(fontSize: 12, color: AppColors.ink),
            ),
          ],

          if (pred.actions.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Langkah Penanganan',
              style: AppFonts.manrope(fontSize: 12.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            for (final act in pred.actions)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '• $act',
                  style: AppFonts.dmSans(fontSize: 12, color: AppColors.ink),
                ),
              ),
          ],

          const SizedBox(height: 10),
          _buildProbBars(pred.probabilities.take(3).toList()),
          const SizedBox(height: 10),

          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () =>
                  _sendCurrentPhotoToDataset('penyakit', pred.topClass),
              icon: const Icon(Icons.add_photo_alternate_rounded, size: 16),
              label: const Text('Simpan Foto Ini ke Dataset Penyakit'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProbBars(List<MlProbItem> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Skor Probabilitas Teratas',
          style: AppFonts.manrope(fontSize: 12, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.label,
                        style: AppFonts.dmSans(fontSize: 11.5),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      '${(item.probability * 100).toStringAsFixed(1)}%',
                      style: AppFonts.dmSans(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.forest,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: item.probability.clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: AppColors.barTrack,
                    valueColor: const AlwaysStoppedAnimation(AppColors.barFill),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ===========================================================================
  // TAB 2: TAMBAH DATASET KEBUN SENDIRI & LATIH MODEL
  // ===========================================================================
  Widget _buildDatasetTab() {
    final options = MelonMlCatalog.optionsForTask(_datasetTask);
    if (!options.any((o) => o.key == _datasetLabel)) {
      _datasetLabel = options.first.key;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KaltaCard(
          color: AppColors.mint,
          borderColor: AppColors.green.withValues(alpha: 0.25),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.tips_and_updates_rounded, color: AppColors.forest, size: 20),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Unggah foto dataset awal (dataset publik) maupun foto asli greenhouse Kalta Farm, lalu latih Model Kebun agar akurat mengikuti kondisi kebun Anda.',
                  style: AppFonts.dmSans(fontSize: 12, color: AppColors.ink),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '1. Pilih Kategori & Label Kelas',
                style: AppFonts.manrope(fontSize: 14.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      selected: _datasetTask == 'fase',
                      onSelected: (_) => setState(() {
                        _datasetTask = 'fase';
                        _datasetLabel = MelonMlCatalog.faseOptions.first.key;
                      }),
                      label: const Center(child: Text('🌱 Fase Pertumbuhan')),
                      selectedColor: AppColors.mint,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      selected: _datasetTask == 'penyakit',
                      onSelected: (_) => setState(() {
                        _datasetTask = 'penyakit';
                        _datasetLabel = MelonMlCatalog.penyakitOptions.first.key;
                      }),
                      label: const Center(child: Text('🩺 Penyakit Daun')),
                      selectedColor: AppColors.mint,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              DropdownButtonFormField<String>(
                initialValue: _datasetLabel,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Label / Kelas Foto',
                ),
                items: options
                    .map(
                      (o) => DropdownMenuItem(
                        value: o.key,
                        child: Text(
                          o.displayLabel,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _datasetLabel = v);
                },
              ),
              const SizedBox(height: 14),

              Text(
                '2. Foto atau Pilih Gambar Kebun',
                style: AppFonts.manrope(fontSize: 13.5, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _uploadingDataset ? null : _captureForDataset,
                      icon: const Icon(Icons.camera_alt_rounded, size: 17),
                      label: const Text('Ambil Foto'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _uploadingDataset ? null : _pickForDataset,
                      icon: const Icon(Icons.photo_library_rounded, size: 17),
                      label: const Text('Upload Banyak'),
                    ),
                  ),
                ],
              ),

              if (_datasetQueue.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Antrean siap unggah (${_datasetQueue.length} foto):',
                  style: AppFonts.dmSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.forest,
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 84,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _datasetQueue.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, idx) {
                      final item = _datasetQueue[idx];
                      return Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.file(
                              File(item.path),
                              width: 84,
                              height: 84,
                              fit: BoxFit.cover,
                            ),
                          ),
                          Positioned(
                            top: 4,
                            right: 4,
                            child: InkWell(
                              onTap: () =>
                                  setState(() => _datasetQueue.removeAt(idx)),
                              child: Container(
                                padding: const EdgeInsets.all(3),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.6),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.close_rounded,
                                  size: 13,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],

              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: (_datasetQueue.isEmpty || _uploadingDataset)
                      ? null
                      : _uploadDataset,
                  icon: _uploadingDataset
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.cloud_upload_rounded, size: 18),
                  label: Text(
                    _uploadingDataset
                        ? 'Mengunggah ke dataset kebun...'
                        : 'Simpan ${_datasetQueue.isEmpty ? '' : '${_datasetQueue.length} '}Foto ke Dataset',
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Training status banner if active/done/error
        if (_trainingStatus != null && _trainingStatus!.status != 'idle') ...[
          _buildTrainingProgressCard(_trainingStatus!),
          const SizedBox(height: 14),
        ],

        // Dataset summary & train buttons
        KaltaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Ringkasan Dataset & Latih Model',
                      style: AppFonts.manrope(fontSize: 14.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _loadingSummary
                        ? null
                        : () => _refreshDatasetSummary(),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(_loadingSummary ? 'Muat...' : 'Muat'),
                  ),
                ],
              ),
              if (_datasetSummary == null)
                Text(
                  'Tekan "Muat" untuk melihat jumlah foto dataset di server ML.',
                  style: AppFonts.dmSans(fontSize: 12, color: AppColors.muted),
                )
              else ...[
                Text(
                  'Total tersimpan di server: ${_datasetSummary!.totalImages} foto.',
                  style: AppFonts.dmSans(fontSize: 12, color: AppColors.muted),
                ),
                const SizedBox(height: 12),
                for (final taskKey in const ['fase', 'penyakit'])
                  if (_datasetSummary!.tasks[taskKey] != null) ...[
                    _buildTaskDatasetBlock(_datasetSummary!.tasks[taskKey]!),
                    const SizedBox(height: 12),
                  ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTrainingProgressCard(MlTrainingStatus st) {
    final isErr = st.status == 'error';
    final isDone = st.status == 'done';
    return KaltaCard(
      color: isErr
          ? AppColors.redBg
          : (isDone ? AppColors.mint : AppColors.blueBg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isErr
                    ? Icons.error_outline_rounded
                    : (isDone
                        ? Icons.check_circle_rounded
                        : Icons.model_training_rounded),
                size: 19,
                color: isErr
                    ? AppColors.red
                    : (isDone ? AppColors.forest : AppColors.blue),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  st.isRunning
                      ? 'Sedang Melatih Model Kebun (${st.task ?? ''})'
                      : (isDone ? 'Training Selesai' : 'Training Gagal'),
                  style: AppFonts.manrope(fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            st.message,
            style: AppFonts.dmSans(fontSize: 12, color: AppColors.ink),
          ),
          if (st.isRunning) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: LinearProgressIndicator(
                value: st.progress.clamp(0.02, 1.0),
                minHeight: 6,
                backgroundColor: AppColors.white,
                valueColor: const AlwaysStoppedAnimation(AppColors.blue),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTaskDatasetBlock(MlDatasetTaskSummary taskSum) {
    final isTraining = _trainingStatus?.isRunning == true;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  taskSum.label,
                  style: AppFonts.manrope(fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
              ),
              StatusBadge(
                label: taskSum.customModelReady
                    ? 'Model Aktif (${((taskSum.customModelAccuracy ?? 0) * 100).toStringAsFixed(0)}%)'
                    : 'Belum Dilatih',
                tone: taskSum.customModelReady
                    ? BadgeTone.mint
                    : BadgeTone.offline,
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final cls in taskSum.classes)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${cls.emoji} ${cls.name}',
                      style: AppFonts.dmSans(fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${cls.count} foto',
                    style: AppFonts.dmSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: cls.count > 0 ? AppColors.forest : AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: (!taskSum.readyToTrain || isTraining)
                  ? null
                  : () => _startTraining(taskSum.task),
              icon: const Icon(Icons.model_training_rounded, size: 16),
              label: Text(
                taskSum.readyToTrain
                    ? 'Latih Model Kebun (${taskSum.totalImages} foto)'
                    : 'Butuh min. 2 kelas & 6 foto untuk latih',
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentBtn extends StatelessWidget {
  const _SegmentBtn({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
          decoration: BoxDecoration(
            color: active ? AppColors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            boxShadow: active
                ? const [
                    BoxShadow(
                      color: AppColors.cardShadow,
                      blurRadius: 8,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: active ? AppColors.forest : AppColors.muted,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: AppFonts.manrope(
                  fontSize: 12.5,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active ? AppColors.forest : AppColors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricMiniTile extends StatelessWidget {
  const _MetricMiniTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.paper,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: AppFonts.dmSans(fontSize: 10.5, color: AppColors.muted),
            ),
            const SizedBox(height: 2),
            Text(
              value,
              style: AppFonts.manrope(fontSize: 11.5, fontWeight: FontWeight.w800),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}
