import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  Uint8List makeDummyPng() {
    final image = img.Image(width: 96, height: 96);
    img.fill(image, color: img.ColorRgba8(90, 140, 210, 255));
    return Uint8List.fromList(img.encodePng(image));
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sticko_pack_tag_sync_');
    StickerPackManager().resetForTesting();
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
    await StickerPackManager().initialize(
      customStickersDir: tempDir.path,
      force: true,
      seedDeveloperPacks: false,
    );
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'Editing pack tags propagates to all stickers and unselecting removes inherited tags while preserving per-sticker tags',
    () async {
      final manager = StickerPackManager();
      final png = makeDummyPng();

      final pack = await manager.createPack(name: 'Koleksi Kucing');
      // Sticker 1: individually tagged with 'Kucing' and 'Lucu'
      final s1 = await manager.addStickerToPack(
        packIdentifier: pack.identifier,
        imageBytes: png,
        tags: const ['Kucing', 'Lucu'],
      );
      // Sticker 2: no individual tags
      final s2 = await manager.addStickerToPack(
        packIdentifier: pack.identifier,
        imageBytes: png,
      );

      // 1. Select 'Kucing' on pack info -> both stickers have 'Kucing'
      await manager.updatePackInfo(
        packIdentifier: pack.identifier,
        tags: const ['Kucing'],
      );
      var updated = manager.getPack(pack.identifier)!;
      expect(updated.tags, ['Kucing']);
      expect(
        updated.stickers.firstWhere((s) => s.imageFileName == s1.imageFileName).tags,
        containsAll(['Kucing', 'Lucu']),
      );
      expect(
        updated.stickers.firstWhere((s) => s.imageFileName == s2.imageFileName).tags,
        ['Kucing'],
      );

      // 2. Add Sticker 3 while pack has 'Kucing' -> inherits 'Kucing' automatically
      final s3 = await manager.addStickerToPack(
        packIdentifier: pack.identifier,
        imageBytes: png,
        tags: const ['Meme'],
      );
      updated = manager.getPack(pack.identifier)!;
      expect(
        updated.stickers.firstWhere((s) => s.imageFileName == s3.imageFileName).tags,
        containsAll(['Meme', 'Kucing']),
      );

      // Simulate app restart to ensure manual_tags persists in JSON
      manager.resetForTesting();
      await manager.initialize(
        customStickersDir: tempDir.path,
        force: true,
        seedDeveloperPacks: false,
      );

      // 3. Unselect 'Kucing' on pack info ->
      //    - Sticker 2 loses 'Kucing' (inherited)
      //    - Sticker 3 loses 'Kucing' (inherited) but keeps 'Meme' (manual)
      //    - Sticker 1 KEEPS 'Kucing' and 'Lucu' (both chosen individually on Sticker 1)
      await manager.updatePackInfo(
        packIdentifier: pack.identifier,
        tags: const [],
      );
      updated = manager.getPack(pack.identifier)!;
      expect(updated.tags, isEmpty);
      expect(
        updated.stickers.firstWhere((s) => s.imageFileName == s1.imageFileName).tags,
        containsAll(['Kucing', 'Lucu']),
      );
      expect(
        updated.stickers.firstWhere((s) => s.imageFileName == s2.imageFileName).tags,
        isEmpty,
      );
      expect(
        updated.stickers.firstWhere((s) => s.imageFileName == s3.imageFileName).tags,
        ['Meme'],
      );
    },
  );

  test(
    'copyStickerToPack and isCompatiblePackType keep Statis, Brat, Animasi, and Video Audio strictly separated',
    () async {
      final manager = StickerPackManager();
      final png = makeDummyPng();

      final staticSrc = await manager.createPack(name: 'Sumber Statis');
      final staticDst = await manager.createPack(name: 'Tujuan Statis');
      final bratPack = await manager.createPack(name: 'Paket Brat', bratStickerPack: true);
      final animPack = await manager.createPack(name: 'Paket Animasi', animatedStickerPack: true);
      final audioPack = await manager.createPack(name: 'Paket Audio', videoAudioStickerPack: true);

      final staticSticker = await manager.addStickerToPack(
        packIdentifier: staticSrc.identifier,
        imageBytes: png,
      );

      // Compatibility matrix
      expect(StickerPackManager.isCompatiblePackType(staticSrc, staticDst), isTrue);
      expect(StickerPackManager.isCompatiblePackType(staticSrc, bratPack), isFalse);
      expect(StickerPackManager.isCompatiblePackType(staticSrc, animPack), isFalse);
      expect(StickerPackManager.isCompatiblePackType(staticSrc, audioPack), isFalse);
      expect(StickerPackManager.isCompatiblePackType(bratPack, staticDst), isFalse);

      // Copying a static sticker into a Brat pack must fail cleanly
      await expectLater(
        () => manager.copyStickerToPack(
          sourcePackIdentifier: staticSrc.identifier,
          sourceFileName: staticSticker.imageFileName,
          targetPackIdentifier: bratPack.identifier,
        ),
        throwsA(isA<Exception>()),
      );

      // Copying a static sticker into another static pack succeeds
      await manager.copyStickerToPack(
        sourcePackIdentifier: staticSrc.identifier,
        sourceFileName: staticSticker.imageFileName,
        targetPackIdentifier: staticDst.identifier,
      );
      expect(manager.getPack(staticDst.identifier)!.stickers.length, 1);
      expect(manager.getPack(bratPack.identifier)!.stickers.length, 0);
    },
  );
}
