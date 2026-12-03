import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/services/app_update_notification_service.dart';
import 'package:sticker_flutter/services/app_update_service.dart';
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/screens/account_screen.dart';
import 'package:sticker_flutter/ui/screens/pack_detail_screen.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/create_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/floating_pill_nav_bar.dart';

/// Main Home Screen displaying the list of sticker packs.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _manager = StickerPackManager();
  late final PageController _pageController;
  int _currentTabIndex = 0;
  bool _isExitArmed = false;
  Timer? _exitResetTimer;

  static const Duration _exitDoublePressTimeout = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _currentTabIndex);
    _manager.initialize();
    AppUpdateNotificationService().setOnNotificationTapListener(
      _handleNotificationAction,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUpdateOnStartup();
    });
  }

  @override
  void dispose() {
    _exitResetTimer?.cancel();
    AppUpdateNotificationService().setOnNotificationTapListener(null);
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _handleSystemBackPress(bool didPop, Object? result) async {
    if (didPop) return;

    if (!_isExitArmed) {
      _isExitArmed = true;
      _exitResetTimer?.cancel();
      _exitResetTimer = Timer(_exitDoublePressTimeout, () {
        _isExitArmed = false;
      });
      await WhatsAppStickersService.showExitToast(
        'Tekan sekali lagi untuk keluar',
      );
      return;
    }

    _exitResetTimer?.cancel();
    _isExitArmed = false;
    await WhatsAppStickersService.cancelExitToast();
    await SystemNavigator.pop();
  }

  Future<void> _checkUpdateOnStartup() async {
    if (!mounted) return;

    // 1. Handle cold-start launch triggered by tapping an APK update notification
    final pendingAction =
        await AppUpdateNotificationService().consumePendingNotificationAction();
    if (pendingAction != null && mounted) {
      await _handleNotificationAction(pendingAction);
      return;
    }

    // 2. Ensure Android 13+ notification permission is granted so status bar alerts appear
    await AppUpdateNotificationService().ensurePermissionGranted();

    // 3. Check remote version.json / GitHub Releases, show status bar notification, and open dialog
    final updateInfo = await AppUpdateService.checkRemoteUpdate(
      showStatusBarNotification: true,
    );
    if (updateInfo != null && updateInfo.hasUpdate && mounted) {
      await AppUpdateService.showUpdateDialog(context, updateInfo);
    }
  }

  Future<void> _handleNotificationAction(Map<String, dynamic> payload) async {
    if (!mounted) return;
    final action = payload['action']?.toString() ?? '';

    if (action == 'INSTALL_APP_UPDATE') {
      final apkPath = payload['apkPath']?.toString() ?? '';
      if (apkPath.isNotEmpty) {
        await AppUpdateService.installApkFile(apkPath);
        return;
      }
    }

    if (action == 'SHOW_APP_UPDATE' || action == 'INSTALL_APP_UPDATE') {
      final currentVer = await AppUpdateService.getCurrentAppVersion();
      final latestVer = payload['version']?.toString().trim() ?? '';
      final downloadUrl = payload['downloadUrl']?.toString().trim() ?? '';
      final title = payload['title']?.toString();
      final body = payload['body']?.toString();

      if (latestVer.isNotEmpty) {
        final info = AppUpdateInfo(
          currentVersion: currentVer,
          latestVersion: latestVer,
          minRequiredVersion: '1.0.0',
          updateUrl: downloadUrl.isNotEmpty
              ? downloadUrl
              : AppUpdateService.defaultDirectApkUrl,
          title: (title != null && title.isNotEmpty)
              ? title
              : 'Pembaruan Sticko Tersedia',
          message: (body != null && body.isNotEmpty)
              ? body
              : 'Versi terbaru ($latestVer) tersedia. Ketuk Perbarui Sekarang untuk memasang.',
        );
        if (mounted) {
          await AppUpdateService.showUpdateDialog(context, info);
        }
      } else {
        final remoteInfo = await AppUpdateService.checkRemoteUpdate(
          showStatusBarNotification: false,
        );
        if (remoteInfo != null && remoteInfo.hasUpdate && mounted) {
          await AppUpdateService.showUpdateDialog(context, remoteInfo);
        }
      }
    }
  }

  void _openCreatePackDialog() async {
    final newPack = await CreatePackDialog.show(context);

    if (newPack != null && mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PackDetailScreen(packIdentifier: newPack.identifier),
        ),
      );
    }
  }

  Future<void> _showWhatsAppChatbotModal() async {
    final shouldContinue = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('explore_chatbot_modal'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF25D366), Color(0xFF128C7E)],
                ),
              ),
              child: const Icon(
                Icons.smart_toy_rounded,
                color: Colors.white,
                size: 22,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Chatbot WhatsApp Sticko',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Anda akan diarahkan ke chat WhatsApp Chatbot resmi Sticko untuk membuat stiker audio, stiker foto/video, stiker meme, hingga konversi media langsung dari chat.',
              style: TextStyle(fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 12),
            Container(
              key: const Key('chatbot_schedule_info'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF09A06).withAlpha(20),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFFF09A06).withAlpha(80),
                ),
              ),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: 1),
                    child: Icon(
                      Icons.schedule_rounded,
                      size: 16,
                      color: Color(0xFFF09A06),
                    ),
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Jam Aktif Chatbot',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Perintah chat aktif setiap hari pukul 19:00 – 21:00 WIB (7:00 PM – 9:00 PM). Di luar jam tersebut, pembuatan & kirim Stiker Audio tetap bisa dilakukan langsung lewat aplikasi Sticko.',
                          style: TextStyle(fontSize: 12, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF25D366).withAlpha(22),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0xFF25D366).withAlpha(75),
                ),
              ),
              child: const Text(
                'Pesan awal "!menu" akan disiapkan otomatis. Lanjutkan membuka WhatsApp?',
                style: TextStyle(fontSize: 12.5, height: 1.4),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            key: const Key('chatbot_modal_cancel_button'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Tidak'),
          ),
          FilledButton(
            key: const Key('chatbot_modal_confirm_button'),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Ya, Lanjutkan'),
          ),
        ],
      ),
    );

    if (shouldContinue != true || !mounted) return;

    final opened = await AudioStickerBotService().openBotWhatsAppChat(
      initialText: '!menu',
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

  Widget _buildWhatsAppChatbotButton() {
    return Padding(
      padding: const EdgeInsets.only(right: 14),
      child: Center(
        child: Tooltip(
          message: 'Chatbot WhatsApp Sticko',
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF25D366), Color(0xFF128C7E)],
              ),
              border: Border.all(
                color: Colors.white.withAlpha(70),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF25D366).withAlpha(85),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const Key('explore_chatbot_button'),
                customBorder: const CircleBorder(),
                onTap: _showWhatsAppChatbotModal,
                child: const Center(
                  child: Icon(
                    Icons.smart_toy_rounded,
                    color: Colors.white,
                    size: 21,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _manager,
      builder: (context, _) {
        final packs = _manager.packs;

        return PopScope(
          canPop: false,
          onPopInvokedWithResult: _handleSystemBackPress,
          child: Scaffold(
            extendBody: true,
            extendBodyBehindAppBar: true,
            backgroundColor: Colors.transparent,
            body: PageView(
              controller: _pageController,
              physics: const ClampingScrollPhysics(),
              onPageChanged: (index) {
                setState(() {
                  _currentTabIndex = index;
                });
              },
              children: [
                Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.asset(
                      'lib/images/homescreen.png',
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                    SafeArea(
                      top: true,
                      bottom: false,
                      child: Column(
                        children: [
                          AppBar(
                            elevation: 0,
                            backgroundColor: Colors.transparent,
                            surfaceTintColor: Colors.transparent,
                            centerTitle: true,
                            title: Text(
                              'Sticko',
                              style: GoogleFonts.alexBrush(
                                fontSize: 42,
                                fontWeight: FontWeight.bold,
                                color: const Color(0xFFF09A06),
                                letterSpacing: 0.5,
                              ),
                            ),
                            actions: [
                              _buildWhatsAppChatbotButton(),
                            ],
                          ),
                          Expanded(
                            child: _manager.isLoading
                                ? const Center(child: CircularProgressIndicator())
                                : packs.isEmpty
                                    ? _buildEmptyState()
                                    : _buildPacksList(packs),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const AccountScreen(showAppBar: true),
              ],
            ),
            bottomNavigationBar: SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    FloatingPillNavBar(
                      selectedIndex: _currentTabIndex,
                      onTabSelected: (index) {
                        if (_currentTabIndex != index) {
                          setState(() {
                            _currentTabIndex = index;
                          });
                          _pageController.animateToPage(
                            index,
                            duration: const Duration(milliseconds: 320),
                            curve: Curves.easeInOutCubic,
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
            floatingActionButton: _currentTabIndex == 0
                ? FloatingActionButton(
                    key: const Key('add_pack_fab'),
                    onPressed: _openCreatePackDialog,
                    backgroundColor: const Color(0xFFF09A06),
                    foregroundColor: Colors.black,
                    elevation: 4,
                    shape: const CircleBorder(),
                    tooltip: 'Buat Paket Stiker',
                    child: const Icon(Icons.add_rounded, size: 30, color: Colors.black),
                  )
                : null,
          ),
        );
      },
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: const Color(0xFFF09A06).withAlpha(25),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.add_photo_alternate_rounded,
                size: 72,
                color: Color(0xFFF09A06),
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'Belum Ada Paket Stiker',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 10),
            const Text(
              'Buat stiker pertama Anda dari galeri foto pribadi, beri nama, dan kirimkan langsung ke keyboard WhatsApp Anda.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white70,
                fontSize: 14,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 28),
            TextButton.icon(
              onPressed: _openCreatePackDialog,
              style: TextButton.styleFrom(
                backgroundColor: Colors.transparent,
                foregroundColor: const Color(0xFFF09A06),
                elevation: 0,
                shadowColor: Colors.transparent,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.zero,
                ),
              ),
              icon: const Icon(Icons.add_rounded, color: Color(0xFFF09A06)),
              label: const Text(
                'Buat Paket Stiker Sekarang',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFF09A06),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPacksList(List<StickerPack> packs) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 160),
      itemCount: packs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final pack = packs[index];
        final isInstalled = _manager.isPackInstalled(pack.identifier);
        final canAdd = pack.canAddToWhatsApp;
        final totalStickers = pack.stickers.length;

        // Try getting the tray icon or first sticker file
        final trayPath = _manager.getTrayFilePath(pack.identifier, pack.trayImageFile);
        final trayFile = trayPath != null ? File(trayPath) : null;
        final hasTray = trayFile != null && trayFile.existsSync();

        return _LiquidGlassCard(
          borderRadius: 5.0,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(5.0),
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => PackDetailScreen(packIdentifier: pack.identifier),
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.all(14.0),
                child: Row(
                  children: [
                    // Tray Icon / Thumbnail
                    Container(
                      width: 58,
                      height: 58,
                      decoration: BoxDecoration(
                        color: const Color(0xFF25D366).withAlpha(isDark ? 30 : 20),
                        borderRadius: BorderRadius.circular(5.0),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: hasTray
                          ? Image.file(trayFile, fit: BoxFit.cover)
                          : const Icon(
                              Icons.collections_rounded,
                              color: Color(0xFF25D366),
                              size: 28,
                            ),
                    ),
                    const SizedBox(width: 14),

                    // Pack Details
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  pack.name,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                    color: isDark ? Colors.white : const Color(0xFF111B21),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (pack.videoAudioStickerPack) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF25D366).withAlpha(35),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: const Color(0xFF25D366).withAlpha(130),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.volume_up_rounded,
                                        size: 10,
                                        color: Color(0xFF25D366),
                                      ),
                                      const SizedBox(width: 3),
                                      Text(
                                        'Audio',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: const Color(0xFF25D366),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              if (DeveloperStickerPacks.isProtectedPack(pack)) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF09A06).withAlpha(35),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                      color: const Color(0xFFF09A06).withAlpha(130),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Text(
                                    'Bawaan',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFFF09A06),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${pack.stickers.length}/30 Stiker • Oleh ${pack.publisher}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: isDark ? Colors.white70 : Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 6),

                          // Status Badge (no background, only icon & text color change)
                          if (isInstalled)
                            _buildStatusChip(
                              icon: Icons.check_circle_rounded,
                              text: 'Terpasang di WhatsApp',
                              color: const Color(0xFF25D366),
                            )
                          else if (canAdd)
                            _buildStatusChip(
                              icon: Icons.verified_rounded,
                              text: 'Siap Ditambahkan',
                              color: const Color(0xFF25D366),
                            )
                          else
                            _buildStatusChip(
                              icon: Icons.info_outline_rounded,
                              text: 'Kurang ${3 - totalStickers} stiker lagi',
                              color: const Color(0xFFF09A06),
                            ),
                        ],
                      ),
                    ),

                    Icon(
                      Icons.chevron_right_rounded,
                      color: isDark ? Colors.white54 : Colors.black45,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatusChip({
    required IconData icon,
    required String text,
    required Color color,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 5),
        Text(
          text,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}

/// Liquid Glass card with real-time backdrop blur, reflection gradient,
/// and soft ambient drop shadow without borders.
class _LiquidGlassCard extends StatelessWidget {
  final Widget child;
  final double borderRadius;

  const _LiquidGlassCard({
    required this.child,
    this.borderRadius = 5.0,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);

    return Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isDark ? 80 : 25),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
          BoxShadow(
            color: const Color(0xFFF09A06).withAlpha(isDark ? 10 : 6),
            blurRadius: 16,
            offset: const Offset(0, 0),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: radius,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? const [
                        Color(0x28FFFFFF),
                        Color(0x751E2B32),
                        Color(0xB0111B21),
                      ]
                    : const [
                        Color(0xD9FFFFFF),
                        Color(0xB3FFFFFF),
                        Color(0x80F4F6F8),
                      ],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
