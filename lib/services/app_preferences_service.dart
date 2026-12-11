import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/whatsapp_sticker_validator.dart';

/// Selectable Sticko app logo variants (`sticko-app.png` classic vs `sticko-app-v2.png` modern).
enum AppLogoVariant {
  classic,
  modern,
}

/// Notification categories controlled from `NotificationSettingsScreen` and gated by quiet hours.
enum NotificationCategory {
  creatorPacks,
  developerPicks,
  weeklyPacks,
  apkUpdates,
  backupExport,
  termuxChatbot,
}

extension AppLogoVariantInfo on AppLogoVariant {
  String get key {
    switch (this) {
      case AppLogoVariant.classic:
        return 'classic';
      case AppLogoVariant.modern:
        return 'modern';
    }
  }

  String get label {
    switch (this) {
      case AppLogoVariant.classic:
        return 'Logo Lama';
      case AppLogoVariant.modern:
        return 'Logo Baru';
    }
  }

  String get assetPath {
    switch (this) {
      case AppLogoVariant.classic:
        return 'lib/images/sticko-app.png';
      case AppLogoVariant.modern:
        return 'lib/images/sticko-app-v2-apk.png';
    }
  }

  static AppLogoVariant fromKey(String? raw) {
    return raw == 'modern' ? AppLogoVariant.modern : AppLogoVariant.classic;
  }
}

/// Export quality presets matching `kualitas_ekspor_polos_stickers`.
enum ExportQualityPreset {
  hdMatte,
  standardWebp,
  ultraPrintPng,
}

extension ExportQualityPresetInfo on ExportQualityPreset {
  String get key {
    switch (this) {
      case ExportQualityPreset.hdMatte:
        return 'hd_matte';
      case ExportQualityPreset.standardWebp:
        return 'standard_webp';
      case ExportQualityPreset.ultraPrintPng:
        return 'ultra_print_png';
    }
  }

  String get title {
    switch (this) {
      case ExportQualityPreset.hdMatte:
        return 'HD Matte Vektor';
      case ExportQualityPreset.standardWebp:
        return 'Standar (WebP)';
      case ExportQualityPreset.ultraPrintPng:
        return 'Ultra Cetak (PNG)';
    }
  }

  String get subtitle {
    switch (this) {
      case ExportQualityPreset.hdMatte:
        return 'Tajam & jernih • 512×512 WebP (≤ 100 KB)';
      case ExportQualityPreset.standardWebp:
        return 'Kompresi ringan • 512×512 WebP (≤ 75 KB)';
      case ExportQualityPreset.ultraPrintPng:
        return 'Resolusi penuh • 1024×1024 PNG lokal (WA otomatis WebP)';
    }
  }

  int get staticMaxBytes {
    switch (this) {
      case ExportQualityPreset.hdMatte:
        return WhatsAppStickerValidator.maxStickerFileSizeBytes; // 100 KB
      case ExportQualityPreset.standardWebp:
        return 75 * 1024; // 75 KB lighter compression
      case ExportQualityPreset.ultraPrintPng:
        return WhatsAppStickerValidator.maxStickerFileSizeBytes; // WA stays 100 KB WebP
    }
  }

  static ExportQualityPreset fromKey(String? raw) {
    switch (raw) {
      case 'standard_webp':
        return ExportQualityPreset.standardWebp;
      case 'ultra_print_png':
        return ExportQualityPreset.ultraPrintPng;
      default:
        return ExportQualityPreset.hdMatte;
    }
  }
}

/// Centralized persistent user preferences for Sticko:
/// theme mode, WhatsApp default target, export quality, notifications, backup, and custom tags.
class AppPreferencesService extends ChangeNotifier {
  static final AppPreferencesService _instance =
      AppPreferencesService._internal();
  factory AppPreferencesService() => _instance;
  AppPreferencesService._internal();

  String? _customStorageDir;
  bool _isLoaded = false;

  // Theme (Light Mode default matching Stitch design)
  ThemeMode _themeMode = ThemeMode.light;

  // App logo variant (classic green vs modern v2 monochrome)
  AppLogoVariant _appLogoVariant = AppLogoVariant.classic;

  // Preferred WhatsApp target package (null = system chooser / auto)
  String? _preferredWhatsAppPackage;

  // Export quality preferences
  ExportQualityPreset _exportQualityPreset = ExportQualityPreset.hdMatte;
  bool _keepTransparency = true;
  bool _smartCompression = true;
  bool _dieCutOutline = false;

  // Notification preferences
  bool _notifCreatorPacks = true;
  bool _notifDeveloperPicks = true;
  bool _notifWeeklyPacks = true;
  bool _notifApkUpdates = true;
  bool _notifBackupExport = false;
  bool _notifTermuxChatbot = true;
  bool _notifCommunityEvents = false;
  bool _quietHoursEnabled = false;

  // Local backup preferences
  bool _autoBackupEnabled = false;
  bool _backupWifiOnly = true;
  bool _backupVersionHistory = false;
  DateTime? _lastBackupAt;

  // User-created custom hashtags remembered across stickers
  List<String> _customTags = const [];

  // Koleksi layout mode (true = 2-column cover grid, false = 1-column horizontal)
  bool _koleksiGridView = true;

  // Notification delivery tracking (avoid duplicate developer-pick alerts & track weekly schedule)
  List<String> _notifiedDeveloperPackIds = const [];
  DateTime? _lastWeeklyNotificationAt;

  bool get isLoaded => _isLoaded;
  ThemeMode get themeMode => _themeMode;
  bool get isDarkMode => _themeMode == ThemeMode.dark;
  AppLogoVariant get appLogoVariant => _appLogoVariant;
  String? get preferredWhatsAppPackage => _preferredWhatsAppPackage;

  ExportQualityPreset get exportQualityPreset => _exportQualityPreset;
  bool get keepTransparency => _keepTransparency;
  bool get smartCompression => _smartCompression;
  bool get dieCutOutline => _dieCutOutline;

  bool get notifCreatorPacks => _notifCreatorPacks;
  bool get notifDeveloperPicks => _notifDeveloperPicks;
  bool get notifWeeklyPacks => _notifWeeklyPacks;
  bool get notifApkUpdates => _notifApkUpdates;
  bool get notifBackupExport => _notifBackupExport;
  bool get notifTermuxChatbot => _notifTermuxChatbot;
  bool get notifCommunityEvents => _notifCommunityEvents;
  bool get quietHoursEnabled => _quietHoursEnabled;

  bool get autoBackupEnabled => _autoBackupEnabled;
  bool get backupWifiOnly => _backupWifiOnly;
  bool get backupVersionHistory => _backupVersionHistory;
  DateTime? get lastBackupAt => _lastBackupAt;

  List<String> get customTags => List.unmodifiable(_customTags);
  bool get koleksiGridView => _koleksiGridView;
  List<String> get notifiedDeveloperPackIds =>
      List.unmodifiable(_notifiedDeveloperPackIds);
  DateTime? get lastWeeklyNotificationAt => _lastWeeklyNotificationAt;

  /// Target max bytes for static WhatsApp stickers based on active export settings.
  int get effectiveStaticMaxBytes {
    if (!_smartCompression) {
      return WhatsAppStickerValidator.maxStickerFileSizeBytes;
    }
    return _exportQualityPreset.staticMaxBytes;
  }

  /// Returns `true` during quiet hours (22:00 – 07:00) when enabled.
  bool isInQuietHours([DateTime? now]) {
    if (!_quietHoursEnabled) return false;
    final hour = (now ?? DateTime.now()).hour;
    return hour >= 22 || hour < 7;
  }

  /// Whether a status-bar notification in [category] is allowed right now
  /// (category switch enabled AND outside quiet hours 22:00–07:00).
  bool shouldShowNotification(NotificationCategory category, [DateTime? now]) {
    final enabled = switch (category) {
      NotificationCategory.creatorPacks => _notifCreatorPacks,
      NotificationCategory.developerPicks => _notifDeveloperPicks,
      NotificationCategory.weeklyPacks => _notifWeeklyPacks,
      NotificationCategory.apkUpdates => _notifApkUpdates,
      NotificationCategory.backupExport => _notifBackupExport,
      NotificationCategory.termuxChatbot => _notifTermuxChatbot,
    };
    if (!enabled) return false;
    return !isInQuietHours(now);
  }

  /// Whether APK update status-bar notifications are allowed right now.
  bool shouldShowApkUpdateNotification([DateTime? now]) =>
      shouldShowNotification(NotificationCategory.apkUpdates, now);

  @visibleForTesting
  void resetForTesting({
    String? customDir,
    ThemeMode themeMode = ThemeMode.light,
  }) {
    _customStorageDir = customDir;
    _isLoaded = true;
    _themeMode = themeMode;
    _appLogoVariant = AppLogoVariant.classic;
    _preferredWhatsAppPackage = null;
    _exportQualityPreset = ExportQualityPreset.hdMatte;
    _keepTransparency = true;
    _smartCompression = true;
    _dieCutOutline = false;
    _notifCreatorPacks = true;
    _notifDeveloperPicks = true;
    _notifWeeklyPacks = true;
    _notifApkUpdates = true;
    _notifBackupExport = false;
    _notifTermuxChatbot = true;
    _notifCommunityEvents = false;
    _quietHoursEnabled = false;
    _autoBackupEnabled = false;
    _backupWifiOnly = true;
    _backupVersionHistory = false;
    _lastBackupAt = null;
    _customTags = const [];
    _koleksiGridView = true;
    _notifiedDeveloperPackIds = const [];
    _lastWeeklyNotificationAt = null;
    notifyListeners();
  }

  Future<File> _getPrefsFile() async {
    if (_customStorageDir != null) {
      return File('$_customStorageDir/app_preferences.json');
    }
    final docDir = await getApplicationDocumentsDirectory();
    return File('${docDir.path}/app_preferences.json');
  }

  Future<void> load({String? customDir}) async {
    if (customDir != null) _customStorageDir = customDir;
    try {
      final file = await _getPrefsFile();
      if (await file.exists()) {
        final content = await file.readAsString();
        final data = jsonDecode(content) as Map<String, dynamic>;

        final modeStr = data['themeMode'] as String?;
        _themeMode = modeStr == 'dark' ? ThemeMode.dark : ThemeMode.light;

        _appLogoVariant = AppLogoVariantInfo.fromKey(
          data['appLogoVariant'] as String?,
        );

        final waPkg = data['preferredWhatsAppPackage'] as String?;
        _preferredWhatsAppPackage =
            (waPkg != null && waPkg.trim().isNotEmpty) ? waPkg.trim() : null;

        _exportQualityPreset = ExportQualityPresetInfo.fromKey(
          data['exportQualityPreset'] as String?,
        );
        _keepTransparency = data['keepTransparency'] as bool? ?? true;
        _smartCompression = data['smartCompression'] as bool? ?? true;
        _dieCutOutline = data['dieCutOutline'] as bool? ?? false;

        _notifCreatorPacks = data['notifCreatorPacks'] as bool? ?? true;
        _notifDeveloperPicks = data['notifDeveloperPicks'] as bool? ?? true;
        _notifWeeklyPacks = data['notifWeeklyPacks'] as bool? ?? true;
        _notifApkUpdates = data['notifApkUpdates'] as bool? ?? true;
        _notifBackupExport = data['notifBackupExport'] as bool? ?? false;
        _notifTermuxChatbot = data['notifTermuxChatbot'] as bool? ?? true;
        _notifCommunityEvents = data['notifCommunityEvents'] as bool? ?? false;
        _quietHoursEnabled = data['quietHoursEnabled'] as bool? ?? false;

        _autoBackupEnabled = data['autoBackupEnabled'] as bool? ?? false;
        _backupWifiOnly = data['backupWifiOnly'] as bool? ?? true;
        _backupVersionHistory = data['backupVersionHistory'] as bool? ?? false;
        final lastBackupRaw = data['lastBackupAt'] as String?;
        _lastBackupAt =
            lastBackupRaw != null ? DateTime.tryParse(lastBackupRaw) : null;

        final rawCustomTags = data['customTags'] as List<dynamic>? ?? const [];
        _customTags = StickerCategories.deduplicateTags(
          rawCustomTags.map((e) => e.toString()),
        );
        _koleksiGridView = data['koleksiGridView'] as bool? ?? true;
        final rawNotifiedDevIds =
            data['notifiedDeveloperPackIds'] as List<dynamic>? ?? const [];
        _notifiedDeveloperPackIds =
            rawNotifiedDevIds.map((e) => e.toString()).toSet().toList();
        final lastWeeklyRaw = data['lastWeeklyNotificationAt'] as String?;
        _lastWeeklyNotificationAt =
            lastWeeklyRaw != null ? DateTime.tryParse(lastWeeklyRaw) : null;
      }
    } catch (e) {
      debugPrint('Error loading app preferences: $e');
    } finally {
      _isLoaded = true;
      notifyListeners();
    }
  }

  Future<void> _save() async {
    try {
      final file = await _getPrefsFile();
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      final payload = {
        'themeMode': _themeMode == ThemeMode.dark ? 'dark' : 'light',
        'appLogoVariant': _appLogoVariant.key,
        'preferredWhatsAppPackage': _preferredWhatsAppPackage,
        'exportQualityPreset': _exportQualityPreset.key,
        'keepTransparency': _keepTransparency,
        'smartCompression': _smartCompression,
        'dieCutOutline': _dieCutOutline,
        'notifCreatorPacks': _notifCreatorPacks,
        'notifDeveloperPicks': _notifDeveloperPicks,
        'notifWeeklyPacks': _notifWeeklyPacks,
        'notifApkUpdates': _notifApkUpdates,
        'notifBackupExport': _notifBackupExport,
        'notifTermuxChatbot': _notifTermuxChatbot,
        'notifCommunityEvents': _notifCommunityEvents,
        'quietHoursEnabled': _quietHoursEnabled,
        'autoBackupEnabled': _autoBackupEnabled,
        'backupWifiOnly': _backupWifiOnly,
        'backupVersionHistory': _backupVersionHistory,
        'lastBackupAt': _lastBackupAt?.toIso8601String(),
        'customTags': _customTags,
        'koleksiGridView': _koleksiGridView,
        'notifiedDeveloperPackIds': _notifiedDeveloperPackIds,
        'lastWeeklyNotificationAt':
            _lastWeeklyNotificationAt?.toIso8601String(),
      };
      await file.writeAsString(jsonEncode(payload));
    } catch (e) {
      debugPrint('Error saving app preferences: $e');
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    notifyListeners();
    await _save();
  }

  Future<void> setKoleksiGridView(bool isGrid) async {
    if (_koleksiGridView == isGrid) return;
    _koleksiGridView = isGrid;
    notifyListeners();
    await _save();
  }

  Future<void> setAppLogoVariant(AppLogoVariant variant) async {
    if (_appLogoVariant == variant) return;
    _appLogoVariant = variant;
    notifyListeners();
    await _save();
  }

  Future<void> setPreferredWhatsAppPackage(String? packageName) async {
    final normalized =
        (packageName != null && packageName.trim().isNotEmpty)
            ? packageName.trim()
            : null;
    if (_preferredWhatsAppPackage == normalized) return;
    _preferredWhatsAppPackage = normalized;
    notifyListeners();
    await _save();
  }

  Future<void> setExportQualityPreset(ExportQualityPreset preset) async {
    if (_exportQualityPreset == preset) return;
    _exportQualityPreset = preset;
    notifyListeners();
    await _save();
  }

  Future<void> setKeepTransparency(bool value) async {
    if (_keepTransparency == value) return;
    _keepTransparency = value;
    notifyListeners();
    await _save();
  }

  Future<void> setSmartCompression(bool value) async {
    if (_smartCompression == value) return;
    _smartCompression = value;
    notifyListeners();
    await _save();
  }

  Future<void> setDieCutOutline(bool value) async {
    if (_dieCutOutline == value) return;
    _dieCutOutline = value;
    notifyListeners();
    await _save();
  }

  Future<void> setNotificationPreference({
    bool? creatorPacks,
    bool? developerPicks,
    bool? weeklyPacks,
    bool? apkUpdates,
    bool? backupExport,
    bool? termuxChatbot,
    bool? communityEvents,
    bool? quietHours,
  }) async {
    if (creatorPacks != null) _notifCreatorPacks = creatorPacks;
    if (developerPicks != null) _notifDeveloperPicks = developerPicks;
    if (weeklyPacks != null) _notifWeeklyPacks = weeklyPacks;
    if (apkUpdates != null) _notifApkUpdates = apkUpdates;
    if (backupExport != null) _notifBackupExport = backupExport;
    if (termuxChatbot != null) _notifTermuxChatbot = termuxChatbot;
    if (communityEvents != null) _notifCommunityEvents = communityEvents;
    if (quietHours != null) _quietHoursEnabled = quietHours;
    notifyListeners();
    await _save();
  }

  /// Record developer pack identifiers already surfaced via status-bar notification.
  Future<void> markDeveloperPacksNotified(Iterable<String> packIds) async {
    final merged = {..._notifiedDeveloperPackIds, ...packIds};
    if (merged.length == _notifiedDeveloperPackIds.length) return;
    _notifiedDeveloperPackIds = merged.toList();
    notifyListeners();
    await _save();
  }

  /// Record timestamp when the weekly recommendation status-bar notification was shown (or initialized).
  Future<void> markWeeklyNotificationShown([DateTime? at]) async {
    _lastWeeklyNotificationAt = at ?? DateTime.now();
    notifyListeners();
    await _save();
  }

  Future<void> setBackupPreference({
    bool? autoBackup,
    bool? wifiOnly,
    bool? versionHistory,
    DateTime? lastBackupAt,
  }) async {
    if (autoBackup != null) _autoBackupEnabled = autoBackup;
    if (wifiOnly != null) _backupWifiOnly = wifiOnly;
    if (versionHistory != null) _backupVersionHistory = versionHistory;
    if (lastBackupAt != null) _lastBackupAt = lastBackupAt;
    notifyListeners();
    await _save();
  }

  /// Remember custom user-created tags (excluding built-in presets) for quick reuse.
  Future<void> rememberCustomTags(Iterable<String> tags) async {
    final presetLower = StickerCategories.all
        .map((c) => c.label.toLowerCase())
        .toSet();
    final merged = List<String>.from(_customTags);
    bool changed = false;

    for (final raw in tags) {
      final clean = StickerCategories.normalizeTag(raw);
      if (clean.isEmpty) continue;
      final lower = clean.toLowerCase();
      if (presetLower.contains(lower)) continue;
      if (!merged.any((t) => t.toLowerCase() == lower)) {
        merged.insert(0, clean);
        changed = true;
      }
    }

    if (changed) {
      _customTags = merged.take(40).toList();
      notifyListeners();
      await _save();
    }
  }

  /// Remove a user-created custom tag from saved custom tags (case-insensitive).
  Future<void> removeCustomTag(String tag) async {
    final lower = StickerCategories.normalizeTag(tag).toLowerCase();
    if (lower.isEmpty) return;
    final before = _customTags.length;
    final updated = _customTags
        .where((t) => StickerCategories.normalizeTag(t).toLowerCase() != lower)
        .toList();
    if (updated.length != before) {
      _customTags = updated;
      notifyListeners();
      await _save();
    }
  }
}
