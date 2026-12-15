import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/widgets/kalta_card.dart';
import '../core/widgets/menu_grid_tile.dart';
import '../state/app_state_scope.dart';

class MenuScreen extends StatelessWidget {
  const MenuScreen({
    super.key,
    required this.onNavigate,
  });

  final ValueChanged<String> onNavigate;

  @override
  Widget build(BuildContext context) {
    final state = AppStateScope.of(context);

    final operationalItems = <MenuGridItem>[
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
        route: 'calibration-history',
        label: 'Log Kalib.',
        icon: Icons.fact_check_rounded,
        pastelBg: Color(0xFFE3F4E8),
        iconColor: Color(0xFF2C9B63),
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
        route: 'melon-ai',
        label: 'Cek Melon',
        icon: Icons.document_scanner_rounded,
        pastelBg: Color(0xFFE5F6DF),
        iconColor: Color(0xFF2B8A4E),
      ),
    ];

    final accountAndAdminItems = <MenuGridItem>[
      MenuGridItem(
        route: 'notifications',
        label: 'Notifikasi',
        icon: Icons.notifications_rounded,
        pastelBg: const Color(0xFFFFEFE0),
        iconColor: const Color(0xFFE8862B),
        badgeCount: state.unreadNotificationCount,
      ),
      const MenuGridItem(
        route: 'profile',
        label: 'Profil',
        icon: Icons.person_rounded,
        pastelBg: Color(0xFFE6EEFF),
        iconColor: Color(0xFF4D77E5),
      ),
      if (state.isOwner) ...[
        const MenuGridItem(
          route: 'firebase-settings',
          label: 'Firebase',
          icon: Icons.cloud_sync_rounded,
          pastelBg: Color(0xFFFFF0D9),
          iconColor: Color(0xFFE08B1B),
        ),
        const MenuGridItem(
          route: 'wifi-settings',
          label: 'WiFi Alat',
          icon: Icons.wifi_rounded,
          pastelBg: Color(0xFFE0F7F0),
          iconColor: Color(0xFF168A6E),
        ),
        const MenuGridItem(
          route: 'web-ota',
          label: 'Web OTA',
          icon: Icons.system_update_alt_rounded,
          pastelBg: Color(0xFFE3F5FF),
          iconColor: Color(0xFF1E96D9),
        ),
        const MenuGridItem(
          route: 'users',
          label: 'Pengguna',
          icon: Icons.group_rounded,
          pastelBg: Color(0xFFF3E4FF),
          iconColor: Color(0xFF9456E5),
        ),
        const MenuGridItem(
          route: 'device-form',
          label: 'Tambah Alat',
          icon: Icons.add_box_rounded,
          pastelBg: Color(0xFFDDF7E8),
          iconColor: Color(0xFF22AD6A),
        ),
      ],
    ];

    final syncConnected = state.firebaseEnabled && state.firebaseConnected;
    final syncLabel = state.firebaseEnabled
        ? (syncConnected
            ? 'Terhubung ke Firebase RTDB'
            : 'Menghubungkan ke Firebase...')
        : 'Mode simulasi lokal aktif';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const KaltaPageHeader(
          title: 'Menu aplikasi',
          subtitle: 'Pilih fitur Smart Autodosing Kalta Dose.',
        ),
        const SizedBox(height: 14),

        // Clean compact connection status pill
        InkWell(
          onTap: state.isOwner ? () => onNavigate('firebase-settings') : null,
          borderRadius: BorderRadius.circular(14),
          child: KaltaCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: syncConnected
                        ? const Color(0xFF22AD6A)
                        : (state.firebaseEnabled
                            ? const Color(0xFFE59A24)
                            : const Color(0xFF5D6DE6)),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    syncLabel,
                    style: AppFonts.dmSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                if (state.isOwner)
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: AppColors.muted,
                  ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 22),

        Text(
          'Operasional & Monitoring',
          style: AppFonts.manrope(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 12),
        KaltaMenuGrid(
          items: operationalItems,
          onSelect: onNavigate,
        ),

        const SizedBox(height: 22),

        Text(
          state.isOwner ? 'Akun & Administrasi Owner' : 'Akun & Informasi',
          style: AppFonts.manrope(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: AppColors.ink,
          ),
        ),
        const SizedBox(height: 12),
        KaltaMenuGrid(
          items: accountAndAdminItems,
          onSelect: onNavigate,
        ),
      ],
    );
  }
}
