import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/create_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory stickersDir;
  const channel = MethodChannel('com.pkri.sticko/stickers');

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dup_pack_name_test_');
    stickersDir = Directory('${tempDir.path}/stickers')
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
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
    StickoWinterSeason.debugNowOverride = DateTime(2026, 6, 15);
    await StickerPackManager().initialize(
      customStickersDir: stickersDir.path,
      force: true,
      seedDeveloperPacks: false,
    );
  });

  tearDown(() {
    StickoWinterSeason.debugNowOverride = null;
    AppNotification.dismiss();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    StickerPackManager().resetForTesting();
    AppPreferencesService().resetForTesting();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('StickerPackManager blocks duplicate pack names on createPack and updatePackInfo', () async {
    final manager = StickerPackManager();
    final packA = await manager.createPack(name: 'Kucing Lucu');
    final packB = await manager.createPack(name: 'Ngopi Santai');

    // Exact, trimmed, and case-insensitive duplicates must fail without creating extra folders
    final dirsBefore = stickersDir.listSync().whereType<Directory>().length;
    await expectLater(
      manager.createPack(name: 'Kucing Lucu'),
      throwsA(isA<Exception>()),
    );
    await expectLater(
      manager.createPack(name: '  kucing lucu  '),
      throwsA(isA<Exception>()),
    );
    expect(manager.packs.length, equals(2));
    expect(stickersDir.listSync().whereType<Directory>().length, equals(dirsBefore));

    // Renaming packB to packA's name must also fail
    await expectLater(
      manager.updatePackInfo(packIdentifier: packB.identifier, name: 'KUCING LUCU'),
      throwsA(isA<Exception>()),
    );
    expect(manager.getPack(packB.identifier)!.name, equals('Ngopi Santai'));

    // Updating packA while keeping its own name succeeds
    final updatedSelf = await manager.updatePackInfo(
      packIdentifier: packA.identifier,
      name: 'Kucing Lucu',
      tags: const ['Kucing'],
    );
    expect(updatedSelf.name, equals('Kucing Lucu'));
    expect(updatedSelf.tags, equals(['Kucing']));
  });

  testWidgets('CreatePackDialog blocks duplicate pack name and shows clear error', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final manager = StickerPackManager();
    await tester.runAsync(() async {
      await manager.createPack(name: 'Meme-Harian');
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: StickoTheme.light(),
        home: const Scaffold(body: CreatePackDialog()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('create_pack_name_input')),
      'Meme Harian',
    );
    final submitBtn = find.byKey(const Key('create_pack_submit_btn'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 280));

    // Duplicate pack is rejected after space-to-hyphen normalization, count stays 1, and error text appears
    expect(manager.packs.length, equals(1));
    expect(
      find.text('Nama paket "Meme-Harian" sudah digunakan. Gunakan nama lain.'),
      findsWidgets,
    );

    AppNotification.dismiss();
    await tester.pump();
  });

  testWidgets('CreatePackDialog replaces spaces in pack name with hyphen (-) on submit', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(430, 932);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final manager = StickerPackManager();
    StickerPack? createdPack;

    await tester.pumpWidget(
      MaterialApp(
        theme: StickoTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  createdPack = await CreatePackDialog.show(context);
                },
                child: const Text('Buka Dialog'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Buka Dialog'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('create_pack_name_input')),
      '  Kucing   Lucu Banget  ',
    );
    await tester.pump();

    expect(
      find.text('Spasi akan diubah menjadi "-": Kucing-Lucu-Banget'),
      findsOneWidget,
    );

    final submitBtn = find.byKey(const Key('create_pack_submit_btn'));
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    for (int i = 0; i < 10 && createdPack == null; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
    }
    await tester.pump();

    expect(createdPack, isNotNull);
    expect(createdPack!.name, equals('Kucing-Lucu-Banget'));
    expect(manager.packs.single.name, equals('Kucing-Lucu-Banget'));
  });
}
