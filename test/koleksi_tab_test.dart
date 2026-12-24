import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/screens/koleksi_tab.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory stickersDir;
  const channel = MethodChannel('com.pkri.sticko/stickers');

  Uint8List makeStickerPng() {
    final canvas = img.Image(width: 96, height: 96, numChannels: 4);
    img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 0));
    img.fillRect(
      canvas,
      x1: 20,
      y1: 20,
      x2: 76,
      y2: 76,
      color: img.ColorRgba8(40, 120, 200, 255),
    );
    return Uint8List.fromList(img.encodePng(canvas));
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('koleksi_tab_test_');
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

  testWidgets(
    'Renders editorial header stats, toggles grid/list view, multi-select, and contextual empty search cleanly',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final manager = StickerPackManager();
      late final String packAId;
      await tester.runAsync(() async {
        final packA = await manager.createPack(
          name: 'Kucing Santai',
          publisher: 'Aku',
        );
        packAId = packA.identifier;
        await manager.addStickerToPack(
          packIdentifier: packAId,
          imageBytes: makeStickerPng(),
        );
        await manager.createPack(name: 'Ngopi Pagi', publisher: 'Barista');
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: StickoTheme.light(),
          home: Scaffold(body: KoleksiTab(onCreatePackTap: () {})),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Editorial header & live facts
      expect(find.text('Koleksi'), findsOneWidget);
      expect(find.byKey(const Key('koleksi_header_stats')), findsOneWidget);
      expect(find.textContaining('2 paket · 1 stiker'), findsOneWidget);
      expect(find.text('Tersimpan'), findsOneWidget);
      expect(find.text('Buatan Saya'), findsOneWidget);

      // 2. Default grid view -> toggle switches to horizontal list view and persists
      expect(find.byKey(const Key('koleksi_packs_grid')), findsOneWidget);
      expect(find.byKey(const Key('koleksi_packs_list')), findsNothing);

      await tester.tap(find.byKey(const Key('koleksi_view_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('koleksi_packs_list')), findsOneWidget);
      expect(AppPreferencesService().koleksiGridView, isFalse);
      expect(find.text('Tambah WA'), findsNWidgets(2));

      // 3. Long-press enters multi-select bar and selects tapped pack
      await tester.longPress(find.byKey(ValueKey('koleksi_pack_card_$packAId')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('koleksi_multi_select_bar')), findsOneWidget);
      expect(find.text('1 dipilih'), findsOneWidget);

      await tester.tap(find.byKey(const Key('koleksi_multi_select_toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('koleksi_multi_select_bar')), findsNothing);

      // 4. Search miss shows contextual empty state with recovery button
      await tester.enterText(
        find.byKey(const Key('koleksi_search_input')),
        'tidakada',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('koleksi_empty_state')), findsOneWidget);
      expect(find.text('Hapus pencarian'), findsOneWidget);

      await tester.tap(find.text('Hapus pencarian'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('koleksi_empty_state')), findsNothing);
      expect(find.text('Kucing Santai'), findsOneWidget);
    },
  );

  testWidgets(
    'Zero layout overflow at narrow 320px width in dark theme for both grid and horizontal modes',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final manager = StickerPackManager();
      await tester.runAsync(() async {
        final pack = await manager.createPack(
          name: 'Nama Paket Stiker Yang Sangat Panjang Sekali',
          publisher: 'Kreator Panjang',
        );
        await manager.addStickerToPack(
          packIdentifier: pack.identifier,
          imageBytes: makeStickerPng(),
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: StickoTheme.dark(),
          home: Scaffold(body: KoleksiTab(onCreatePackTap: () {})),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Switch to horizontal list + activate multi-select at 320px width
      await tester.tap(find.byKey(const Key('koleksi_view_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('koleksi_multi_select_toggle')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
