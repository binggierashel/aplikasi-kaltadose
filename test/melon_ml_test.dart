import 'package:flutter_test/flutter_test.dart';

import 'package:kalta_farm/models/melon_ml_models.dart';
import 'package:kalta_farm/services/melon_ml_service.dart';
import 'package:kalta_farm/state/app_state.dart';

void main() {
  setUp(() {
    AppState.disableDiskPersistenceForTests = true;
  });

  test('MelonMlCatalog menyediakan 5 fase pertumbuhan dan 6 kelas penyakit daun', () {
    expect(MelonMlCatalog.faseOptions.length, 5);
    expect(MelonMlCatalog.penyakitOptions.length, 6);
    for (final fase in MelonMlCatalog.faseOptions) {
      expect(fase.ppmMin, isNotNull);
      expect(fase.ppmMax, isNotNull);
      expect(fase.ppmTarget, isNotNull);
      expect(fase.ppmTarget! >= fase.ppmMin!, isTrue);
      expect(fase.ppmTarget! <= fase.ppmMax!, isTrue);
    }
  });

  test('MlPredictionResponse.fromJson mem-parse prediksi fase & penyakit secara akurat', () {
    final res = MlPredictionResponse.fromJson({
      'timestamp': '2026-12-04T14:00:00',
      'quality': {
        'ok': true,
        'sharpness': 120.5,
        'brightness': 140.0,
        'green_percent': 62.3,
        'issues': [],
      },
      'object_check': {
        'is_melon': true,
        'category': 'melon',
        'detected_key': 'tanaman_melon',
        'detected_name': '🌱 Tanaman Melon',
        'melon_score': 0.91,
        'object_score': 0.91,
      },
      'results': {
        'fase': {
          'task': 'fase',
          'task_label': 'Fase Pertumbuhan',
          'source': 'custom',
          'source_label': 'Model Kebun Sendiri (CNN)',
          'top_class': '3_pembungaan',
          'top_label': '🌼 Pembungaan & Penyerbukan',
          'confidence': 0.88,
          'validity': {
            'status': 'VALID',
            'badge': 'VALID',
            'summary': 'Valid',
            'reasons': [],
          },
          'probabilities': [
            {
              'key': '3_pembungaan',
              'label': '🌼 Pembungaan & Penyerbukan',
              'probability': 0.88,
            },
          ],
          'info': {
            'urutan': 3,
            'persen': 55,
            'ec': '2,0 – 2,5 mS/cm',
            'ppm': '1.000 – 1.250 ppm',
            'ppm_min': 1000,
            'ppm_max': 1250,
            'ppm_target': 1150,
            'ph': '5,5 – 6,5',
            'tindakan': ['Lakukan penyerbukan manual pagi hari.'],
          },
        },
        'penyakit': {
          'task': 'penyakit',
          'task_label': 'Penyakit Daun',
          'source': 'zeroshot',
          'source_label': 'AI Siap Pakai (CLIP Zero-Shot)',
          'top_class': 'sehat',
          'top_label': '✅ Daun Sehat',
          'confidence': 0.93,
          'validity': {
            'status': 'VALID',
            'badge': 'VALID',
            'summary': 'Valid',
            'reasons': [],
          },
          'probabilities': [
            {'key': 'sehat', 'label': '✅ Daun Sehat', 'probability': 0.93},
          ],
          'info': {
            'level': 'aman',
            'penyebab': '-',
            'gejala': 'Daun hijau merata.',
            'penanganan': ['Pertahankan sirkulasi udara.'],
          },
        },
      },
    });

    expect(res.objectCheck.isMelon, isTrue);
    expect(res.fase?.isCustomModel, isTrue);
    expect(res.fase?.ppmTarget, 1150);
    expect(res.penyakit?.topClass, 'sehat');
    expect(res.penyakit?.actions.length, 1);
  });

  test('AppState.applyPhasePpmToDevice mengubah setpoint PPM & mencatat log AI Melon', () async {
    final state = AppState();
    addTearDown(state.dispose);
    await state.init();
    state.login('petani', 'petani123');

    state.setMlServerUrl('http://192.168.1.55:8000');
    expect(state.mlServerUrl, 'http://192.168.1.55:8000');
    expect(
      MelonMlService.normalizeBaseUrl('192.168.1.55:8000/'),
      'http://192.168.1.55:8000',
    );
    expect(
      MelonMlService.normalizeBaseUrl(
        'https://huggingface.co/spaces/kalta_farm/melon_ml/',
      ),
      'https://kalta-farm-melon-ml.hf.space',
    );
    expect(
      MelonMlService.normalizeBaseUrl('kalta-farm-melon-ml.hf.space/'),
      'https://kalta-farm-melon-ml.hf.space',
    );

    final dev = state.devices.firstWhere((d) => d.online && !d.maintenance);
    final res = state.applyPhasePpmToDevice(
      deviceId: dev.id,
      phaseName: '🌼 Pembungaan & Penyerbukan',
      minPpm: 1000,
      maxPpm: 1250,
      targetPpm: 1150,
    );

    expect(res.ok, isTrue);
    final updated = state.deviceById(dev.id)!;
    expect(updated.limits.targetPpm, 1150);
    expect(updated.limits.minPpm, 1000);
    expect(updated.limits.maxPpm, 1250);
    expect(state.logs.any((l) => l.category == 'AI Melon'), isTrue);
  });
}
