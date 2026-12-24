import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/app_update_notification_service.dart';
import 'package:sticker_flutter/services/app_update_service.dart';
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/screens/cloud_backup_screen.dart';
import 'package:sticker_flutter/ui/screens/duplicate_stickers_screen.dart';
import 'package:sticker_flutter/ui/screens/edit_profile_screen.dart';
import 'package:sticker_flutter/ui/screens/export_quality_screen.dart';
import 'package:sticker_flutter/ui/screens/faq_guide_screen.dart';
import 'package:sticker_flutter/ui/screens/koleksi_tab.dart';
import 'package:sticker_flutter/ui/screens/notification_settings_screen.dart';
import 'package:sticker_flutter/ui/screens/permissions_preferences_screen.dart';
import 'package:sticker_flutter/ui/screens/social_support_screen.dart';
import 'package:sticker_flutter/ui/screens/update_history_screen.dart';
import 'package:sticker_flutter/ui/screens/whatsapp_connection_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_logo_switcher_card.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

/// Main Tab 2 (`Profil`) matching `profil_polos_stickers/code.html` with
/// Light/Dark capsule toggle, real local stats, all Stitch settings screens,
/// plus preserved Sticko tools (Duplikat, Perizinan, Cache, Sosmed & Support Me).
class AccountScreen extends StatefulWidget {
  final bool showAppBar;
  final bool isActive;
  final void Function(KoleksiFilter filter)? onNavigateToKoleksi;

  const AccountScreen({
    super.key,
    this.showAppBar = false,
    this.isActive = true,
    this.onNavigateToKoleksi,
  });

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _manager = StickerPackManager();
  final _profileService = CreatorProfileService();
  final _prefs = AppPreferencesService();

  bool _isCheckingUpdate = false;
  String _cacheSizeText = '0.00 MB';
  String _currentAppVersion = AppUpdateService.defaultCurrentVersion;

  @override
  void initState() {
    super.initState();
    _calculateCacheSize();
    _profileService.loadProfile();
    AppUpdateService.getCurrentAppVersion().then((ver) {
      if (mounted && ver != _currentAppVersion) {
        setState(() => _currentAppVersion = ver);
      }
    });
  }

  Future<void> _calculateCacheSize() async {
    try {
      final tempDir = await getTemporaryDirectory();
      int totalBytes = 0;
      if (tempDir.existsSync()) {
        final files = tempDir.listSync(recursive: true, followLinks: false);
        for (final file in files) {
          if (file is File) {
            totalBytes += await file.length();
          }
        }
      }
      final mb = totalBytes / (1024 * 1024);
      if (mounted) {
        setState(() => _cacheSizeText = '${mb.toStringAsFixed(2)} MB');
      }
    } catch (_) {
      if (mounted) setState(() => _cacheSizeText = '0.00 MB');
    }
  }

  Future<void> _clearCache() async {
    try {
      final tempDir = await getTemporaryDirectory();
      if (tempDir.existsSync()) {
        final files = tempDir.listSync(recursive: false);
        for (final file in files) {
          try {
            await file.delete(recursive: true);
          } catch (_) {}
        }
      }
      await _calculateCacheSize();
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Cache sementara berhasil dibersihkan!',
          isSuccess: true,
        );
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal membersihkan cache: $e',
          isSuccess: false,
        );
      }
    }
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
        message: 'Sticko v$_currentAppVersion sudah versi terbaru.',
        isSuccess: true,
      );
    }
  }

  Future<void> _openWhatsAppChatbotChooser() async {
    final opened = await AudioStickerBotService().openBotWhatsAppChat(
      initialText: '!menu',
      useChooser: true,
    );
    if (!opened && mounted) {
      AppNotification.show(
        context,
        message:
            'Tidak dapat membuka WhatsApp. Pastikan WhatsApp sudah terpasang di perangkat Anda.',
        isSuccess: false,
      );
    }
  }

  Future<void> _openWhatsAppChannel() async {
    final opened = await AudioStickerBotService().openStickoWhatsAppChannel();
    if (!opened && mounted) {
      AppNotification.show(
        context,
        message:
            'Tidak dapat membuka Channel WhatsApp Sticko. Pastikan WhatsApp atau browser tersedia.',
        isSuccess: false,
      );
    }
  }

  String _formatLastBackup() {
    final dt = _prefs.lastBackupAt;
    if (dt == null) return 'Cadangan lokal (ZIP)';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'Terakhir: Baru saja';
    if (diff.inHours < 1) return 'Terakhir: ${diff.inMinutes} mnt lalu';
    if (diff.inDays < 1) return 'Terakhir: ${diff.inHours} jam lalu';
    return 'Terakhir: ${diff.inDays} hari lalu';
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: Listenable.merge([_manager, _profileService, _prefs]),
      builder: (context, _) {
        final createdPacks = _manager.packs
            .where((p) => !DeveloperStickerPacks.isProtectedPack(p))
            .length;
        final totalStickers =
            _manager.packs.fold<int>(0, (sum, p) => sum + p.stickers.length);
        final installedPacks = _manager.packs
            .where((p) => _manager.isPackInstalled(p.identifier))
            .length;

        return Scaffold(
          backgroundColor: c.surface,
          body: StickoWinterSurface(
            key: const Key('account_winter_surface'),
            isActive: widget.isActive,
            bottomInset: widget.showAppBar ? 0 : 82,
            seed: 2027,
            child: SafeArea(
              bottom: false,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  StickoTheme.pageHorizontalMargin,
                  18,
                  StickoTheme.pageHorizontalMargin,
                  116,
                ),
                children: [
                  // 1. Header Profil Minimalis Tactile
                  StickoSnowCap(
                    borderRadius: 16,
                    thickness: 10.0,
                    overlap: 2.2,
                    seed: 401,
                    isActive: widget.isActive,
                    child: _buildProfileHeaderCard(c),
                  ),
                  const SizedBox(height: 18),

                  // 2. Ringkasan Statistik Stiker (3 columns)
                  StickoSnowCap(
                    borderRadius: 16,
                    thickness: 8.5,
                    overlap: 2.0,
                    seed: 402,
                    isActive: widget.isActive,
                    child: StickoCard(
                      showShadow: false,
                      child: IntrinsicHeight(
                        child: Row(
                          children: [
                            Expanded(
                              child: _buildStatCell(
                                c: c,
                                value: '$createdPacks',
                                label: 'Paket Dibuat',
                                onTap: () => widget.onNavigateToKoleksi
                                    ?.call(KoleksiFilter.createdByMe),
                              ),
                            ),
                            VerticalDivider(
                              width: 1,
                              thickness: 1,
                              color: c.surfaceContainerLow,
                            ),
                            Expanded(
                              child: _buildStatCell(
                                c: c,
                                value: '$totalStickers',
                                label: 'Total Stiker',
                                onTap: () => widget.onNavigateToKoleksi
                                    ?.call(KoleksiFilter.saved),
                              ),
                            ),
                            VerticalDivider(
                              width: 1,
                              thickness: 1,
                              color: c.surfaceContainerLow,
                            ),
                            Expanded(
                              child: _buildStatCell(
                                c: c,
                                value: '$installedPacks',
                                label: 'Terpasang di WA',
                                onTap: () => widget.onNavigateToKoleksi
                                    ?.call(KoleksiFilter.inWhatsApp),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  // 3. Layanan WhatsApp (Chatbot & Channel resmi Sticko)
                  Text(
                    'Layanan WhatsApp',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                  StickoSnowCap(
                    borderRadius: 16,
                    thickness: 8.5,
                    overlap: 2.0,
                    seed: 403,
                    isActive: widget.isActive,
                    child: StickoCard(
                      showShadow: false,
                      child: Column(
                        children: [
                          StickoMenuRow(
                            key: const Key('explore_chatbot_button'),
                            icon: Icons.smart_toy_outlined,
                            leadingIcon: WhatsAppLogo(
                              variant: WhatsAppLogoVariant.bot,
                              size: 22,
                              color: c.onSurface,
                            ),
                            title: 'Chatbot WhatsApp Sticko',
                            subtitle: 'Bot WA • 19:00–21:00 WIB',
                            onTap: _openWhatsAppChatbotChooser,
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            key: const Key('account_wa_channel_button'),
                            icon: Icons.campaign_outlined,
                            leadingIcon: WhatsAppLogo(
                              variant: WhatsAppLogoVariant.official,
                              size: 22,
                              color: c.onSurface,
                            ),
                            title: 'Channel WhatsApp Sticko',
                            subtitle: 'Stiker Audio & Info update Sticko',
                            onTap: _openWhatsAppChannel,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  // 4. Pengaturan & Integrasi
                  Text(
                    'Pengaturan & Integrasi',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                  StickoSnowCap(
                    borderRadius: 16,
                    thickness: 8.5,
                    overlap: 2.0,
                    seed: 404,
                    isActive: widget.isActive,
                    child: StickoCard(
                      showShadow: false,
                      child: Column(
                        children: [
                          StickoMenuRow(
                            icon: Icons.sync_alt_rounded,
                            title: 'Integrasi WhatsApp',
                            subtitle: 'Pilih target WhatsApp',
                            onTap: () => Navigator.of(context).push(
                              WhatsAppConnectionScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            icon: Icons.hd_outlined,
                            title: 'Kualitas Ekspor',
                            subtitle: _prefs.exportQualityPreset.title,
                            onTap: () => Navigator.of(context).push(
                              ExportQualityScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            icon: Icons.cloud_sync_outlined,
                            title: 'Backup & Cloud',
                            subtitle: _formatLastBackup(),
                            onTap: () => Navigator.of(context).push(
                              CloudBackupScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            icon: Icons.notifications_active_outlined,
                            title: 'Notifikasi',
                            subtitle: 'Info update & stiker',
                            onTap: () => Navigator.of(context).push(
                              NotificationSettingsScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          _buildThemeToggleRow(c),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  // 4. Alat & Sistem (preserved existing Sticko features in Stitch style)
                  Text(
                    'Alat & Sistem',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                  StickoSnowCap(
                    borderRadius: 16,
                    thickness: 8.5,
                    overlap: 2.0,
                    seed: 405,
                    isActive: widget.isActive,
                    child: StickoCard(
                      showShadow: false,
                      child: Column(
                        children: [
                          StickoMenuRow(
                            icon: Icons.copy_all_rounded,
                            title: 'Pindai Stiker Duplikat',
                            subtitle: 'Kelola stiker kembar',
                            onTap: () => Navigator.of(context).push(
                              DuplicateStickersScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            icon: Icons.admin_panel_settings_outlined,
                            title: 'Perizinan & Preferensi',
                            subtitle: 'Galeri, kamera & notif',
                            onTap: () => Navigator.of(context).push(
                              PermissionsPreferencesScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            icon: Icons.cleaning_services_outlined,
                            title: 'Bersihkan Cache',
                            subtitle: 'Ukuran: $_cacheSizeText',
                            trailing: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: c.surfaceContainer,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'Bersihkan',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: c.onSurface,
                                ),
                              ),
                            ),
                            onTap: _clearCache,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 22),

                  // 5. Pusat Bantuan & Info
                  Text(
                    'Pusat Bantuan & Info',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                  StickoSnowCap(
                    borderRadius: 16,
                    thickness: 9.0,
                    overlap: 2.0,
                    seed: 406,
                    isActive: widget.isActive,
                    child: StickoCard(
                      showShadow: false,
                      child: Column(
                        children: [
                          StickoMenuRow(
                            icon: Icons.quiz_outlined,
                            title: 'FAQ & Panduan Kreator',
                            subtitle: 'Panduan & tips stiker',
                            onTap: () => Navigator.of(context).push(
                              FaqGuideScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            icon: Icons.history_rounded,
                            title: 'Riwayat Update',
                            subtitle: 'Catatan rilis versi',
                            onTap: () => Navigator.of(context).push(
                              UpdateHistoryScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            key: const Key('social_support_menu_button'),
                            icon: Icons.favorite_outline_rounded,
                            title: 'Sosmed & Support Me',
                            subtitle: 'Media sosial & dukungan kreator',
                            onTap: () => Navigator.of(context).push(
                              SocialSupportScreen.route(),
                            ),
                          ),
                          const StickoDivider(),
                          StickoMenuRow(
                            icon: Icons.info_outline_rounded,
                            leadingIcon: const StickoBrandLogo(
                              size: 32,
                              borderRadius: 8,
                            ),
                            title: 'Sticko',
                            subtitle: 'v$_currentAppVersion • Stabil',
                            trailing: _isCheckingUpdate
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.surfaceContainer,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'Terbaru',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: c.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                            onTap: _checkForUpdate,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // 6. Tampilan Logo APK
                  const AppLogoSwitcherSection(),
                  const SizedBox(height: 20),

                  // 7. Footer Copyright
                  Center(
                    child: Text(
                      '© ${DateTime.now().year} Sticko. All rights reserved.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        color: c.outline,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildProfileHeaderCard(StickoColors c) {
    final hasCustomAvatar = _profileService.avatarPath != null &&
        File(_profileService.avatarPath!).existsSync();

    return StickoCard(
      showShadow: false,
      padding: const EdgeInsets.all(22),
      child: Column(
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 92,
                height: 92,
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  shape: BoxShape.circle,
                ),
                child: ClipOval(
                  child: hasCustomAvatar
                      ? Image.file(
                          File(_profileService.avatarPath!),
                          fit: BoxFit.cover,
                        )
                      : Image.asset(
                          _prefs.appLogoVariant.assetPath,
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.high,
                          errorBuilder: (_, _, _) => Container(
                            color: c.surfaceContainer,
                            child: Icon(
                              Icons.person_outline_rounded,
                              size: 40,
                              color: c.onSurface,
                            ),
                          ),
                        ),
                ),
              ),
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: c.secondaryFixed,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.verified_rounded,
                    size: 16,
                    color: c.onSecondaryFixed,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _profileService.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: c.onSurface,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            _profileService.formattedSubtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              color: c.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: 180,
            height: 36,
            child: TextButton.icon(
              key: const Key('profil_edit_btn'),
              onPressed: () =>
                  Navigator.of(context).push(EditProfileScreen.route()),
              style: TextButton.styleFrom(
                backgroundColor: c.surfaceContainerLow,
                foregroundColor: c.onSurface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              icon: const Icon(Icons.edit_outlined, size: 15),
              label: Text(
                'Edit Profil',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatCell({
    required StickoColors c,
    required String value,
    required String label,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              value,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: c.onSurface,
                height: 1.0,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: c.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildThemeToggleRow(StickoColors c) {
    final isDarkMode = _prefs.isDarkMode;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.palette_outlined, size: 20, color: c.onSurface),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tema & Tampilan',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.onSurface,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  isDarkMode ? 'Mode Gelap' : 'Mode Terang',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: c.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: c.surfaceContainerLow,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: c.outlineVariant.withAlpha(100)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildThemePillOption(
                  key: const Key('theme_light_btn'),
                  icon: Icons.light_mode_outlined,
                  isActive: !isDarkMode,
                  c: c,
                  onTap: () async {
                    await _prefs.setThemeMode(ThemeMode.light);
                    if (mounted) {
                      AppNotification.show(
                        context,
                        message: 'Tema Terang (Light) dipilih',
                        isSuccess: true,
                      );
                    }
                  },
                ),
                _buildThemePillOption(
                  key: const Key('theme_dark_btn'),
                  icon: Icons.dark_mode_outlined,
                  isActive: isDarkMode,
                  c: c,
                  onTap: () async {
                    await _prefs.setThemeMode(ThemeMode.dark);
                    if (mounted) {
                      AppNotification.show(
                        context,
                        message: 'Tema Gelap (Dark) dipilih',
                        isSuccess: true,
                      );
                    }
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThemePillOption({
    required Key key,
    required IconData icon,
    required bool isActive,
    required StickoColors c,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: 34,
        height: 28,
        decoration: BoxDecoration(
          color: isActive ? c.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Icon(
          icon,
          size: 16,
          color: isActive ? c.onPrimary : c.onSurfaceVariant,
        ),
      ),
    );
  }
}
