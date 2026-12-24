import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sticker_flutter/main.dart';
import 'package:sticker_flutter/services/app_permission_service.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/screens/account_screen.dart';
import 'package:sticker_flutter/ui/screens/edit_profile_screen.dart';
import 'package:sticker_flutter/ui/screens/faq_guide_screen.dart';
import 'package:sticker_flutter/ui/screens/home_screen.dart';
import 'package:sticker_flutter/ui/screens/permissions_preferences_screen.dart';
import 'package:sticker_flutter/ui/screens/update_history_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/floating_pill_nav_bar.dart';
import 'package:sticker_flutter/ui/widgets/permission_dialogs.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;
  const channel = MethodChannel('com.pkri.sticko/stickers');
  final List<String> launcherIconCalls = [];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('account_test_');
    launcherIconCalls.clear();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
      switch (methodCall.method) {
        case 'getStickersDirectory':
          return tempDir.path;
        case 'checkWhatsAppInstalled':
          return {'whatsapp': true, 'whatsapp_business': false};
        case 'isStickerPackAdded':
          return false;
        case 'setAppLauncherIcon':
          final variant =
              (methodCall.arguments as Map?)?['variant']?.toString() ?? '';
          launcherIconCalls.add(variant);
          return true;
        default:
          return null;
      }
    });

    final manager = StickerPackManager();
    manager.resetForTesting();
    await manager.initialize(customStickersDir: tempDir.path, force: true);

    CreatorProfileService().resetForTesting(customDir: tempDir.path);
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
    StickoWinterSeason.debugNowOverride = DateTime(2026, 6, 15);
  });

  tearDown(() async {
    StickoWinterSeason.debugNowOverride = null;
    AppNotification.dismiss();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    StickerPackManager().resetForTesting();
    AppPreferencesService().resetForTesting();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('FloatingPillNavBar Tests', () {
    testWidgets('Renders 4 Stitch slots (Beranda, Koleksi, Buat, Profil) and handles taps', (
      WidgetTester tester,
    ) async {
      int selectedTab = 0;
      int createTaps = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: Scaffold(
            body: Center(
              child: StatefulBuilder(
                builder: (context, setState) {
                  return FloatingPillNavBar(
                    selectedIndex: selectedTab,
                    onTabSelected: (index) {
                      setState(() {
                        selectedTab = index;
                      });
                    },
                    onCreatePressed: () {
                      createTaps++;
                    },
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('nav_gsap_indicator')), findsOneWidget);
      expect(find.text('Beranda'), findsOneWidget);
      expect(find.text('Koleksi'), findsOneWidget);
      expect(find.text('Buat'), findsOneWidget);
      expect(find.text('Profil'), findsOneWidget);

      // Mid-flight rapid switch Beranda -> Profil -> Koleksi settles cleanly
      await tester.tap(find.text('Profil'));
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(find.text('Koleksi'));
      await tester.pumpAndSettle();
      expect(selectedTab, equals(1));

      await tester.tap(find.text('Profil'));
      await tester.pumpAndSettle();
      expect(selectedTab, equals(2));

      await tester.tap(find.text('Buat'));
      await tester.pumpAndSettle();
      expect(createTaps, equals(1));

      await tester.tap(find.text('Beranda'));
      await tester.pumpAndSettle();
      expect(selectedTab, equals(0));
    });
  });

  group('AccountScreen UI Tests', () {
    testWidgets('Renders Stitch creator header, 3-column stats, settings sections, and FAQ screen', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: const AccountScreen(showAppBar: true),
        ),
      );
      await tester.pump();

      expect(find.text('Guest'), findsOneWidget);
      expect(find.textContaining('@kreator'), findsOneWidget);
      expect(find.text('Paket Dibuat'), findsOneWidget);
      expect(find.text('Total Stiker'), findsOneWidget);
      expect(find.text('Terpasang di WA'), findsOneWidget);

      expect(find.text('Pengaturan & Integrasi'), findsOneWidget);
      expect(find.text('Integrasi WhatsApp'), findsOneWidget);
      expect(find.text('Kualitas Ekspor'), findsOneWidget);
      expect(find.text('Backup & Cloud'), findsOneWidget);
      expect(find.text('Notifikasi'), findsOneWidget);

      expect(find.text('Alat & Sistem'), findsOneWidget);
      expect(find.text('Pindai Stiker Duplikat'), findsOneWidget);
      expect(find.text('Perizinan & Preferensi'), findsOneWidget);

      expect(find.text('Pusat Bantuan & Info'), findsOneWidget);
      expect(find.text('FAQ & Panduan Kreator'), findsOneWidget);
      expect(find.text('Riwayat Update'), findsOneWidget);

      // Profil page renders zero shadows on all decorated containers
      final containers = tester.widgetList<Container>(find.byType(Container));
      for (final container in containers) {
        final dec = container.decoration;
        if (dec is BoxDecoration) {
          expect(dec.boxShadow, anyOf(isNull, isEmpty));
        }
      }

      // Tap FAQ & Panduan Kreator -> opens FaqGuideScreen
      await tester.scrollUntilVisible(
        find.text('FAQ & Panduan Kreator'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('FAQ & Panduan Kreator'));
      await tester.pumpAndSettle();

      expect(find.byType(FaqGuideScreen), findsOneWidget);
      expect(find.text('FAQ & Panduan Kreator'), findsOneWidget);
    });

    testWidgets(
      'App Logo switcher sits centered above Social Media, animates 0%-100% autofocus overlay, and switches in-app + APK launcher logos both ways',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: const AccountScreen(showAppBar: false),
          ),
        );
        await tester.pump();

        final logoTitle = find.text('Tampilan Logo APK');
        final classicBtn = find.byKey(const Key('app_logo_classic_option'));
        final swapBtn = find.byKey(const Key('app_logo_swap_btn'));
        final modernBtn = find.byKey(const Key('app_logo_modern_option'));
        final copyrightFooter =
            find.textContaining('Sticko. All rights reserved.');

        await tester.scrollUntilVisible(
          copyrightFooter,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(copyrightFooter);
        await tester.pumpAndSettle();

        expect(logoTitle, findsOneWidget);
        expect(classicBtn, findsOneWidget);
        expect(swapBtn, findsOneWidget);
        expect(modernBtn, findsOneWidget);
        expect(copyrightFooter, findsOneWidget);

        // Card background is transparent with zero shadow
        final switcherCard = tester.widget<StickoCard>(
          find.byKey(const Key('app_logo_switcher_card')),
        );
        expect(switcherCard.color, equals(Colors.transparent));
        expect(switcherCard.showShadow, isFalse);

        // Positioned below Pusat Bantuan & Info and directly above copyright footer
        expect(
          tester.getTopLeft(logoTitle).dy,
          lessThan(tester.getTopLeft(copyrightFooter).dy),
        );
        // Classic is on the left, swap arrows in center, Modern v2 on the right
        expect(
          tester.getCenter(classicBtn).dx,
          lessThan(tester.getCenter(swapBtn).dx),
        );
        expect(
          tester.getCenter(swapBtn).dx,
          lessThan(tester.getCenter(modernBtn).dx),
        );

        // Initial state: classic logo
        expect(
          AppPreferencesService().appLogoVariant,
          equals(AppLogoVariant.classic),
        );

        // 1. Tap right logo (Logo Baru) -> autofocus overlay appears with 0%-100% & progress bar
        await tester.tap(modernBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(
          find.byKey(const Key('app_logo_autofocus_overlay')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('app_logo_loading_percent')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('app_logo_loading_bar')), findsOneWidget);

        // Let 0% -> 100% animation complete and dismiss cleanly
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('app_logo_autofocus_overlay')),
          findsNothing,
        );
        expect(
          AppPreferencesService().appLogoVariant,
          equals(AppLogoVariant.modern),
        );
        expect(launcherIconCalls, equals(['modern']));

        // Verify live StickoBrandLogo in AccountScreen switched to v2 asset
        final liveLogoImages = tester.widgetList<Image>(
          find.descendant(
            of: find.byType(StickoBrandLogo),
            matching: find.byType(Image),
          ),
        );
        expect(
          liveLogoImages.any(
            (img) =>
                img.image is AssetImage &&
                (img.image as AssetImage).assetName ==
                    'lib/images/sticko-app-v2-apk.png',
          ),
          isTrue,
        );

        // 2. Tap left logo (Logo Lama) -> switches everything cleanly back to classic
        await tester.tap(classicBtn);
        await tester.pumpAndSettle();

        expect(
          AppPreferencesService().appLogoVariant,
          equals(AppLogoVariant.classic),
        );
        expect(launcherIconCalls, equals(['modern', 'classic']));

        AppNotification.dismiss();
        await tester.pump();
      },
    );
  });

  group('HomeScreen Tab Navigation Integration Tests', () {
    testWidgets('Switches smoothly between Beranda, Koleksi, Profil and opens CreatePackDialog via Buat', (
      WidgetTester tester,
    ) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: const HomeScreen(),
        ),
      );
      await tester.pump();

      // 1. Initial State: Beranda active
      expect(find.text('Cari stiker, ekspresi, #tagar...'), findsOneWidget);
      expect(find.text('Jelajahi Kategori'), findsOneWidget);

      // 2. Switch to Koleksi tab
      await tester.tap(find.text('Koleksi'));
      await tester.pumpAndSettle();
      expect(find.text('Tersimpan'), findsOneWidget);
      expect(find.text('Buatan Saya'), findsOneWidget);

      // 3. Switch to Profil tab
      await tester.tap(find.text('Profil'));
      await tester.pumpAndSettle();
      expect(find.text('Guest'), findsOneWidget);
      expect(find.text('Pengaturan & Integrasi'), findsOneWidget);

      // 4. Tap Paket Dibuat stat -> switches to Koleksi tab
      await tester.tap(find.text('Paket Dibuat'));
      await tester.pumpAndSettle();
      expect(find.text('Buatan Saya'), findsOneWidget);

      // 5. Tap Buat -> opens CreatePackDialog
      await tester.tap(find.text('Buat'));
      await tester.pumpAndSettle();
      expect(find.text('Buat Paket Baru'), findsOneWidget);
    });
  });

  group('PermissionsPreferencesScreen & Light/Dark Theme Tests', () {
    testWidgets('StickerApp defaults to ThemeMode.light and switches to ThemeMode.dark', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(const StickerApp());
      MaterialApp app = tester.widget(find.byType(MaterialApp));
      expect(app.themeMode, equals(ThemeMode.light));

      await tester.runAsync(() async {
        await AppPreferencesService().setThemeMode(ThemeMode.dark);
      });
      await tester.pump();
      app = tester.widget(find.byType(MaterialApp));
      expect(app.themeMode, equals(ThemeMode.dark));
    });

    testWidgets('Renders Stitch permissions screen and shows deactivation dialog for granted permission', (
      WidgetTester tester,
    ) async {
      const permChannel = MethodChannel('flutter.baseflow.com/permissions/methods');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(permChannel, (MethodCall methodCall) async {
        if (methodCall.method == 'checkPermissionStatus') {
          return 1; // granted
        }
        return 0;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(permChannel, null);
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: const PermissionsPreferencesScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Perizinan & Preferensi'), findsOneWidget);
      expect(find.text('Akses Perangkat'), findsOneWidget);
      expect(find.text('Galeri & Media'), findsOneWidget);
      expect(find.text('Kamera'), findsOneWidget);
      expect(find.text('Notifikasi Pembaruan'), findsOneWidget);
      expect(find.text('Aktif'), findsNWidgets(3));

      // Tap active Galeri permission -> opens deactivation info dialog
      await tester.tap(find.text('Aktif').first);
      await tester.pumpAndSettle();

      expect(find.text('Nonaktifkan Izin Galeri'), findsOneWidget);
      expect(
        find.textContaining('Izin aplikasi yang sudah aktif hanya dapat dinonaktifkan'),
        findsOneWidget,
      );
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      expect(find.text('Nonaktifkan Izin Galeri'), findsNothing);
    });

    test('PermissionsPreferencesScreen.route() returns a valid route', () {
      expect(PermissionsPreferencesScreen.route(), isA<Route<void>>());
    });

    testWidgets(
      'Tapping inactive permission triggers native OS request directly without bottom sheet modal and updates to Aktif',
      (WidgetTester tester) async {
        final fakePerm = _RecordingPermissionService(
          gallery: PermissionStatus.denied,
          camera: PermissionStatus.denied,
          notification: PermissionStatus.denied,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: PermissionsPreferencesScreen(permissionService: fakePerm),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Izinkan'), findsNWidgets(3));
        expect(find.text('Aktif'), findsNothing);

        // Tap inactive Kamera -> invokes native OS dialog directly (NO bottom sheet)
        await tester.tap(find.byKey(const Key('permission_camera_row')));
        await tester.pumpAndSettle();

        expect(find.byType(PermissionRationaleSheet), findsNothing);
        expect(fakePerm.requestedTypes, equals([AppPermissionType.camera]));
        expect(find.text('Aktif'), findsOneWidget);
        expect(find.text('Izinkan'), findsNWidgets(2));

        // Tap inactive Galeri & Media -> invokes native OS dialog directly
        await tester.tap(find.byKey(const Key('permission_gallery_row')));
        await tester.pumpAndSettle();

        expect(find.byType(PermissionRationaleSheet), findsNothing);
        expect(
          fakePerm.requestedTypes,
          equals([AppPermissionType.camera, AppPermissionType.gallery]),
        );
        expect(find.text('Aktif'), findsNWidgets(2));
        expect(find.text('Izinkan'), findsOneWidget);
      },
    );
  });

  group('EditProfileScreen & Creator Profile Tests', () {
    test('EditProfileScreen.route() returns a valid route', () {
      expect(EditProfileScreen.route(), isA<Route<void>>());
    });

    testWidgets('Renders EditProfileScreen fields and saves updated creator profile', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(splashFactory: InkRipple.splashFactory),
          home: const EditProfileScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Profil'), findsOneWidget);
      expect(find.text('Nama Kreator'), findsOneWidget);
      expect(find.text('Username'), findsOneWidget);
      expect(find.text('Label Kreator'), findsOneWidget);
      final roleField = tester.widget<TextField>(
        find.byKey(const Key('edit_profile_role_input')),
      );
      expect(roleField.enabled, isFalse);
      expect(roleField.controller!.text, equals('pkri • Sticko'));
      expect(find.text('Bio Singkat'), findsOneWidget);
      expect(find.text('Simpan Perubahan'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('edit_profile_name_input')),
        'Sticko Artist',
      );
      await tester.enterText(
        find.byKey(const Key('edit_profile_username_input')),
        'stickoart',
      );
      await tester.enterText(
        find.byKey(const Key('edit_profile_bio_input')),
        'Bikin stiker keren tiap hari 🚀',
      );

      await tester.tap(find.byKey(const Key('edit_profile_save_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(CreatorProfileService().name, equals('Sticko Artist'));
      expect(CreatorProfileService().username, equals('@stickoart'));
      expect(CreatorProfileService().roleLabel, equals('pkri • Sticko'));
      expect(
        CreatorProfileService().bio,
        equals('Bikin stiker keren tiap hari 🚀'),
      );
    });
  });

  group('UpdateHistoryScreen & Account Navigation Tests', () {
    testWidgets(
      'AccountScreen navigates to UpdateHistoryScreen showing all Sticko release notes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: const AccountScreen(showAppBar: true),
          ),
        );
        await tester.pump();

        await tester.scrollUntilVisible(
          find.text('Riwayat Update'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Riwayat Update'));
        await tester.pumpAndSettle();

        expect(find.byType(UpdateHistoryScreen), findsOneWidget);
        expect(find.text('Riwayat Update'), findsOneWidget);
        expect(find.text('Versi 2.0.3+13'), findsOneWidget);
        expect(find.text('Versi 2.0.2+12'), findsOneWidget);
        expect(find.text('Versi 2.0.1+11'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Versi 1.0.8+9'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Versi 1.0.9+10'), findsOneWidget);
        expect(find.text('Versi 1.0.8+9'), findsOneWidget);
        expect(find.textContaining('Stiker-Anime-1'), findsWidgets);
      },
    );

    test('UpdateHistoryScreen.route() returns a valid route', () {
      expect(UpdateHistoryScreen.route(), isA<Route<void>>());
    });
  });
}

class _RecordingPermissionService extends AppPermissionService {
  PermissionStatus gallery;
  PermissionStatus camera;
  PermissionStatus notification;
  final List<AppPermissionType> requestedTypes = [];

  _RecordingPermissionService({
    required this.gallery,
    required this.camera,
    required this.notification,
  }) : super.custom();

  @override
  Future<PermissionStatus> checkGalleryStatus() async => gallery;

  @override
  Future<PermissionStatus> checkCameraStatus() async => camera;

  @override
  Future<PermissionStatus> checkNotificationStatus() async => notification;

  @override
  Future<PermissionStatus> requestNativePermission(
    AppPermissionType type, {
    bool openSettingsIfPermanentlyDenied = true,
  }) async {
    requestedTypes.add(type);
    switch (type) {
      case AppPermissionType.gallery:
        gallery = PermissionStatus.granted;
        return gallery;
      case AppPermissionType.camera:
        camera = PermissionStatus.granted;
        return camera;
      case AppPermissionType.notification:
        notification = PermissionStatus.granted;
        return notification;
      case AppPermissionType.installPackages:
        return PermissionStatus.granted;
    }
  }
}
