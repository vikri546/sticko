import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/duplicate_stickers_service.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_sticker_validator.dart';
import 'package:sticker_flutter/ui/screens/home_screen.dart';
import 'package:sticker_flutter/ui/screens/pack_detail_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/developer_pack_download_button.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  const channel = MethodChannel('com.pkri.sticko/stickers');

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_packs_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
      switch (methodCall.method) {
        case 'getStickersDirectory':
          return tempDir.path;
        case 'checkWhatsAppInstalled':
          return {'whatsapp': true, 'whatsapp_business': false};
        case 'isStickerPackAdded':
          return false;
        default:
          return null;
      }
    });

    StickerPackManager().resetForTesting();
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
    StickoWinterSeason.debugNowOverride = DateTime(2026, 6, 15);
  });

  tearDown(() async {
    StickoWinterSeason.debugNowOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    StickerPackManager().resetForTesting();
    AppPreferencesService().resetForTesting();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('DeveloperStickerPacks (template-1..template-5)', () {
    test(
      'Registry includes template-1..5, template-3 has Kartun tag, template-4/5 have no default tags, and AssetManifest resolves all 30 assets per folder',
      () async {
        expect(DeveloperStickerPacks.packs.length, equals(5));

        final t3 = DeveloperStickerPacks.templateById('dev_stiker_kartun_1')!;
        expect(t3.assetFolder, equals('lib/images/template-3'));
        expect(t3.animatedStickerPack, isFalse);
        expect(t3.defaultTags, equals(['Kartun']));
        expect(t3.autoCropSquare, isTrue);

        final t4 = DeveloperStickerPacks.templateById('dev_stiker_gif_1')!;
        expect(t4.assetFolder, equals('lib/images/template-4(gif)'));
        expect(t4.animatedStickerPack, isTrue);
        expect(t4.defaultTags, isEmpty);
        expect(t4.autoCropSquare, isTrue);

        final t5 = DeveloperStickerPacks.templateById('dev_stiker_gif_2')!;
        expect(t5.assetFolder, equals('lib/images/template-5(gif)'));
        expect(t5.animatedStickerPack, isTrue);
        expect(t5.defaultTags, isEmpty);
        expect(t5.autoCropSquare, isTrue);

        final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
        final assets = manifest.listAssets();
        final t3Assets = assets
            .where((a) => a.startsWith('lib/images/template-3/'))
            .toList();
        final t4Assets = assets
            .where((a) =>
                a.startsWith('lib/images/template-4(gif)/') &&
                a.toLowerCase().endsWith('.gif'))
            .toList();
        final t5Assets = assets
            .where((a) =>
                a.startsWith('lib/images/template-5(gif)/') &&
                a.toLowerCase().endsWith('.gif'))
            .toList();
        expect(t3Assets.length, greaterThanOrEqualTo(30));
        expect(t4Assets.length, equals(30));
        expect(t5Assets.length, equals(30));
      },
    );

    test(
      'Seeds all 30 real images from template-1, template-2, and template-3 by pkri with auto 1:1 center-crop',
      () async {
        final staticTemplates = DeveloperStickerPacks.packs
            .where((t) => !t.animatedStickerPack)
            .toList();
        final manager = StickerPackManager();
        await manager.initialize(
          customStickersDir: tempDir.path,
          force: true,
          seedDeveloperPacks: true,
          developerTemplates: staticTemplates,
        );

        expect(manager.packs.length, equals(3));

        final catPack = manager.getPack('dev_stiker_kucing_1');
        expect(catPack, isNotNull);
        expect(catPack!.name, equals('Stiker-Kucing-1'));
        expect(catPack.publisher, equals('pkri'));
        expect(catPack.isDeveloperPack, isTrue);
        expect(catPack.animatedStickerPack, isFalse);
        expect(catPack.tags, equals(['Kucing']));
        expect(catPack.stickers.length, equals(30));
        expect(catPack.stickers.first.tags, equals(['Kucing']));
        expect(catPack.canAddToWhatsApp, isTrue);

        final animePack = manager.getPack('dev_stiker_anime_1');
        expect(animePack, isNotNull);
        expect(animePack!.name, equals('Stiker-Anime-1'));
        expect(animePack.publisher, equals('pkri'));
        expect(animePack.isDeveloperPack, isTrue);
        expect(animePack.animatedStickerPack, isFalse);
        expect(animePack.tags, equals(['Anime']));
        expect(animePack.stickers.length, equals(30));
        expect(animePack.stickers.first.tags, equals(['Anime']));
        expect(animePack.canAddToWhatsApp, isTrue);

        final kartunPack = manager.getPack('dev_stiker_kartun_1');
        expect(kartunPack, isNotNull);
        expect(kartunPack!.name, equals('Stiker-Kartun-1'));
        expect(kartunPack.publisher, equals('pkri'));
        expect(kartunPack.isDeveloperPack, isTrue);
        expect(kartunPack.animatedStickerPack, isFalse);
        expect(kartunPack.tags, equals(['Kartun']));
        expect(kartunPack.stickers.length, equals(30));
        expect(kartunPack.stickers.first.tags, equals(['Kartun']));
        expect(kartunPack.canAddToWhatsApp, isTrue);

        // All 3 packs must pass official WhatsAppStickerValidator (512x512 WebP <= 100 KB, tray 96x96 <= 50 KB)
        // and every sticker must fill 512x512 edge-to-edge 1:1 (opaque corners, zero letterbox padding).
        for (final pack in [catPack, animePack, kartunPack]) {
          final validation = await WhatsAppStickerValidator.validatePack(
            pack,
            stickersDirectoryPath: tempDir.path,
          );
          expect(validation.isValid, isTrue, reason: validation.errorMessage);
          expect(validation.errors, isEmpty);

          for (final sticker in pack.stickers) {
            final bytes = File(
              '${tempDir.path}/${pack.identifier}/${sticker.imageFileName}',
            ).readAsBytesSync();
            final decoded = img.decodeImage(bytes)!;
            expect(decoded.width, equals(512));
            expect(decoded.height, equals(512));
            expect(decoded.getPixel(0, 0).a, equals(255),
                reason: '${pack.identifier}/${sticker.imageFileName} top-left must be edge-to-edge 1:1');
            expect(decoded.getPixel(511, 511).a, equals(255),
                reason: '${pack.identifier}/${sticker.imageFileName} bottom-right must be edge-to-edge 1:1');
          }
        }

        // Re-initializing must not duplicate or overwrite existing developer packs
        await manager.initialize(
          customStickersDir: tempDir.path,
          force: true,
          seedDeveloperPacks: true,
          developerTemplates: staticTemplates,
        );
        expect(manager.packs.length, equals(3));
        expect(manager.getPack('dev_stiker_kucing_1')!.stickers.length, equals(30));
        expect(manager.getPack('dev_stiker_anime_1')!.stickers.length, equals(30));
        expect(manager.getPack('dev_stiker_kartun_1')!.stickers.length, equals(30));
      },
    );

    test(
      'Seeds real animated GIFs from template-4(gif) and template-5(gif) as 1:1 WebP without tags',
      () async {
        final manager = StickerPackManager();
        await manager.initialize(
          customStickersDir: tempDir.path,
          force: true,
          seedDeveloperPacks: true,
          developerTemplates: const [
            DeveloperStickerPackTemplate(
              identifier: 'dev_stiker_gif_1',
              name: 'Stiker-Gif-1',
              publisher: 'pkri',
              assetFolder: 'lib/images/template-4(gif)',
              animatedStickerPack: true,
              defaultEmojis: ['🔥'],
              defaultTags: [],
              assetFiles: [
                'lib/images/template-4(gif)/Blink Smile GIF by Justin.gif',
                'lib/images/template-4(gif)/Cat GIF.gif',
                'lib/images/template-4(gif)/Cat Wow GIF.gif',
              ],
            ),
            DeveloperStickerPackTemplate(
              identifier: 'dev_stiker_gif_2',
              name: 'Stiker-Gif-2',
              publisher: 'pkri',
              assetFolder: 'lib/images/template-5(gif)',
              animatedStickerPack: true,
              defaultEmojis: ['😆'],
              defaultTags: [],
              assetFiles: [
                'lib/images/template-5(gif)/Sad Cat GIF by sillynub.gif',
                'lib/images/template-5(gif)/Sad Sleep GIF by sillynub.gif',
                'lib/images/template-5(gif)/Christian Bale Oooo GIF.gif',
              ],
            ),
          ],
        );

        final gif1 = manager.getPack('dev_stiker_gif_1');
        final gif2 = manager.getPack('dev_stiker_gif_2');
        expect(gif1, isNotNull);
        expect(gif2, isNotNull);

        for (final pack in [gif1!, gif2!]) {
          expect(pack.animatedStickerPack, isTrue);
          expect(pack.isDeveloperPack, isTrue);
          expect(pack.tags, isEmpty);
          expect(pack.stickers.length, equals(3));
          expect(pack.stickers.every((s) => s.tags.isEmpty), isTrue);

          final validation = await WhatsAppStickerValidator.validatePack(
            pack,
            stickersDirectoryPath: tempDir.path,
          );
          expect(validation.isValid, isTrue, reason: validation.errorMessage);

          for (final sticker in pack.stickers) {
            final bytes = File(
              '${tempDir.path}/${pack.identifier}/${sticker.imageFileName}',
            ).readAsBytesSync();
            expect(StickerImageProcessor.isAnimatedWebp(bytes), isTrue);
            final decoded = img.decodeWebP(bytes)!;
            expect(decoded.width, equals(512));
            expect(decoded.height, equals(512));
            expect(decoded.getPixel(0, 0).a, equals(255));
            expect(decoded.getPixel(511, 511).a, equals(255));
          }
        }
      },
    );

    test(
      'Auto center-crop zooms portrait & landscape images to full 1:1 512x512 without added background, and defaults true for any future template',
      () async {
        // Any future DeveloperStickerPackTemplate automatically gets 1:1 center-crop enabled
        const futureTemplate = DeveloperStickerPackTemplate(
          identifier: 'dev_stiker_future_1',
          name: 'Stiker-Future-1',
          assetFolder: 'lib/images/template-future',
        );
        expect(futureTemplate.autoCropSquare, isTrue);

        // Portrait 300x600: top & bottom 150px are red, center 300x300 is green
        final portrait = img.Image(width: 300, height: 600);
        img.fill(portrait, color: img.ColorRgb8(220, 30, 30));
        img.fillRect(
          portrait,
          x1: 0,
          y1: 150,
          x2: 299,
          y2: 449,
          color: img.ColorRgb8(30, 200, 70),
        );
        final portraitResult = await StickerImageProcessor.processToStickerWebp(
          Uint8List.fromList(img.encodePng(portrait)),
          centerCropSquare: true,
        );
        expect(portraitResult.isValid, isTrue);
        final decodedPortrait = img.decodeImage(portraitResult.webpBytes)!;
        expect(decodedPortrait.width, equals(512));
        expect(decodedPortrait.height, equals(512));
        for (final (x, y) in const [(0, 0), (511, 0), (0, 511), (511, 511), (256, 256)]) {
          final p = decodedPortrait.getPixel(x, y);
          expect(p.a, equals(255), reason: 'Portrait corner ($x,$y) must have no transparent margin');
          expect(p.g, greaterThan(150), reason: 'Portrait ($x,$y) should be zoomed center green');
          expect(p.r, lessThan(90), reason: 'Portrait ($x,$y) should not include cropped red bars');
        }

        // Landscape 600x300: left & right 150px are blue, center 300x300 is yellow
        final landscape = img.Image(width: 600, height: 300);
        img.fill(landscape, color: img.ColorRgb8(30, 70, 220));
        img.fillRect(
          landscape,
          x1: 150,
          y1: 0,
          x2: 449,
          y2: 299,
          color: img.ColorRgb8(235, 210, 30),
        );
        final landscapeResult = await StickerImageProcessor.processToStickerWebp(
          Uint8List.fromList(img.encodePng(landscape)),
          centerCropSquare: true,
        );
        expect(landscapeResult.isValid, isTrue);
        final decodedLandscape = img.decodeImage(landscapeResult.webpBytes)!;
        expect(decodedLandscape.width, equals(512));
        expect(decodedLandscape.height, equals(512));
        for (final (x, y) in const [(0, 0), (511, 0), (0, 511), (511, 511), (256, 256)]) {
          final p = decodedLandscape.getPixel(x, y);
          expect(p.a, equals(255), reason: 'Landscape corner ($x,$y) must have no transparent margin');
          expect(p.r, greaterThan(180), reason: 'Landscape ($x,$y) should be zoomed center yellow');
          expect(p.b, lessThan(90), reason: 'Landscape ($x,$y) should not include cropped blue bars');
        }

        // Tray icon with centerCropSquare: true also fills 96x96 edge-to-edge without padding
        final trayBytes = await StickerImageProcessor.generateTrayIcon(
          Uint8List.fromList(img.encodePng(portrait)),
          centerCropSquare: true,
        );
        final decodedTray = img.decodeImage(trayBytes)!;
        expect(decodedTray.width, equals(96));
        expect(decodedTray.height, equals(96));
        expect(decodedTray.getPixel(0, 0).a, equals(255));
        expect(decodedTray.getPixel(0, 0).g, greaterThan(150));
      },
    );

    test(
      'Developer pack and its stickers cannot be deleted, can be edited/reordered, while user packs can be deleted',
      () async {
        final catOnlyTemplates = [
          DeveloperStickerPacks.templateById('dev_stiker_kucing_1')!,
        ];
        final manager = StickerPackManager();
        await manager.initialize(
          customStickersDir: tempDir.path,
          force: true,
          seedDeveloperPacks: true,
          developerTemplates: catOnlyTemplates,
        );

        final devPack = manager.getPack('dev_stiker_kucing_1')!;
        final firstSticker = devPack.stickers.first;
        final secondSticker = devPack.stickers[1];

        // 1. Deleting developer pack is blocked
        await expectLater(
          () => manager.deletePack(devPack.identifier),
          throwsA(isA<Exception>()),
        );
        expect(manager.getPack(devPack.identifier), isNotNull);

        // 2. Deleting individual sticker inside developer pack is blocked
        await expectLater(
          () => manager.removeStickerFromPack(
            packIdentifier: devPack.identifier,
            fileName: firstSticker.imageFileName,
          ),
          throwsA(isA<Exception>()),
        );
        expect(manager.getPack(devPack.identifier)!.stickers.length, equals(30));

        // 3. Reordering stickers inside developer pack is allowed
        await manager.reorderStickerInPack(
          packIdentifier: devPack.identifier,
          oldIndex: 0,
          newIndex: 1,
        );
        expect(
          manager.getPack(devPack.identifier)!.stickers.first.imageFileName,
          equals(secondSticker.imageFileName),
        );

        // 4. Editing/replacing sticker inside developer pack is allowed & persists across re-init
        final editedImg = img.Image(width: 200, height: 200);
        img.fill(editedImg, color: img.ColorRgb8(240, 154, 6));
        final editedBytes = Uint8List.fromList(img.encodePng(editedImg));

        final targetFile =
            manager.getPack(devPack.identifier)!.stickers.first.imageFileName;
        final replaced = await manager.replaceStickerInPack(
          packIdentifier: devPack.identifier,
          oldFileName: targetFile,
          newImageBytes: editedBytes,
          newEmojis: ['🔥', '🐱'],
        );
        expect(replaced.emojis, equals(['🔥', '🐱']));

        await manager.initialize(
          customStickersDir: tempDir.path,
          force: true,
          seedDeveloperPacks: true,
          developerTemplates: catOnlyTemplates,
        );
        expect(
          manager.getPack(devPack.identifier)!.stickers.first.emojis,
          equals(['🔥', '🐱']),
        );

        // 5. Duplicate cleaner cannot delete stickers belonging to developer pack
        final dupService = DuplicateStickersService();
        final devOccurrence = DuplicateStickerOccurrence(
          packIdentifier: devPack.identifier,
          packName: devPack.name,
          sticker: manager.getPack(devPack.identifier)!.stickers.first,
          filePath: manager.getStickerFilePath(
            devPack.identifier,
            manager.getPack(devPack.identifier)!.stickers.first.imageFileName,
          )!,
          fileSizeBytes: 1000,
        );
        final dupDeleted = await dupService.deleteDuplicate(
          devOccurrence,
          packManager: manager,
        );
        expect(dupDeleted, isFalse);

        // 6. Regular user-created pack and its stickers CAN still be deleted normally
        final userPack = await manager.createPack(name: 'Paket User', publisher: 'User');
        final addedUserSticker = await manager.addStickerToPack(
          packIdentifier: userPack.identifier,
          imageBytes: editedBytes,
        );
        await manager.removeStickerFromPack(
          packIdentifier: userPack.identifier,
          fileName: addedUserSticker.imageFileName,
        );
        expect(manager.getPack(userPack.identifier)!.stickers, isEmpty);

        await manager.deletePack(userPack.identifier);
        expect(manager.getPack(userPack.identifier), isNull);
      },
    );

    testWidgets(
      'Explore (HomeScreen) displays Stiker-Kucing-1 and PackDetailScreen hides delete controls while allowing edit',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        // Seed lightweight developer packs using first 3 real template-1 & template-2 assets
        final manager = StickerPackManager();
        await tester.runAsync(() async {
          await manager.initialize(
            customStickersDir: tempDir.path,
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
                  'lib/images/template-1/FB_IMG_1704016140272.jpg',
                  'lib/images/template-1/FB_IMG_1704456208378.jpg',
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
                  'lib/images/template-2/FB_IMG_1715593448552.jpg',
                  'lib/images/template-2/FB_IMG_1717160938956.jpg',
                ],
              ),
            ],
          );
        });

        // 1. Verify Beranda (HomeScreen) displays both Stiker-Kucing-1 and Stiker-Anime-1 with Bawaan badge
        await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
        await tester.pump();

        expect(find.text('Stiker-Kucing-1'), findsAtLeastNWidgets(1));
        expect(find.text('Stiker-Anime-1'), findsAtLeastNWidgets(1));
        expect(find.text('Bawaan'), findsAtLeastNWidgets(2));

        // 2. Open PackDetailScreen for developer pack: curation mode hides delete pack/sticker, edit pack info, and + Tambah
        await tester.pumpWidget(
          const MaterialApp(
            home: PackDetailScreen(packIdentifier: 'dev_stiker_kucing_1'),
          ),
        );
        await tester.pump();

        expect(find.text('Stiker-Kucing-1'), findsOneWidget);
        expect(find.text('oleh pkri'), findsOneWidget);
        expect(find.text('Bawaan Developer'), findsNothing);
        expect(find.text('Ketuk stiker untuk pratinjau'), findsOneWidget);
        expect(find.text('#1'), findsNothing);
        expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
        expect(find.byIcon(Icons.close_rounded), findsNothing);
        expect(find.byKey(const Key('pack_detail_edit_info_btn')), findsNothing);
        expect(find.text('Tambah'), findsNothing);

        // Verify summary card has radius 7 & no shadow, and type badge sits below cover
        final summaryCard = tester.widget<StickoCard>(
          find.byKey(const Key('pack_detail_summary_card')),
        );
        expect(summaryCard.borderRadius, equals(7));
        expect(summaryCard.showShadow, isFalse);
        final coverRect = tester.getRect(
          find.byKey(const Key('pack_detail_cover_box')),
        );
        final badgeRect = tester.getRect(
          find.byKey(const Key('pack_detail_type_badge')),
        );
        expect(badgeRect.top, greaterThanOrEqualTo(coverRect.bottom));

        // 3. Tapping a sticker inside developer pack opens StickerPreviewSheet (curation + lightweight hashtag edit)
        final firstStickerName =
            manager.getPack('dev_stiker_kucing_1')!.stickers.first.imageFileName;
        await tester.tap(find.byKey(ValueKey('sticker_tile_tap_$firstStickerName')));
        await tester.pumpAndSettle();

        expect(find.text('Tagar Kategori'), findsOneWidget);
        expect(find.byKey(const Key('preview_add_custom_tag_btn')), findsOneWidget);
        expect(find.text('Simpan ke Paket'), findsOneWidget);
        expect(find.text('Edit Stiker'), findsNothing);
        expect(find.text('Bawaan'), findsNothing);
        final previewSubtitle = tester.widget<Text>(
          find.byKey(const Key('sticker_preview_subtitle')),
        );
        expect(
          previewSubtitle.textSpan!.toPlainText(),
          equals('oleh pkri • Statis • Bawaan'),
        );

        final modalContainer = tester.widget<Container>(
          find.byKey(const Key('sticker_preview_modal_container')),
        );
        expect(
          (modalContainer.decoration as BoxDecoration).borderRadius,
          equals(BorderRadius.circular(7)),
        );
        final previewGrayBox = tester.widget<Container>(
          find.byKey(const Key('sticker_preview_gray_box')),
        );
        expect(
          (previewGrayBox.decoration as BoxDecoration).borderRadius,
          equals(BorderRadius.circular(7)),
        );

        // Close preview sheet
        Navigator.of(tester.element(find.text('Tagar Kategori'))).pop();
        await tester.pumpAndSettle();

        // 4. Verify normal user pack STILL shows delete pack, edit info, and delete sticker buttons
        late final String userPackId;
        await tester.runAsync(() async {
          final userPack = await manager.createPack(name: 'Paket Pribadi', publisher: 'Aku');
          userPackId = userPack.identifier;
          final dummy = img.Image(width: 64, height: 64);
          img.fill(dummy, color: img.ColorRgb8(37, 211, 102));
          await manager.addStickerToPack(
            packIdentifier: userPackId,
            imageBytes: Uint8List.fromList(img.encodePng(dummy)),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: PackDetailScreen(packIdentifier: userPackId),
          ),
        );
        await tester.pump();

        expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);
        expect(find.byIcon(Icons.close_rounded), findsOneWidget);
        expect(find.byKey(const Key('pack_detail_edit_info_btn')), findsOneWidget);
      },
    );

    testWidgets(
      'Manual on-demand download: locked developer cards show blurred preview & lock badge, PackDetail allows viewing locked stickers without using them, and downloading unlocks pack with 0-100% progress',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        // Initialize WITHOUT eager seeding (default manual-download mode)
        final manager = StickerPackManager();
        await tester.runAsync(() async {
          await manager.initialize(
            customStickersDir: tempDir.path,
            force: true,
            developerTemplates: const [
              DeveloperStickerPackTemplate(
                identifier: 'dev_stiker_kartun_1',
                name: 'Stiker-Kartun-1',
                publisher: 'pkri',
                assetFolder: 'lib/images/template-3',
                defaultEmojis: ['😂'],
                defaultTags: ['Kartun'],
                assetFiles: [
                  'lib/images/template-3/image.png',
                  'lib/images/template-3/image copy 2.png',
                  'lib/images/template-3/image copy 5.png',
                ],
              ),
            ],
          );
        });

        expect(manager.isDeveloperPackDownloaded('dev_stiker_kartun_1'), isFalse);

        // 1. Beranda shows locked blurred card + Unduh Paket button
        await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
        await tester.pump();

        expect(find.byKey(const ValueKey('beranda_pack_card_dev_stiker_kartun_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('beranda_pack_lock_dev_stiker_kartun_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('beranda_download_dev_dev_stiker_kartun_1')), findsOneWidget);
        expect(find.text('Unduh Paket'), findsOneWidget);

        // 2. Open PackDetailScreen for locked pack: can view all 3 sticker tiles, cannot use/export yet
        await tester.pumpWidget(
          const MaterialApp(
            home: PackDetailScreen(packIdentifier: 'dev_stiker_kartun_1'),
          ),
        );
        await tester.pump();

        expect(find.text('Stiker-Kartun-1'), findsOneWidget);
        expect(find.text('Pratinjau terkunci'), findsOneWidget);
        expect(find.byKey(const ValueKey('locked_sticker_tile_0')), findsOneWidget);
        expect(find.byKey(const ValueKey('locked_sticker_tile_1')), findsOneWidget);
        expect(find.byKey(const ValueKey('locked_sticker_tile_2')), findsOneWidget);
        expect(find.byKey(const Key('pack_detail_download_dev_btn')), findsOneWidget);
        expect(find.byKey(const Key('add_to_whatsapp_button')), findsNothing);

        // Tapping a locked sticker must NOT open StickerPreviewSheet (Simpan ke Paket)
        await tester.tap(find.byKey(const ValueKey('locked_sticker_tile_0')));
        await tester.pump();
        expect(find.text('Simpan ke Paket'), findsNothing);
        await tester.pump(const Duration(seconds: 5));

        // 3. Download manually -> emits progress and transitions seamlessly into unlocked pack
        final observedProgress = <double>[];
        void listener() {
          final p = manager.getDeveloperDownloadProgress('dev_stiker_kartun_1');
          if (p != null) observedProgress.add(p);
        }

        manager.addListener(listener);
        await tester.runAsync(() async {
          final result = await manager.downloadDeveloperPack('dev_stiker_kartun_1');
          expect(result, isNotNull);
          expect(result!.stickers.length, equals(3));
        });
        manager.removeListener(listener);
        await tester.pump();

        expect(observedProgress, isNotEmpty);
        expect(observedProgress.last, equals(1.0));
        expect(manager.isDeveloperPackDownloaded('dev_stiker_kartun_1'), isTrue);
        expect(find.byKey(const Key('pack_detail_download_dev_btn')), findsNothing);
        expect(find.byKey(const Key('add_to_whatsapp_button')), findsOneWidget);

        // 4. Verify DeveloperPackDownloadButton renders percentage progress bar cleanly
        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 280,
                  child: DeveloperPackDownloadButton(
                    progress: 0.45,
                    onPressed: null,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('Mengunduh 45%'), findsWidgets);
      },
    );
  });
}
