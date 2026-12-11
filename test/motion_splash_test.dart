import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_flutter/main.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/sticko_motion_splash.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('motion_splash_test_');
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
  });

  tearDown(() {
    AppPreferencesService().resetForTesting();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('StickoMotionSplash Tests', () {
    testWidgets(
      'Plays full 5-beat choreography including diagonal peel wipe and unmounts cleanly',
      (WidgetTester tester) async {
        bool completed = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: StickoTheme.light(),
            home: StickoMotionSplash(
              onComplete: () => completed = true,
            ),
          ),
        );

        expect(find.byKey(const Key('sticko_motion_splash_root')), findsOneWidget);
        expect(find.byKey(const Key('sticko_motion_splash_logo')), findsOneWidget);
        expect(
          find.byKey(const Key('sticko_motion_splash_logo_shadow')),
          findsOneWidget,
        );

        // Mid-wordmark reveal (Beat 3) — shadow stays grounded behind settled logo
        await tester.pump(const Duration(milliseconds: 950));
        expect(find.text('STICKER STUDIO'), findsOneWidget);
        expect(
          find.byKey(const Key('sticko_motion_splash_logo_shadow')),
          findsOneWidget,
        );
        expect(completed, isFalse);

        // Mid diagonal sticker-peel exit (Beat 5)
        await tester.pump(const Duration(milliseconds: 520));
        expect(find.byType(ClipPath), findsOneWidget);

        // Complete sequence
        await tester.pump(const Duration(milliseconds: 300));
        expect(completed, isTrue);
      },
    );

    testWidgets(
      'Respects OS reduced-motion (disableAnimations) with brisk 220ms fade',
      (WidgetTester tester) async {
        bool completed = false;
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: MaterialApp(
              theme: StickoTheme.dark(),
              home: StickoMotionSplash(
                onComplete: () => completed = true,
              ),
            ),
          ),
        );

        expect(find.text('Sticko'), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 250));
        expect(completed, isTrue);
      },
    );

    testWidgets(
      'StickerApp mounts StickoMotionSplash on launch and removes it after completion',
      (WidgetTester tester) async {
        await tester.runAsync(() async {
          await AppPreferencesService().setAppLogoVariant(AppLogoVariant.modern);
        });
        await tester.pumpWidget(const StickerApp());
        await tester.pump();

        expect(find.byType(StickoMotionSplash), findsOneWidget);
        expect(find.text('Beranda'), findsOneWidget);

        // Advance past full splash duration (1650ms)
        await tester.pump(const Duration(milliseconds: 1750));
        await tester.pump();

        expect(find.byType(StickoMotionSplash), findsNothing);
        expect(find.text('Beranda'), findsOneWidget);
      },
    );
  });
}
