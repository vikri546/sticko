import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';

/// Service responsible for managing Android Status Bar system notifications
/// across APK updates, creator/developer/weekly pack alerts, and backup/export status.
class AppUpdateNotificationService {
  static final AppUpdateNotificationService _instance =
      AppUpdateNotificationService._internal();

  factory AppUpdateNotificationService() => _instance;

  AppUpdateNotificationService._internal();

  static const String channelName = 'com.pkri.sticko/update_notifications';
  static const String updateChannelId = 'sticko_apk_updates';
  static const String contentChannelId = 'sticko_content_packs';
  static const String backupChannelId = 'sticko_backup_export';
  static const String termuxChatbotChannelId = 'sticko_termux_chatbot';

  static const int creatorPackNotificationId = 2031;
  static const int developerPicksNotificationId = 2032;
  static const int weeklyPacksNotificationId = 2033;
  static const int backupExportNotificationId = 2034;
  static const int termuxChatbotNotificationId = 2035;

  final MethodChannel _channel = const MethodChannel(channelName);

  bool _isInitialized = false;
  bool _isNotificationActive = false;
  String? _lastNotifiedVersion;
  int _lastProgress = -1;
  final Map<String, int> _lastPackDownloadProgress = {};
  final Map<String, DateTime> _lastPackDownloadNotifyAt = {};
  static const Duration _packProgressThrottle = Duration(milliseconds: 350);

  void Function(Map<String, dynamic> payload)? _onNotificationTapped;
  void Function(String packId)? _onDeveloperPackDownloadCancelled;

  // Testing hook
  Future<dynamic> Function(String method, Map<String, dynamic>? arguments)?
      _mockHandler;

  /// Visible for unit testing to override platform channel calls.
  @visibleForTesting
  void setMockHandler(
    Future<dynamic> Function(String method, Map<String, dynamic>? arguments)?
        handler,
  ) {
    _mockHandler = handler;
  }

  /// Register a listener invoked when the user taps an APK update status bar notification.
  void setOnNotificationTapListener(
    void Function(Map<String, dynamic> payload)? listener,
  ) {
    _onNotificationTapped = listener;
  }

  /// Register a listener invoked when the user taps "Batal" on a developer pack download
  /// status bar notification.
  void setOnDeveloperPackDownloadCancelledListener(
    void Function(String packId)? listener,
  ) {
    _onDeveloperPackDownloadCancelled = listener;
  }

  /// Simulate a status bar notification tap in tests.
  @visibleForTesting
  void simulateNotificationTap(Map<String, dynamic> payload) {
    _onNotificationTapped?.call(payload);
  }

  /// Simulate tapping the status bar "Batal" action for a developer pack download in tests.
  @visibleForTesting
  void simulateDeveloperPackDownloadCancel(String packId) {
    _lastPackDownloadProgress.remove(packId);
    _onDeveloperPackDownloadCancelled?.call(packId);
  }

  /// Whether an APK update notification is currently shown in the status bar.
  bool get isNotificationActive => _isNotificationActive;

  /// The version string associated with the active update notification.
  String? get lastNotifiedVersion => _lastNotifiedVersion;

  /// Ensure Android 13+ (API 33+) runtime POST_NOTIFICATIONS permission is granted
  /// so status bar notifications are visible to the user.
  Future<bool> ensurePermissionGranted() async {
    if (_mockHandler != null) return true;
    if (kIsWeb || !Platform.isAndroid) return true;

    try {
      final status = await Permission.notification.status;
      if (status.isGranted) return true;
      if (status.isDenied) {
        final requested = await Permission.notification.request();
        return requested.isGranted;
      }
      return false;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] ensurePermissionGranted error: $e');
      return true;
    }
  }

  /// Initialize the Android NotificationChannel for APK updates and listen for tap callbacks.
  Future<bool> initialize() async {
    if (_isInitialized) return true;
    try {
      if (_mockHandler != null) {
        await _mockHandler!('initNotificationChannel', null);
      } else {
        _channel.setMethodCallHandler((call) async {
          if (call.method == 'onNotificationTapped' && call.arguments is Map) {
            final raw = Map<Object?, Object?>.from(call.arguments as Map);
            final payload = <String, dynamic>{};
            raw.forEach((key, value) {
              if (key != null) {
                payload[key.toString()] = value;
              }
            });
            _onNotificationTapped?.call(payload);
          } else if (call.method == 'onDeveloperPackDownloadCancelled' &&
              call.arguments is Map) {
            final raw = Map<Object?, Object?>.from(call.arguments as Map);
            final packId = raw['packId']?.toString().trim() ?? '';
            if (packId.isNotEmpty) {
              _lastPackDownloadProgress.remove(packId);
              _onDeveloperPackDownloadCancelled?.call(packId);
            }
          }
        });
        await _channel.invokeMethod('initNotificationChannel');
      }
      _isInitialized = true;
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] Failed to initialize channel: $e');
      return false;
    }
  }

  /// Retrieve the installed APK version ("versionName+versionCode") from native PackageManager.
  Future<String?> getInstalledAppVersion() async {
    try {
      final dynamic res = _mockHandler != null
          ? await _mockHandler!('getAppVersion', null)
          : await _channel.invokeMethod('getAppVersion');
      if (res is String && res.trim().isNotEmpty) {
        return res.trim();
      }
    } catch (_) {}
    return null;
  }

  /// Consume any cold-start notification tap payload stored by MainActivity.
  Future<Map<String, dynamic>?> consumePendingNotificationAction() async {
    try {
      final dynamic res = _mockHandler != null
          ? await _mockHandler!('consumePendingNotificationAction', null)
          : await _channel.invokeMethod('consumePendingNotificationAction');
      if (res is Map) {
        final payload = <String, dynamic>{};
        res.forEach((key, value) {
          if (key != null) {
            payload[key.toString()] = value;
          }
        });
        return payload;
      }
    } catch (_) {}
    return null;
  }

  /// Check whether system status bar notifications are enabled by the user.
  Future<bool> areNotificationsEnabled() async {
    try {
      if (_mockHandler != null) {
        final res = await _mockHandler!('areNotificationsEnabled', null);
        return res as bool? ?? true;
      }
      final bool? enabled =
          await _channel.invokeMethod<bool>('areNotificationsEnabled');
      return enabled ?? true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] areNotificationsEnabled error: $e');
      return true;
    }
  }

  /// Shows an alert on the system status bar notifying that a new Sticko APK version is available.
  Future<bool> showUpdateAvailable({
    required String version,
    String? title,
    String? message,
    String? downloadUrl,
  }) async {
    try {
      await ensurePermissionGranted();
      await initialize();
      final effectiveTitle = title ?? 'Pembaruan Sticko Tersedia';
      final effectiveBody = message ??
          'Versi terbaru ($version) telah dirilis. Ketuk untuk memperbarui aplikasi.';

      final args = {
        'title': effectiveTitle,
        'body': effectiveBody,
        'version': version,
        'downloadUrl': downloadUrl ?? '',
      };

      if (_mockHandler != null) {
        await _mockHandler!('showUpdateNotification', args);
      } else {
        await _channel.invokeMethod('showUpdateNotification', args);
      }

      _isNotificationActive = true;
      _lastNotifiedVersion = version;
      _lastProgress = -1;
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] showUpdateAvailable error: $e');
      return false;
    }
  }

  /// Updates the status bar notification in real-time with download progress (0% - 100%).
  Future<bool> showDownloadProgress({
    required int progress,
    int max = 100,
    required String version,
    String? title,
    String? body,
  }) async {
    // Throttle duplicate progress numbers to avoid spamming platform calls
    final clamped = progress.clamp(0, max);
    if (clamped == _lastProgress && clamped != 0 && clamped != max) {
      return true;
    }
    _lastProgress = clamped;

    try {
      await initialize();
      final effectiveTitle = title ?? 'Mengunduh Pembaruan Sticko';
      final effectiveBody = body ?? 'Progres unduhan: $clamped%';

      final args = {
        'progress': clamped,
        'max': max,
        'version': version,
        'title': effectiveTitle,
        'body': effectiveBody,
      };

      if (_mockHandler != null) {
        await _mockHandler!('updateDownloadProgress', args);
      } else {
        await _channel.invokeMethod('updateDownloadProgress', args);
      }

      _isNotificationActive = true;
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] showDownloadProgress error: $e');
      return false;
    }
  }

  /// Updates the status bar notification once download finishes and prompts the user to install the APK.
  Future<bool> showDownloadComplete({
    required String apkPath,
    required String version,
    String? title,
    String? message,
  }) async {
    try {
      await initialize();
      final effectiveTitle = title ?? 'Pembaruan Sticko Siap Dipasang';
      final effectiveBody = message ??
          'Unduhan Sticko $version selesai. Ketuk untuk memasang versi terbaru.';

      final args = {
        'apkPath': apkPath,
        'version': version,
        'title': effectiveTitle,
        'body': effectiveBody,
      };

      if (_mockHandler != null) {
        await _mockHandler!('showDownloadComplete', args);
      } else {
        await _channel.invokeMethod('showDownloadComplete', args);
      }

      _isNotificationActive = true;
      _lastProgress = 100;
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] showDownloadComplete error: $e');
      return false;
    }
  }

  /// Cancels and removes the APK update notification from the status bar.
  Future<bool> clearNotification() async {
    try {
      if (_mockHandler != null) {
        await _mockHandler!('clearNotification', null);
      } else {
        await _channel.invokeMethod('clearNotification');
      }
      _isNotificationActive = false;
      _lastProgress = -1;
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] clearNotification error: $e');
      return false;
    }
  }

  /// Post a status-bar notification for a specific [NotificationCategory],
  /// automatically enforcing the user's toggle and Mode Hening Malam (22:00–07:00).
  Future<bool> _showCategorizedNotification({
    required NotificationCategory category,
    required String channelId,
    required int notificationId,
    required String title,
    required String body,
    String action = 'OPEN_BERANDA',
    String? packId,
    DateTime? now,
  }) async {
    final prefs = AppPreferencesService();
    if (!prefs.shouldShowNotification(category, now)) {
      return false;
    }

    try {
      await initialize();
      final args = <String, dynamic>{
        'channelId': channelId,
        'notificationId': notificationId,
        'title': title,
        'body': body,
        'action': action,
        if (packId != null && packId.isNotEmpty) 'packId': packId,
      };
      if (_mockHandler != null) {
        await _mockHandler!('showStatusNotification', args);
      } else {
        await _channel.invokeMethod('showStatusNotification', args);
      }
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] _showCategorizedNotification error: $e');
      return false;
    }
  }

  /// Status-bar notification when a new creator sticker pack is released/created.
  Future<bool> showCreatorPackNotification({
    required String packName,
    required String publisher,
    String? packId,
    DateTime? now,
  }) {
    return _showCategorizedNotification(
      category: NotificationCategory.creatorPacks,
      channelId: contentChannelId,
      notificationId: creatorPackNotificationId,
      title: 'Paket Kreator Baru: $packName',
      body: 'Paket baru oleh $publisher siap diisi stiker dan dibagikan ke WhatsApp.',
      action: packId != null ? 'OPEN_PACK' : 'OPEN_BERANDA',
      packId: packId,
      now: now,
    );
  }

  /// Status-bar notification when new curated developer packs are available.
  Future<bool> showDeveloperPicksNotification({
    required List<String> packNames,
    required int totalStickers,
    String? firstPackId,
    DateTime? now,
  }) {
    if (packNames.isEmpty) return Future.value(false);
    final label = packNames.length == 1
        ? '"${packNames.first}"'
        : '${packNames.take(2).join(', ')}${packNames.length > 2 ? ' & lainnya' : ''}';
    return _showCategorizedNotification(
      category: NotificationCategory.developerPicks,
      channelId: contentChannelId,
      notificationId: developerPicksNotificationId,
      title: 'Pilihan Developer Sticko',
      body: 'Paket kurasi baru $label ($totalStickers stiker) kini tersedia di Beranda!',
      action: firstPackId != null ? 'OPEN_PACK' : 'OPEN_BERANDA',
      packId: firstPackId,
      now: now,
    );
  }

  /// Status-bar notification for weekly popular sticker pack recommendations.
  Future<bool> showWeeklyPacksNotification({
    String? title,
    String? message,
    DateTime? now,
  }) {
    return _showCategorizedNotification(
      category: NotificationCategory.weeklyPacks,
      channelId: contentChannelId,
      notificationId: weeklyPacksNotificationId,
      title: title ?? 'Paket Baru Mingguan di Sticko',
      body: message ??
          'Jelajahi stiker populer minggu ini dan perbarui koleksi WhatsApp-mu!',
      action: 'OPEN_BERANDA',
      now: now,
    );
  }

  /// Status-bar notification for local backup ZIP, restore, or WhatsApp export status.
  Future<bool> showBackupExportNotification({
    required String title,
    required String message,
    String action = 'OPEN_BACKUP',
    String? packId,
    DateTime? now,
  }) {
    return _showCategorizedNotification(
      category: NotificationCategory.backupExport,
      channelId: backupChannelId,
      notificationId: backupExportNotificationId,
      title: title,
      body: message,
      action: action,
      packId: packId,
      now: now,
    );
  }

  /// Status-bar notification for automatic Termux WhatsApp Chatbot connection & action updates.
  Future<bool> showTermuxChatbotStatusNotification({
    required String title,
    required String message,
    String action = 'OPEN_CHATBOT_STATUS',
    DateTime? now,
  }) {
    return _showCategorizedNotification(
      category: NotificationCategory.termuxChatbot,
      channelId: termuxChatbotChannelId,
      notificationId: termuxChatbotNotificationId,
      title: title,
      body: message,
      action: action,
      now: now,
    );
  }

  /// Sync the native Android AlarmManager weekly reminder & quiet hours settings.
  Future<bool> syncWeeklyNotificationSchedule({
    bool? enabled,
    bool? quietHoursEnabled,
  }) async {
    final prefs = AppPreferencesService();
    final args = {
      'enabled': enabled ?? prefs.notifWeeklyPacks,
      'quietHoursEnabled': quietHoursEnabled ?? prefs.quietHoursEnabled,
    };
    try {
      if (_mockHandler != null) {
        await _mockHandler!('syncWeeklyNotificationSchedule', args);
      } else {
        await _channel.invokeMethod('syncWeeklyNotificationSchedule', args);
      }
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] syncWeeklyNotificationSchedule error: $e');
      return false;
    }
  }

  /// Sync background Android JobScheduler monitors (APK updates & Termux Chatbot WA)
  /// so status-bar notifications continue working even when the Sticko app is closed.
  Future<bool> syncBackgroundMonitors({
    bool? apkUpdatesEnabled,
    bool? termuxChatbotEnabled,
    bool? quietHoursEnabled,
    String? manualBridgeUrl,
  }) async {
    if (_mockHandler == null && (kIsWeb || !Platform.isAndroid)) {
      return false;
    }
    final args = <String, dynamic>{
      'apkUpdatesEnabled': ?apkUpdatesEnabled,
      'termuxChatbotEnabled': ?termuxChatbotEnabled,
      'quietHoursEnabled': ?quietHoursEnabled,
      if (manualBridgeUrl != null) 'manualBridgeUrl': manualBridgeUrl.trim(),
    };
    if (args.isEmpty) {
      final prefs = AppPreferencesService();
      args['apkUpdatesEnabled'] = prefs.notifApkUpdates;
      args['termuxChatbotEnabled'] = prefs.notifTermuxChatbot;
      args['quietHoursEnabled'] = prefs.quietHoursEnabled;
    }
    try {
      if (_mockHandler != null) {
        await _mockHandler!('syncBackgroundMonitors', args);
      } else {
        await _channel.invokeMethod('syncBackgroundMonitors', args);
      }
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] syncBackgroundMonitors error: $e');
      return false;
    }
  }

  /// Sync the latest foreground Termux Chatbot status baseline to native SharedPreferences
  /// so the background JobService only alerts when state changes or a new action occurs.
  Future<bool> syncTermuxBotBaseline({
    required String state,
    int? actionId,
    bool? withinActiveHours,
  }) async {
    if (_mockHandler == null && (kIsWeb || !Platform.isAndroid)) {
      return false;
    }
    final trimmed = state.trim().toLowerCase();
    if (trimmed.isEmpty) return false;
    final args = <String, dynamic>{
      'state': trimmed,
      if (actionId != null && actionId > 0) 'actionId': actionId,
      'withinActiveHours': ?withinActiveHours,
    };
    try {
      if (_mockHandler != null) {
        await _mockHandler!('syncTermuxBotBaseline', args);
      } else {
        await _channel.invokeMethod('syncTermuxBotBaseline', args);
      }
      return true;
    } catch (e) {
      debugPrint('[AppUpdateNotificationService] syncTermuxBotBaseline error: $e');
      return false;
    }
  }

  /// Update or show a determinate Android status bar download progress notification
  /// with a native "Batal" action button for a developer sticker pack download.
  Future<bool> updateDeveloperPackDownloadProgress({
    required String packId,
    required String packName,
    required int progress,
    int max = 100,
  }) async {
    final safeMax = max > 0 ? max : 100;
    final clamped = progress.clamp(0, safeMax);
    final prevProgress = _lastPackDownloadProgress[packId];
    if (prevProgress == clamped) return true;

    // Always post immediately on the first update or completion; throttle
    // rapid intermediate ticks (>= 350ms) so Android 12+ NotificationManager
    // rate limiting never drops status bar updates.
    final now = DateTime.now();
    final lastAt = _lastPackDownloadNotifyAt[packId];
    if (prevProgress != null &&
        clamped < safeMax &&
        lastAt != null &&
        now.difference(lastAt) < _packProgressThrottle) {
      return true;
    }

    _lastPackDownloadProgress[packId] = clamped;
    _lastPackDownloadNotifyAt[packId] = now;

    await initialize();
    final args = <String, dynamic>{
      'packId': packId,
      'packName': packName,
      'progress': clamped,
      'max': safeMax,
    };

    try {
      if (_mockHandler != null) {
        await _mockHandler!('updatePackDownloadProgress', args);
      } else {
        await _channel.invokeMethod('updatePackDownloadProgress', args);
      }
      return true;
    } catch (e) {
      debugPrint(
        '[AppUpdateNotificationService] updateDeveloperPackDownloadProgress error: $e',
      );
      return false;
    }
  }

  /// Replace an active developer pack download progress bar with a completion notification.
  Future<bool> showDeveloperPackDownloadComplete({
    required String packId,
    required String packName,
    required int stickerCount,
  }) async {
    _lastPackDownloadProgress.remove(packId);
    _lastPackDownloadNotifyAt.remove(packId);
    await initialize();
    final args = <String, dynamic>{
      'packId': packId,
      'packName': packName,
      'stickerCount': stickerCount,
    };

    try {
      if (_mockHandler != null) {
        await _mockHandler!('showPackDownloadComplete', args);
      } else {
        await _channel.invokeMethod('showPackDownloadComplete', args);
      }
      return true;
    } catch (e) {
      debugPrint(
        '[AppUpdateNotificationService] showDeveloperPackDownloadComplete error: $e',
      );
      return false;
    }
  }

  /// Dismiss an active developer pack download progress notification (e.g. on cancel/error).
  Future<bool> cancelDeveloperPackDownloadNotification({
    required String packId,
  }) async {
    _lastPackDownloadProgress.remove(packId);
    _lastPackDownloadNotifyAt.remove(packId);
    final args = <String, dynamic>{'packId': packId};
    try {
      if (_mockHandler != null) {
        await _mockHandler!('cancelPackDownloadNotification', args);
      } else {
        await _channel.invokeMethod('cancelPackDownloadNotification', args);
      }
      return true;
    } catch (e) {
      debugPrint(
        '[AppUpdateNotificationService] cancelDeveloperPackDownloadNotification error: $e',
      );
      return false;
    }
  }

  /// Startup check for unseen developer picks, 7-day weekly digest catch-up,
  /// and native weekly AlarmManager schedule synchronization.
  Future<void> checkContentNotificationsOnStartup({
    required List<StickerPack> packs,
    List<DeveloperStickerPackTemplate>? developerTemplates,
    DateTime? now,
  }) async {
    final prefs = AppPreferencesService();
    final currentTime = now ?? DateTime.now();

    await syncWeeklyNotificationSchedule(
      enabled: prefs.notifWeeklyPacks,
      quietHoursEnabled: prefs.quietHoursEnabled,
    );
    await syncBackgroundMonitors(
      apkUpdatesEnabled: prefs.notifApkUpdates,
      termuxChatbotEnabled: prefs.notifTermuxChatbot,
      quietHoursEnabled: prefs.quietHoursEnabled,
    );

    // 1. Developer Picks: notify once for newly available curated developer packs
    //    including undownloaded templates (newest first) so manual-download packs
    //    always alert users when new developer packs ship.
    final notifiedDev = prefs.notifiedDeveloperPackIds.toSet();
    final seenIds = <String>{};
    final unseenEntries = <({String id, String name, int stickerCount})>[];

    final templates = developerTemplates ?? DeveloperStickerPacks.packs;
    for (final template in templates.reversed) {
      if (notifiedDev.contains(template.identifier)) continue;
      if (!seenIds.add(template.identifier)) continue;
      StickerPack? downloaded;
      for (final p in packs) {
        if (p.identifier == template.identifier) {
          downloaded = p;
          break;
        }
      }
      unseenEntries.add((
        id: template.identifier,
        name: downloaded?.name ?? template.name,
        stickerCount: downloaded?.stickers.length ?? 30,
      ));
    }

    for (final pack in packs) {
      if (!DeveloperStickerPacks.isProtectedPack(pack)) continue;
      if (notifiedDev.contains(pack.identifier)) continue;
      if (!seenIds.add(pack.identifier)) continue;
      unseenEntries.add((
        id: pack.identifier,
        name: pack.name,
        stickerCount: pack.stickers.length,
      ));
    }

    if (unseenEntries.isNotEmpty) {
      final totalStickers = unseenEntries.fold<int>(
        0,
        (sum, item) => sum + item.stickerCount,
      );
      final shown = await showDeveloperPicksNotification(
        packNames: unseenEntries.map((e) => e.name).toList(),
        totalStickers: totalStickers,
        firstPackId: unseenEntries.first.id,
        now: currentTime,
      );
      if (shown) {
        await prefs.markDeveloperPacksNotified(
          unseenEntries.map((e) => e.id),
        );
      }
    }

    // 2. Weekly packs catch-up: initialize baseline on first run, fire when >= 7 days elapsed
    final lastWeekly = prefs.lastWeeklyNotificationAt;
    if (lastWeekly == null) {
      await prefs.markWeeklyNotificationShown(currentTime);
    } else if (currentTime.difference(lastWeekly) >= const Duration(days: 7)) {
      final shown = await showWeeklyPacksNotification(now: currentTime);
      if (shown) {
        await prefs.markWeeklyNotificationShown(currentTime);
      }
    }
  }

  /// Reset internal state for testing.
  @visibleForTesting
  void resetForTesting() {
    _isInitialized = false;
    _isNotificationActive = false;
    _lastNotifiedVersion = null;
    _lastProgress = -1;
    _lastPackDownloadProgress.clear();
    _lastPackDownloadNotifyAt.clear();
    _mockHandler = null;
    _onNotificationTapped = null;
    _onDeveloperPackDownloadCancelled = null;
  }
}
