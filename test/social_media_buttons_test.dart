import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_flutter/config/social_links.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/ui/screens/account_screen.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';
import 'package:sticker_flutter/ui/screens/social_support_screen.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/social_media_buttons.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SocialMediaButtonsRow Widget Tests', () {
    testWidgets('Renders all 5 circular social icon buttons with tooltips and handles taps', (
      WidgetTester tester,
    ) async {
      bool tappedIg = false;
      bool tappedFb = false;
      bool tappedTt = false;
      bool tappedTw = false;
      bool tappedLi = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SocialMediaButtonsRow(
              isDark: true,
              onTapInstagram: () => tappedIg = true,
              onTapFacebook: () => tappedFb = true,
              onTapTikTok: () => tappedTt = true,
              onTapTwitter: () => tappedTw = true,
              onTapLinkedIn: () => tappedLi = true,
            ),
          ),
        ),
      );
      await tester.pump();

      // Check tooltips exist
      expect(find.byTooltip('Instagram'), findsOneWidget);
      expect(find.byTooltip('Facebook'), findsOneWidget);
      expect(find.byTooltip('TikTok'), findsOneWidget);
      expect(find.byTooltip('Twitter / X'), findsOneWidget);
      expect(find.byTooltip('LinkedIn'), findsOneWidget);

      // Tap Instagram
      await tester.tap(find.byTooltip('Instagram'));
      await tester.pump();
      expect(tappedIg, isTrue);

      // Tap Facebook
      await tester.tap(find.byTooltip('Facebook'));
      await tester.pump();
      expect(tappedFb, isTrue);

      // Tap TikTok
      await tester.tap(find.byTooltip('TikTok'));
      await tester.pump();
      expect(tappedTt, isTrue);

      // Tap Twitter / X
      await tester.tap(find.byTooltip('Twitter / X'));
      await tester.pump();
      expect(tappedTw, isTrue);

      // Tap LinkedIn
      await tester.tap(find.byTooltip('LinkedIn'));
      await tester.pump();
      expect(tappedLi, isTrue);
    });
  });

  group('AccountScreen Social Buttons & Footer Replacement Tests', () {
    setUp(() {
      AppPreferencesService().resetForTesting();
      StickoWinterSeason.debugNowOverride = DateTime(2026, 6, 15);
    });

    tearDown(() {
      StickoWinterSeason.debugNowOverride = null;
      AppPreferencesService().resetForTesting();
    });

    testWidgets('Footer only keeps copyright and moves Social & Support Me into dedicated page', (
      WidgetTester tester,
    ) async {
      SocialLinks.resetForTesting();
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: const AccountScreen(showAppBar: true),
        ),
      );
      await tester.pump();

      // Scroll to bottom footer
      await tester.scrollUntilVisible(
        find.textContaining('Sticko. All rights reserved.'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Footer no longer renders inline SocialMediaButtonsRow or Support Me text button
      expect(find.byType(SocialMediaButtonsRow), findsNothing);
      expect(find.text('Support Me'), findsNothing);
      expect(find.textContaining('Sticko. All rights reserved.'), findsOneWidget);

      // Dedicated menu button opens SocialSupportScreen where empty Support Me link shows feedback
      await tester.scrollUntilVisible(
        find.byKey(const Key('social_support_menu_button')),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('social_support_menu_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('support_me_primary_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(NotificationIconButton), findsOneWidget);
      expect(find.text('Tautan Support Me belum diisi.'), findsOneWidget);

      // Clean up overlay timer
      AppNotification.dismiss();
      await tester.pumpAndSettle();
    });

    testWidgets('Navigates from AccountScreen button to SocialSupportScreen and displays channels', (
      WidgetTester tester,
    ) async {
      SocialLinks.resetForTesting(
        instagram: 'https://instagram.com/sticko.id',
        tiktok: 'https://tiktok.com/@sticko.id',
        supportMe: 'https://saweria.co/sticko',
      );
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: const AccountScreen(showAppBar: true),
        ),
      );
      await tester.pump();

      await tester.scrollUntilVisible(
        find.byKey(const Key('social_support_menu_button')),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.text('Sosmed & Support Me'), findsOneWidget);
      await tester.tap(find.byKey(const Key('social_support_menu_button')));
      await tester.pumpAndSettle();

      expect(find.byType(SocialSupportScreen), findsOneWidget);
      expect(find.text('Dukung Pengembangan Sticko'), findsOneWidget);
      expect(find.text('Buka Support Me'), findsOneWidget);
      expect(find.byKey(const Key('support_me_copy_btn')), findsOneWidget);
      expect(find.text('Instagram'), findsOneWidget);
      expect(find.text('@sticko.id'), findsNWidgets(2));
      expect(find.text('TikTok'), findsOneWidget);
      expect(find.text('Twitter / X'), findsOneWidget);
      expect(find.text('Facebook'), findsOneWidget);
      expect(find.text('LinkedIn'), findsOneWidget);
    });
  });
}
