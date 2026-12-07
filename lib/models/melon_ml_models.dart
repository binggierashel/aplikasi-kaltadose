class PickedImageFile {
  const PickedImageFile({
    required this.path,
    required this.name,
    required this.size,
  });

  final String path;
  final String name;
  final int size;
}

class MelonClassOption {
  const MelonClassOption({
    required this.task,
    required this.key,
    required this.name,
    required this.emoji,
    this.subtitle = '',
    this.ppmMin,
    this.ppmMax,
    this.ppmTarget,
  });

  final String task; // 'fase' | 'penyakit'
  final String key;
  final String name;
  final String emoji;
  final String subtitle;
  final int? ppmMin;
  final int? ppmMax;
  final int? ppmTarget;

  String get displayLabel => '$emoji $name';
}

class MelonMlCatalog {
  static const List<MelonClassOption> faseOptions = [
    MelonClassOption(
      task: 'fase',
      key: '1_semai',
      name: 'Pembibitan / Semai',
      emoji: '🌱',
      subtitle: '0–14 HST • 400–600 ppm',
      ppmMin: 400,
      ppmMax: 600,
      ppmTarget: 500,
    ),
    MelonClassOption(
      task: 'fase',
      key: '2_vegetatif',
      name: 'Vegetatif (Batang & Daun)',
      emoji: '🌿',
      subtitle: '10–30 HST • 750–1.000 ppm',
      ppmMin: 750,
      ppmMax: 1000,
      ppmTarget: 900,
    ),
    MelonClassOption(
      task: 'fase',
      key: '3_pembungaan',
      name: 'Pembungaan & Penyerbukan',
      emoji: '🌼',
      subtitle: '22–38 HST • 1.000–1.250 ppm',
      ppmMin: 1000,
      ppmMax: 1250,
      ppmTarget: 1150,
    ),
    MelonClassOption(
      task: 'fase',
      key: '4_pembentukan_buah',
      name: 'Pembentukan & Pembesaran Buah',
      emoji: '🍈',
      subtitle: '32–60 HST • 1.250–1.500 ppm',
      ppmMin: 1250,
      ppmMax: 1500,
      ppmTarget: 1400,
    ),
    MelonClassOption(
      task: 'fase',
      key: '5_siap_panen',
      name: 'Siap Panen (Pematangan)',
      emoji: '🧺',
      subtitle: '60–90 HST • 1.500–1.750 ppm',
      ppmMin: 1500,
      ppmMax: 1750,
      ppmTarget: 1600,
    ),
  ];

  static const List<MelonClassOption> penyakitOptions = [
    MelonClassOption(
      task: 'penyakit',
      key: 'sehat',
      name: 'Daun Sehat',
      emoji: '✅',
      subtitle: 'Hijau merata tanpa bercak atau serbuk',
    ),
    MelonClassOption(
      task: 'penyakit',
      key: 'embun_tepung',
      name: 'Embun Tepung (Powdery Mildew)',
      emoji: '⚪',
      subtitle: 'Serbuk putih seperti tepung di permukaan daun',
    ),
    MelonClassOption(
      task: 'penyakit',
      key: 'embun_bulu',
      name: 'Embun Bulu (Downy Mildew)',
      emoji: '🟨',
      subtitle: 'Bercak kuning bersudut dibatasi tulang daun',
    ),
    MelonClassOption(
      task: 'penyakit',
      key: 'antraknosa',
      name: 'Antraknosa',
      emoji: '🟤',
      subtitle: 'Bercak bulat cokelat kehitaman & kering',
    ),
    MelonClassOption(
      task: 'penyakit',
      key: 'virus_mosaik',
      name: 'Virus Mosaik (CMV / WMV / ZYMV)',
      emoji: '🦠',
      subtitle: 'Belang hijau tua–muda, daun keriting/kerdil',
    ),
    MelonClassOption(
      task: 'penyakit',
      key: 'gummy_stem_blight',
      name: 'Bercak Daun / Gummy Stem Blight',
      emoji: '🟫',
      subtitle: 'Bercak cokelat bentuk V dari tepi daun',
    ),
  ];

  static List<MelonClassOption> optionsForTask(String task) =>
      task == 'penyakit' ? penyakitOptions : faseOptions;

  static MelonClassOption? findOption(String task, String key) {
    for (final item in optionsForTask(task)) {
      if (item.key == key) return item;
    }
    return null;
  }
}

class MlTrainingStatus {
  const MlTrainingStatus({
    required this.status,
    required this.task,
    required this.epoch,
    required this.totalEpochs,
    required this.progress,
    required this.message,
    this.testAccuracy,
    this.updatedAt,
  });

  final String status; // idle | running | done | error
  final String? task;
  final int epoch;
  final int totalEpochs;
  final double progress;
  final String message;
  final double? testAccuracy;
  final String? updatedAt;

  bool get isRunning => status == 'running';

  factory MlTrainingStatus.fromJson(Map<String, dynamic> json) {
    final metrics = json['metrics'] as Map<String, dynamic>?;
    return MlTrainingStatus(
      status: json['status'] as String? ?? 'idle',
      task: json['task'] as String?,
      epoch: (json['epoch'] as num?)?.toInt() ?? 0,
      totalEpochs: (json['total_epochs'] as num?)?.toInt() ?? 0,
      progress: (json['progress'] as num?)?.toDouble() ?? 0.0,
      message: json['message'] as String? ?? '',
      testAccuracy: (metrics?['test_accuracy'] as num?)?.toDouble(),
      updatedAt: json['updated_at'] as String?,
    );
  }
}

class MlHealthStatus {
  const MlHealthStatus({
    required this.ok,
    required this.faseCustomReady,
    required this.penyakitCustomReady,
    required this.training,
    this.hfSyncEnabled = false,
    this.hfDatasetRepo,
  });

  final bool ok;
  final bool faseCustomReady;
  final bool penyakitCustomReady;
  final MlTrainingStatus training;
  final bool hfSyncEnabled;
  final String? hfDatasetRepo;

  factory MlHealthStatus.fromJson(Map<String, dynamic> json) {
    final models = json['models'] as Map<String, dynamic>? ?? const {};
    final fase = models['fase'] as Map<String, dynamic>? ?? const {};
    final penyakit = models['penyakit'] as Map<String, dynamic>? ?? const {};
    final trainingMap = json['training'] as Map<String, dynamic>? ?? const {};
    final hfSync = json['hf_sync'] as Map<String, dynamic>? ?? const {};
    return MlHealthStatus(
      ok: json['ok'] as bool? ?? false,
      faseCustomReady: fase['custom_ready'] as bool? ?? false,
      penyakitCustomReady: penyakit['custom_ready'] as bool? ?? false,
      training: MlTrainingStatus.fromJson(trainingMap),
      hfSyncEnabled: hfSync['enabled'] as bool? ?? false,
      hfDatasetRepo: hfSync['repo_id'] as String?,
    );
  }
}

class MlQualityInfo {
  const MlQualityInfo({
    required this.ok,
    required this.sharpness,
    required this.brightness,
    required this.greenPercent,
    required this.issues,
  });

  final bool ok;
  final double sharpness;
  final double brightness;
  final double greenPercent;
  final List<String> issues;

  factory MlQualityInfo.fromJson(Map<String, dynamic> json) => MlQualityInfo(
        ok: json['ok'] as bool? ?? true,
        sharpness: (json['sharpness'] as num?)?.toDouble() ?? 0,
        brightness: (json['brightness'] as num?)?.toDouble() ?? 0,
        greenPercent: (json['green_percent'] as num?)?.toDouble() ?? 0,
        issues: (json['issues'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class MlObjectCheck {
  const MlObjectCheck({
    required this.isMelon,
    required this.category,
    required this.detectedKey,
    required this.detectedName,
    required this.melonScore,
    required this.objectScore,
  });

  final bool isMelon;
  final String category;
  final String detectedKey;
  final String detectedName;
  final double melonScore;
  final double objectScore;

  factory MlObjectCheck.fromJson(Map<String, dynamic> json) => MlObjectCheck(
        isMelon: json['is_melon'] as bool? ?? true,
        category: json['category'] as String? ?? 'melon',
        detectedKey: json['detected_key'] as String? ?? 'tanaman_melon',
        detectedName: json['detected_name'] as String? ?? '🌱 Tanaman Melon',
        melonScore: (json['melon_score'] as num?)?.toDouble() ?? 1.0,
        objectScore: (json['object_score'] as num?)?.toDouble() ?? 1.0,
      );
}

class MlProbItem {
  const MlProbItem({
    required this.key,
    required this.label,
    required this.probability,
  });

  final String key;
  final String label;
  final double probability;

  factory MlProbItem.fromJson(Map<String, dynamic> json) => MlProbItem(
        key: json['key'] as String? ?? '',
        label: json['label'] as String? ?? '',
        probability: (json['probability'] as num?)?.toDouble() ?? 0,
      );
}

class MlValidityInfo {
  const MlValidityInfo({
    required this.status,
    required this.badge,
    required this.summary,
    required this.reasons,
  });

  final String status; // VALID | PERINGATAN | TIDAK_VALID | BUAH_LAIN | TANAMAN_LAIN
  final String badge;
  final String summary;
  final List<String> reasons;

  bool get isValid => status == 'VALID';

  factory MlValidityInfo.fromJson(Map<String, dynamic> json) => MlValidityInfo(
        status: json['status'] as String? ?? 'VALID',
        badge: json['badge'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        reasons: (json['reasons'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
}

class MlTaskPrediction {
  const MlTaskPrediction({
    required this.task,
    required this.taskLabel,
    required this.source,
    required this.sourceLabel,
    required this.topClass,
    required this.topLabel,
    required this.confidence,
    required this.validity,
    required this.probabilities,
    required this.info,
  });

  final String task;
  final String taskLabel;
  final String source; // custom | zeroshot
  final String sourceLabel;
  final String topClass;
  final String topLabel;
  final double confidence;
  final MlValidityInfo validity;
  final List<MlProbItem> probabilities;
  final Map<String, dynamic> info;

  bool get isCustomModel => source == 'custom';

  int? get ppmMin => (info['ppm_min'] as num?)?.toInt();
  int? get ppmMax => (info['ppm_max'] as num?)?.toInt();
  int? get ppmTarget => (info['ppm_target'] as num?)?.toInt();
  int get faseOrder => (info['urutan'] as num?)?.toInt() ?? 1;
  int get fasePercent => (info['persen'] as num?)?.toInt() ?? 20;
  String get ecText => info['ec'] as String? ?? '-';
  String get ppmText => info['ppm'] as String? ?? '-';
  String get phText => info['ph'] as String? ?? '-';
  String get ciriText => info['ciri'] as String? ?? '';
  String get levelText => info['level'] as String? ?? 'aman';
  String get penyebabText => info['penyebab'] as String? ?? '-';
  String get gejalaText => info['gejala'] as String? ?? '';

  List<String> get actions {
    final raw = (info['tindakan'] ?? info['penanganan']) as List<dynamic>?;
    if (raw == null) return const [];
    return raw.map((e) => e.toString()).toList();
  }

  factory MlTaskPrediction.fromJson(Map<String, dynamic> json) =>
      MlTaskPrediction(
        task: json['task'] as String? ?? '',
        taskLabel: json['task_label'] as String? ?? '',
        source: json['source'] as String? ?? 'custom',
        sourceLabel: json['source_label'] as String? ?? 'Model Kebun Sendiri',
        topClass: json['top_class'] as String? ?? '',
        topLabel: json['top_label'] as String? ?? '',
        confidence: (json['confidence'] as num?)?.toDouble() ?? 0,
        validity: MlValidityInfo.fromJson(
          json['validity'] as Map<String, dynamic>? ?? const {},
        ),
        probabilities: (json['probabilities'] as List<dynamic>? ?? const [])
            .map((e) => MlProbItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        info: (json['info'] as Map<String, dynamic>?) ?? const {},
      );
}

class MlPredictionResponse {
  const MlPredictionResponse({
    required this.timestamp,
    required this.quality,
    required this.objectCheck,
    required this.results,
  });

  final String timestamp;
  final MlQualityInfo quality;
  final MlObjectCheck objectCheck;
  final Map<String, MlTaskPrediction> results;

  MlTaskPrediction? get fase => results['fase'];
  MlTaskPrediction? get penyakit => results['penyakit'];

  factory MlPredictionResponse.fromJson(Map<String, dynamic> json) {
    final rawResults = json['results'] as Map<String, dynamic>? ?? const {};
    final parsedResults = <String, MlTaskPrediction>{};
    for (final entry in rawResults.entries) {
      if (entry.value is Map<String, dynamic>) {
        parsedResults[entry.key] =
            MlTaskPrediction.fromJson(entry.value as Map<String, dynamic>);
      }
    }
    return MlPredictionResponse(
      timestamp: json['timestamp'] as String? ?? '',
      quality: MlQualityInfo.fromJson(
        json['quality'] as Map<String, dynamic>? ?? const {},
      ),
      objectCheck: MlObjectCheck.fromJson(
        json['object_check'] as Map<String, dynamic>? ?? const {},
      ),
      results: parsedResults,
    );
  }
}

class MlDatasetClassCount {
  const MlDatasetClassCount({
    required this.key,
    required this.name,
    required this.emoji,
    required this.count,
  });

  final String key;
  final String name;
  final String emoji;
  final int count;

  factory MlDatasetClassCount.fromJson(Map<String, dynamic> json) =>
      MlDatasetClassCount(
        key: json['key'] as String? ?? '',
        name: json['name'] as String? ?? '',
        emoji: json['emoji'] as String? ?? '',
        count: (json['count'] as num?)?.toInt() ?? 0,
      );
}

class MlDatasetTaskSummary {
  const MlDatasetTaskSummary({
    required this.task,
    required this.label,
    required this.totalImages,
    required this.filledClasses,
    required this.totalClasses,
    required this.readyToTrain,
    required this.customModelReady,
    required this.classes,
    this.customModelAccuracy,
    this.customModelTrainedAt,
  });

  final String task;
  final String label;
  final int totalImages;
  final int filledClasses;
  final int totalClasses;
  final bool readyToTrain;
  final bool customModelReady;
  final double? customModelAccuracy;
  final String? customModelTrainedAt;
  final List<MlDatasetClassCount> classes;

  factory MlDatasetTaskSummary.fromJson(Map<String, dynamic> json) =>
      MlDatasetTaskSummary(
        task: json['task'] as String? ?? '',
        label: json['label'] as String? ?? '',
        totalImages: (json['total_images'] as num?)?.toInt() ?? 0,
        filledClasses: (json['filled_classes'] as num?)?.toInt() ?? 0,
        totalClasses: (json['total_classes'] as num?)?.toInt() ?? 0,
        readyToTrain: json['ready_to_train'] as bool? ?? false,
        customModelReady: json['custom_model_ready'] as bool? ?? false,
        customModelAccuracy:
            (json['custom_model_accuracy'] as num?)?.toDouble(),
        customModelTrainedAt: json['custom_model_trained_at'] as String?,
        classes: (json['classes'] as List<dynamic>? ?? const [])
            .map((e) => MlDatasetClassCount.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

class MlDatasetSummary {
  const MlDatasetSummary({
    required this.totalImages,
    required this.tasks,
    required this.training,
  });

  final int totalImages;
  final Map<String, MlDatasetTaskSummary> tasks;
  final MlTrainingStatus training;

  factory MlDatasetSummary.fromJson(Map<String, dynamic> json) {
    final rawTasks = json['tasks'] as Map<String, dynamic>? ?? const {};
    final parsedTasks = <String, MlDatasetTaskSummary>{};
    for (final entry in rawTasks.entries) {
      if (entry.value is Map<String, dynamic>) {
        parsedTasks[entry.key] =
            MlDatasetTaskSummary.fromJson(entry.value as Map<String, dynamic>);
      }
    }
    return MlDatasetSummary(
      totalImages: (json['total_images'] as num?)?.toInt() ?? 0,
      tasks: parsedTasks,
      training: MlTrainingStatus.fromJson(
        json['training'] as Map<String, dynamic>? ?? const {},
      ),
    );
  }
}

class MlDatasetUploadResult {
  const MlDatasetUploadResult({
    required this.ok,
    required this.message,
    this.savedCount = 0,
    this.summary,
  });

  final bool ok;
  final String message;
  final int savedCount;
  final MlDatasetSummary? summary;
}
