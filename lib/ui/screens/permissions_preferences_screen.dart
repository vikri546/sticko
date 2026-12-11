import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sticker_flutter/services/app_permission_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

/// Permissions & Preferences screen restyled to match the Stitch monochrome system.
///
/// Inactive permissions directly invoke the device's native OS permission modal
/// (no custom bottom sheet), and `WidgetsBindingObserver` keeps statuses synced
/// automatically whenever the user returns from system settings.
class PermissionsPreferencesScreen extends StatefulWidget {
  final AppPermissionService? permissionService;

  const PermissionsPreferencesScreen({
    super.key,
    this.permissionService,
  });

  static Route<void> route({AppPermissionService? permissionService}) {
    return MaterialPageRoute<void>(
      builder: (_) => PermissionsPreferencesScreen(
        permissionService: permissionService,
      ),
    );
  }

  @override
  State<PermissionsPreferencesScreen> createState() =>
      _PermissionsPreferencesScreenState();
}

class _PermissionsPreferencesScreenState
    extends State<PermissionsPreferencesScreen> with WidgetsBindingObserver {
  late final AppPermissionService _permissionService;

  PermissionStatus _cameraStatus = PermissionStatus.denied;
  PermissionStatus _galleryStatus = PermissionStatus.denied;
  PermissionStatus _notificationStatus = PermissionStatus.denied;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _permissionService = widget.permissionService ?? AppPermissionService();
    WidgetsBinding.instance.addObserver(this);
    _refreshPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissions();
    }
  }

  Future<void> _refreshPermissions() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final cam = await _permissionService.checkCameraStatus();
      final gal = await _permissionService.checkGalleryStatus();
      final notif = await _permissionService.checkNotificationStatus();
      if (mounted) {
        setState(() {
          _cameraStatus = cam;
          _galleryStatus = gal;
          _notificationStatus = notif;
        });
      }
    } catch (e) {
      debugPrint('Error refreshing permissions: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handlePermissionTap({
    required AppPermissionType type,
    required String permissionName,
    required PermissionStatus currentStatus,
  }) async {
    if (_isGranted(currentStatus)) {
      _showDeactivationDialog(permissionName);
      return;
    }

    // Trigger native OS permission dialog directly (no custom bottom modal)
    await _permissionService.requestNativePermission(
      type,
      openSettingsIfPermanentlyDenied: true,
    );
    await _refreshPermissions();
  }

  void _showDeactivationDialog(String permissionName) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Nonaktifkan Izin $permissionName'),
        content: const Text(
          'Izin aplikasi yang sudah aktif hanya dapat dinonaktifkan melalui Setelan Aplikasi perangkat demi keamanan sistem.\n\nBuka Setelan Aplikasi sekarang?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _permissionService.openSettings();
              await _refreshPermissions();
            },
            child: const Text('Buka Setelan'),
          ),
        ],
      ),
    );
  }

  bool _isGranted(PermissionStatus status) =>
      status.isGranted || status.isLimited;

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        child: Column(
          children: [
            StickoSubPageHeader(
              title: 'Perizinan & Preferensi',
              subtitle: 'Izin akses perangkat',
              trailing: IconButton(
                onPressed: _isLoading ? null : _refreshPermissions,
                icon: _isLoading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(Icons.refresh_rounded, color: c.onSurface),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  StickoTheme.pageHorizontalMargin,
                  4,
                  StickoTheme.pageHorizontalMargin,
                  32,
                ),
                children: [
                  Text(
                    'Akses Perangkat',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 10),
                  StickoCard(
                    showShadow: false,
                    child: Column(
                      children: [
                        _buildPermissionRow(
                          c: c,
                          rowKey: const Key('permission_gallery_row'),
                          icon: Icons.photo_library_outlined,
                          title: 'Galeri & Media',
                          subtitle: 'Memilih foto, GIF & video untuk stiker',
                          granted: _isGranted(_galleryStatus),
                          onTap: () => _handlePermissionTap(
                            type: AppPermissionType.gallery,
                            permissionName: 'Galeri',
                            currentStatus: _galleryStatus,
                          ),
                        ),
                        const StickoDivider(),
                        _buildPermissionRow(
                          c: c,
                          rowKey: const Key('permission_camera_row'),
                          icon: Icons.camera_alt_outlined,
                          title: 'Kamera',
                          subtitle: 'Ambil foto langsung untuk dijadikan stiker',
                          granted: _isGranted(_cameraStatus),
                          onTap: () => _handlePermissionTap(
                            type: AppPermissionType.camera,
                            permissionName: 'Kamera',
                            currentStatus: _cameraStatus,
                          ),
                        ),
                        const StickoDivider(),
                        _buildPermissionRow(
                          c: c,
                          rowKey: const Key('permission_notification_row'),
                          icon: Icons.notifications_outlined,
                          title: 'Notifikasi Pembaruan',
                          subtitle: 'Tampilkan info rilis APK di bilah status',
                          granted: _isGranted(_notificationStatus),
                          onTap: () => _handlePermissionTap(
                            type: AppPermissionType.notification,
                            permissionName: 'Notifikasi',
                            currentStatus: _notificationStatus,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPermissionRow({
    required StickoColors c,
    required Key rowKey,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool granted,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: rowKey,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: granted ? c.primary : c.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: granted ? c.onPrimary : c.onSurface,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: c.onSurface,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: c.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: granted ? c.secondaryFixed : c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(999),
                  border: granted
                      ? null
                      : Border.all(color: c.outlineVariant.withAlpha(110)),
                ),
                child: Text(
                  granted ? 'Aktif' : 'Izinkan',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: granted ? c.onSecondaryFixed : c.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
