import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/app_update_notification_service.dart';
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/screens/home_screen.dart';
import 'package:sticker_flutter/ui/screens/notification_settings_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory stickersDir;
  const stickersChannel = MethodChannel('com.pkri.sticko/stickers');

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('termux_monitor_test_');
    stickersDir = Directory('${tempDir.path}/stickers')
      ..createSync(recursive: true);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(stickersChannel, (MethodCall call) async {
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
    AppUpdateNotificationService().resetForTesting();
    AudioStickerBotService().resetForTesting(customDir: tempDir.path);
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
    AudioStickerBotService().resetForTesting();
    AppUpdateNotificationService().resetForTesting();
    AppPreferencesService().resetForTesting();
    StickerPackManager().resetForTesting();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(stickersChannel, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Termux Chatbot WA Auto-Monitor Service Tests', () {
    test(
      'Emits initial status, connection transitions, live Termux actions, and schedule shifts without idle spam',
      () async {
        final service = AudioStickerBotService();
        await service.saveConfig(
          bridgeUrl: 'http://127.0.0.1:3100',
          userWhatsAppNumber: '081234567890',
        );

        Map<String, dynamic>? currentPayload; // null => offline/throws
        AudioStickerBotService.mockHttpClientFactory = () => _FakeMonitorHttpClient(
              onGet: (uri) {
                if (currentPayload == null) {
                  throw const SocketException('Connection refused');
                }
                return (200, jsonEncode(currentPayload));
              },
            );

        final received = <TermuxBotStatusEvent>[];
        final sub = service.statusEvents.listen(received.add);
        addTearDown(sub.cancel);

        // 1. Initial detection while offline -> emits initial offline notice
        currentPayload = null;
        final ev1 = await service.checkStatusAndNotify();
        expect(ev1, isNotNull);
        expect(ev1!.state, equals(TermuxBotConnectionState.offline));
        expect(ev1.isInitialCheck, isTrue);
        expect(ev1.isPositive, isFalse);
        expect(ev1.message, contains('tidak aktif'));

        // 2. Unchanged offline poll -> no duplicate spam
        final ev2 = await service.checkStatusAndNotify();
        expect(ev2, isNull);

        // 3. Termux server turns ON, awaiting WhatsApp Pairing Code -> emits transition
        currentPayload = {
          'ok': true,
          'connected': false,
          'withinActiveHours': true,
          'activeHours': '19:00 - 21:00 WIB',
          'lastAction': {
            'id': 1,
            'type': 'server_started',
            'summary': 'Server Termux Chatbot WA menyala di port 3100.',
          },
        };
        final ev3 = await service.checkStatusAndNotify();
        expect(ev3, isNotNull);
        expect(ev3!.state, equals(TermuxBotConnectionState.awaitingPairing));
        expect(ev3.previousState, equals(TermuxBotConnectionState.offline));
        expect(ev3.isPositive, isTrue);

        // 4. WhatsApp pairs & connects -> emits connected transition with bot number
        currentPayload = {
          'ok': true,
          'connected': true,
          'botNumber': '6285165569106',
          'withinActiveHours': true,
          'activeHours': '19:00 - 21:00 WIB',
          'lastAction': {
            'id': 2,
            'type': 'wa_connected',
            'summary': 'Termux Chatbot WA terhubung (6285165569106).',
          },
        };
        final ev4 = await service.checkStatusAndNotify();
        expect(ev4, isNotNull);
        expect(ev4!.state, equals(TermuxBotConnectionState.connected));
        expect(ev4.isPositive, isTrue);
        expect(ev4.message, contains('6285165569106'));

        // 5. Same connected state, unchanged action -> silent (no spam)
        expect(await service.checkStatusAndNotify(), isNull);

        // 6. Live Termux bot action (!sa command executed) while staying connected -> emits action notification
        currentPayload = {
          'ok': true,
          'connected': true,
          'botNumber': '6285165569106',
          'withinActiveHours': true,
          'activeHours': '19:00 - 21:00 WIB',
          'lastAction': {
            'id': 3,
            'type': 'command',
            'summary': 'Perintah !sa diproses di Termux Chatbot WA.',
          },
        };
        final ev6 = await service.checkStatusAndNotify();
        expect(ev6, isNotNull);
        expect(ev6!.isActionEvent, isTrue);
        expect(ev6.isPositive, isTrue);
        expect(ev6.message, equals('Perintah !sa diproses di Termux Chatbot WA.'));

        // 7. Operating-hours window flips off while staying connected -> emits schedule notification
        currentPayload = {
          'ok': true,
          'connected': true,
          'botNumber': '6285165569106',
          'withinActiveHours': false,
          'activeHours': '19:00 - 21:00 WIB',
          'lastAction': {
            'id': 3,
            'type': 'command',
            'summary': 'Perintah !sa diproses di Termux Chatbot WA.',
          },
        };
        final ev7 = await service.checkStatusAndNotify();
        expect(ev7, isNotNull);
        expect(ev7!.isPositive, isFalse);
        expect(ev7.message, contains('di luar jam aktif'));

        // 8. WhatsApp disconnects on Termux -> emits disconnect reason
        currentPayload = {
          'ok': true,
          'connected': false,
          'withinActiveHours': false,
          'lastDisconnect': {'reason': 'Koneksi terputus'},
          'lastAction': {
            'id': 4,
            'type': 'wa_disconnected',
            'summary': 'Koneksi WhatsApp Termux terputus.',
          },
        };
        final ev8 = await service.checkStatusAndNotify();
        expect(ev8, isNotNull);
        expect(ev8!.state, equals(TermuxBotConnectionState.awaitingPairing));
        expect(ev8.isPositive, isFalse);
        expect(ev8.message, contains('Koneksi terputus'));

        // 9. Termux stopped completely -> emits offline transition
        currentPayload = null;
        final ev9 = await service.checkStatusAndNotify();
        expect(ev9, isNotNull);
        expect(ev9!.state, equals(TermuxBotConnectionState.offline));
        expect(ev9.isPositive, isFalse);

        // 10. forceNotify on app resume emits current live status even if unchanged
        final ev10 = await service.checkStatusAndNotify(forceNotify: true);
        expect(ev10, isNotNull);
        expect(ev10!.state, equals(TermuxBotConnectionState.offline));

        await Future<void>.delayed(Duration.zero);
        expect(received.length, equals(8));
      },
    );

    test(
      'Status-bar notification obeys notifTermuxChatbot toggle and Mode Hening Malam (22:00-07:00)',
      () async {
        final calls = <(String, Map<String, dynamic>?)>[];
        AppUpdateNotificationService().setMockHandler((method, args) async {
          calls.add((method, args));
          return true;
        });

        final daytime = DateTime(2026, 12, 7, 14, 0);
        final night = DateTime(2026, 12, 7, 23, 30);

        // Enabled by default during daytime -> posts to sticko_termux_chatbot channel
        final shown1 = await AppUpdateNotificationService()
            .showTermuxChatbotStatusNotification(
          title: 'Termux Chatbot WA Aktif',
          message: 'Termux Chatbot WA aktif & terhubung.',
          now: daytime,
        );
        expect(shown1, isTrue);
        final statusCall =
            calls.lastWhere((c) => c.$1 == 'showStatusNotification');
        expect(
          statusCall.$2?['channelId'],
          equals(AppUpdateNotificationService.termuxChatbotChannelId),
        );
        expect(
          statusCall.$2?['notificationId'],
          equals(AppUpdateNotificationService.termuxChatbotNotificationId),
        );
        expect(statusCall.$2?['action'], equals('OPEN_CHATBOT_STATUS'));

        // Quiet hours enabled at 23:30 -> suppressed
        await AppPreferencesService().setNotificationPreference(
          quietHours: true,
        );
        final shownNight = await AppUpdateNotificationService()
            .showTermuxChatbotStatusNotification(
          title: 'Termux Chatbot WA Aktif',
          message: 'Suppressed at night.',
          now: night,
        );
        expect(shownNight, isFalse);

        // Toggle disabled -> suppressed even during daytime
        await AppPreferencesService().setNotificationPreference(
          quietHours: false,
          termuxChatbot: false,
        );
        final shownOff = await AppUpdateNotificationService()
            .showTermuxChatbotStatusNotification(
          title: 'Termux Chatbot WA Aktif',
          message: 'Suppressed when disabled.',
          now: daytime,
        );
        expect(shownOff, isFalse);
      },
    );
  });

  group('HomeScreen & NotificationSettingsScreen Termux Monitor UI Tests', () {
    testWidgets(
      'HomeScreen auto-detects Termux chatbot periodically, shows in-app + status bar notifications, and opens bridge sheet on tap',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        final statusBarCalls = <Map<String, dynamic>>[];
        AppUpdateNotificationService().setMockHandler((method, args) async {
          if (method == 'showStatusNotification' && args != null) {
            statusBarCalls.add(Map<String, dynamic>.from(args));
          }
          return true;
        });

        await tester.runAsync(() async {
          await AudioStickerBotService().saveConfig(
            bridgeUrl: 'http://127.0.0.1:3100',
            userWhatsAppNumber: '081234567890',
          );
        });

        Map<String, dynamic>? payload = {
          'ok': true,
          'connected': true,
          'botNumber': '6285165569106',
          'withinActiveHours': true,
          'lastAction': {
            'id': 1,
            'type': 'wa_connected',
            'summary': 'Termux Chatbot WA terhubung (6285165569106).',
          },
        };
        AudioStickerBotService.mockHttpClientFactory = () => _FakeMonitorHttpClient(
              onGet: (_) {
                if (payload == null) {
                  throw const SocketException('offline');
                }
                return (200, jsonEncode(payload));
              },
            );

        await tester.pumpWidget(
          MaterialApp(
            theme: StickoTheme.light(),
            home: const HomeScreen(
              botMonitorInitialDelay: Duration(milliseconds: 50),
              botMonitorInterval: Duration(milliseconds: 400),
            ),
          ),
        );

        // Initial auto-detection fires and displays both in-app pill & status bar notification
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 120));

        expect(
          find.textContaining('Termux Chatbot WA aktif & terhubung'),
          findsOneWidget,
        );
        expect(statusBarCalls.length, greaterThanOrEqualTo(1));
        expect(
          statusBarCalls.last['channelId'],
          equals('sticko_termux_chatbot'),
        );

        // Simulate a live command action on Termux before next periodic poll
        payload = {
          'ok': true,
          'connected': true,
          'botNumber': '6285165569106',
          'withinActiveHours': true,
          'lastAction': {
            'id': 2,
            'type': 'command',
            'summary': 'Perintah !s diproses di Termux Chatbot WA.',
          },
        };
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump(const Duration(milliseconds: 100));

        expect(
          find.text('Perintah !s diproses di Termux Chatbot WA.'),
          findsOneWidget,
        );

        // Lifecycle pause stops monitor; resume restarts it cleanly
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        expect(AudioStickerBotService().isMonitoring, isFalse);

        payload = null; // Termux turned off while app was paused
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump(const Duration(milliseconds: 150));
        await tester.pump(const Duration(milliseconds: 100));
        expect(AudioStickerBotService().isMonitoring, isTrue);
        expect(
          find.textContaining('dimatikan atau koneksi terputus'),
          findsOneWidget,
        );

        // Tapping the status-bar notification opens AudioBotBridgeSheet
        AppUpdateNotificationService().simulateNotificationTap({
          'action': 'OPEN_CHATBOT_STATUS',
        });
        await tester.pumpAndSettle();
        expect(find.text('Status Termux Chatbot WA'), findsOneWidget);
      },
    );

    testWidgets(
      'NotificationSettingsScreen exposes Status Termux Chatbot WA toggle and persists changes',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          MaterialApp(
            theme: StickoTheme.light(),
            home: const NotificationSettingsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Status Termux Chatbot WA'), findsOneWidget);
        expect(AppPreferencesService().notifTermuxChatbot, isTrue);

        final toggle = find.byKey(const Key('notif_termux_chatbot_switch'));
        await tester.scrollUntilVisible(
          toggle,
          120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(toggle);
        await tester.pumpAndSettle();

        expect(AppPreferencesService().notifTermuxChatbot, isFalse);
        AppNotification.dismiss();
        await tester.pump();
      },
    );
  });
}

class _FakeMonitorHttpClient implements HttpClient {
  final (int, String) Function(Uri uri) onGet;
  _FakeMonitorHttpClient({required this.onGet});

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async =>
      _FakeMonitorRequest(url, onGet);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMonitorRequest implements HttpClientRequest {
  final Uri url;
  final (int, String) Function(Uri uri) onGet;

  _FakeMonitorRequest(this.url, this.onGet);

  @override
  Future<HttpClientResponse> close() async {
    final (code, body) = onGet(url);
    return _FakeMonitorResponse(code, body);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMonitorResponse extends Stream<List<int>>
    implements HttpClientResponse {
  @override
  final int statusCode;
  final String body;

  _FakeMonitorResponse(this.statusCode, this.body);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable([utf8.encode(body)]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
