import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/screens/whatsapp_connection_screen.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('wa_conn_test_');
    AppPreferencesService().resetForTesting(customDir: tempDir.path);
  });

  tearDown(() async {
    AppNotification.dismiss();
    AppPreferencesService().resetForTesting();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('WhatsAppConnectionScreen Tests', () {
    testWidgets(
      'Renders uninstalled variants and launches Play Store when tapping WhatsApp Utama',
      (WidgetTester tester) async {
        String? launchedPackage;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: WhatsAppConnectionScreen(
              statusFetcher: () async => const WhatsAppDetailedStatus(
                isWhatsAppInstalled: false,
                isBusinessInstalled: false,
                clones: [],
              ),
              playStoreLauncher: (pkg) async {
                launchedPackage = pkg;
                return true;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Integrasi WhatsApp'), findsOneWidget);
        expect(find.text('Deteksi WhatsApp'), findsOneWidget);
        expect(find.text('WhatsApp Utama'), findsOneWidget);
        expect(find.text('WhatsApp Business'), findsOneWidget);
        expect(find.text('WhatsApp Clone / Dual'), findsOneWidget);
        expect(find.text('WhatsApp Mod'), findsOneWidget);

        // Tap uninstalled WhatsApp Utama -> launches Play Store
        await tester.tap(find.byKey(const Key('wa_variant_main')));
        await tester.pump();

        expect(launchedPackage, 'com.whatsapp');
      },
    );

    testWidgets(
      'Renders detected WhatsApp Utama with version and saves preferred target package on tap',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(splashFactory: InkRipple.splashFactory),
            home: WhatsAppConnectionScreen(
              statusFetcher: () async => const WhatsAppDetailedStatus(
                isWhatsAppInstalled: true,
                whatsAppVersion: '2.24.10.15',
                isBusinessInstalled: true,
                businessVersion: '2.24.10.16',
                clones: [],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Terdeteksi • v2.24.10.15'), findsOneWidget);
        expect(find.text('Terdeteksi • v2.24.10.16'), findsOneWidget);

        // Select WhatsApp Business as preferred target
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const Key('wa_variant_business')));
          await Future<void>.delayed(const Duration(milliseconds: 50));
        });
        await tester.pump();

        expect(
          AppPreferencesService().preferredWhatsAppPackage,
          equals('com.whatsapp.w4b'),
        );
        expect(find.text('Target ekspor: WhatsApp Business'), findsOneWidget);

        AppNotification.dismiss();
        await tester.pump();
      },
    );

    testWidgets(
      'Renders detected mod WhatsApp applications and allows selecting them',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: WhatsAppConnectionScreen(
              statusFetcher: () async => const WhatsAppDetailedStatus(
                isWhatsAppInstalled: true,
                isBusinessInstalled: true,
                clones: [
                  WhatsAppCloneItem(
                    packageName: 'com.gbwhatsapp',
                    name: 'GBWhatsApp',
                    version: '17.50',
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('GBWhatsApp'), findsOneWidget);
        expect(find.text('Terdeteksi • v17.50'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('wa_mod_com.gbwhatsapp')));
        await tester.pumpAndSettle();

        expect(
          AppPreferencesService().preferredWhatsAppPackage,
          equals('com.gbwhatsapp'),
        );

        AppNotification.dismiss();
        await tester.pump();
      },
    );

    test('WhatsAppConnectionScreen.route() returns a valid route', () {
      final route = WhatsAppConnectionScreen.route();
      expect(route, isA<Route<void>>());
    });
  });
}
