import 'package:flutter/material.dart';
import 'package:sticker_flutter/config/social_links.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/app_update_notification_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/google_analytics_service.dart';
import 'package:sticker_flutter/ui/screens/home_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/sticko_motion_splash.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SocialLinks.load();
  await AppPreferencesService().load();
  await CreatorProfileService().loadProfile();
  await GoogleAnalyticsService().initialize();
  GoogleAnalyticsService().logAppOpen();

  // Initialize status bar notification channel strictly for APK updates
  await AppUpdateNotificationService().initialize();

  runApp(const StickerApp());
}

class StickerApp extends StatefulWidget {
  final bool showSplash;

  const StickerApp({
    super.key,
    this.showSplash = true,
  });

  @override
  State<StickerApp> createState() => _StickerAppState();
}

class _StickerAppState extends State<StickerApp> {
  late bool _showingSplash = widget.showSplash;

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferencesService();

    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        return MaterialApp(
          title: 'Sticko',
          debugShowCheckedModeBanner: false,
          navigatorObservers: [
            AnalyticsRouteObserver(),
          ],
          themeMode: prefs.themeMode,
          theme: StickoTheme.light(),
          darkTheme: StickoTheme.dark(),
          home: Stack(
            fit: StackFit.expand,
            children: [
              const HomeScreen(),
              if (_showingSplash)
                StickoMotionSplash(
                  onComplete: () {
                    if (mounted) {
                      setState(() => _showingSplash = false);
                    }
                  },
                ),
            ],
          ),
        );
      },
    );
  }
}
