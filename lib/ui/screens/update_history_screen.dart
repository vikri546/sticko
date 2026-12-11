import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/services/app_update_notification_service.dart';
import 'package:sticker_flutter/services/app_update_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';

/// Update History screen matching `riwayat_update_polos_stickers/code.html`.
class UpdateHistoryScreen extends StatefulWidget {
  const UpdateHistoryScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(
      builder: (_) => const UpdateHistoryScreen(),
    );
  }

  @override
  State<UpdateHistoryScreen> createState() => _UpdateHistoryScreenState();
}

class _UpdateHistoryScreenState extends State<UpdateHistoryScreen> {
  String _currentAppVersion = AppUpdateService.defaultCurrentVersion;
  bool _isCheckingUpdate = false;
  final List<AppVersionRelease> _releases =
      AppUpdateService.defaultVersionHistory;

  @override
  void initState() {
    super.initState();
    AppUpdateService.getCurrentAppVersion().then((ver) {
      if (mounted && ver != _currentAppVersion) {
        setState(() => _currentAppVersion = ver);
      }
    });
  }

  Future<void> _checkForUpdate() async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);
    await AppUpdateNotificationService().ensurePermissionGranted();
    final updateInfo = await AppUpdateService.checkRemoteUpdate(
      showStatusBarNotification: true,
    );

    if (!mounted) return;
    setState(() => _isCheckingUpdate = false);

    if (updateInfo != null && updateInfo.hasUpdate) {
      await AppUpdateService.showUpdateDialog(context, updateInfo);
    } else {
      AppNotification.show(
        context,
        message: 'Sticko v$_currentAppVersion sudah versi terbaru',
        isSuccess: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final latestDate =
        _releases.isNotEmpty ? _releases.first.releaseDate : '-';

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        child: Column(
          children: [
            const StickoSubPageHeader(
              title: 'Riwayat Update',
              subtitle: 'Catatan rilis versi',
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
                  // 1. Current Installed Version Card (tap to check update)
                  StickoCard(
                    showShadow: false,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: _isCheckingUpdate ? null : _checkForUpdate,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(
                            children: [
                              const StickoBrandLogo(
                                size: 44,
                                borderRadius: 12,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Sticko v$_currentAppVersion',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: c.onSurface,
                                      ),
                                    ),
                                    Text(
                                      'Build Stabil • $latestDate',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 12,
                                        color: c.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              _isCheckingUpdate
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.secondaryContainer,
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        'Terbaru',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: c.onSecondaryContainer,
                                        ),
                                      ),
                                    ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  // 2. Catatan Pembaruan
                  Text(
                    'Catatan Pembaruan',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),

                  for (int i = 0; i < _releases.length; i++) ...[
                    _buildReleaseCard(_releases[i], c),
                    if (i < _releases.length - 1) const SizedBox(height: 12),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReleaseCard(AppVersionRelease release, StickoColors c) {
    return StickoCard(
      showShadow: false,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text(
                    'Versi ${release.version}',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: c.onSurface,
                    ),
                  ),
                  if (release.isLatest) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: c.primary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Aktif',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: c.onPrimary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              Text(
                release.releaseDate,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  color: c.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const StickoDivider(),
          const SizedBox(height: 10),
          for (final feat in release.features)
            _buildBullet(Icons.add_circle_outline_rounded, feat, c),
          for (final fix in release.bugFixes)
            _buildBullet(Icons.build_outlined, fix, c),
        ],
      ),
    );
  }

  Widget _buildBullet(IconData icon, String text, StickoColors c) {
    final clean = text.trim().replaceFirst(RegExp(r'^[-•*]\s*'), '');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: c.onSurface),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              clean,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                height: 1.45,
                color: c.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
