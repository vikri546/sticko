import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/app_update_notification_service.dart';
import 'package:sticker_flutter/services/app_update_service.dart';
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/screens/account_screen.dart';
import 'package:sticker_flutter/ui/screens/beranda_tab.dart';
import 'package:sticker_flutter/ui/screens/cloud_backup_screen.dart';
import 'package:sticker_flutter/ui/screens/koleksi_tab.dart';
import 'package:sticker_flutter/ui/screens/pack_detail_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/audio_bot_bridge_sheet.dart';
import 'package:sticker_flutter/ui/widgets/create_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/floating_pill_nav_bar.dart';

/// Main Sticko app shell hosting 3 primary tabs (`Beranda`, `Koleksi`, `Profil`)
/// plus the center `Buat` modal trigger on the floating Stitch bottom navigation bar.
class HomeScreen extends StatefulWidget {
  final int initialTabIndex;
  final Duration botMonitorInterval;
  final Duration botMonitorInitialDelay;
  final bool enableTermuxBotMonitor;

  const HomeScreen({
    super.key,
    this.initialTabIndex = 0,
    this.botMonitorInterval = const Duration(seconds: 15),
    this.botMonitorInitialDelay = const Duration(milliseconds: 2200),
    this.enableTermuxBotMonitor = true,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _manager = StickerPackManager();
  final _botService = AudioStickerBotService();
  late final PageController _pageController;
  int _currentTabIndex = 0;
  KoleksiFilter? _koleksiFilter;
  int _koleksiFilterNonce = 0;

  StreamSubscription<TermuxBotStatusEvent>? _botStatusSub;
  DateTime? _appPausedAt;
  bool _hasShownBotNotification = false;

  bool _isExitArmed = false;
  Timer? _exitResetTimer;

  static const Duration _exitDoublePressTimeout = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentTabIndex = widget.initialTabIndex.clamp(0, 2);
    _pageController = PageController(initialPage: _currentTabIndex);
    _manager.initialize();
    AppUpdateNotificationService().setOnNotificationTapListener(
      _handleNotificationAction,
    );
    _botStatusSub = _botService.statusEvents.listen(_onTermuxBotStatusEvent);
    if (widget.enableTermuxBotMonitor) {
      _botService.startAutoMonitor(
        interval: widget.botMonitorInterval,
        initialDelay: widget.botMonitorInitialDelay,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkUpdateOnStartup();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.enableTermuxBotMonitor) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _appPausedAt = DateTime.now();
      _botService.stopAutoMonitor();
    } else if (state == AppLifecycleState.resumed) {
      final wasAway = _appPausedAt != null &&
          DateTime.now().difference(_appPausedAt!) >= const Duration(seconds: 8);
      _appPausedAt = null;
      _botService.startAutoMonitor(
        interval: widget.botMonitorInterval,
        initialDelay: widget.botMonitorInterval,
      );
      _botService.checkStatusAndNotify(forceNotify: wasAway);
    }
  }

  void _onTermuxBotStatusEvent(TermuxBotStatusEvent event) {
    if (!mounted) return;
    if (!AppPreferencesService().notifTermuxChatbot) return;

    _hasShownBotNotification = true;
    AppNotification.show(
      context,
      message: event.message,
      isSuccess: event.isPositive,
    );
    AppUpdateNotificationService().showTermuxChatbotStatusNotification(
      title: event.title,
      message: event.message,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _botStatusSub?.cancel();
    if (widget.enableTermuxBotMonitor) {
      _botService.stopAutoMonitor();
    }
    if (_hasShownBotNotification) {
      AppNotification.dismiss();
    }
    _exitResetTimer?.cancel();
    AppUpdateNotificationService().setOnNotificationTapListener(null);
    _pageController.dispose();
    super.dispose();
  }

  void _selectTab(int index, {KoleksiFilter? koleksiFilter}) {
    final target = index.clamp(0, 2);
    setState(() {
      _currentTabIndex = target;
      if (koleksiFilter != null) {
        _koleksiFilter = koleksiFilter;
        _koleksiFilterNonce++;
      }
    });
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        target,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _handleSystemBackPress(bool didPop, Object? result) async {
    if (didPop) return;

    if (_currentTabIndex != 0) {
      _selectTab(0);
      return;
    }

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

    final pendingAction =
        await AppUpdateNotificationService().consumePendingNotificationAction();
    if (pendingAction != null && mounted) {
      await _handleNotificationAction(pendingAction);
      return;
    }

    await AppUpdateNotificationService().ensurePermissionGranted();

    final updateInfo = await AppUpdateService.checkRemoteUpdate(
      showStatusBarNotification: true,
    );
    if (updateInfo != null && updateInfo.hasUpdate && mounted) {
      await AppUpdateService.showUpdateDialog(context, updateInfo);
    }

    if (mounted) {
      await AppUpdateNotificationService().checkContentNotificationsOnStartup(
        packs: _manager.packs,
        developerTemplates: _manager.developerTemplates,
      );
    }
  }

  Future<void> _handleNotificationAction(Map<String, dynamic> payload) async {
    if (!mounted) return;
    final action = payload['action']?.toString() ?? '';

    if (action == 'OPEN_CHATBOT_STATUS') {
      await AudioBotBridgeSheet.show(
        context,
        title: 'Status Termux Chatbot WA',
      );
      return;
    }

    if (action == 'OPEN_BACKUP') {
      Navigator.of(context).push(CloudBackupScreen.route());
      return;
    }

    if (action == 'OPEN_PACK') {
      final packId = payload['packId']?.toString().trim() ?? '';
      if (packId.isNotEmpty &&
          (_manager.getPack(packId) != null ||
              _manager.getDeveloperTemplate(packId) != null)) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => PackDetailScreen(packIdentifier: packId),
          ),
        );
        return;
      }
      _selectTab(0);
      return;
    }

    if (action == 'OPEN_BERANDA') {
      _selectTab(0);
      return;
    }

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

  Future<void> _openCreatePackDialog() async {
    final newPack = await CreatePackDialog.show(context);

    if (newPack != null && mounted) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PackDetailScreen(packIdentifier: newPack.identifier),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handleSystemBackPress,
      child: Scaffold(
        extendBody: true,
        backgroundColor: c.surface,
        body: PageView(
          controller: _pageController,
          physics: const ClampingScrollPhysics(),
          onPageChanged: (index) {
            setState(() => _currentTabIndex = index);
          },
          children: [
            BerandaTab(
              onCreatePackTap: _openCreatePackDialog,
              isActive: _currentTabIndex == 0,
            ),
            KoleksiTab(
              onCreatePackTap: _openCreatePackDialog,
              isActive: _currentTabIndex == 1,
              externalFilter: _koleksiFilter,
              externalFilterNonce: _koleksiFilterNonce,
            ),
            AccountScreen(
              showAppBar: false,
              isActive: _currentTabIndex == 2,
              onNavigateToKoleksi: (filter) =>
                  _selectTab(1, koleksiFilter: filter),
            ),
          ],
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          child: FloatingPillNavBar(
            selectedIndex: _currentTabIndex,
            onTabSelected: (idx) => _selectTab(idx),
            onCreatePressed: _openCreatePackDialog,
          ),
        ),
      ),
    );
  }
}
