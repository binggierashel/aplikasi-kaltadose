import 'package:material_ui/material_ui.dart';

import '../core/theme/app_theme.dart';
import '../core/utils/formatters.dart';
import '../core/widgets/brand_mark.dart';
import '../core/widgets/notice_banner.dart';
import '../state/app_state_scope.dart';
import 'activity_screen.dart';
import 'calibration_history_screen.dart';
import 'calibration_tds_screen.dart';
import 'control_screen.dart';
import 'dashboard_screen.dart';
import 'device_detail_screen.dart';
import 'device_form_screen.dart';
import 'devices_screen.dart';
import 'firebase_settings_screen.dart';
import 'history_screen.dart';
import 'maintenance_screen.dart';
import 'melon_ai_screen.dart';
import 'menu_screen.dart';
import 'notifications_screen.dart';
import 'password_screen.dart';
import 'profile_edit_screen.dart';
import 'profile_screen.dart';
import 'thresholds_screen.dart';
import 'user_form_screen.dart';
import 'users_screen.dart';
import 'web_ota_screen.dart';
import 'wifi_settings_screen.dart';

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  final _scrollController = ScrollController();

  String _page = 'dashboard';
  String? _editingDeviceId;
  int? _editingUserId;
  String _historyInitialRange = 'day';
  String? _historyInitialDeviceId;
  bool _retentionDialogOpen = false;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  static const _ownerOnlyPages = [
    'users',
    'user-form',
    'device-form',
    'firebase-settings',
    'wifi-settings',
    'web-ota',
  ];

  void _go(String next, {String? editDeviceId, int? editUserId}) {
    final state = AppStateScope.read(context);
    if (!state.isOwner && _ownerOnlyPages.contains(next)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Halaman ini hanya untuk Owner.')),
      );
      return;
    }

    setState(() {
      _page = next;
      _editingDeviceId = editDeviceId;
      _editingUserId = editUserId;
    });

    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  int get _activeTabIndex {
    return switch (_page) {
      'dashboard' => 0,
      'devices' || 'detail' || 'device-form' => 1,
      'control' => 2,
      'history' => 3,
      _ => 4,
    };
  }

  Widget _buildBody() {
    final state = AppStateScope.of(context);
    // Guard if role switched while on an Owner-only screen
    if (!state.isOwner && _ownerOnlyPages.contains(_page)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _go('dashboard');
      });
    }

    return switch (_page) {
      'dashboard' => DashboardScreen(
          onNavigate: _go,
          onOpenDetail: () => _go('detail'),
          onOpenHistory: () => _go('history'),
          onOpenControl: () => _go('control'),
        ),
      'devices' => DevicesScreen(
          onSelectAndGoDashboard: (id) {
            state.selectDevice(id);
            _go('dashboard');
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Perangkat dipilih')),
            );
          },
          onOpenDetail: (id) {
            state.selectDevice(id);
            _go('detail');
          },
          onAddDevice: () => _go('device-form'),
          onEditDevice: (id) => _go('device-form', editDeviceId: id),
        ),
      'detail' => DeviceDetailScreen(
          onBack: () => _go('devices'),
          onEditDevice: (id) => _go('device-form', editDeviceId: id),
          onOpenDashboard: () => _go('dashboard'),
          onOpenControl: () => _go('control'),
          onOpenThresholds: () => _go('thresholds'),
          onOpenMaintenance: () => _go('maintenance'),
          onOpenWifiSettings: () => _go('wifi-settings'),
          onOpenWebOta: () => _go('web-ota'),
          onDeleted: () => _go('devices'),
        ),
      'wifi-settings' => WifiSettingsScreen(
          onBack: () => _go('menu'),
        ),
      'web-ota' => WebOtaScreen(
          onBack: () => _go('menu'),
        ),
      'melon-ai' => MelonAiScreen(
          onBack: () => _go('menu'),
        ),
      'firebase-settings' => FirebaseSettingsScreen(
          onBack: () => _go('menu'),
        ),
      'device-form' => DeviceFormScreen(
          key: ValueKey('dev-form-${_editingDeviceId ?? 'new'}'),
          editingDeviceId: _editingDeviceId,
          onBack: () => _go('devices'),
          onSaved: () => _go('devices'),
        ),
      'control' => ControlScreen(
          onOpenThresholds: () => _go('thresholds'),
        ),
      'thresholds' => ThresholdsScreen(
          onCancel: () => _go('dashboard'),
        ),
      'maintenance' => MaintenanceScreen(
          onOpenCalibrationTds: () => _go('calibration-tds'),
          onOpenCalibrationHistory: () => _go('calibration-history'),
        ),
      'calibration-tds' => CalibrationTdsScreen(
          onBack: () => _go('maintenance'),
        ),
      'calibration-history' => CalibrationHistoryScreen(
          onBack: () => _go('maintenance'),
        ),
      'history' => HistoryScreen(
          key: ValueKey('hist-$_historyInitialRange-${_historyInitialDeviceId ?? 'all'}'),
          initialRange: _historyInitialRange,
          initialDeviceId: _historyInitialDeviceId,
        ),
      'notifications' => NotificationsScreen(
          onOpenDeviceDetail: (id) {
            state.selectDevice(id);
            _go('detail');
          },
        ),
      'activity' => const ActivityScreen(),
      'users' => UsersScreen(
          onAddUser: () => _go('user-form'),
          onEditUser: (id) => _go('user-form', editUserId: id),
        ),
      'user-form' => UserFormScreen(
          key: ValueKey('user-form-${_editingUserId ?? 'new'}'),
          editingUserId: _editingUserId,
          onBack: () => _go('users'),
          onSaved: () => _go(state.isOwner ? 'users' : 'dashboard'),
        ),
      'profile' => ProfileScreen(
          onEditProfile: () => _go('profile-edit'),
          onChangePassword: () => _go('password'),
          onRoleSwitched: () => _go('dashboard'),
        ),
      'profile-edit' => ProfileEditScreen(
          onBack: () => _go('profile'),
          onSaved: () => _go('profile'),
        ),
      'password' => PasswordScreen(
          onBack: () => _go('profile'),
          onSaved: () => _go('profile'),
        ),
      'menu' => MenuScreen(
          onNavigate: (route) => _go(route),
        ),
      _ => DashboardScreen(
          onNavigate: _go,
          onOpenDetail: () => _go('detail'),
          onOpenHistory: () => _go('history'),
          onOpenControl: () => _go('control'),
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = AppStateScope.of(context);
    final user = state.currentUser;
    if (user == null) return const SizedBox.shrink();

    if (state.shouldShowRetentionPopup && !_retentionDialogOpen) {
      final alert = state.activeRetentionAlert!;
      _retentionDialogOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await showDialog<void>(
          context: context,
          barrierColor: const Color(0x66142C28),
          builder: (ctx) => AlertDialog(
            backgroundColor: AppColors.white,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: AppColors.line),
            ),
            title: Row(
              children: [
                Icon(
                  Icons.warning_amber_rounded,
                  color: alert.daysRemaining <= 1
                      ? AppColors.red
                      : AppColors.warningText,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    alert.isAtLimit
                        ? 'Data Mencapai 30 Hari'
                        : 'Data Mendekati 30 Hari',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
              ],
            ),
            content: Text(
              'Arsip data sensor ${alert.deviceName} sejak ${AppFormatters.dateIso(alert.oldestDate)} '
              'sudah mencapai ${alert.spanDays} dari 30 hari (sisa ${alert.daysRemaining} hari sebelum data terlama terhapus otomatis).\n\n'
              'Silakan unduh file CSV di menu Riwayat untuk menyimpan cadangan data Anda.',
              style: const TextStyle(fontSize: 13, height: 1.5, color: AppColors.ink),
            ),
            actions: [
              TextButton(
                onPressed: () {
                  state.dismissRetentionAlert();
                  Navigator.of(ctx).pop();
                },
                child: const Text('Nanti'),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  state.dismissRetentionAlert();
                  Navigator.of(ctx).pop();
                  setState(() {
                    _historyInitialRange = 'month';
                    _historyInitialDeviceId = alert.deviceId;
                  });
                  _go('history');
                },
                icon: const Icon(Icons.download_rounded, size: 16),
                label: const Text('Buka & Unduh CSV'),
              ),
            ],
          ),
        );
        if (mounted) {
          _retentionDialogOpen = false;
        }
      });
    }

    final maintenanceDevices = state.maintenanceDevices;

    return PopScope(
      canPop: _page == 'dashboard',
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_page == 'calibration-tds' || _page == 'calibration-history') {
          _go('maintenance');
        } else if (_page == 'detail' || _page == 'device-form') {
          _go('devices');
        } else if (_page == 'user-form') {
          _go('users');
        } else if (_page == 'profile-edit' || _page == 'password') {
          _go('profile');
        } else {
          _go('dashboard');
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.paper,
        appBar: _page == 'dashboard'
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(68),
                child: Container(
                  decoration: const BoxDecoration(
                    color: AppColors.white,
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.cardShadow,
                        blurRadius: 12,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => _go('dashboard'),
                              child: const KaltaFarmBrand(
                                iconSize: 32,
                                fontSize: 18.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Notification bell
                          InkWell(
                            onTap: () => _go('notifications'),
                            borderRadius: BorderRadius.circular(22),
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: const BoxDecoration(
                                color: AppColors.paper,
                                shape: BoxShape.circle,
                              ),
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  const Icon(
                                    Icons.notifications_none_rounded,
                                    size: 20,
                                    color: AppColors.ink,
                                  ),
                                  if (state.unreadNotificationCount > 0)
                                    Positioned(
                                      right: 9,
                                      top: 9,
                                      child: Container(
                                        width: 7.5,
                                        height: 7.5,
                                        decoration: const BoxDecoration(
                                          color: Color(0xFFEF5A5A),
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          // Avatar pill
                          InkWell(
                            onTap: () => _go('profile'),
                            borderRadius: BorderRadius.circular(22),
                            child: CircleAvatar(
                              radius: 20,
                              backgroundColor: AppColors.avatarBg,
                              child: Text(
                                AppFormatters.initials(user.name),
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.forest,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        body: SafeArea(
          top: _page == 'dashboard',
          bottom: false,
          child: SingleChildScrollView(
            controller: _scrollController,
            padding: EdgeInsets.fromLTRB(
              20,
              _page == 'dashboard' ? 16 : 20,
              20,
              32,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (state.isPhoneOffline)
                  _PhoneOfflineBanner(
                    onRetry: () async {
                      final online = await state.checkPhoneConnectivity();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              online
                                  ? 'Koneksi internet tersambung kembali.'
                                  : 'Masih tidak ada koneksi internet.',
                            ),
                          ),
                        );
                      }
                    },
                  ),
                if (maintenanceDevices.isNotEmpty && _page != 'dashboard')
                  MaintenanceGlobalBanner(
                    deviceNames: maintenanceDevices.map((d) => d.name).toList(),
                    onOpenMaintenance: () {
                      state.selectDevice(maintenanceDevices.first.id);
                      _go('maintenance');
                    },
                  ),
                _buildBody(),
              ],
            ),
          ),
        ),
        bottomNavigationBar: Container(
          decoration: const BoxDecoration(
            color: AppColors.white,
            boxShadow: [
              BoxShadow(
                color: Color(0x0E152A26),
                blurRadius: 18,
                offset: Offset(0, -4),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _NavTabButton(
                    icon: Icons.home_outlined,
                    activeIcon: Icons.home_rounded,
                    label: 'Beranda',
                    active: _activeTabIndex == 0,
                    onTap: () => _go('dashboard'),
                  ),
                  _NavTabButton(
                    icon: Icons.memory_outlined,
                    activeIcon: Icons.memory_rounded,
                    label: 'Perangkat',
                    active: _activeTabIndex == 1,
                    onTap: () => _go('devices'),
                  ),
                  _NavTabButton(
                    icon: Icons.tune_outlined,
                    activeIcon: Icons.tune_rounded,
                    label: 'Kontrol',
                    active: _activeTabIndex == 2,
                    onTap: () => _go('control'),
                  ),
                  _NavTabButton(
                    icon: Icons.show_chart_rounded,
                    activeIcon: Icons.show_chart_rounded,
                    label: 'Riwayat',
                    active: _activeTabIndex == 3,
                    onTap: () => _go('history'),
                  ),
                  _NavTabButton(
                    icon: Icons.grid_view_outlined,
                    activeIcon: Icons.grid_view_rounded,
                    label: 'Menu',
                    active: _activeTabIndex == 4,
                    onTap: () => _go('menu'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PhoneOfflineBanner extends StatelessWidget {
  const _PhoneOfflineBanner({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.redBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.red.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              Icons.wifi_off_rounded,
              size: 20,
              color: AppColors.red,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tidak ada koneksi internet',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.red,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'HP Anda sedang offline. Periksa WiFi atau data seluler agar data sensor dan kontrol dapat tersinkronisasi.',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.45,
                    color: AppColors.ink,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.red,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Coba lagi',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavTabButton extends StatelessWidget {
  const _NavTabButton({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          margin: const EdgeInsets.symmetric(horizontal: 1),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
          decoration: BoxDecoration(
            color: active ? AppColors.mint : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                active ? activeIcon : icon,
                size: 21,
                color: active ? AppColors.forest : AppColors.muted,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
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
