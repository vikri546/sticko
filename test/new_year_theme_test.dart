import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/screens/account_screen.dart';
import 'package:sticker_flutter/ui/screens/home_screen.dart';
import 'package:sticker_flutter/ui/screens/koleksi_tab.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/create_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/sticko_new_year_fireworks.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';
import 'package:winter_theme/winter_theme.dart';
import 'package:workfire/workfire.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sticko_new_year_test_');
    StickerPackManager().resetForTesting();
    CreatorProfileService().resetForTesting(customDir: tempDir.path);
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
    StickoWinterSeason.debugNowOverride = null;
    StickoNewYearSeason.debugNowOverride = null;
  });

  tearDown(() async {
    StickoWinterSeason.debugNowOverride = null;
    StickoNewYearSeason.debugNowOverride = null;
    StickerPackManager().resetForTesting();
    AppPreferencesService().resetForTesting();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'StickoNewYearSeason activates automatically strictly on December 31 and January 1 only',
    () {
      // Before Dec 31 -> inactive
      expect(
        StickoNewYearSeason.isActive(DateTime(2026, 12, 24, 12, 0, 0)),
        isFalse,
      );
      expect(
        StickoNewYearSeason.isActive(DateTime(2026, 12, 27, 23, 59, 59)),
        isFalse,
      );
      expect(
        StickoNewYearSeason.isActive(DateTime(2026, 12, 30, 23, 59, 59)),
        isFalse,
      );

      // Dec 31 & Jan 1 -> active
      expect(
        StickoNewYearSeason.isActive(DateTime(2026, 12, 31, 0, 0, 0)),
        isTrue,
      );
      expect(
        StickoNewYearSeason.isActive(DateTime(2026, 12, 31, 23, 59, 59)),
        isTrue,
      );
      expect(
        StickoNewYearSeason.isActive(DateTime(2027, 1, 1, 0, 0, 0)),
        isTrue,
      );
      expect(
        StickoNewYearSeason.isActive(DateTime(2027, 1, 1, 23, 59, 59)),
        isTrue,
      );

      // Jan 2 onward -> returns to normal theme
      expect(
        StickoNewYearSeason.isActive(DateTime(2027, 1, 2, 0, 0, 0)),
        isFalse,
      );
      expect(
        StickoNewYearSeason.isActive(DateTime(2027, 6, 15, 12, 0, 0)),
        isFalse,
      );
    },
  );

  testWidgets(
    'During Dec 31 - Jan 1, workfire Fireworks activate automatically on Beranda, Koleksi, Profil, and CreatePackDialog with zero snow and zero year text',
    (WidgetTester tester) async {
      StickoNewYearSeason.debugNowOverride = DateTime(2026, 12, 31, 23, 55);
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final manager = StickerPackManager();
      await tester.runAsync(() async {
        await manager.initialize(
          customStickersDir: '${tempDir.path}/stickers',
          force: true,
          seedDeveloperPacks: false,
        );
        await manager.createPack(name: 'Kembang-Api', publisher: 'pkri');
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: StickoTheme.light(),
          darkTheme: StickoTheme.dark(),
          home: const HomeScreen(enableTermuxBotMonitor: false),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // No snow, no year text
      expect(find.byType(Snowfall), findsNothing);
      expect(find.byType(SnowCap), findsNothing);
      expect(find.textContaining('2026'), findsNothing);
      expect(find.textContaining('2027'), findsNothing);
      expect(find.textContaining('Happy New Year'), findsNothing);
      expect(find.textContaining('Tahun Baru'), findsNothing);

      // 1. Beranda shows active workfire Firework while inactive tabs do not
      expect(
        find.descendant(
          of: find.byKey(const Key('beranda_winter_surface')),
          matching: find.byType(StickoNewYearSurface),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('beranda_winter_surface')),
          matching: find.byType(Firework),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('koleksi_winter_surface')),
          matching: find.byType(Firework),
        ),
        findsNothing,
      );

      // 2. Koleksi (Grid & List): fireworks activate cleanly and Beranda pauses
      await tester.tap(find.text('Koleksi'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(KoleksiTab), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('koleksi_winter_surface')),
          matching: find.byType(Firework),
        ),
        findsWidgets,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('beranda_winter_surface')),
          matching: find.byType(Firework),
        ),
        findsNothing,
      );

      await tester.tap(find.byKey(const Key('koleksi_view_toggle')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('koleksi_packs_list')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('koleksi_winter_surface')),
          matching: find.byType(Firework),
        ),
        findsWidgets,
      );

      // 3. Profil: fireworks activate cleanly
      await tester.tap(find.text('Profil'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(AccountScreen), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('account_winter_surface')),
          matching: find.byType(Firework),
        ),
        findsWidgets,
      );
      expect(find.byType(Snowfall), findsNothing);
      expect(find.byType(SnowCap), findsNothing);

      // 4. CreatePackDialog modal: compact fireworks activate cleanly inside modal
      await tester.tap(find.text('Buat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(CreatePackDialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('create_pack_winter_surface')),
          matching: find.byType(StickoNewYearSurface),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('create_pack_winter_surface')),
          matching: find.byType(Firework),
        ),
        findsWidgets,
      );
      expect(find.byType(Snowfall), findsNothing);
      expect(find.byType(SnowCap), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Jan 1 Dark Mode renders glowing Fireworks and Jan 2 00:00 reverts cleanly to normal theme',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // January 1 in Dark Mode -> active glowing fireworks
      StickoNewYearSeason.debugNowOverride = DateTime(2027, 1, 1, 20, 0);
      await tester.pumpWidget(
        MaterialApp(
          theme: StickoTheme.dark(),
          home: const AccountScreen(showAppBar: false),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final darkFirework = tester.widget<Firework>(find.byType(Firework).first);
      expect(darkFirework.particleRingGlow, isTrue);
      expect(find.byType(Snowfall), findsNothing);

      // January 2 00:00 -> normal theme (zero fireworks, zero snow)
      StickoNewYearSeason.debugNowOverride = DateTime(2027, 1, 2, 0, 0);
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('jan_2_normal_account'),
          theme: StickoTheme.dark(),
          home: const AccountScreen(showAppBar: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(StickoNewYearSurface), findsNothing);
      expect(find.byType(Firework), findsNothing);
      expect(find.byType(Snowfall), findsNothing);
      expect(find.byType(SnowCap), findsNothing);
    },
  );

  testWidgets(
    'Respects reduced-motion (disableAnimations) and auto-stops fireworks if clock crosses midnight to Jan 2 while app stays open',
    (WidgetTester tester) async {
      StickoNewYearSeason.debugNowOverride = DateTime(2027, 1, 1, 23, 59, 59);
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Reduced motion enabled -> zero fireworks launched
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(430, 932),
            disableAnimations: true,
          ),
          child: MaterialApp(
            theme: StickoTheme.light(),
            home: const AccountScreen(showAppBar: false),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(Firework), findsNothing);

      // Normal motion -> fireworks launch, then clock crosses midnight into Jan 2
      await tester.pumpWidget(
        MaterialApp(
          key: const ValueKey('midnight_rollover'),
          theme: StickoTheme.dark(),
          home: const AccountScreen(showAppBar: false),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byType(Firework), findsWidgets);

      StickoNewYearSeason.debugNowOverride = DateTime(2027, 1, 2, 0, 0, 1);
      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(Firework), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
