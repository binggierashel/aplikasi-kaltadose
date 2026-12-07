import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:kalta_farm/app.dart';
import 'package:kalta_farm/models/device_model.dart';
import 'package:kalta_farm/models/sensor_reading.dart';
import 'package:kalta_farm/models/user_model.dart';
import 'package:kalta_farm/state/app_state.dart';

void main() {
  setUp(() {
    AppState.disableDiskPersistenceForTests = true;
  });

  group('AppState Business Rules (SKPL KF-01 s.d. KF-13)', () {
    test('KF-01: Login rejects wrong password & inactive account, accepts Owner/Petani', () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.init();

      expect(state.login('owner', 'wrong').ok, isFalse);
      expect(state.login('ahmad', 'demo12345').ok, isFalse);

      expect(state.login('petani', 'petani123').ok, isTrue);
      expect(state.isOwner, isFalse);

      state.logout();
      expect(state.isLoggedIn, isFalse);

      expect(state.login('owner', 'owner123').ok, isTrue);
      expect(state.isOwner, isTrue);
      expect(
        state.logs.any((l) => l.text.contains('Login ke aplikasi')),
        isTrue,
      );
      expect(
        state.logs.any((l) => l.text.contains('Logout dari aplikasi')),
        isTrue,
      );

      // Petani can access all devices (no per-petani device assignment)
      expect(state.devices.length, greaterThanOrEqualTo(2));
    });

    test('KF-01, KF-12 & KF-13: Password minimum 6 characters & phone validation', () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.init();

      state.login('owner', 'owner123');
      // 5 chars rejected, 6 chars accepted
      expect(
        state.addUser(
          name: 'Budi',
          username: 'budi',
          phone: '081234567890',
          role: UserRole.petani,
          active: true,
          password: '12345',
        ).ok,
        isFalse,
      );
      expect(
        state.addUser(
          name: 'Budi',
          username: 'budi',
          phone: '081234567890',
          role: UserRole.petani,
          active: true,
          password: '123456',
        ).ok,
        isTrue,
      );
      expect(
        state.changeOwnPassword(
          currentPassword: 'owner123',
          newPassword: '12345',
          confirmPassword: '12345',
        ).ok,
        isFalse,
      );
      expect(
        state.changeOwnPassword(
          currentPassword: 'owner123',
          newPassword: '123456',
          confirmPassword: '123456',
        ).ok,
        isTrue,
      );
    });

    test('KF-04 & KF-13: RBAC & last active Owner protection', () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.init();

      // Petani blocked from managing users and devices
      state.login('petani', 'petani123');
      expect(
        state.addDevice(
          id: 'ESP32S3-99',
          name: 'Test',
          location: 'Blok Z',
          plantType: 'Melon',
          tankVolumeLiters: 100,
        ).ok,
        isFalse,
      );
      expect(state.deleteUser(2).ok, isFalse);

      // Owner cannot delete, deactivate, or demote the last active Owner
      state.login('owner', 'owner123');
      final owner = state.users.firstWhere((u) => u.username == 'owner');
      expect(state.deleteUser(owner.id).ok, isFalse);
      expect(
        state.updateUser(
          id: owner.id,
          name: owner.name,
          username: owner.username,
          phone: owner.phone,
          role: UserRole.petani,
          active: true,
        ).ok,
        isFalse,
      );
      expect(
        state.updateUser(
          id: owner.id,
          name: owner.name,
          username: owner.username,
          phone: owner.phone,
          role: UserRole.owner,
          active: false,
        ).ok,
        isFalse,
      );
    });

    test('KF-05 & KF-06: Mode switch, manual actuator toggle, and threshold validation', () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.init();
      state.login('petani', 'petani123');

      final devId = state.selectedDeviceId;
      // Default mode is auto -> Pompa A & B blocked, Solenoid pengisian (2) & distribusi (3) allowed
      expect(state.toggleActuator(devId, 0).ok, isFalse);
      expect(state.toggleActuator(devId, 2).ok, isTrue);
      expect(state.selectedDevice!.actuators[2], isTrue);
      expect(state.toggleActuator(devId, 2).ok, isTrue);
      expect(state.selectedDevice!.actuators[2], isFalse);
      expect(state.toggleActuator(devId, 3).ok, isTrue);
      expect(state.selectedDevice!.actuators[3], isTrue);
      expect(state.toggleActuator(devId, 3).ok, isTrue);
      expect(state.selectedDevice!.actuators[3], isFalse);

      // Switch to manual -> actuator toggle succeeds
      expect(state.changeDeviceMode(devId, DeviceMode.manual).ok, isTrue);
      expect(state.toggleActuator(devId, 0).ok, isTrue);
      expect(state.selectedDevice!.actuators[0], isTrue);

      // Switch back to auto -> turns off all actuators
      expect(state.changeDeviceMode(devId, DeviceMode.auto).ok, isTrue);
      expect(state.selectedDevice!.actuators, everyElement(isFalse));

      // Invalid PPM threshold range rejected
      expect(
        state.saveThresholds(
          devId,
          const SensorLimits(
            minPpm: 2200,
            maxPpm: 1800,
            targetPpm: 2000,
            tolerancePpm: 50,
            tempMin: 20,
            tempMax: 32,
            waterMin: 25,
            waterMax: 80,
          ),
        ).ok,
        isFalse,
      );

      // Invalid temperature range rejected, valid range accepted
      expect(
        state.saveThresholds(
          devId,
          const SensorLimits(
            minPpm: 1800,
            maxPpm: 2200,
            targetPpm: 2000,
            tolerancePpm: 50,
            tempMin: 32,
            tempMax: 20,
            waterMin: 25,
            waterMax: 80,
          ),
        ).ok,
        isFalse,
      );
      expect(
        state.saveThresholds(
          devId,
          const SensorLimits(
            minPpm: 1800,
            maxPpm: 2200,
            targetPpm: 2000,
            tolerancePpm: 50,
            tempMin: 22,
            tempMax: 30,
            waterMin: 25,
            waterMax: 80,
            dosingPulseSec: 4,
            dosingGapSec: 6,
            dilutePulseSec: 8,
            mixingWaitSec: 45,
          ),
        ).ok,
        isTrue,
      );
      expect(state.selectedDevice!.limits.dosingPulseSec, 4);
      expect(state.selectedDevice!.limits.dosingGapSec, 6);
      expect(state.selectedDevice!.limits.dilutePulseSec, 8);
      expect(state.selectedDevice!.limits.mixingWaitSec, 45);

      // Invalid pulse duration rejected
      expect(
        state.saveThresholds(
          devId,
          state.selectedDevice!.limits.copyWith(dosingPulseSec: 0),
        ).ok,
        isFalse,
      );
    });

    test('KF-07 & KF-08: Maintenance lock & TDS Calibration full workflow', () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.init();
      state.login('owner', 'owner123');

      final devId = state.selectedDeviceId;

      // Enter maintenance -> locks mode, thresholds, and device deletion
      expect(state.enterMaintenance(devId).ok, isTrue);
      expect(state.changeDeviceMode(devId, DeviceMode.manual).ok, isFalse);
      expect(state.deleteDevice(devId).ok, isFalse);

      // Capture draft -> send -> ACK -> must verify before exiting maintenance
      expect(
        state.captureCalibrationSample(
          deviceId: devId,
          referencePpm: 1413,
          scale: '500',
          probeReady: true,
        ).ok,
        isTrue,
      );
      expect(state.selectedDevice!.calibration.draft, isNotNull);
      expect(state.selectedDevice!.calibration.activeTds, isNull);

      expect(state.sendCalibrationToEsp(devId).ok, isTrue);
      expect(state.selectedDevice!.calibration.pending, isNotNull);

      expect(state.settleCalibration(devId, 'ack').ok, isTrue);
      expect(state.selectedDevice!.calibration.activeTds, isNotNull);
      expect(state.selectedDevice!.calibration.activeTds!.verified, isFalse);

      // Cannot exit before verification passes
      expect(state.exitMaintenance(devId).ok, isFalse);

      // Pass verification -> exit returns to MANUAL mode with actuators OFF
      expect(state.verifyActiveCalibration(devId, true).ok, isTrue);
      expect(state.exitMaintenance(devId).ok, isTrue);
      expect(state.selectedDevice!.maintenance, isFalse);
      expect(state.selectedDevice!.mode, DeviceMode.manual);
      expect(state.selectedDevice!.actuators, everyElement(isFalse));

      // Test discrete water level (Air Penuh / Air Habis) & Random Dummy Data button
      expect(
        state.selectedDevice!.waterStatusLabel,
        isIn(['Air Penuh', 'Air Habis']),
      );
      expect(state.toggleWaterLevelStatus(devId).ok, isTrue);
      expect(
        state.selectedDevice!.waterStatusLabel,
        isIn(['Air Penuh', 'Air Habis']),
      );
      expect(state.randomizeDummyData(deviceId: devId).ok, isTrue);
      expect(
        state.selectedDevice!.waterStatusLabel,
        isIn(['Air Penuh', 'Air Habis']),
      );
    });

    test('KF-09 & KF-10: 30-day history range filter & approaching-30-day CSV alert', () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.init();
      state.login('owner', 'owner123');

      final devId = state.selectedDeviceId;
      expect(state.activeRetentionAlert, isNull);

      final now = DateTime.now();
      state.seedReadingsForTest([
        SensorReading(
          deviceId: devId,
          time: now.subtract(const Duration(days: 27)),
          ppm: 1850,
          temp: 26.1,
          water: 100,
        ),
        SensorReading(
          deviceId: devId,
          time: now.subtract(const Duration(days: 5)),
          ppm: 1920,
          temp: 26.4,
          water: 100,
        ),
      ]);

      // Week filter excludes 27-day-old reading; month filter includes it
      final weekRows = state.filteredReadings(deviceFilter: devId, range: 'week');
      final monthRows = state.filteredReadings(deviceFilter: devId, range: 'month');
      expect(monthRows.length, greaterThan(weekRows.length));

      // Retention alert & notification triggered when data span >= 25 days (28 days here)
      final alert = state.activeRetentionAlert;
      expect(alert, isNotNull);
      expect(alert!.spanDays, greaterThanOrEqualTo(27));
      expect(alert.isNearLimit, isTrue);
      expect(state.shouldShowRetentionPopup, isTrue);
      expect(
        state.notifications.any((n) => n.title.contains('30 hari')),
        isTrue,
      );

      // Exporting CSV clears popup flag for current alert
      state.logExport('CSV', monthRows.length, devId);
      expect(state.shouldShowRetentionPopup, isFalse);

      // Deleting single sensor reading & filtered sensor history
      final firstReading = monthRows.first;
      final beforeCount = state.readings.length;
      expect((await state.deleteSingleSensorReading(firstReading)).ok, isTrue);
      expect(state.readings.length, beforeCount - 1);

      expect(
        (await state.deleteSensorHistory(
          deviceFilter: devId,
          range: 'all',
        ))
            .ok,
        isTrue,
      );
      expect(
        state.readings.where((r) => r.deviceId == devId),
        isEmpty,
      );

      // Clearing activity logs
      expect(state.logs, isNotEmpty);
      expect(state.clearActivityLogs().ok, isTrue);
      expect(state.logs, isEmpty);
    });
  });

  group('UI Widget Smoke Tests', () {
    testWidgets('Login as Owner and navigate all main tabs cleanly', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = AppState();
      addTearDown(state.dispose);
      await state.init();

      await tester.pumpWidget(KaltaFarmApp(initialState: state));
      await tester.pumpAndSettle();

      // Login screen shows botanical story and login form
      expect(find.text('Selamat datang kembali'), findsOneWidget);
      final textFields = find.byType(TextField);
      await tester.enterText(textFields.at(0), 'owner');
      await tester.enterText(textFields.at(1), 'owner123');
      await tester.pump();
      await tester.ensureVisible(find.text('Masuk ke aplikasi'));
      await tester.tap(find.text('Masuk ke aplikasi'));
      await tester.pumpAndSettle();

      // Dashboard loaded with greeting, profile name, and menu grid
      expect(find.textContaining('Selamat '), findsWidgets);
      expect(find.text('Pemilik Kalta Farm'), findsOneWidget);
      expect(find.text('Menu Utama'), findsOneWidget);
      expect(find.text('Lainnya'), findsOneWidget);
      expect(find.text('Greenhouse Melon 01'), findsWidgets);

      // Navigate tabs
      await tester.tap(find.text('Perangkat').last);
      await tester.pumpAndSettle();
      expect(find.text('Perangkat kebun'), findsOneWidget);

      await tester.tap(find.text('Kontrol').last);
      await tester.pumpAndSettle();
      expect(find.text('Kontrol aktuator'), findsOneWidget);

      await tester.tap(find.text('Riwayat').last);
      await tester.pumpAndSettle();
      expect(find.text('Riwayat sensor'), findsOneWidget);

      await tester.tap(find.text('Menu').last);
      await tester.pumpAndSettle();
      expect(find.text('Menu aplikasi'), findsOneWidget);
      expect(find.text('Pengguna'), findsOneWidget);
    });
  });
}
