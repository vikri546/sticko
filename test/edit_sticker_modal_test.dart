import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/add_sticker_sheet.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late StickerPack pack;
  late File stickerFile;

  Uint8List makeDummyPng() {
    final image = img.Image(width: 96, height: 96);
    img.fill(image, color: img.ColorRgba8(40, 180, 120, 255));
    return Uint8List.fromList(img.encodePng(image));
  }

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('sticko_edit_modal_test_');
    StickerPackManager().resetForTesting();
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
    await StickerPackManager().initialize(
      customStickersDir: tempDir.path,
      force: true,
      seedDeveloperPacks: false,
    );
    pack = await StickerPackManager().createPack(name: 'Studio Edit Pack');
    stickerFile = File('${tempDir.path}/sample_sticker.png')
      ..writeAsBytesSync(makeDummyPng());
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets(
    'Edit Stiker modal renders studio layout without emoji input and zero overflow at 320px dark mode',
    (WidgetTester tester) async {
      final sticker = StickerItem(
        imageFileName: 'sample_sticker.png',
        emojis: const ['😀'],
        tags: const ['Lucu'],
      );

      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: StickoTheme.light(),
          darkTheme: StickoTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: AddStickerSheet(
                packIdentifier: pack.identifier,
                editingSticker: sticker,
                editingStickerFilePath: stickerFile.path,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Studio header & editing controls visible
      expect(find.text('Edit Stiker'), findsOneWidget);
      expect(find.text('Fit'), findsOneWidget);
      expect(find.text('Putar 0°'), findsOneWidget);
      expect(find.text('Mirror'), findsOneWidget);
      expect(find.text('Teks'), findsOneWidget);
      expect(find.text('Reset'), findsOneWidget);
      expect(find.text('Tagar Kategori'), findsOneWidget);

      // Pinned footer actions visible
      expect(find.byKey(const Key('editor_delete_sticker_btn')), findsOneWidget);
      expect(find.byKey(const Key('sticker_info_button')), findsOneWidget);
      expect(find.byKey(const Key('save_sticker_changes_button')), findsOneWidget);

      // Zero emoji input UI
      expect(find.textContaining('Pilih Emoji'), findsNothing);
      expect(find.textContaining('Terpilih:'), findsNothing);
      expect(find.byType(ChoiceChip), findsNothing);

      // Toggle Teks editor panel and rotate button
      await tester.tap(find.text('Putar 0°'));
      await tester.pump();
      expect(find.text('Putar 90°'), findsOneWidget);

      await tester.tap(find.text('Teks'));
      await tester.pump();
      expect(find.text('Teks Stiker (Roboto Bold)'), findsOneWidget);
      expect(find.text('Stroke Hitam'), findsOneWidget);

      // Open Informasi dialog and close cleanly
      await tester.tap(find.byKey(const Key('sticker_info_button')));
      await tester.pumpAndSettle();
      expect(find.text('Informasi Stiker'), findsOneWidget);
      expect(find.text('sample_sticker.png'), findsOneWidget);
      await tester.tap(find.text('Tutup'));
      await tester.pumpAndSettle();
      expect(find.text('Informasi Stiker'), findsNothing);
    },
  );

  testWidgets(
    'Re-editing padded 512x512 sticker adapts to Fit/Penuh/Bulat, zooms centered without drifting, and drags text freely',
    (WidgetTester tester) async {
      // Create a 200x200 transparent PNG with a centered 80x120 opaque subject (simulating an existing sticker)
      final canvas = img.Image(width: 200, height: 200, numChannels: 4);
      img.fill(canvas, color: img.ColorRgba8(0, 0, 0, 0));
      img.fillRect(
        canvas,
        x1: 60,
        y1: 40,
        x2: 139,
        y2: 159,
        color: img.ColorRgba8(50, 160, 220, 255),
      );
      final paddedFile = File('${tempDir.path}/padded_sticker.png')
        ..writeAsBytesSync(Uint8List.fromList(img.encodePng(canvas)));

      final sticker = StickerItem(
        imageFileName: 'padded_sticker.png',
        emojis: const ['😀'],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: StickoTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: AddStickerSheet(
                packIdentifier: pack.identifier,
                editingSticker: sticker,
                editingStickerFilePath: paddedFile.path,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      double readCanvasScale() {
        final gesture = find.byKey(const Key('static_sticker_canvas_gesture'));
        final scaleWidget = tester.widget<Transform>(
          find.descendant(of: gesture, matching: find.byType(Transform)).at(1),
        );
        return scaleWidget.transform.getMaxScaleOnAxis();
      }

      Offset readCanvasOffset() {
        final gesture = find.byKey(const Key('static_sticker_canvas_gesture'));
        final translateWidget = tester.widget<Transform>(
          find.descendant(of: gesture, matching: find.byType(Transform)).first,
        );
        return Offset(
          translateWidget.transform.storage[12],
          translateWidget.transform.storage[13],
        );
      }

      // 1. Initial scale is 1.0; tapping Fit -> Penuh scales up to fill transparent margins (> 2.0x)
      expect(readCanvasScale(), closeTo(1.0, 0.05));
      await tester.tap(find.text('Fit'));
      await tester.pump();
      expect(find.text('Penuh'), findsOneWidget);
      final fillScale = readCanvasScale();
      expect(fillScale, greaterThan(2.0));
      expect(readCanvasOffset(), Offset.zero);

      // Tap Penuh -> Bulat keeps fill scale
      await tester.tap(find.text('Penuh'));
      await tester.pump();
      expect(find.text('Bulat'), findsOneWidget);
      expect(readCanvasScale(), closeTo(fillScale, 0.05));

      // Tap Bulat -> Fit applies content auto-fit scale (~200/120 = 1.66x)
      await tester.tap(find.text('Bulat'));
      await tester.pump();
      expect(find.text('Fit'), findsOneWidget);
      expect(readCanvasScale(), greaterThan(1.4));

      // 2. Zoom slider zooms smoothly and stays strictly centered (zero drift to bottom-right)
      final sliderFinder = find.byKey(const Key('static_sticker_zoom_slider'));
      final slider = tester.widget<Slider>(sliderFinder);
      slider.onChanged!(2.2);
      await tester.pump();
      expect(find.text('220%'), findsOneWidget);
      expect(readCanvasOffset(), Offset.zero);

      // 3. Add text and drag it directly on the canvas
      await tester.tap(find.text('Teks'));
      await tester.pump();
      await tester.enterText(
        find.widgetWithText(TextField, 'Teks Atas (Opsional)...'),
        'HALO STICKO',
      );
      await tester.pump();

      final dragFinder = find.byKey(const Key('draggable_top_text'));
      expect(dragFinder, findsOneWidget);
      await tester.ensureVisible(dragFinder);
      await tester.pump();
      final beforePos = tester.getCenter(dragFinder);
      await tester.drag(dragFinder, const Offset(28, 46));
      await tester.pump();
      final afterPos = tester.getCenter(dragFinder);
      expect(afterPos.dx, greaterThan(beforePos.dx + 15));
      expect(afterPos.dy, greaterThan(beforePos.dy + 30));
    },
  );

  testWidgets(
    'Processing sticker keeps screen on with in-app notice only and tapping outside opens cancel/continue dialog',
    (WidgetTester tester) async {
      final keepScreenOnCalls = <bool>[];
      int statusBarNotifCalls = 0;

      const stickersChannel = MethodChannel('com.pkri.sticko/stickers');
      const notifChannel = MethodChannel('com.pkri.sticko/update_notifications');

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(stickersChannel, (MethodCall call) async {
        if (call.method == 'setKeepScreenOn') {
          keepScreenOnCalls.add(call.arguments['enabled'] == true);
          return true;
        }
        return null;
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(notifChannel, (MethodCall call) async {
        statusBarNotifCalls++;
        return true;
      });
      addTearDown(() {
        AppNotification.dismiss();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(stickersChannel, null);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(notifChannel, null);
      });

      final sticker = StickerItem(
        imageFileName: 'sample_sticker.png',
        emojis: const ['😀'],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: StickoTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () {
                    showModalBottomSheet(
                      context: ctx,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => AddStickerSheet(
                        packIdentifier: pack.identifier,
                        editingSticker: sticker,
                        editingStickerFilePath: stickerFile.path,
                      ),
                    );
                  },
                  child: const Text('Buka Edit'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Buka Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit Stiker'), findsOneWidget);

      // Make an edit so saving runs async canvas rendering while we test outside-tap guard
      await tester.tap(find.text('Putar 0°'));
      await tester.pump();

      // Trigger sticker save processing
      await tester.tap(find.byKey(const Key('save_sticker_changes_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Keep-screen-on enabled, in-app notice shown, ZERO status-bar notifications
      expect(keepScreenOnCalls, contains(true));
      expect(statusBarNotifCalls, 0);
      expect(
        find.text('Layar otomatis dijaga tetap menyala selama stiker diproses.'),
        findsOneWidget,
      );

      // Tap outside the modal bottom sheet (scrim barrier at top-left) while processing
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Centered confirmation dialog appears with Batalkan & Lanjutkan
      expect(find.byKey(const Key('cancel_processing_dialog')), findsOneWidget);
      expect(find.text('Batalkan Pemrosesan?'), findsOneWidget);
      expect(find.byKey(const Key('cancel_processing_confirm_btn')), findsOneWidget);
      expect(find.byKey(const Key('continue_processing_btn')), findsOneWidget);

      // Tapping Lanjutkan keeps the modal open
      await tester.tap(find.byKey(const Key('continue_processing_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('cancel_processing_dialog')), findsNothing);
      expect(find.text('Edit Stiker'), findsOneWidget);

      // Tap outside again and choose Batalkan -> disables keep-screen-on & closes modal
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('cancel_processing_confirm_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Edit Stiker'), findsNothing);
      expect(keepScreenOnCalls.last, isFalse);
      expect(statusBarNotifCalls, 0);
      AppNotification.dismiss();
    },
  );
}
