import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/backup_restore_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/screens/account_screen.dart';
import 'package:sticker_flutter/ui/screens/cloud_backup_screen.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory stickersDir;
  late Directory backupsDir;
  final manager = StickerPackManager();
  const channel = MethodChannel('com.pkri.sticko/stickers');

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('cloud_backup_widget_test_');
    stickersDir = Directory('${tempDir.path}/stickers')..createSync(recursive: true);
    backupsDir = Directory('${tempDir.path}/backups')..createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
      switch (methodCall.method) {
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

    manager.resetForTesting();
    CreatorProfileService().resetForTesting(customDir: tempDir.path);
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
    BackupRestoreService().resetForTesting(customDir: backupsDir.path);
    StickoWinterSeason.debugNowOverride = DateTime(2026, 6, 15);
  });

  tearDown(() async {
    StickoWinterSeason.debugNowOverride = null;
    AppNotification.dismiss();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
    manager.resetForTesting();
    AppPreferencesService().resetForTesting();
    BackupRestoreService().resetForTesting();
  });

  group('CloudBackupScreen & Account Navigation Tests', () {
    test('CloudBackupScreen.route() returns a valid route', () {
      final route = CloudBackupScreen.route();
      expect(route, isA<Route<void>>());
    });

    testWidgets('Tapping Backup & Cloud navigates to CloudBackupScreen', (
      WidgetTester tester,
    ) async {
      await manager.initialize(customStickersDir: stickersDir.path, force: true);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: const AccountScreen(showAppBar: true),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Backup & Cloud'), findsOneWidget);
      await tester.ensureVisible(find.text('Backup & Cloud'));
      await tester.pumpAndSettle();

      // Tap to navigate
      await tester.tap(find.text('Backup & Cloud'));
      await tester.pumpAndSettle();

      // Verify CloudBackupScreen is open
      expect(find.text('Backup & Cloud'), findsOneWidget);
      expect(find.text('Pengaturan Sinkronisasi'), findsOneWidget);
      expect(find.text('Cadangkan Otomatis'), findsOneWidget);
      expect(find.text('Riwayat Versi Paket'), findsOneWidget);
      expect(find.text('Pulihkan dari Arsip'), findsOneWidget);
      expect(find.text('Ekspor Arsip Cadangan'), findsOneWidget);
    });

    testWidgets('Exports packs and renders in local backups list', (
      WidgetTester tester,
    ) async {
      // Create a test pack
      final packDir = Directory('${stickersDir.path}/pack_fun')..createSync(recursive: true);
      File('${packDir.path}/tray.png').writeAsBytesSync(Uint8List.fromList([1, 2, 3]));
      File('${packDir.path}/f1.webp').writeAsBytesSync(Uint8List.fromList([4, 5, 6]));

      const testPack = StickerPack(
        identifier: 'pack_fun',
        name: 'Fun Stickers',
        publisher: 'Sticko Fun',
        trayImageFile: 'tray.png',
        stickers: [
          StickerItem(imageFileName: 'f1.webp', emojis: ['🎉']),
        ],
      );

      await WhatsAppStickersService.saveContentsJson(
        [testPack],
        directoryPath: stickersDir.path,
      );
      await manager.initialize(customStickersDir: stickersDir.path, force: true);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: CloudBackupScreen(
            customBackupDir: backupsDir.path,
            customStickersDir: stickersDir.path,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Lokal (0)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Riwayat Arsip (0)'), findsOneWidget);
      expect(find.text('Otomatis'), findsOneWidget);
      expect(find.text('Lokal (0)'), findsOneWidget);

      // Tap export row and let real file I/O finish
      await tester.ensureVisible(find.byKey(const Key('backup_export_zip_row')));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const Key('backup_export_zip_row')));
        for (int i = 0; i < 30; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          final files = await BackupRestoreService().getLocalBackups(
            customBackupDir: backupsDir.path,
          );
          if (files.isNotEmpty) break;
        }
      });
      await tester.pumpAndSettle();

      // Backup should now be listed under Lokal (1) with Pulihkan action
      await tester.scrollUntilVisible(
        find.text('Lokal (1)'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Riwayat Arsip (1)'), findsOneWidget);
      expect(find.text('Lokal (1)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byTooltip('Pulihkan'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byTooltip('Pulihkan'), findsOneWidget);

      AppNotification.dismiss();
      await tester.pump();
    });

    testWidgets(
      'Auto-backup honors Wi-Fi-only toggle, keeps manual exports intact, and separates auto vs manual lists',
      (WidgetTester tester) async {
        final packDir = Directory('${stickersDir.path}/pack_auto')
          ..createSync(recursive: true);
        File('${packDir.path}/tray.png')
            .writeAsBytesSync(Uint8List.fromList([1, 2, 3]));
        File('${packDir.path}/s1.webp')
            .writeAsBytesSync(Uint8List.fromList([4, 5, 6]));

        const testPack = StickerPack(
          identifier: 'pack_auto',
          name: 'Auto Pack',
          publisher: 'pkri • Sticko',
          trayImageFile: 'tray.png',
          stickers: [StickerItem(imageFileName: 's1.webp', emojis: ['🔥'])],
        );

        await WhatsAppStickersService.saveContentsJson(
          [testPack],
          directoryPath: stickersDir.path,
        );
        await manager.initialize(customStickersDir: stickersDir.path, force: true);

        // Pre-create a manual exported ZIP first — auto-backup must NEVER delete it!
        await BackupRestoreService().exportBackupZip(
          customBackupDir: backupsDir.path,
          customStickersDir: stickersDir.path,
          isAutoBackup: false,
        );

        // Simulate mobile data (not Wi-Fi) while backupWifiOnly is true (default)
        WhatsAppStickersService.mockWifiChecker = () async => false;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: CloudBackupScreen(
              customBackupDir: backupsDir.path,
              customStickersDir: stickersDir.path,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Turn ON Cadangkan Otomatis -> should defer because Wi-Fi is off
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const Key('backup_auto_switch')));
          await Future<void>.delayed(const Duration(milliseconds: 200));
        });
        await tester.pumpAndSettle();

        expect(AppPreferencesService().autoBackupEnabled, isTrue);
        expect(manager.hasDeferredWifiBackup, isTrue);
        expect(find.text('Menunggu Koneksi Wi-Fi'), findsOneWidget);

        // Turn OFF Hanya via Wi-Fi -> deferred auto-backup should flush immediately
        await tester.ensureVisible(find.byKey(const Key('backup_wifi_switch')));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const Key('backup_wifi_switch')));
          for (int i = 0; i < 30; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
            final files = await BackupRestoreService().getLocalBackups(
              customBackupDir: backupsDir.path,
            );
            if (files.any((f) => f.isAutoBackup)) break;
          }
        });
        await tester.pumpAndSettle();

        expect(manager.hasDeferredWifiBackup, isFalse);
        await tester.drag(find.byType(ListView), const Offset(0, 300));
        await tester.pumpAndSettle();
        expect(find.text('Cadangan Lokal Otomatis Aktif'), findsOneWidget);

        // Riwayat Arsip (2): Otomatis (no count, 1 latest) + Lokal (1) manual export intact!
        await tester.scrollUntilVisible(
          find.text('Lokal (1)'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Riwayat Arsip (2)'), findsOneWidget);
        expect(find.text('Otomatis'), findsOneWidget);
        expect(find.text('Lokal (1)'), findsOneWidget);

        // Running another auto-backup with version history OFF rotates ONLY auto archives (1 auto + 1 manual intact)
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          final secondRun = await manager.runAutoBackupNow(
            customBackupDir: backupsDir.path,
            customStickersDir: stickersDir.path,
          );
          expect(secondRun.didSave, isTrue);
          final files = await BackupRestoreService().getLocalBackups(
            customBackupDir: backupsDir.path,
          );
          expect(files.where((f) => f.isAutoBackup).length, equals(1));
          expect(files.where((f) => !f.isAutoBackup).length, equals(1));
        });

        AppNotification.dismiss();
        await tester.pump();
      },
    );
  });
}
