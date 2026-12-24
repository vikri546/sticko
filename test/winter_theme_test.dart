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
    tempDir = await Directory.systemTemp.createTemp('sticko_winter_test_');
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
    'StickoWinterSeason activates automatically strictly on December 24-27 only',
    () {
      expect(StickoWinterSeason.isActive(DateTime(2026, 11, 25)), isFalse);
      expect(
        StickoWinterSeason.isActive(DateTime(2026, 12, 23, 23, 59, 59)),
        isFalse,
      );
      expect(
        StickoWinterSeason.isActive(DateTime(2026, 12, 24, 0, 0, 0)),
        isTrue,
      );
      expect(
        StickoWinterSeason.isActive(DateTime(2026, 12, 25, 12, 0, 0)),
        isTrue,
      );
      expect(
        StickoWinterSeason.isActive(DateTime(2026, 12, 26, 18, 30, 0)),
        isTrue,
      );
      expect(
        StickoWinterSeason.isActive(DateTime(2026, 12, 27, 23, 59, 59)),
        isTrue,
      );
      expect(
        StickoWinterSeason.isActive(DateTime(2026, 12, 28, 0, 0, 0)),
        isFalse,
      );
      expect(
        StickoWinterSeason.isActive(DateTime(2026, 12, 31, 23, 59, 59)),
        isFalse,
      );
      expect(StickoWinterSeason.isActive(DateTime(2027, 1, 1)), isFalse);
      expect(StickoWinterSeason.isActive(DateTime(2027, 6, 15)), isFalse);
    },
  );

  testWidgets(
    'During Dec 24-27, winter Snowfall & SnowCap activate automatically on Beranda, Koleksi, Profil, and CreatePackDialog with zero Fireworks and no toggle button',
    (WidgetTester tester) async {
      StickoWinterSeason.debugNowOverride = DateTime(2026, 12, 25, 10, 0);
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
        await manager.createPack(name: 'Salju-Kucing', publisher: 'pkri');
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: StickoTheme.light(),
          darkTheme: StickoTheme.dark(),
          home: const HomeScreen(enableTermuxBotMonitor: false),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      // 1. Beranda: Snowfall active + SnowCaps present, zero fireworks
      final berandaSnowfall = tester.widget<Snowfall>(
        find.descendant(
          of: find.byKey(const Key('beranda_winter_surface')),
          matching: find.byType(Snowfall),
        ),
      );
      expect(berandaSnowfall.enabled, isTrue);
      expect(find.byType(SnowCap), findsWidgets);
      expect(find.byType(Firework), findsNothing);

      // 2. Koleksi (Grid & List): Snowfall active + SnowCaps present
      await tester.tap(find.text('Koleksi'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(KoleksiTab), findsOneWidget);
      final koleksiSnowfall = tester.widget<Snowfall>(
        find.descendant(
          of: find.byKey(const Key('koleksi_winter_surface')),
          matching: find.byType(Snowfall),
        ),
      );
      expect(koleksiSnowfall.enabled, isTrue);
      expect(
        find.descendant(
          of: find.byType(KoleksiTab),
          matching: find.byType(SnowCap),
        ),
        findsWidgets,
      );

      await tester.tap(find.byKey(const Key('koleksi_view_toggle')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('koleksi_packs_list')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(KoleksiTab),
          matching: find.byType(SnowCap),
        ),
        findsWidgets,
      );

      // 3. Profil: Snowfall active + SnowCaps present + NO winter toggle button
      await tester.tap(find.text('Profil'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final accountSnowfall = tester.widget<Snowfall>(
        find.descendant(
          of: find.byKey(const Key('account_winter_surface')),
          matching: find.byType(Snowfall),
        ),
      );
      expect(accountSnowfall.enabled, isTrue);
      expect(
        find.descendant(
          of: find.byType(AccountScreen),
          matching: find.byType(SnowCap),
        ),
        findsWidgets,
      );
      expect(find.text('Tema Salju (Winter)'), findsNothing);
      expect(find.byKey(const Key('winter_theme_on_btn')), findsNothing);
      expect(find.byKey(const Key('winter_theme_off_btn')), findsNothing);

      // 4. CreatePackDialog modal: outer sheet SnowCap + inner Snowfall + 5 inner SnowCaps
      await tester.tap(find.text('Buat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(CreatePackDialog), findsOneWidget);
      expect(find.byKey(const Key('create_pack_sheet_snowcap')), findsOneWidget);
      final modalSnowfall = tester.widget<Snowfall>(
        find.descendant(
          of: find.byKey(const Key('create_pack_winter_surface')),
          matching: find.byType(Snowfall),
        ),
      );
      expect(modalSnowfall.enabled, isTrue);
      expect(
        find.descendant(
          of: find.byType(CreatePackDialog),
          matching: find.byType(SnowCap),
        ),
        findsNWidgets(6),
      );
      expect(find.byType(Firework), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Outside both seasonal windows (Dec 23, Dec 28, Dec 30, Jan 2), all screens render normal theme with zero Snowfall, SnowCap, or Firework',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      for (final offDate in [
        DateTime(2026, 12, 23, 23, 59),
        DateTime(2026, 12, 28, 0, 0),
        DateTime(2026, 12, 30, 23, 59),
        DateTime(2027, 1, 2, 0, 0),
      ]) {
        StickoWinterSeason.debugNowOverride = offDate;

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(offDate.toIso8601String()),
            theme: StickoTheme.light(),
            home: const HomeScreen(enableTermuxBotMonitor: false),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Snowfall), findsNothing);
        expect(find.byType(SnowCap), findsNothing);
        expect(find.byType(Firework), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('acc_${offDate.toIso8601String()}'),
            theme: StickoTheme.dark(),
            home: const AccountScreen(showAppBar: false),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Snowfall), findsNothing);
        expect(find.byType(SnowCap), findsNothing);
        expect(find.byType(Firework), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey('dlg_${offDate.toIso8601String()}'),
            theme: StickoTheme.light(),
            home: const Scaffold(body: CreatePackDialog()),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Snowfall), findsNothing);
        expect(find.byType(SnowCap), findsNothing);
        expect(find.byType(Firework), findsNothing);
      }
    },
  );
}
