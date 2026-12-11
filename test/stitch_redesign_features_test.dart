import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/backup_restore_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/screens/all_categories_screen.dart';
import 'package:sticker_flutter/ui/screens/beranda_tab.dart';
import 'package:sticker_flutter/ui/screens/category_stickers_screen.dart';
import 'package:sticker_flutter/ui/screens/export_quality_screen.dart';
import 'package:sticker_flutter/ui/screens/koleksi_tab.dart';
import 'package:sticker_flutter/ui/screens/notification_settings_screen.dart';
import 'package:sticker_flutter/ui/screens/pack_detail_screen.dart';
import 'package:sticker_flutter/ui/screens/search_results_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/add_sticker_sheet.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/brat_sticker_sheet.dart';
import 'package:sticker_flutter/ui/widgets/create_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/edit_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/sticker_preview_sheet.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:sticker_flutter/ui/widgets/sticko_pull_to_refresh.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory stickersDir;
  late Directory backupsDir;
  const channel = MethodChannel('com.pkri.sticko/stickers');

  Uint8List makeTransparentIconPng({int r = 40, int g = 140, int b = 220}) {
    final canvas = img.Image(width: 120, height: 120, numChannels: 4);
    img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 0));
    img.fillRect(
      canvas,
      x1: 30,
      y1: 30,
      x2: 90,
      y2: 90,
      color: img.ColorRgba8(r, g, b, 255),
    );
    return Uint8List.fromList(img.encodePng(canvas));
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stitch_redesign_test_');
    stickersDir = Directory('${tempDir.path}/stickers')
      ..createSync(recursive: true);
    backupsDir = Directory('${tempDir.path}/backups')
      ..createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'getStickersDirectory':
          return stickersDir.path;
        case 'checkWhatsAppInstalled':
          return {'whatsapp': true, 'whatsapp_business': false};
        case 'isStickerPackAdded':
          return false;
        default:
          return null;
      }
    });

    StickerPackManager().resetForTesting();
    CreatorProfileService().resetForTesting(customDir: tempDir.path);
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
    BackupRestoreService().resetForTesting(customDir: backupsDir.path);
    await StickerPackManager().initialize(
      customStickersDir: stickersDir.path,
      force: true,
    );
  });

  tearDown(() async {
    AppNotification.dismiss();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    StickerPackManager().resetForTesting();
    AppPreferencesService().resetForTesting();
    BackupRestoreService().resetForTesting();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Hashtag & Search System Tests', () {
    test('StickerCategories exposes 16 Stitch categories and normalizes hashtags cleanly', () {
      expect(StickerCategories.all.length, equals(16));
      expect(StickerCategories.featured.length, equals(8));
      expect(StickerCategories.normalizeTag('#Kopi  Pagi'), equals('Kopi Pagi'));
      expect(
        StickerCategories.deduplicateTags(['#kucing', 'Kucing', 'KopiPagi', '']),
        equals(['kucing', 'KopiPagi']),
      );
      expect(StickerCategories.formatHashtag('KopiPagi'), equals('#KopiPagi'));
    });

    test('Persists preset & custom sticker hashtags, searches packs/stickers, and filters categories', () async {
      final manager = StickerPackManager();
      final pack = await manager.createPack(
        name: 'Ngopi Santai',
        publisher: 'Barista',
        tags: const ['Kopi', 'Populer'],
      );
      final sticker = await manager.addStickerToPack(
        packIdentifier: pack.identifier,
        imageBytes: makeTransparentIconPng(),
        tags: const ['Kucing', '#KopiPagi'],
      );

      expect(sticker.tags, containsAll(['Kucing', 'KopiPagi']));
      expect(AppPreferencesService().customTags, contains('KopiPagi'));

      // Reload from contents.json to verify persistence
      await manager.initialize(
        customStickersDir: stickersDir.path,
        force: true,
      );
      final reloadedPack = manager.getPack(pack.identifier)!;
      expect(reloadedPack.stickers.first.tags, containsAll(['Kucing', 'KopiPagi']));

      // Search by custom hashtag
      final searchRes = manager.search('#KopiPagi');
      expect(searchRes.packs.length, equals(1));
      expect(searchRes.stickers.length, equals(1));
      expect(searchRes.stickers.first.sticker.imageFileName, equals(sticker.imageFileName));

      // Filter by preset category Kucing
      final catMatches = manager.getStickersByCategory(
        StickerCategories.findByIdOrLabel('kucing')!,
      );
      expect(catMatches.length, equals(1));

      // Update sticker tags in-place
      final updated = await manager.updateStickerTags(
        packIdentifier: pack.identifier,
        fileName: sticker.imageFileName,
        tags: const ['Meme', 'Ngantor'],
      );
      expect(updated.tags, equals(['Meme', 'Ngantor']));
      expect(manager.search('#Ngantor').stickers.length, equals(1));
    });

    test('Favorites, pack info editing, and copying sticker from developer pack to user pack', () async {
      final manager = StickerPackManager();
      await manager.initialize(
        customStickersDir: stickersDir.path,
        force: true,
        seedDeveloperPacks: true,
        developerTemplates: const [
          DeveloperStickerPackTemplate(
            identifier: 'dev_stiker_kucing_1',
            name: 'Stiker-Kucing-1',
            publisher: 'pkri',
            assetFolder: 'lib/images/template-1',
            defaultEmojis: ['🐱'],
            defaultTags: ['Kucing', 'Hewan', 'Populer'],
            assetFiles: [
              'lib/images/template-1/FB_IMG_1703990372881.jpg',
              'lib/images/template-1/FB_IMG_1704016140272.jpg',
              'lib/images/template-1/FB_IMG_1704456208378.jpg',
            ],
          ),
        ],
      );

      final devPack = manager.getPack('dev_stiker_kucing_1')!;
      expect(devPack.stickers.first.tags, contains('Kucing'));

      // Toggle favorite on developer pack
      final favNow = await manager.toggleFavoritePack(devPack.identifier);
      expect(favNow, isTrue);
      expect(manager.getPack(devPack.identifier)!.isFavorite, isTrue);

      // Copy a developer sticker into a personal user pack
      final userPack = await manager.createPack(
        name: 'Favoritku',
        publisher: 'Aku',
      );
      final copied = await manager.copyStickerToPack(
        sourcePackIdentifier: devPack.identifier,
        sourceFileName: devPack.stickers.first.imageFileName,
        targetPackIdentifier: userPack.identifier,
      );
      expect(copied.tags, contains('Kucing'));
      expect(manager.getPack(userPack.identifier)!.stickers.length, equals(1));

      // Update user pack info
      final renamed = await manager.updatePackInfo(
        packIdentifier: userPack.identifier,
        name: 'Koleksi Kucing Pribadi',
        publisher: 'Kreator Baru',
      );
      expect(renamed.name, equals('Koleksi Kucing Pribadi'));
      expect(renamed.publisher, equals('Kreator Baru'));
    });
  });

  group('Export Quality, Die-Cut, Preferences & Backup Pruning Tests', () {
    test('StickerImageProcessor applies die-cut outline, opaque background, and exports 1024 PNG', () async {
      final srcPng = makeTransparentIconPng(r: 20, g: 90, b: 200);

      // Keep transparency = false + dieCutOutline = true
      final processed = await StickerImageProcessor.processToStickerWebp(
        srcPng,
        keepTransparency: false,
        dieCutOutline: true,
        maxBytes: 75 * 1024,
      );
      expect(processed.webpBytes.lengthInBytes, lessThanOrEqualTo(75 * 1024));
      final decoded = img.decodeWebP(processed.webpBytes)!;
      expect(decoded.width, equals(512));
      expect(decoded.height, equals(512));
      // Corner pixel is white opaque when keepTransparency is false
      final corner = decoded.getPixel(0, 0);
      expect(corner.a, equals(255));
      expect(corner.r, greaterThan(240));

      // Ultra Print 1024x1024 PNG export
      final png1024 = await StickerImageProcessor.exportHighResPng1024(
        srcPng,
        keepTransparency: true,
        dieCutOutline: true,
      );
      final decodedPng = img.decodePng(png1024)!;
      expect(decodedPng.width, equals(1024));
      expect(decodedPng.height, equals(1024));
    });

    test('AppPreferencesService evaluates quiet hours (22:00-07:00) and persists theme & quality', () async {
      final prefs = AppPreferencesService();
      await prefs.setThemeMode(ThemeMode.dark);
      await prefs.setExportQualityPreset(ExportQualityPreset.standardWebp);
      await prefs.setDieCutOutline(true);
      await prefs.setKeepTransparency(false);
      await prefs.setNotificationPreference(quietHours: true, apkUpdates: true);

      // 23:30 is in quiet hours -> status bar update notification suppressed
      expect(
        prefs.isInQuietHours(DateTime(2026, 12, 3, 23, 30)),
        isTrue,
      );
      expect(
        prefs.shouldShowApkUpdateNotification(DateTime(2026, 12, 3, 23, 30)),
        isFalse,
      );
      // 10:00 is outside quiet hours -> allowed
      expect(
        prefs.isInQuietHours(DateTime(2026, 12, 3, 10, 0)),
        isFalse,
      );
      expect(
        prefs.shouldShowApkUpdateNotification(DateTime(2026, 12, 3, 10, 0)),
        isTrue,
      );

      // Reload from disk to verify persistence
      await prefs.load(customDir: tempDir.path);
      expect(prefs.themeMode, equals(ThemeMode.dark));
      expect(prefs.exportQualityPreset, equals(ExportQualityPreset.standardWebp));
      expect(prefs.dieCutOutline, isTrue);
      expect(prefs.keepTransparency, isFalse);
    });

    test('BackupRestoreService.pruneLocalBackups keeps at most 5 newest archives', () async {
      final manager = StickerPackManager();
      final pack = await manager.createPack(name: 'Pack Backup');
      await manager.addStickerToPack(
        packIdentifier: pack.identifier,
        imageBytes: makeTransparentIconPng(),
      );

      final backupService = BackupRestoreService();
      for (int i = 0; i < 7; i++) {
        await backupService.exportBackupZip(
          customBackupDir: backupsDir.path,
          customStickersDir: stickersDir.path,
        );
        await Future<void>.delayed(const Duration(milliseconds: 15));
      }

      final before = await backupService.getLocalBackups(
        customBackupDir: backupsDir.path,
      );
      expect(before.length, equals(7));

      await backupService.pruneLocalBackups(
        keepCount: 5,
        customBackupDir: backupsDir.path,
      );

      final after = await backupService.getLocalBackups(
        customBackupDir: backupsDir.path,
      );
      expect(after.length, equals(5));
    });
  });

  group('Stitch Redesign Widget Screens Tests', () {
    testWidgets('AllCategoriesScreen filters categories and CategoryStickersScreen opens StickerPreviewSheet', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final manager = StickerPackManager();
      await tester.runAsync(() async {
        final pack = await manager.createPack(name: 'Paket Meow');
        await manager.addStickerToPack(
          packIdentifier: pack.identifier,
          imageBytes: makeTransparentIconPng(),
          tags: const ['Kucing'],
        );
      });

      await tester.pumpWidget(const MaterialApp(home: AllCategoriesScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Semua Kategori'), findsOneWidget);
      expect(find.text('Kucing'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('all_categories_search_input')),
        'Kucing',
      );
      await tester.pumpAndSettle();
      expect(find.text('Kucing'), findsWidgets);

      // Navigate into CategoryStickersScreen directly and tap sticker -> opens StickerPreviewSheet
      await tester.pumpWidget(
        MaterialApp(
          home: CategoryStickersScreen(
            category: StickerCategories.findByIdOrLabel('kucing')!,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Kucing'), findsOneWidget);
      expect(find.text('Semua stiker kucing'), findsOneWidget);

      // Tap first sticker tile in category grid -> StickerPreviewSheet
      await tester.tap(find.byType(Image).first);
      await tester.pumpAndSettle();
      expect(find.text('Tagar Kategori'), findsOneWidget);
      expect(find.text('Simpan ke Paket'), findsOneWidget);
    });

    testWidgets('SearchResultsScreen searches stickers & custom tags, and EditPackDialog edits pack', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final manager = StickerPackManager();
      late final String packId;
      await tester.runAsync(() async {
        final pack = await manager.createPack(
          name: 'Kopi Pagi',
          publisher: 'Barista',
        );
        packId = pack.identifier;
        await manager.addStickerToPack(
          packIdentifier: packId,
          imageBytes: makeTransparentIconPng(),
          tags: const ['Kopi', 'Ngantor'],
        );
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: SearchResultsScreen(initialQuery: '#Ngantor'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Kopi Pagi'), findsWidgets);

      // Verify SearchResultsScreen search bar radius 7, animated hidden search icon,
      // Paket Terkait radius 7 no shadow, bare sticker image tile, and X button clears & exits
      final searchBar = tester.widget<Container>(
        find.byKey(const Key('search_results_bar_container')),
      );
      expect(
        (searchBar.decoration as BoxDecoration).borderRadius,
        equals(BorderRadius.circular(7)),
      );
      expect(
        tester.getSize(find.byKey(const Key('search_results_leading_icon'))).width,
        equals(0),
      );
      final relatedPacksCard = tester.widget<StickoCard>(
        find.byKey(const Key('search_related_packs_card')),
      );
      expect(relatedPacksCard.borderRadius, equals(7));
      expect(relatedPacksCard.showShadow, isFalse);
      expect(
        find.byKey(const Key('search_results_clear_exit_btn')),
        findsOneWidget,
      );
      final stickerFile = manager.getPack(packId)!.stickers.first.imageFileName;
      expect(
        find.byKey(ValueKey('search_sticker_tile_$stickerFile')),
        findsOneWidget,
      );

      // Tapping X on SearchResultsScreen exits back to caller route
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(ctx).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        const SearchResultsScreen(initialQuery: '#Ngantor'),
                  ),
                ),
                child: const Text('Buka Pencarian'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Buka Pencarian'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search_results_input')), findsOneWidget);
      await tester.tap(find.byKey(const Key('search_results_clear_exit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Buka Pencarian'), findsOneWidget);

      // EditPackDialog updates pack info cleanly
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EditPackDialog(pack: manager.getPack(packId)!),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Info Paket'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('edit_pack_name_input')),
        'Kopi Sore',
      );
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('edit_pack_save_btn')));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();

      expect(manager.getPack(packId)!.name, equals('Kopi Sore'));
    });

    testWidgets('ExportQualityScreen and NotificationSettingsScreen toggle preferences cleanly', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const MaterialApp(home: ExportQualityScreen()));
      await tester.pumpAndSettle();

      expect(find.text('Kualitas Ekspor'), findsOneWidget);
      expect(find.text('HD Matte Vektor'), findsOneWidget);
      expect(find.text('Standar (WebP)'), findsOneWidget);
      expect(find.text('Ultra Cetak (PNG)'), findsOneWidget);

      await tester.tap(find.text('Standar (WebP)'));
      await tester.pumpAndSettle();
      expect(
        AppPreferencesService().exportQualityPreset,
        equals(ExportQualityPreset.standardWebp),
      );

      await tester.pumpWidget(
        const MaterialApp(home: NotificationSettingsScreen()),
      );
      await tester.pumpAndSettle();

      expect(find.text('Notifikasi'), findsOneWidget);
      expect(find.text('Pembaruan Versi APK'), findsOneWidget);
      await tester.tap(find.byKey(const Key('notif_apk_updates_switch')));
      await tester.pumpAndSettle();
      expect(AppPreferencesService().notifApkUpdates, isFalse);

      // Acara & Komunitas cannot be activated and shows top "sedang dalam pengembangan" notification
      await tester.tap(find.byKey(const Key('notif_community_events_switch')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(AppPreferencesService().notifCommunityEvents, isFalse);
      expect(
        find.text('Acara & Komunitas sedang dalam pengembangan'),
        findsOneWidget,
      );

      AppNotification.dismiss();
      await tester.pump();
    });

    testWidgets('Custom vector WhatsApp logos, Sticko logo, checkerboard & all 16 category icons render cleanly', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Wrap(
              children: [
                for (final v in WhatsAppLogoVariant.values) ...[
                  WhatsAppLogo(variant: v, brandColored: true),
                  WhatsAppLogo(variant: v, brandColored: false),
                ],
                const StickoBrandLogo(size: 40),
                const StickoCheckerboardIcon(size: 20),
                for (final cat in StickerCategories.all)
                  StickoCategoryIcon(categoryId: cat.id, size: 22),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(WhatsAppLogo), findsNWidgets(10));
      expect(find.byType(StickoBrandLogo), findsOneWidget);
      expect(find.byType(StickoCheckerboardIcon), findsOneWidget);
      expect(find.byType(StickoCategoryIcon), findsNWidgets(16));
    });

    testWidgets(
      'BerandaTab hero banner uses transparent bg, border, radius 7 and keeps slide & indicator synced after scrolling off-screen',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final manager = StickerPackManager();
        await tester.runAsync(() async {
          await manager.initialize(
            customStickersDir: stickersDir.path,
            force: true,
            seedDeveloperPacks: true,
            developerTemplates: const [
              DeveloperStickerPackTemplate(
                identifier: 'dev_stiker_kucing_1',
                name: 'Stiker-Kucing-1',
                publisher: 'pkri',
                assetFolder: 'lib/images/template-1',
                defaultEmojis: ['🐱'],
                assetFiles: [
                  'lib/images/template-1/FB_IMG_1703990372881.jpg',
                ],
              ),
              DeveloperStickerPackTemplate(
                identifier: 'dev_stiker_anime_1',
                name: 'Stiker-Anime-1',
                publisher: 'pkri',
                assetFolder: 'lib/images/template-2',
                defaultEmojis: ['✨'],
                assetFiles: [
                  'lib/images/template-2/88dc1bd63324aaf5383b778f18cddd94.jpg',
                ],
              ),
              DeveloperStickerPackTemplate(
                identifier: 'dev_stiker_kartun_1',
                name: 'Stiker-Kartun-1',
                publisher: 'pkri',
                assetFolder: 'lib/images/template-3',
                defaultEmojis: ['😂'],
                assetFiles: [
                  'lib/images/template-3/image.png',
                ],
              ),
              DeveloperStickerPackTemplate(
                identifier: 'dev_stiker_baru_4',
                name: 'Stiker-Dev-Terbaru',
                publisher: 'pkri',
                assetFolder: 'lib/images/template-3',
                defaultEmojis: ['🔥'],
                assetFiles: [
                  'lib/images/template-3/image copy 2.png',
                ],
              ),
            ],
          );
          await manager.createPack(name: 'Paket User Tidak Di Banner', publisher: 'Aku');
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: BerandaTab(onCreatePackTap: () {}),
            ),
          ),
        );
        await tester.pump();

        // 1. Verify transparent bg, border, borderRadius 7, and strictly max 3 developer slides (newest first)
        final bannerContainer = tester.widget<Container>(
          find.byKey(const Key('beranda_hero_banner_container')),
        );
        final decoration = bannerContainer.decoration! as BoxDecoration;
        expect(decoration.color, equals(Colors.transparent));
        expect(decoration.border, isNotNull);
        expect(decoration.borderRadius, equals(BorderRadius.circular(7)));
        expect(find.byKey(const ValueKey('beranda_hero_dot_0')), findsOneWidget);
        expect(find.byKey(const ValueKey('beranda_hero_dot_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('beranda_hero_dot_2')), findsOneWidget);
        expect(find.byKey(const ValueKey('beranda_hero_dot_3')), findsNothing);
        // Slide 0 is newest developer pack (replaces oldest dev_stiker_kucing_1); user packs excluded
        expect(
          find.descendant(
            of: find.byKey(const Key('beranda_hero_banner_container')),
            matching: find.text('Stiker-Dev-Terbaru'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('beranda_hero_banner_container')),
            matching: find.text('Paket User Tidak Di Banner'),
          ),
          findsNothing,
        );

        // 2. Navigate to 3rd slide (index 2: Stiker-Anime-1, oldest of the 3 newest dev packs) via 3rd indicator dot
        await tester.tap(find.byKey(const ValueKey('beranda_hero_dot_2')));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('beranda_hero_banner_container')),
            matching: find.text('Stiker-Anime-1'),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('beranda_hero_dot_2'))).width,
          equals(24), // 18px active pill + 3px horizontal margin each side
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('beranda_hero_dot_0'))).width,
          equals(12), // 6px inactive dot + 3px horizontal margin each side
        );

        // 3. Scroll far down so hero banner leaves viewport, then scroll back to top
        final listView = find.byType(ListView).first;
        await tester.drag(listView, const Offset(0, -1400));
        await tester.pumpAndSettle();
        await tester.drag(listView, const Offset(0, 1400));
        await tester.pumpAndSettle();

        // 4. Both visible slide and active dot indicator remain strictly in sync on slide 3!
        expect(
          find.descendant(
            of: find.byKey(const Key('beranda_hero_banner_container')),
            matching: find.text('Stiker-Anime-1'),
          ),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('beranda_hero_dot_2'))).width,
          equals(24),
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('beranda_hero_dot_0'))).width,
          equals(12),
        );
      },
    );

    testWidgets(
      'StickoPullToRefresh borderless 4-state choreography: pull -> armed -> refreshing dots -> checkmark -> idle',
      (WidgetTester tester) async {
        int refreshCount = 0;
        Completer<void>? pendingRefresh;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StickoPullToRefresh(
                onRefresh: () {
                  refreshCount++;
                  pendingRefresh = Completer<void>();
                  return pendingRefresh!.future;
                },
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: 15,
                  itemBuilder: (_, i) => ListTile(title: Text('Item $i')),
                ),
              ),
            ),
          ),
        );

        // 1. Idle state: header indicator is hidden
        expect(
          find.byKey(const Key('sticko_pull_refresh_indicator')),
          findsNothing,
        );

        // 2. Partial pull below threshold: not-full indicator + "Tarik untuk segarkan" (no bg/border/shadow)
        final partialGesture = await tester.startGesture(const Offset(200, 150));
        await partialGesture.moveBy(const Offset(0, 70));
        await tester.pump();
        expect(find.text('Tarik untuk segarkan'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('sticko_pull_refresh_indicator')),
            matching: find.byType(DecoratedBox),
          ),
          findsNothing,
        );
        await partialGesture.up();
        await tester.pumpAndSettle();

        expect(refreshCount, equals(0));
        expect(
          find.byKey(const Key('sticko_pull_refresh_indicator')),
          findsNothing,
        );

        // 3. Full pull past threshold: full indicator + "Lepas untuk segarkan"
        final fullGesture = await tester.startGesture(const Offset(200, 150));
        await fullGesture.moveBy(const Offset(0, 120));
        await tester.pump();
        await fullGesture.moveBy(const Offset(0, 140));
        await tester.pump();
        expect(find.text('Lepas untuk segarkan'), findsOneWidget);

        // 4. Release -> "Menyegarkan" with 3 horizontal bouncing dots
        await fullGesture.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        expect(refreshCount, equals(1));
        expect(find.text('Menyegarkan'), findsOneWidget);

        // 5. Complete onRefresh -> checkmark icon + "Diperbarui", then collapses cleanly
        pendingRefresh!.complete();
        await tester.pump(const Duration(milliseconds: 550));
        expect(find.text('Diperbarui'), findsOneWidget);

        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('sticko_pull_refresh_indicator')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'StickoPullToRefresh is enabled only on BerandaTab and omitted on KoleksiTab',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final manager = StickerPackManager();
        await tester.runAsync(() async {
          await manager.initialize(
            customStickersDir: stickersDir.path,
            force: true,
            seedDeveloperPacks: false,
          );
          await manager.createPack(name: 'Paket Uji', publisher: 'Tester');
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: BerandaTab(onCreatePackTap: () {})),
          ),
        );
        await tester.pump();
        expect(find.byType(StickoPullToRefresh), findsOneWidget);
        expect(find.byType(RefreshIndicator), findsNothing);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: KoleksiTab(onCreatePackTap: () {})),
          ),
        );
        await tester.pump();
        expect(find.byType(StickoPullToRefresh), findsNothing);
        expect(find.byType(RefreshIndicator), findsNothing);
      },
    );

    testWidgets(
      'BerandaTab pins search bar below notch and renders pull-to-refresh header cleanly below search bar without overlap',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 820);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final manager = StickerPackManager();
        await tester.runAsync(() async {
          await manager.initialize(
            customStickersDir: stickersDir.path,
            force: true,
            seedDeveloperPacks: false,
          );
          await manager.createPack(name: 'Paket Notch Uji', publisher: 'Tester');
        });

        const notchHeight = 48.0;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(430, 820),
                padding: EdgeInsets.only(top: notchHeight),
              ),
              child: Scaffold(body: BerandaTab(onCreatePackTap: () {})),
            ),
          ),
        );
        await tester.pump();

        final searchRect = tester.getRect(
          find.byKey(const Key('beranda_search_bar_container')),
        );
        expect(searchRect.top, greaterThanOrEqualTo(notchHeight));

        // Pull down inside the scrollable content below the search bar
        final gesture = await tester.startGesture(
          Offset(215, searchRect.bottom + 80),
        );
        await gesture.moveBy(const Offset(0, 30));
        await tester.pump();
        await gesture.moveBy(const Offset(0, 140));
        await tester.pump();

        final indicatorFinder = find.byKey(
          const Key('sticko_pull_refresh_indicator'),
        );
        expect(indicatorFinder, findsOneWidget);

        final indicatorRect = tester.getRect(indicatorFinder);
        // Must stay completely clear of both the notch and the search bar
        expect(indicatorRect.top, greaterThanOrEqualTo(searchRect.bottom));
        expect(indicatorRect.top, greaterThanOrEqualTo(notchHeight));

        await gesture.up();
        await tester.pumpAndSettle();
      },
    );
  });

  group('Empty Default Pack Tags & Custom Categories Flow Tests', () {
    test('Developer packs default to single category tag (Kucing / Anime) while user packs start empty', () async {
      final manager = StickerPackManager();
      final catTemplate =
          DeveloperStickerPacks.templateById('dev_stiker_kucing_1')!;
      final animeTemplate =
          DeveloperStickerPacks.templateById('dev_stiker_anime_1')!;
      expect(catTemplate.defaultTags, equals(['Kucing']));
      expect(animeTemplate.defaultTags, equals(['Anime']));

      final untaggedPack = await manager.createPack(
        name: 'Paket Kucing Polos',
        publisher: 'Aku',
      );
      expect(untaggedPack.tags, isEmpty);

      final sticker = await manager.addStickerToPack(
        packIdentifier: untaggedPack.identifier,
        imageBytes: makeTransparentIconPng(),
      );
      expect(sticker.tags, isEmpty);

      // Must NOT auto-appear under #Kucing simply because the user pack name contains "Kucing"
      final catMatches = manager.getStickersByCategory(
        StickerCategories.findByIdOrLabel('kucing')!,
      );
      expect(catMatches, isEmpty);
    });

    testWidgets(
      'Custom tag created in AddStickerSheet appears in AllCategoriesScreen and AllCategoriesScreen + button adds alternative custom tags',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final manager = StickerPackManager();
        late final String packId;
        await tester.runAsync(() async {
          final pack = await manager.createPack(
            name: 'Koleksi Bebas',
            publisher: 'Kreator',
          );
          packId = pack.identifier;
          await manager.addStickerToPack(
            packIdentifier: packId,
            imageBytes: makeTransparentIconPng(),
            tags: const ['SantuyBanget'],
          );
        });

        // 1. Creating a custom tag in AddStickerSheet immediately registers it in AppPreferencesService
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AddStickerSheet(
                packIdentifier: packId,
                initialImageBytes: makeTransparentIconPng(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final customTagBtn = find.byKey(const Key('editor_add_custom_tag_btn'));
        await tester.ensureVisible(customTagBtn);
        await tester.tap(customTagBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('editor_custom_tag_input')),
          'Kopi Pagi',
        );
        await tester.tap(find.byKey(const Key('editor_custom_tag_submit_btn')));
        await tester.pumpAndSettle();

        expect(AppPreferencesService().customTags, contains('Kopi Pagi'));

        // 2. AllCategoriesScreen displays both custom tags (from sticker & from editor) + black 'Custom' card
        await tester.pumpWidget(const MaterialApp(home: AllCategoriesScreen()));
        await tester.pumpAndSettle();

        final kopiPagiCard = find.byKey(
          const ValueKey('category_card_custom_kopi pagi'),
        );
        await tester.scrollUntilVisible(
          kopiPagiCard,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(kopiPagiCard, findsOneWidget);
        expect(
          find.byKey(const ValueKey('category_card_custom_santuybanget')),
          findsOneWidget,
        );

        // 3. Tapping black 'Custom' card (always last in grid) adds an alternative custom tag directly
        final addCustomCard = find.byKey(
          const Key('all_categories_add_tag_btn'),
        );
        await tester.scrollUntilVisible(
          addCustomCard,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(addCustomCard, findsOneWidget);
        expect(find.descendant(of: addCustomCard, matching: find.text('Custom')), findsOneWidget);
        await tester.tap(addCustomCard);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('add_custom_tag_dialog')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('all_categories_custom_tag_input')),
          'Warkop',
        );
        await tester.runAsync(() async {
          await tester.tap(
            find.byKey(const Key('all_categories_custom_tag_save_btn')),
          );
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pumpAndSettle();

        expect(AppPreferencesService().customTags, contains('Warkop'));
        final warkopCard = find.byKey(
          const ValueKey('category_card_custom_warkop'),
        );
        await tester.scrollUntilVisible(
          warkopCard,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(warkopCard, findsOneWidget);

        // Verify 'Custom' add card remains positioned after the newly added custom tag
        await tester.scrollUntilVisible(
          addCustomCard,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        final warkopRect = tester.getRect(warkopCard);
        final customBtnRect = tester.getRect(addCustomCard);
        expect(
          customBtnRect.top > warkopRect.top ||
              (customBtnRect.top == warkopRect.top &&
                  customBtnRect.left > warkopRect.left),
          isTrue,
        );

        // 4. Tapping custom tag card with tagged sticker opens CategoryStickersScreen with matching item
        final santuyCard = find.byKey(
          const ValueKey('category_card_custom_santuybanget'),
        );
        await tester.ensureVisible(santuyCard);
        await tester.tap(santuyCard);
        await tester.pumpAndSettle();
        expect(find.text('SantuyBanget'), findsOneWidget);
        expect(find.byType(Image), findsOneWidget);

        AppNotification.dismiss();
        await tester.pump();
      },
    );

    testWidgets(
      'CreatePackDialog leaves tags empty by default and allows optional custom tag creation',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: CreatePackDialog()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Tagar Paket'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('create_pack_name_input')),
          'Paket Polosku',
        );

        final submitBtn = find.byKey(const Key('create_pack_submit_btn'));
        await tester.ensureVisible(submitBtn);
        await tester.runAsync(() async {
          await tester.tap(submitBtn);
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pumpAndSettle();

        final created = StickerPackManager().packs.firstWhere(
              (p) => p.name == 'Paket Polosku',
            );
        expect(created.tags, isEmpty);

        AppNotification.dismiss();
        await tester.pump();
      },
    );

    testWidgets(
      'Custom tag input allows letters and spaces only, caps at 10 chars, and turns red at max length',
      (WidgetTester tester) async {
        expect(
          StickerCategories.sanitizeCustomTag('Kopi123!@# Pagi😀'),
          equals('Kopi Pagi'),
        );
        expect(
          StickerCategories.sanitizeCustomTag('ABCDEFGHIJKLMN'),
          equals('ABCDEFGHIJ'),
        );
        expect(StickerCategories.sanitizeCustomTag('12345!@#'), isEmpty);

        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(const MaterialApp(home: AllCategoriesScreen()));
        await tester.pumpAndSettle();

        final addCustomCard = find.byKey(
          const Key('all_categories_add_tag_btn'),
        );
        await tester.scrollUntilVisible(
          addCustomCard,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(addCustomCard);
        await tester.pumpAndSettle();

        final inputFinder = find.byKey(
          const Key('all_categories_custom_tag_input'),
        );

        // Digits & symbols are blocked; spaces + letters allowed (< 10 chars = normal color)
        await tester.enterText(inputFinder, 'Kopi 123!#');
        await tester.pump();
        TextField tf = tester.widget<TextField>(inputFinder);
        expect(tf.controller!.text, equals('Kopi '));
        expect(tf.style?.color, equals(StickoColors.light.onSurface));

        // Reaching 10 chars caps text & turns field red (border, fill, text)
        await tester.enterText(inputFinder, 'Ngopi Pagi123!');
        await tester.pump();
        tf = tester.widget<TextField>(inputFinder);
        expect(tf.controller!.text, equals('Ngopi Pagi'));
        expect(tf.controller!.text.length, equals(10));
        expect(tf.style?.color, equals(StickoColors.light.error));
        final focusedBorder = tf.decoration?.focusedBorder as OutlineInputBorder;
        expect(focusedBorder.borderSide.color, equals(StickoColors.light.error));
      },
    );

    testWidgets(
      'Opening a custom tag replaces header icon with delete button that removes only the tag and keeps stickers intact',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final manager = StickerPackManager();
        late final String packId;
        await tester.runAsync(() async {
          final pack = await manager.createPack(
            name: 'Paket Hapus Tag',
            publisher: 'Tester',
            tags: const ['Santuy'],
          );
          packId = pack.identifier;
          await manager.addStickerToPack(
            packIdentifier: packId,
            imageBytes: makeTransparentIconPng(),
            tags: const ['Santuy', 'Kucing'],
          );
        });

        // Preset category must NOT display delete button in header
        await tester.pumpWidget(
          MaterialApp(
            home: CategoryStickersScreen(
              category: StickerCategories.findByIdOrLabel('kucing')!,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('category_delete_custom_tag_btn')),
          findsNothing,
        );

        // Open custom tag from AllCategoriesScreen -> header shows delete icon button
        await tester.pumpWidget(const MaterialApp(home: AllCategoriesScreen()));
        await tester.pumpAndSettle();

        final santuyCard = find.byKey(
          const ValueKey('category_card_custom_santuy'),
        );
        await tester.scrollUntilVisible(
          santuyCard,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(santuyCard);
        await tester.pumpAndSettle();

        final deleteBtn = find.byKey(
          const Key('category_delete_custom_tag_btn'),
        );
        expect(deleteBtn, findsOneWidget);

        // Tapping delete removes tag directly without dialog, pops back, and preserves sticker
        await tester.runAsync(() async {
          await tester.tap(deleteBtn);
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pumpAndSettle();

        expect(find.text('Semua Kategori'), findsOneWidget);
        expect(AppPreferencesService().customTags, isNot(contains('Santuy')));
        expect(
          find.byKey(const ValueKey('category_card_custom_santuy')),
          findsNothing,
        );

        final packAfter = manager.getPack(packId)!;
        expect(packAfter.stickers.length, equals(1));
        expect(packAfter.tags, isEmpty);
        expect(packAfter.stickers.first.tags, equals(['Kucing']));

        AppNotification.dismiss();
        await tester.pump();
      },
    );

    testWidgets(
      'Developer pack default tags cannot be deselected/removed and total tag selection is capped at 5',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final manager = StickerPackManager();
        await tester.runAsync(() async {
          await manager.initialize(
            customStickersDir: stickersDir.path,
            force: true,
            seedDeveloperPacks: true,
            developerTemplates: const [
              DeveloperStickerPackTemplate(
                identifier: 'dev_stiker_kucing_1',
                name: 'Stiker-Kucing-1',
                publisher: 'pkri',
                assetFolder: 'lib/images/template-1',
                defaultEmojis: ['🐱'],
                defaultTags: ['Kucing'],
                assetFiles: [
                  'lib/images/template-1/FB_IMG_1703990372881.jpg',
                ],
              ),
            ],
          );
        });

        final devPack = manager.getPack('dev_stiker_kucing_1')!;
        final stickerFile = devPack.stickers.first.imageFileName;

        // 1. Service layer preserves locked default tag 'Kucing' and caps at 5 total
        final updated = await manager.updateStickerTags(
          packIdentifier: devPack.identifier,
          fileName: stickerFile,
          tags: const ['Populer', 'Anime', 'Kartun', 'Absurd', 'Santai', 'Kerja'],
        );
        expect(updated.tags.length, equals(5));
        expect(updated.tags.first, equals('Kucing'));
        expect(
          updated.tags,
          equals(['Kucing', 'Populer', 'Anime', 'Kartun', 'Absurd']),
        );

        // Reset to just ['Kucing'] to test UI interactions in StickerPreviewSheet
        await manager.updateStickerTags(
          packIdentifier: devPack.identifier,
          fileName: stickerFile,
          tags: const ['Kucing'],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StickerPreviewSheet(
                packIdentifier: devPack.identifier,
                stickerFileName: stickerFile,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 2. Tapping locked '#Kucing' chip keeps it selected (cannot be removed)
        final kucingChip = find.byKey(const ValueKey('preview_tag_chip_kucing'));
        expect(kucingChip, findsOneWidget);
        await tester.tap(kucingChip);
        await tester.pump();

        // 3. Adding 4 more tags reaches max 5; attempting a 6th tag is blocked
        for (final id in ['ekspresi', 'populer', 'anime', 'hitam', 'kartun']) {
          final chip = find.byKey(ValueKey('preview_tag_chip_$id'));
          await tester.scrollUntilVisible(
            chip,
            120,
            scrollable: find.descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            ).first,
          );
          await tester.tap(chip);
          await tester.pump();
        }

        // Save tags and confirm Kucing stayed + total capped at 5 (Kartun rejected)
        final saveTagsBtn = find.text('Simpan Tagar');
        await tester.ensureVisible(saveTagsBtn);
        await tester.runAsync(() async {
          await tester.tap(saveTagsBtn);
          await Future<void>.delayed(const Duration(milliseconds: 60));
        });
        await tester.pumpAndSettle();

        final savedTags =
            manager.getPack(devPack.identifier)!.stickers.first.tags;
        expect(savedTags.length, equals(5));
        expect(savedTags, contains('Kucing'));
        expect(savedTags, isNot(contains('Kartun')));

        AppNotification.dismiss();
        await tester.pump();
      },
    );
  });

  group('Brat Text Sticker Pack & Maker Tests', () {
    test('BratStickerPainter renders exact 512x512 1:1 PNG for white/black themes', () async {
      final whiteBgPng = await BratStickerPainter.renderToPngBytes(
        const BratStickerConfig(
          text: 'lagi mager banget',
          isWhiteBackground: true,
          isBlackText: true,
        ),
      );
      final decodedWhite = img.decodePng(whiteBgPng)!;
      expect(decodedWhite.width, equals(512));
      expect(decodedWhite.height, equals(512));
      final whiteCorner = decodedWhite.getPixel(2, 2);
      expect(whiteCorner.r, equals(255));
      expect(whiteCorner.g, equals(255));
      expect(whiteCorner.b, equals(255));
      // Verify actual dark text pixels were drawn onto the white background
      bool hasDarkTextPixel = false;
      for (int y = 60; y < 452 && !hasDarkTextPixel; y += 4) {
        for (int x = 60; x < 452; x += 4) {
          if (decodedWhite.getPixel(x, y).r < 120) {
            hasDarkTextPixel = true;
            break;
          }
        }
      }
      expect(hasDarkTextPixel, isTrue);

      final blackBgPng = await BratStickerPainter.renderToPngBytes(
        const BratStickerConfig(
          text: 'brat mode',
          isWhiteBackground: false,
          isBlackText: false,
        ),
      );
      final decodedBlack = img.decodePng(blackBgPng)!;
      expect(decodedBlack.width, equals(512));
      expect(decodedBlack.height, equals(512));
      final blackCorner = decodedBlack.getPixel(2, 2);
      expect(blackCorner.r, equals(0));
      expect(blackCorner.g, equals(0));
      expect(blackCorner.b, equals(0));
    });

    testWidgets(
      'CreatePackDialog shows Stiker Brat on row 2 with blue NEW badge (black text) and PackDetailScreen opens BratStickerSheet',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: CreatePackDialog())),
        );
        await tester.pumpAndSettle();

        final staticRect = tester.getRect(
          find.byKey(const Key('pack_type_static')),
        );
        final bratFinder = find.byKey(const Key('pack_type_brat'));
        expect(bratFinder, findsOneWidget);
        expect(find.text('Stiker Brat'), findsOneWidget);
        final bratRect = tester.getRect(bratFinder);
        // Row 2 is strictly below Row 1
        expect(bratRect.top, greaterThan(staticRect.bottom));

        // Verify blue rounded NEW badge with black text at top-right of Stiker Brat card
        final badgeFinder = find.byKey(const Key('pack_type_brat_new_badge'));
        expect(badgeFinder, findsOneWidget);
        final badgeContainer = tester.widget<Container>(badgeFinder);
        final badgeDec = badgeContainer.decoration as BoxDecoration;
        expect(badgeDec.color, equals(const Color(0xFF60A5FA)));
        expect(badgeDec.borderRadius, isNotNull);
        final badgeText = tester.widget<Text>(
          find.descendant(of: badgeFinder, matching: find.text('NEW')),
        );
        expect(badgeText.style?.color, equals(Colors.black));
        final badgeRect = tester.getRect(badgeFinder);
        expect(badgeRect.right, greaterThanOrEqualTo(bratRect.center.dx));
        expect(badgeRect.top, lessThanOrEqualTo(bratRect.top + 8));

        // Verify radius 7 from Ikon Paket card through Tipe Paket Stiker & locked author 'pkri • Sticko'
        final coverCard = tester.widget<Container>(
          find.byKey(const Key('create_pack_cover_card')),
        );
        expect(
          (coverCard.decoration as BoxDecoration).borderRadius,
          equals(BorderRadius.circular(7)),
        );
        final nameInput = tester.widget<TextField>(
          find.byKey(const Key('create_pack_name_input')),
        );
        expect(
          (nameInput.decoration!.enabledBorder as OutlineInputBorder)
              .borderRadius,
          equals(BorderRadius.circular(7)),
        );
        final authorInput = tester.widget<TextField>(
          find.byKey(const Key('create_pack_author_input')),
        );
        expect(authorInput.enabled, isFalse);
        expect(authorInput.controller!.text, equals('pkri • Sticko'));
        expect(
          (authorInput.decoration!.disabledBorder as OutlineInputBorder)
              .borderRadius,
          equals(BorderRadius.circular(7)),
        );

        // Verify borderless blue info box updates for every pack type (Statis, Animasi, Audio, Brat)
        final infoBoxFinder = find.byKey(const Key('create_pack_type_info_box'));
        expect(infoBoxFinder, findsOneWidget);
        final staticDec =
            tester.widget<Container>(infoBoxFinder).decoration as BoxDecoration;
        expect(staticDec.border, isNull);
        expect(staticDec.borderRadius, equals(BorderRadius.circular(7)));
        expect(find.textContaining('PNG, JPG, atau WebP'), findsOneWidget);

        await tester.tap(find.byKey(const Key('pack_type_gif')));
        await tester.pump();
        expect(find.textContaining('animasi .gif'), findsOneWidget);

        await tester.tap(find.byKey(const Key('pack_type_video_audio')));
        await tester.pump();
        expect(find.textContaining('video .mp4'), findsOneWidget);

        // Create a Brat pack
        await tester.enterText(
          find.byKey(const Key('create_pack_name_input')),
          'Paket Bratku',
        );
        await tester.tap(bratFinder);
        await tester.pumpAndSettle();
        expect(find.textContaining('gaya Brat 1:1'), findsOneWidget);

        final submitBtn = find.byKey(const Key('create_pack_submit_btn'));
        await tester.ensureVisible(submitBtn);
        await tester.runAsync(() async {
          await tester.tap(submitBtn);
          await Future<void>.delayed(const Duration(milliseconds: 80));
        });
        await tester.pumpAndSettle();

        final manager = StickerPackManager();
        final bratPack = manager.packs.firstWhere(
          (p) => p.name == 'Paket Bratku',
        );
        expect(bratPack.bratStickerPack, isTrue);
        expect(bratPack.animatedStickerPack, isFalse);
        expect(bratPack.videoAudioStickerPack, isFalse);
        expect(bratPack.typeLabel, equals('Brat'));

        // Open PackDetailScreen for the Brat pack -> tapping Tambah opens BratStickerSheet
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: PackDetailScreen(packIdentifier: bratPack.identifier),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('BRAT'), findsOneWidget);
        await tester.tap(find.byKey(const Key('pack_detail_add_sticker_slot')));
        await tester.pumpAndSettle();

        expect(find.text('Buat Stiker Brat'), findsOneWidget);
        expect(find.text('Emoji Stiker'), findsNothing);
        expect(find.text('1:1'), findsNothing);
        expect(find.text('Warna Latar'), findsNothing);
        expect(find.text('Warna Teks'), findsNothing);
        expect(find.byKey(const Key('brat_preview_canvas')), findsOneWidget);

        // Verify gray preview stage has radius 7 and sticker canvas has no shadow
        final stage = tester.widget<Container>(
          find.byKey(const Key('brat_preview_stage')),
        );
        expect(
          (stage.decoration as BoxDecoration).borderRadius,
          equals(BorderRadius.circular(7)),
        );
        final canvasBox = tester.widget<Container>(
          find.byKey(const Key('brat_preview_canvas')),
        );
        expect((canvasBox.decoration as BoxDecoration).boxShadow, isNull);

        // Type text, tap single Swap Color button, and save
        await tester.enterText(
          find.byKey(const Key('brat_text_input')),
          'mager poll',
        );
        await tester.tap(find.byKey(const Key('brat_swap_colors_btn')));
        await tester.pump();

        final saveBtn = find.byKey(const Key('brat_save_sticker_btn'));
        await tester.ensureVisible(saveBtn);
        await tester.runAsync(() async {
          await tester.tap(saveBtn);
          await Future<void>.delayed(const Duration(milliseconds: 250));
        });
        await tester.pumpAndSettle();

        final reloadedPack = manager.getPack(bratPack.identifier)!;
        expect(reloadedPack.stickers.length, equals(1));
        final savedSticker = reloadedPack.stickers.first;
        expect(savedSticker.bratText, equals('mager poll'));
        expect(savedSticker.bratWhiteBackground, isFalse);
        final savedPath = manager.getStickerFilePath(
          reloadedPack.identifier,
          savedSticker.imageFileName,
        )!;
        expect(File(savedPath).existsSync(), isTrue);

        // Tapping the saved Brat sticker in PackDetailScreen opens preview-only + tags (no text input, no border)
        await tester.tap(
          find.byKey(ValueKey('sticker_tile_tap_${savedSticker.imageFileName}')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Pratinjau Stiker Brat'), findsOneWidget);
        expect(
          find.byKey(const Key('brat_existing_sticker_preview')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('brat_text_input')), findsNothing);
        expect(find.text('Teks Stiker'), findsNothing);
        expect(find.text('Tagar Paket'), findsOneWidget);
        final previewBox = tester.widget<Container>(
          find.byKey(const Key('brat_preview_canvas')),
        );
        expect((previewBox.decoration as BoxDecoration).border, isNull);
        expect((previewBox.decoration as BoxDecoration).boxShadow, isNull);

        AppNotification.dismiss();
        await tester.pump();
      },
    );
  });
}
