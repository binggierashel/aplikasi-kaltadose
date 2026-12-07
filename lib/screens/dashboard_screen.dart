import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/widgets/kalta_card.dart';
import '../core/widgets/menu_grid_tile.dart';
import '../core/widgets/notice_banner.dart';
import '../core/widgets/sensor_line_chart.dart';
import '../core/widgets/status_badge.dart';
import '../models/device_model.dart';
import '../models/sensor_reading.dart';
import '../models/user_model.dart';
import '../state/app_state_scope.dart';

class DashboardScreen extends StatelessWidget {
  const DashboardScreen({
    super.key,
    required this.onNavigate,
    required this.onOpenDetail,
    required this.onOpenHistory,
    required this.onOpenControl,
  });

  final ValueChanged<String> onNavigate;
  final VoidCallback onOpenDetail;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenControl;

  IconData _greetingIcon() {
    final hour = DateTime.now().hour;
    if (hour >= 4 && hour < 11) return Icons.wb_twilight_rounded;
    if (hour >= 11 && hour < 15) return Icons.wb_sunny_rounded;
    if (hour >= 15 && hour < 18) return Icons.wb_cloudy_outlined;
    return Icons.nights_stay_rounded;
  }

  Color _greetingIconColor() {
    final hour = DateTime.now().hour;
    if (hour >= 4 && hour < 18) return const Color(0xFFE59A24);
    return const Color(0xFF6373E6);
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateScope.of(context);
    final user = state.currentUser;
    final device = state.selectedDevice;

    final menuItems = <MenuGridItem>[
      const MenuGridItem(
        route: 'devices',
        label: 'Perangkat',
        icon: Icons.memory_rounded,
        pastelBg: Color(0xFFDDF7E8),
        iconColor: Color(0xFF22AD6A),
      ),
      const MenuGridItem(
        route: 'control',
        label: 'Kontrol',
        icon: Icons.tune_rounded,
        pastelBg: Color(0xFFDEF2FF),
        iconColor: Color(0xFF2495E0),
      ),
      const MenuGridItem(
        route: 'thresholds',
        label: 'Setpoint',
        icon: Icons.water_drop_rounded,
        pastelBg: Color(0xFFFFF2CC),
        iconColor: Color(0xFFE09812),
      ),
      const MenuGridItem(
        route: 'calibration-tds',
        label: 'Kalibrasi',
        icon: Icons.science_rounded,
        pastelBg: Color(0xFFEEE2FF),
        iconColor: Color(0xFF8C56E8),
      ),
      const MenuGridItem(
        route: 'maintenance',
        label: 'Perawatan',
        icon: Icons.build_rounded,
        pastelBg: Color(0xFFFFE7E4),
        iconColor: Color(0xFFEB6259),
      ),
      const MenuGridItem(
        route: 'history',
        label: 'Riwayat',
        icon: Icons.show_chart_rounded,
        pastelBg: Color(0xFFE3E8FF),
        iconColor: Color(0xFF5D6DE6),
      ),
      const MenuGridItem(
        route: 'activity',
        label: 'Aktivitas',
        icon: Icons.receipt_long_rounded,
        pastelBg: Color(0xFFDBF5F3),
        iconColor: Color(0xFF14A39A),
      ),
      const MenuGridItem(
        route: 'menu',
        label: 'Lainnya',
        icon: Icons.grid_view_rounded,
        pastelBg: Color(0xFFFAD1CF),
        iconColor: Color(0xFFF26B68),
        isMoreGrid: true,
      ),
    ];

    final deviceReadings = device == null
        ? const <SensorReading>[]
        : state.readings.where((r) => r.deviceId == device.id).toList();
    final chartRows = deviceReadings.length > 12
        ? deviceReadings.sublist(deviceReadings.length - 12)
        : deviceReadings;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Clean Greeting + Profile Name Header
        if (user != null)
          _GreetingProfileHeader(
            greeting: AppFormatters.greeting(),
            greetingIcon: _greetingIcon(),
            greetingIconColor: _greetingIconColor(),
            user: user,
            unreadCount: state.unreadNotificationCount,
            onOpenProfile: () => onNavigate('profile'),
            onOpenNotifications: () => onNavigate('notifications'),
          ),

        const SizedBox(height: 18),

        // Compact Greenhouse Status Card
        if (device == null)
          const KaltaEmptyState(
            title: 'Belum ada perangkat',
            message:
                'Owner dapat menambahkan perangkat melalui menu Perangkat.',
          )
        else ...[
          _CompactDeviceHero(
            devices: state.devices,
            device: device,
            onSelectDevice: state.selectDevice,
            onOpenDetail: onOpenDetail,
          ),

          if (state.maintenanceDevices.isNotEmpty) ...[
            const SizedBox(height: 12),
            InkWell(
              onTap: () {
                state.selectDevice(state.maintenanceDevices.first.id);
                onNavigate('maintenance');
              },
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: AppColors.warningBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.warningBorder.withValues(alpha: 0.7),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.lock_outline_rounded,
                      size: 16,
                      color: AppColors.warningText,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        'Mode perawatan aktif (${state.maintenanceDevices.map((d) => d.name).join(', ')})',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.warningText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Text(
                      'Buka',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.warningText,
                      ),
                    ),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: AppColors.warningText,
                    ),
                  ],
                ),
              ),
            ),
          ],

          if (!device.online) ...[
            const SizedBox(height: 12),
            const NoticeBanner(
              text:
                  'Perangkat offline. Menampilkan data terakhir; kontrol dinonaktifkan sementara.',
              tone: NoticeTone.warning,
            ),
          ],

          if (device.online && device.isWaterLow) ...[
            const SizedBox(height: 12),
            const NoticeBanner(
              text:
                  'Level air tandon habis. Pompa autodosing dinonaktifkan sementara untuk proteksi.',
              tone: NoticeTone.error,
            ),
          ],

          if (state.activeRetentionAlert != null) ...[
            const SizedBox(height: 12),
            InkWell(
              onTap: onOpenHistory,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: state.activeRetentionAlert!.daysRemaining <= 1
                      ? AppColors.redBg
                      : AppColors.warningBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.storage_rounded,
                      size: 16,
                      color: state.activeRetentionAlert!.daysRemaining <= 1
                          ? AppColors.red
                          : AppColors.warningText,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        'Arsip data ${state.activeRetentionAlert!.spanDays}/30 hari (sisa ${state.activeRetentionAlert!.daysRemaining} hari) — segera unduh CSV',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: state.activeRetentionAlert!.daysRemaining <= 1
                              ? AppColors.red
                              : AppColors.warningText,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Unduh CSV',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: state.activeRetentionAlert!.daysRemaining <= 1
                            ? AppColors.red
                            : AppColors.warningText,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: state.activeRetentionAlert!.daysRemaining <= 1
                          ? AppColors.red
                          : AppColors.warningText,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],

        const SizedBox(height: 22),

        // Menu Utama Grid (Clean 4-column rounded square tiles)
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Menu Utama',
              style: AppFonts.manrope(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                color: AppColors.ink,
              ),
            ),
            Text(
              'Kalta Dose',
              style: AppFonts.dmSans(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppColors.muted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),

        KaltaMenuGrid(
          items: menuItems,
          onSelect: onNavigate,
        ),

        if (device != null) ...[
          const SizedBox(height: 22),

          // Compact Actuator Status Overview
          KaltaCard(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Status Aktuator',
                        style: AppFonts.manrope(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                    ),
                    InkWell(
                      onTap: onOpenControl,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Atur',
                              style: AppFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.green,
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: AppColors.green,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _ActuatorPillTile(
                        name: IoTDevice.actuatorNames[0],
                        active: device.actuators[0],
                        isPump: true,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ActuatorPillTile(
                        name: IoTDevice.actuatorNames[1],
                        active: device.actuators[1],
                        isPump: true,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _ActuatorPillTile(
                        name: IoTDevice.actuatorNames[2],
                        active: device.actuators[2],
                        isPump: false,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ActuatorPillTile(
                        name: IoTDevice.actuatorNames[3],
                        active: device.actuators[3],
                        isPump: false,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Clean Nutrient Chart Card
          KaltaCard(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Perjalanan Nutrisi',
                            style: AppFonts.manrope(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '12 pembacaan terakhir · Target ${AppFormatters.integer(device.limits.targetPpm)} ppm',
                            style: AppFonts.dmSans(
                              fontSize: 11.5,
                              color: AppColors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    InkWell(
                      onTap: onOpenHistory,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Riwayat',
                              style: AppFonts.dmSans(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.green,
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: AppColors.green,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                SensorLineChart(
                  readings: chartRows,
                  metric: SensorMetricType.ppm,
                  height: 165,
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _GreetingProfileHeader extends StatelessWidget {
  const _GreetingProfileHeader({
    required this.greeting,
    required this.greetingIcon,
    required this.greetingIconColor,
    required this.user,
    required this.unreadCount,
    required this.onOpenProfile,
    required this.onOpenNotifications,
  });

  final String greeting;
  final IconData greetingIcon;
  final Color greetingIconColor;
  final AppUser user;
  final int unreadCount;
  final VoidCallback onOpenProfile;
  final VoidCallback onOpenNotifications;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: onOpenProfile,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(
                          color: AppColors.cardShadow,
                          blurRadius: 12,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(3),
                    child: CircleAvatar(
                      backgroundColor: AppColors.avatarBg,
                      child: Text(
                        AppFormatters.initials(user.name),
                        style: AppFonts.manrope(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.forest,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              greetingIcon,
                              size: 14,
                              color: greetingIconColor,
                            ),
                            const SizedBox(width: 5),
                            Text(
                              '$greeting,',
                              style: AppFonts.dmSans(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: AppColors.muted,
                                height: 1.2,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                user.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppFonts.manrope(
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.4,
                                  color: AppColors.ink,
                                  height: 1.2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 7),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: user.isOwner
                                    ? const Color(0xFFE6EFFA)
                                    : AppColors.mint,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                user.role.label,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: user.isOwner
                                      ? AppColors.blue
                                      : AppColors.green,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Container(
          width: 44,
          height: 44,
          decoration: const BoxDecoration(
            color: AppColors.white,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: AppColors.cardShadow,
                blurRadius: 12,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              onTap: onOpenNotifications,
              customBorder: const CircleBorder(),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  const Icon(
                    Icons.notifications_none_rounded,
                    size: 21,
                    color: AppColors.ink,
                  ),
                  if (unreadCount > 0)
                    Positioned(
                      right: 10,
                      top: 10,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF5A5A),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppColors.white,
                            width: 1.3,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CompactDeviceHero extends StatelessWidget {
  const _CompactDeviceHero({
    required this.devices,
    required this.device,
    required this.onSelectDevice,
    required this.onOpenDetail,
  });

  final List<IoTDevice> devices;
  final IoTDevice device;
  final ValueChanged<String> onSelectDevice;
  final VoidCallback onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final safeValue = devices.any((d) => d.id == device.id)
        ? device.id
        : devices.first.id;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppColors.forestLight, AppColors.forest],
        ),
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [
          BoxShadow(
            color: Color(0x22164F43),
            blurRadius: 20,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top row: Device switcher + Online badge
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: safeValue,
                      isExpanded: true,
                      isDense: true,
                      dropdownColor: AppColors.forest,
                      icon: const Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: AppColors.white,
                      ),
                      style: AppFonts.manrope(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.white,
                      ),
                      items: devices
                          .map(
                            (d) => DropdownMenuItem<String>(
                              value: d.id,
                              child: Text(
                                d.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) onSelectDevice(value);
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              StatusBadge(
                label: device.online ? 'Online' : 'Offline',
                tone: device.online
                    ? BadgeTone.heroOnline
                    : BadgeTone.heroOffline,
                showDot: true,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Location + Mode + Detail link
          Row(
            children: [
              Expanded(
                child: Text(
                  '${device.location} · Mode ${device.mode.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFFCDE2D8),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              InkWell(
                onTap: onOpenDetail,
                borderRadius: BorderRadius.circular(8),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Detail',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.lime,
                        ),
                      ),
                      SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 15,
                        color: AppColors.lime,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          // 3 Clean Inline Sensor Metrics
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.11),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _HeroMiniMetric(
                    label: 'Nutrisi / TDS',
                    value: device.online || device.ppm > 0
                        ? AppFormatters.integer(device.ppm)
                        : '—',
                    unit: 'ppm',
                    highlightColor: device.isPpmLow || device.isPpmHigh
                        ? const Color(0xFFFFD384)
                        : AppColors.white,
                  ),
                ),
                Container(
                  width: 1,
                  height: 32,
                  color: Colors.white.withValues(alpha: 0.18),
                ),
                Expanded(
                  child: _HeroMiniMetric(
                    label: 'Suhu Air',
                    value: device.online || device.temp > 0
                        ? AppFormatters.decimal(device.temp)
                        : '—',
                    unit: '°C',
                  ),
                ),
                Container(
                  width: 1,
                  height: 32,
                  color: Colors.white.withValues(alpha: 0.18),
                ),
                Expanded(
                  child: _HeroMiniMetric(
                    label: 'Tandon',
                    value: device.isWaterLow ? 'Habis' : 'Penuh',
                    unit: '',
                    highlightColor: device.isWaterLow
                        ? const Color(0xFFFFA8A5)
                        : AppColors.lime,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroMiniMetric extends StatelessWidget {
  const _HeroMiniMetric({
    required this.label,
    required this.value,
    required this.unit,
    this.highlightColor = AppColors.white,
  });

  final String label;
  final String value;
  final String unit;
  final Color highlightColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 10.5,
            color: Color(0xFFC6DDD3),
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppFonts.manrope(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: highlightColor,
                ),
              ),
            ),
            if (unit.isNotEmpty) ...[
              const SizedBox(width: 2.5),
              Text(
                unit,
                style: const TextStyle(
                  fontSize: 10,
                  color: Color(0xFFD0E5DB),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _ActuatorPillTile extends StatelessWidget {
  const _ActuatorPillTile({
    required this.name,
    required this.active,
    required this.isPump,
  });

  final String name;
  final bool active;
  final bool isPump;

  @override
  Widget build(BuildContext context) {
    final statusLabel = active
        ? (isPump ? 'Menyala' : 'Terbuka')
        : (isPump ? 'Mati' : 'Tertutup');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: active ? AppColors.mint : AppColors.paper,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: active ? AppColors.green : const Color(0xFFB5C3BF),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: active ? AppColors.green : AppColors.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
