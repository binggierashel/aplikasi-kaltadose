import 'dart:math' as math;

import '../../models/calibration_model.dart';

class RationalFitResult {
  const RationalFitResult({
    required this.ok,
    this.error = '',
    this.a = 0,
    this.b = 0,
    this.c = 0,
    this.rSquared = 0,
    this.mape = 0,
    this.predicted = const [],
    this.errorsPct = const [],
  });

  final bool ok;
  final String error;
  final double a;
  final double b;
  final double c;
  final double rSquared;
  final double mape;
  final List<double> predicted;
  final List<double> errorsPct;
}

/// Menghitung PPM dari V25 memakai Model Rasional:
/// PPM(V25) = (a * V25 + b * V25^2) / (1 - c * V25)
double evalRationalModel(double v25, double a, double b, double c) {
  if (v25 <= 0) return 0;
  double vEval = v25;
  if (c > 0) {
    final vMaxSafe = (1.0 - 0.015) / c;
    if (vEval > vMaxSafe) vEval = vMaxSafe;
  }
  double denom = 1.0 - c * vEval;
  if (denom < 0.015) denom = 0.015;
  final ppm = (a * vEval + b * vEval * vEval) / denom;
  if (!ppm.isFinite || ppm < 0) return 0;
  return ppm > 5000 ? 5000 : ppm;
}

/// Regresi linearised least-squares untuk 3 parameter (a, b, c):
///   a*V + b*V^2 + c*(V*Y) = Y
/// menggunakan eliminasi Gauss 3x3 dengan partial pivoting.
RationalFitResult fitRationalModel(List<CalibrationPoint> points) {
  if (points.length < 3) {
    return const RationalFitResult(
      ok: false,
      error: 'Minimal 3 titik kalibrasi (disarankan 4 titik) untuk menghitung Model Rasional.',
    );
  }

  for (final p in points) {
    if (p.referencePpm <= 0 || !p.referencePpm.isFinite) {
      return const RationalFitResult(
        ok: false,
        error: 'Semua nilai larutan acuan (ppm) harus lebih besar dari 0.',
      );
    }
    if (p.v25 <= 0 || !p.v25.isFinite) {
      return const RationalFitResult(
        ok: false,
        error: 'Tegangan V25 harus lebih besar dari 0 V. Pastikan probe tercelup dan ESP mengirim data live.',
      );
    }
  }

  // Pastikan tegangan V25 tidak kembar identik (saturasi penuh)
  final vs = points.map((p) => p.v25).toList()..sort();
  if ((vs.last - vs.first) < 0.05) {
    return const RationalFitResult(
      ok: false,
      error: 'Rentang tegangan V25 terlalu sempit (< 0,05 V). Pastikan tiap titik menggunakan larutan berbeda.',
    );
  }

  // Bangun normal equations (A^T A) x = A^T y untuk 3 variabel [a, b, c]
  final ata = List.generate(3, (_) => List<double>.filled(3, 0.0));
  final aty = List<double>.filled(3, 0.0);

  for (final p in points) {
    final v = p.v25;
    final y = p.referencePpm;
    final row = [v, v * v, v * y];
    for (int i = 0; i < 3; i++) {
      aty[i] += row[i] * y;
      for (int j = 0; j < 3; j++) {
        ata[i][j] += row[i] * row[j];
      }
    }
  }

  final sol = _solve3x3(ata, aty);
  if (sol == null) {
    return const RationalFitResult(
      ok: false,
      error: 'Matriks tidak dapat diselesaikan. Ulangi pengambilan titik agar tegangan V25 berbeda tegas.',
    );
  }

  final a = sol[0];
  final b = sol[1];
  final c = sol[2];

  if (!a.isFinite || !b.isFinite || !c.isFinite) {
    return const RationalFitResult(
      ok: false,
      error: 'Koefisien hasil regresi tidak valid (NaN/Infinity).',
    );
  }
  if (a <= 0 || a >= 10000 || b.abs() >= 10000 || c < -1.0 || c >= 2.0) {
    return RationalFitResult(
      ok: false,
      error:
          'Koefisien di luar batas aman (a=${a.toStringAsFixed(1)}, b=${b.toStringAsFixed(1)}, c=${c.toStringAsFixed(4)}). Periksa kembali urutan larutan dan nilai ppm.',
    );
  }

  // Pastikan tidak melewati asimtot (1 - c*v <= 0.02) pada rentang titik ukur
  final maxV = vs.last;
  if (c > 0 && (1.0 - c * maxV) <= 0.015) {
    return const RationalFitResult(
      ok: false,
      error: 'Kurva melewati batas asimtot sensor pada titik tertinggi. Kemungkinan probe sudah saturasi.',
    );
  }

  // Hitung prediksi, MAPE, dan R²
  final preds = <double>[];
  final errs = <double>[];
  final ys = points.map((p) => p.referencePpm).toList();
  final yMean = ys.reduce((x, y) => x + y) / ys.length;
  double ssRes = 0;
  double ssTot = 0;

  for (final p in points) {
    final pred = (a * p.v25 + b * p.v25 * p.v25) / (1.0 - c * p.v25);
    if (!pred.isFinite || pred < 0) {
      return const RationalFitResult(
        ok: false,
        error: 'Prediksi kurva tidak stabil pada salah satu titik. Ulangi pembacaan saat sensor sudah tenang.',
      );
    }
    preds.add(pred);
    final diff = pred - p.referencePpm;
    ssRes += diff * diff;
    ssTot += (p.referencePpm - yMean) * (p.referencePpm - yMean);
    errs.add((diff.abs() / p.referencePpm) * 100.0);
  }

  final r2 = ssTot > 0 ? math.max(0.0, 1.0 - (ssRes / ssTot)) : 0.0;
  final mape = errs.reduce((x, y) => x + y) / errs.length;

  return RationalFitResult(
    ok: true,
    a: a,
    b: b,
    c: c,
    rSquared: r2,
    mape: mape,
    predicted: preds,
    errorsPct: errs,
  );
}

List<double>? _solve3x3(List<List<double>> m, List<double> b) {
  final a = [
    [m[0][0], m[0][1], m[0][2], b[0]],
    [m[1][0], m[1][1], m[1][2], b[1]],
    [m[2][0], m[2][1], m[2][2], b[2]],
  ];

  for (int col = 0; col < 3; col++) {
    int pivot = col;
    double maxAbs = a[col][col].abs();
    for (int r = col + 1; r < 3; r++) {
      if (a[r][col].abs() > maxAbs) {
        maxAbs = a[r][col].abs();
        pivot = r;
      }
    }
    if (maxAbs < 1e-12) return null;
    if (pivot != col) {
      final tmp = a[col];
      a[col] = a[pivot];
      a[pivot] = tmp;
    }
    final div = a[col][col];
    for (int j = col; j < 4; j++) {
      a[col][j] /= div;
    }
    for (int r = 0; r < 3; r++) {
      if (r == col) continue;
      final factor = a[r][col];
      for (int j = col; j < 4; j++) {
        a[r][j] -= factor * a[col][j];
      }
    }
  }
  return [a[0][3], a[1][3], a[2][3]];
}
