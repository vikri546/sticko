import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/app_update_notification_service.dart';
import 'package:sticker_flutter/services/backup_restore_service.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/google_analytics_service.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/services/whatsapp_sticker_validator.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';

/// Pair representing a sticker together with its parent pack for Search & Category views.
class StickerWithPack {
  final StickerPack pack;
  final StickerItem sticker;
  final int indexInPack;

  const StickerWithPack({
    required this.pack,
    required this.sticker,
    required this.indexInPack,
  });
}

/// Search query result containing matching packs and matching individual stickers.
class StickerSearchResult {
  final List<StickerPack> packs;
  final List<StickerWithPack> stickers;

  const StickerSearchResult({
    required this.packs,
    required this.stickers,
  });

  bool get isEmpty => packs.isEmpty && stickers.isEmpty;
}

/// Outcome of an automatic local backup execution attempt.
enum AutoBackupRunStatus {
  completed,
  skippedDisabled,
  skippedEmpty,
  skippedWifiRequired,
  failed,
}

class AutoBackupRunResult {
  final AutoBackupRunStatus status;
  final BackupMetadata? metadata;
  final String? error;

  const AutoBackupRunResult({
    required this.status,
    this.metadata,
    this.error,
  });

  bool get didSave => status == AutoBackupRunStatus.completed;
}

/// Central state manager for sticker packs and local collection storage.
class StickerPackManager extends ChangeNotifier {
  static final StickerPackManager _instance = StickerPackManager._internal();
  factory StickerPackManager() => _instance;
  StickerPackManager._internal();

  List<StickerPack> _packs = [];
  bool _isLoading = false;
  String? _stickersDirectory;
  final Map<String, bool> _installedStatus = {};
  List<DeveloperStickerPackTemplate> _activeDeveloperTemplates =
      DeveloperStickerPacks.packs;
  final Map<String, double> _devPackDownloadProgress = {};
  final Map<String, List<String>> _devPackPreviewAssets = {};
  final Set<String> _cancelledDevDownloads = {};
  final Set<String> _lastCancelledDevPackIds = {};
  AssetBundle? _customAssetBundle;

  bool _isInitialized = false;
  Future<void>? _initializingFuture;
  static int _packCounter = 0;
  static int _stickerCounter = 0;

  Timer? _autoBackupDebounceTimer;
  bool _isAutoBackupRunning = false;
  bool _pendingAutoBackup = false;
  bool _hasDeferredWifiBackup = false;

  /// Optional debounce override for deterministic tests (defaults to 1.5s).
  @visibleForTesting
  Duration autoBackupDebounce = const Duration(milliseconds: 1500);

  List<StickerPack> get packs => List.unmodifiable(_packs);
  List<DeveloperStickerPackTemplate> get developerTemplates =>
      List.unmodifiable(_activeDeveloperTemplates);
  bool get isLoading => _isLoading;
  bool get isInitialized => _isInitialized;
  String? get stickersDirectory => _stickersDirectory;
  bool get isAutoBackupRunning => _isAutoBackupRunning;
  bool get hasDeferredWifiBackup => _hasDeferredWifiBackup;

  /// Find a developer template in the active registry by [identifier].
  DeveloperStickerPackTemplate? getDeveloperTemplate(String identifier) {
    for (final t in _activeDeveloperTemplates) {
      if (t.identifier == identifier) return t;
    }
    return DeveloperStickerPacks.templateById(identifier);
  }

  /// Whether developer pack [identifier] has already been downloaded and is ready to use on disk.
  bool isDeveloperPackDownloaded(String identifier) {
    final pack = getPack(identifier);
    if (pack == null || _stickersDirectory == null) return false;
    return DeveloperStickerPacks.isPackIntactOnDisk(pack, _stickersDirectory!);
  }

  /// Current download progress (`0.0..1.0`) for developer pack [identifier], or `null` if idle.
  double? getDeveloperDownloadProgress(String identifier) =>
      _devPackDownloadProgress[identifier];

  /// Whether developer pack [identifier] is currently being downloaded.
  bool isDownloadingDeveloperPack(String identifier) =>
      _devPackDownloadProgress.containsKey(identifier);

  /// Cached preview asset paths for a locked/undownloaded developer pack.
  List<String> getDeveloperPreviewAssets(String identifier) =>
      _devPackPreviewAssets[identifier] ?? const [];

  /// Load lightweight preview asset paths (from `AssetManifest`) for a developer template.
  Future<List<String>> ensureDeveloperPreviewAssetsLoaded(
    String identifier, {
    AssetBundle? bundle,
  }) async {
    final existing = _devPackPreviewAssets[identifier];
    if (existing != null && existing.isNotEmpty) return existing;
    final template = getDeveloperTemplate(identifier);
    if (template == null) return const [];
    final paths = await DeveloperStickerPacks.resolvePreviewAssetPaths(
      template,
      bundle: bundle ?? _customAssetBundle,
    );
    if (paths.isNotEmpty) {
      _devPackPreviewAssets[identifier] = paths;
      notifyListeners();
    }
    return paths;
  }

  Future<void> _preloadDeveloperPreviewAssets({AssetBundle? bundle}) async {
    bool updated = false;
    for (final template in _activeDeveloperTemplates) {
      if (_devPackPreviewAssets[template.identifier]?.isNotEmpty ?? false) {
        continue;
      }
      final paths = await DeveloperStickerPacks.resolvePreviewAssetPaths(
        template,
        bundle: bundle ?? _customAssetBundle,
      );
      if (paths.isNotEmpty) {
        _devPackPreviewAssets[template.identifier] = paths;
        updated = true;
      }
    }
    if (updated) {
      notifyListeners();
    }
  }

  /// Whether the most recent download attempt for [identifier] was cancelled by the user
  /// (e.g. via the "Batal" button on the Android status bar notification).
  bool wasDeveloperDownloadCancelled(String identifier) =>
      _lastCancelledDevPackIds.contains(identifier);

  /// Cancel an in-progress developer sticker pack download (invoked when the user taps
  /// "Batal" in the Android status bar download progress notification).
  void cancelDeveloperPackDownload(String identifier) {
    if (!_devPackDownloadProgress.containsKey(identifier)) return;
    _cancelledDevDownloads.add(identifier);
    _lastCancelledDevPackIds.add(identifier);
    _devPackDownloadProgress.remove(identifier);
    AppUpdateNotificationService().cancelDeveloperPackDownloadNotification(
      packId: identifier,
    );
    notifyListeners();
  }

  /// Manually download and unlock a single developer sticker pack on demand,
  /// emitting live percentage progress (`0.0..1.0`) both in-app and in the
  /// Android status bar download bar (with a native "Batal" cancel action).
  Future<StickerPack?> downloadDeveloperPack(
    String identifier, {
    AssetBundle? bundle,
  }) async {
    if (_devPackDownloadProgress.containsKey(identifier)) return null;
    final template = getDeveloperTemplate(identifier);
    if (template == null) return null;

    _stickersDirectory ??=
        await WhatsAppStickersService.getStickersDirectory();
    final dirPath = _stickersDirectory;
    if (dirPath == null) return null;

    _cancelledDevDownloads.remove(identifier);
    _lastCancelledDevPackIds.remove(identifier);
    _devPackDownloadProgress[identifier] = 0.02;
    notifyListeners();

    final notifService = AppUpdateNotificationService();
    notifService.setOnDeveloperPackDownloadCancelledListener(
      cancelDeveloperPackDownload,
    );
    await notifService.ensurePermissionGranted();
    await notifService.updateDeveloperPackDownloadProgress(
      packId: identifier,
      packName: template.name,
      progress: 2,
    );

    await WhatsAppStickersService.setKeepScreenOn(true);
    bool completedSuccessfully = false;
    try {
      final builtPack = await DeveloperStickerPacks.buildPackOnDemand(
        template: template,
        stickersDirectory: dirPath,
        bundle: bundle ?? _customAssetBundle,
        isCancelled: () => _cancelledDevDownloads.contains(identifier),
        onProgress: (p) {
          if (_cancelledDevDownloads.contains(identifier)) return;
          final clamped = p.clamp(0.02, 0.99);
          final prev = _devPackDownloadProgress[identifier] ?? 0.0;
          if ((clamped - prev).abs() >= 0.01 || clamped >= 0.99) {
            _devPackDownloadProgress[identifier] = clamped;
            notifyListeners();
            final pct = (clamped * 100).round().clamp(1, 99);
            unawaited(
              notifService.updateDeveloperPackDownloadProgress(
                packId: identifier,
                packName: template.name,
                progress: pct,
              ),
            );
          }
        },
      );
      if (builtPack == null || _cancelledDevDownloads.contains(identifier)) {
        return null;
      }

      final existingIdx =
          _packs.indexWhere((p) => p.identifier == template.identifier);
      StickerPack finalPack = builtPack;
      if (existingIdx >= 0) {
        final previous = _packs[existingIdx];
        final nextVersion =
            ((int.tryParse(previous.imageDataVersion) ?? 1) + 1).toString();
        finalPack = builtPack.copyWith(
          imageDataVersion: nextVersion,
          isFavorite: previous.isFavorite,
        );
        _packs[existingIdx] = finalPack;
      } else {
        _packs.add(finalPack);
      }

      _devPackDownloadProgress[identifier] = 1.0;
      notifyListeners();
      await _savePacks();
      try {
        _installedStatus[identifier] =
            await WhatsAppStickersService.isStickerPackAdded(identifier);
      } catch (_) {
        _installedStatus[identifier] = false;
      }
      completedSuccessfully = true;
      await notifService.showDeveloperPackDownloadComplete(
        packId: identifier,
        packName: template.name,
        stickerCount: finalPack.stickers.length,
      );
      return finalPack;
    } catch (e) {
      debugPrint('Error downloading developer pack $identifier: $e');
      return null;
    } finally {
      _devPackDownloadProgress.remove(identifier);
      _cancelledDevDownloads.remove(identifier);
      if (!completedSuccessfully) {
        await notifService.cancelDeveloperPackDownloadNotification(
          packId: identifier,
        );
      }
      await WhatsAppStickersService.setKeepScreenOn(false);
      notifyListeners();
    }
  }

  /// Reset manager state for tests
  @visibleForTesting
  void resetForTesting() {
    _autoBackupDebounceTimer?.cancel();
    _autoBackupDebounceTimer = null;
    _isAutoBackupRunning = false;
    _pendingAutoBackup = false;
    _hasDeferredWifiBackup = false;
    autoBackupDebounce = const Duration(milliseconds: 1500);
    _packs = [];
    _installedStatus.clear();
    _activeDeveloperTemplates = DeveloperStickerPacks.packs;
    _devPackDownloadProgress.clear();
    _devPackPreviewAssets.clear();
    _cancelledDevDownloads.clear();
    _lastCancelledDevPackIds.clear();
    _customAssetBundle = null;
    DeveloperStickerPacks.clearPreviewCache();
    _isInitialized = false;
    _initializingFuture = null;
    _isLoading = false;
    _stickersDirectory = null;
    WhatsAppStickersService.resetForTesting();
  }

  /// Check whether a pack is currently installed in WhatsApp.
  bool isPackInstalled(String packIdentifier) =>
      _installedStatus[packIdentifier] ?? false;

  /// Get the absolute file path for a sticker image in a pack.
  String? getStickerFilePath(String packIdentifier, String fileName) {
    if (_stickersDirectory == null) return null;
    return '$_stickersDirectory/$packIdentifier/$fileName';
  }

  /// Get the absolute file path for a pack's tray icon.
  String? getTrayFilePath(String packIdentifier, String trayFileName) {
    if (_stickersDirectory == null) return null;
    return '$_stickersDirectory/$packIdentifier/$trayFileName';
  }

  /// Get the absolute file path for a sticker's companion audio file, if any.
  String? getAudioFilePath(String packIdentifier, String? audioFileName) {
    if (_stickersDirectory == null ||
        audioFileName == null ||
        audioFileName.isEmpty) {
      return null;
    }
    return '$_stickersDirectory/$packIdentifier/$audioFileName';
  }

  /// Check whether a pack is a protected built-in developer pack.
  bool isDeveloperPack(String packIdentifier) {
    final pack = getPack(packIdentifier);
    if (pack != null) {
      return DeveloperStickerPacks.isProtectedPack(pack);
    }
    return DeveloperStickerPacks.isDeveloperPackId(packIdentifier);
  }

  /// Initialize manager, resolve stickers directory, load existing packs,
  /// and automatically seed any missing built-in developer sticker packs.
  Future<void> initialize({
    String? customStickersDir,
    bool force = false,
    bool? seedDeveloperPacks,
    List<DeveloperStickerPackTemplate>? developerTemplates,
    AssetBundle? assetBundle,
  }) async {
    if (_isInitialized && !force) return;
    if (!force && _initializingFuture != null) {
      return _initializingFuture;
    }

    final future = _performInitialize(
      customStickersDir: customStickersDir,
      seedDeveloperPacks: seedDeveloperPacks,
      developerTemplates: developerTemplates,
      assetBundle: assetBundle,
    );
    _initializingFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initializingFuture, future)) {
        _initializingFuture = null;
      }
    }
  }

  Future<void> _performInitialize({
    String? customStickersDir,
    bool? seedDeveloperPacks,
    List<DeveloperStickerPackTemplate>? developerTemplates,
    AssetBundle? assetBundle,
  }) async {
    _isLoading = true;
    notifyListeners();

    try {
      _activeDeveloperTemplates =
          developerTemplates ?? DeveloperStickerPacks.packs;
      _customAssetBundle = assetBundle;
      _stickersDirectory = customStickersDir ??
          await WhatsAppStickersService.getStickersDirectory();
      _packs = await WhatsAppStickersService.loadContentsJson(
        directoryPath: _stickersDirectory,
      );

      final synced = DeveloperStickerPacks.syncExistingPacksMetadata(
        existingPacks: _packs,
        templates: _activeDeveloperTemplates,
      );
      _packs = synced.packs;
      bool metadataChanged = synced.changed;

      // Eager seeding only runs when explicitly requested (e.g. unit tests).
      // In normal app usage, developer packs use manual on-demand download so
      // startup is instant and users pick which packs they want to download.
      final shouldSeed = seedDeveloperPacks ?? false;
      if (shouldSeed && _stickersDirectory != null) {
        final seeded = await DeveloperStickerPacks.seedMissingPacks(
          stickersDirectory: _stickersDirectory!,
          existingPacks: _packs,
          templates: _activeDeveloperTemplates,
          bundle: assetBundle,
        );
        _packs = seeded.packs;
        if (seeded.changed) {
          metadataChanged = true;
        }
      }

      if (metadataChanged) {
        await _savePacks();
      }

      await _preloadDeveloperPreviewAssets(bundle: assetBundle);
      await refreshInstalledStatuses();
      _isInitialized = true;
    } catch (e) {
      debugPrint('Error initializing StickerPackManager: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Refresh installation status for all packs from WhatsApp.
  Future<void> refreshInstalledStatuses() async {
    for (final pack in _packs) {
      try {
        final isAdded =
            await WhatsAppStickersService.isStickerPackAdded(pack.identifier);
        _installedStatus[pack.identifier] = isAdded;
      } catch (_) {
        _installedStatus[pack.identifier] = false;
      }
    }
    notifyListeners();
  }

  /// Returns `true` if another pack already uses [name] (trimmed, case-insensitive).
  bool hasDuplicatePackName(String name, {String? excludePackIdentifier}) {
    final normalized = name.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    return _packs.any(
      (p) =>
          p.identifier != excludePackIdentifier &&
          p.name.trim().toLowerCase() == normalized,
    );
  }

  /// Create a new sticker pack (optionally with a custom cover/tray image).
  Future<StickerPack> createPack({
    required String name,
    String publisher = CreatorProfileService.fixedCreatorLabel,
    bool animatedStickerPack = false,
    bool videoAudioStickerPack = false,
    bool bratStickerPack = false,
    Uint8List? trayImageBytes,
    List<String> tags = const [],
  }) async {
    final trimmedName =
        name.trim().isEmpty ? 'Koleksi Stiker Baru' : name.trim();
    if (hasDuplicatePackName(trimmedName)) {
      throw Exception(
        'Nama paket "$trimmedName" sudah digunakan. Gunakan nama lain.',
      );
    }

    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final identifier = 'pack_${timestamp}_${++_packCounter}';

    final dirPath = _stickersDirectory ??
        await WhatsAppStickersService.getStickersDirectory();
    final packDir = Directory('$dirPath/$identifier');
    if (!packDir.existsSync()) {
      packDir.createSync(recursive: true);
    }

    if (trayImageBytes != null && trayImageBytes.isNotEmpty) {
      try {
        final trayBytes =
            await StickerImageProcessor.generateTrayIcon(trayImageBytes);
        File('$dirPath/$identifier/tray.png').writeAsBytesSync(trayBytes);
      } catch (e) {
        debugPrint('Failed generating custom tray icon: $e');
      }
    }

    final cleanTags = StickerCategories.enforceTagLimit(tags);
    final effectiveAnimated =
        !bratStickerPack && (animatedStickerPack || videoAudioStickerPack);
    final effectiveVideoAudio = !bratStickerPack && videoAudioStickerPack;
    final newPack = StickerPack(
      identifier: identifier,
      name: trimmedName,
      publisher: publisher.trim().isEmpty
          ? CreatorProfileService.fixedCreatorLabel
          : publisher.trim(),
      trayImageFile: 'tray.png',
      imageDataVersion: '1',
      animatedStickerPack: effectiveAnimated,
      videoAudioStickerPack: effectiveVideoAudio,
      bratStickerPack: bratStickerPack,
      tags: cleanTags,
      updatedAt: DateTime.now(),
      stickers: const [],
    );

    _packs = [..._packs, newPack];
    await _savePacks();
    notifyListeners();
    if (cleanTags.isNotEmpty) {
      await AppPreferencesService().rememberCustomTags(cleanTags);
    }
    await AppUpdateNotificationService().showCreatorPackNotification(
      packName: newPack.name,
      publisher: newPack.publisher,
      packId: newPack.identifier,
    );
    _triggerAutoBackupIfEnabled();
    GoogleAnalyticsService().logCreatePack(
      packName: newPack.name,
      isAnimated: newPack.animatedStickerPack,
    );
    return newPack;
  }

  /// Update pack metadata (name, publisher, custom cover/tray icon, tags).
  /// Protected developer packs cannot have their name, author, or cover modified.
  Future<StickerPack> updatePackInfo({
    required String packIdentifier,
    String? name,
    String? publisher,
    Uint8List? trayImageBytes,
    List<String>? tags,
  }) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) {
      throw Exception('Paket stiker dengan ID $packIdentifier tidak ditemukan.');
    }

    final currentPack = _packs[packIndex];
    if (DeveloperStickerPacks.isProtectedPack(currentPack)) {
      throw Exception('Info paket bawaan developer tidak dapat diubah.');
    }

    final nextName = (name != null && name.trim().isNotEmpty)
        ? name.trim()
        : currentPack.name;
    if (hasDuplicatePackName(nextName, excludePackIdentifier: packIdentifier)) {
      throw Exception(
        'Nama paket "$nextName" sudah digunakan. Gunakan nama lain.',
      );
    }

    if (trayImageBytes != null && trayImageBytes.isNotEmpty) {
      final dirPath = _stickersDirectory ??
          await WhatsAppStickersService.getStickersDirectory();
      final trayBytes =
          await StickerImageProcessor.generateTrayIcon(trayImageBytes);
      File('$dirPath/$packIdentifier/${currentPack.trayImageFile}')
          .writeAsBytesSync(trayBytes);
    }

    final cleanTags = tags != null
        ? StickerCategories.enforceTagLimit(tags)
        : currentPack.tags;

    // Propagate added/removed pack hashtags to all stickers inside the pack,
    // while preserving tags that were selected individually on a specific sticker.
    List<StickerItem> syncedStickers = currentPack.stickers;
    if (tags != null && currentPack.stickers.isNotEmpty) {
      final oldPackLower = currentPack.tags
          .map((t) => StickerCategories.normalizeTag(t).toLowerCase())
          .toSet();
      final nextPackLower = cleanTags
          .map((t) => StickerCategories.normalizeTag(t).toLowerCase())
          .toSet();
      final addedPackTags = cleanTags
          .where((t) => !oldPackLower.contains(StickerCategories.normalizeTag(t).toLowerCase()))
          .toList();
      final removedPackLower = oldPackLower.difference(nextPackLower);

      if (addedPackTags.isNotEmpty || removedPackLower.isNotEmpty) {
        syncedStickers = currentPack.stickers.map((sticker) {
          final manualLower = sticker.manualTags
              .map((t) => StickerCategories.normalizeTag(t).toLowerCase())
              .toSet();
          final keptTags = sticker.tags.where((t) {
            final lower = StickerCategories.normalizeTag(t).toLowerCase();
            if (removedPackLower.contains(lower) && !manualLower.contains(lower)) {
              return false;
            }
            return true;
          }).toList();
          final merged = StickerCategories.enforceTagLimit([
            ...keptTags,
            ...addedPackTags,
          ]);
          return sticker.copyWith(tags: merged);
        }).toList();
      }
    }

    final currentVersion = int.tryParse(currentPack.imageDataVersion) ?? 1;
    final updatedPack = currentPack.copyWith(
      name: nextName,
      publisher: (publisher != null && publisher.trim().isNotEmpty)
          ? publisher.trim()
          : currentPack.publisher,
      tags: cleanTags,
      stickers: syncedStickers,
      imageDataVersion: (currentVersion + 1).toString(),
      updatedAt: DateTime.now(),
    );

    _packs[packIndex] = updatedPack;
    await _savePacks();
    notifyListeners();
    if (cleanTags.isNotEmpty) {
      await AppPreferencesService().rememberCustomTags(cleanTags);
    }
    _triggerAutoBackupIfEnabled();
    return updatedPack;
  }

  /// Toggle favorite status for any pack (including developer packs).
  Future<bool> toggleFavoritePack(String packIdentifier) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) return false;
    final current = _packs[packIndex];
    final nextFav = !current.isFavorite;
    _packs[packIndex] = current.copyWith(isFavorite: nextFav);
    await _savePacks();
    notifyListeners();
    _triggerAutoBackupIfEnabled();
    return nextFav;
  }

  List<String> _resolveUpdatedManualTags({
    required StickerItem oldSticker,
    required List<String> nextStickerTags,
    required List<String> packTags,
  }) {
    final oldManualLower = oldSticker.manualTags
        .map((t) => StickerCategories.normalizeTag(t).toLowerCase())
        .toSet();
    final oldTagsLower = oldSticker.tags
        .map((t) => StickerCategories.normalizeTag(t).toLowerCase())
        .toSet();
    final packTagsLower = packTags
        .map((t) => StickerCategories.normalizeTag(t).toLowerCase())
        .toSet();

    return nextStickerTags.where((t) {
      final lower = StickerCategories.normalizeTag(t).toLowerCase();
      if (oldManualLower.contains(lower)) return true;
      final wasInheritedFromPack =
          oldTagsLower.contains(lower) && packTagsLower.contains(lower);
      return !wasInheritedFromPack;
    }).toList();
  }

  /// Update hashtags (preset or custom) on a single sticker without re-encoding image bytes.
  /// Allowed on both user packs and developer packs so users can organize & search any sticker.
  Future<StickerItem> updateStickerTags({
    required String packIdentifier,
    required String fileName,
    required List<String> tags,
  }) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) {
      throw Exception('Paket stiker tidak ditemukan.');
    }
    final currentPack = _packs[packIndex];
    final stickerIndex =
        currentPack.stickers.indexWhere((s) => s.imageFileName == fileName);
    if (stickerIndex == -1) {
      throw Exception('Stiker tidak ditemukan dalam paket.');
    }

    final lockedTags = DeveloperStickerPacks.isProtectedPack(currentPack)
        ? DeveloperStickerPacks.lockedDefaultTagsForPack(currentPack.identifier)
        : const <String>[];
    final cleanTags = StickerCategories.enforceTagLimit(
      tags,
      lockedTags: lockedTags,
    );
    final oldSticker = currentPack.stickers[stickerIndex];
    final nextManualTags = _resolveUpdatedManualTags(
      oldSticker: oldSticker,
      nextStickerTags: cleanTags,
      packTags: currentPack.tags,
    );
    final updatedSticker = oldSticker.copyWith(
      tags: cleanTags,
      manualTags: nextManualTags,
      updatedAt: DateTime.now(),
    );
    final updatedStickers = List<StickerItem>.from(currentPack.stickers);
    updatedStickers[stickerIndex] = updatedSticker;

    _packs[packIndex] = currentPack.copyWith(
      stickers: updatedStickers,
      updatedAt: DateTime.now(),
    );
    await _savePacks();
    notifyListeners();
    if (cleanTags.isNotEmpty) {
      await AppPreferencesService().rememberCustomTags(cleanTags);
    }
    _triggerAutoBackupIfEnabled();
    return updatedSticker;
  }

  /// Delete a user-created custom tag from saved preferences and detach it from
  /// all packs/stickers without deleting any packs or stickers themselves.
  Future<void> deleteCustomTag(String rawTag) async {
    final lower = StickerCategories.normalizeTag(rawTag).toLowerCase();
    if (lower.isEmpty) return;

    await AppPreferencesService().removeCustomTag(rawTag);

    bool changed = false;
    final updatedPacks = <StickerPack>[];
    for (final pack in _packs) {
      final nextPackTags = pack.tags
          .where(
            (t) =>
                DeveloperStickerPacks.isLockedDefaultTag(pack.identifier, t) ||
                StickerCategories.normalizeTag(t).toLowerCase() != lower,
          )
          .toList();
      bool packChanged = nextPackTags.length != pack.tags.length;

      final nextStickers = <StickerItem>[];
      for (final sticker in pack.stickers) {
        final nextStickerTags = sticker.tags
            .where(
              (t) =>
                  DeveloperStickerPacks.isLockedDefaultTag(pack.identifier, t) ||
                  StickerCategories.normalizeTag(t).toLowerCase() != lower,
            )
            .toList();
        final nextManualTags = sticker.manualTags
            .where(
              (t) => StickerCategories.normalizeTag(t).toLowerCase() != lower,
            )
            .toList();
        if (nextStickerTags.length != sticker.tags.length ||
            nextManualTags.length != sticker.manualTags.length) {
          packChanged = true;
          nextStickers.add(
            sticker.copyWith(tags: nextStickerTags, manualTags: nextManualTags),
          );
        } else {
          nextStickers.add(sticker);
        }
      }

      if (packChanged) {
        changed = true;
        updatedPacks.add(
          pack.copyWith(
            tags: nextPackTags,
            stickers: nextStickers,
            updatedAt: DateTime.now(),
          ),
        );
      } else {
        updatedPacks.add(pack);
      }
    }

    if (changed) {
      _packs = updatedPacks;
      await _savePacks();
      notifyListeners();
      _triggerAutoBackupIfEnabled();
    }
  }

  /// Returns true only when [sourcePack] and [targetPack] share the exact same
  /// sticker pack type (`Statis`, `Animasi`, `Video Audio`, or `Brat`).
  static bool isCompatiblePackType(
    StickerPack sourcePack,
    StickerPack targetPack,
  ) {
    return sourcePack.animatedStickerPack == targetPack.animatedStickerPack &&
        sourcePack.videoAudioStickerPack == targetPack.videoAudioStickerPack &&
        sourcePack.bratStickerPack == targetPack.bratStickerPack;
  }

  /// Copy an existing sticker (including its emojis & tags) into another user pack.
  Future<StickerItem> copyStickerToPack({
    required String sourcePackIdentifier,
    required String sourceFileName,
    required String targetPackIdentifier,
  }) async {
    final sourcePack = getPack(sourcePackIdentifier);
    final targetPack = getPack(targetPackIdentifier);
    if (sourcePack == null || targetPack == null) {
      throw Exception('Paket sumber atau tujuan tidak ditemukan.');
    }
    if (DeveloperStickerPacks.isProtectedPack(targetPack)) {
      throw Exception('Tidak dapat menyalin stiker ke paket bawaan developer.');
    }
    if (!isCompatiblePackType(sourcePack, targetPack)) {
      throw Exception(
        'Tipe paket tujuan (${targetPack.typeLabel}) tidak cocok dengan stiker ${sourcePack.typeLabel}.',
      );
    }
    final sourceSticker = sourcePack.stickers
        .where((s) => s.imageFileName == sourceFileName)
        .firstOrNull;
    if (sourceSticker == null) {
      throw Exception('Stiker sumber tidak ditemukan.');
    }
    final srcPath = getStickerFilePath(sourcePackIdentifier, sourceFileName);
    if (srcPath == null || !File(srcPath).existsSync()) {
      throw Exception('Berkas stiker sumber tidak ditemukan.');
    }
    final bytes = File(srcPath).readAsBytesSync();
    final audioPath = sourceSticker.hasAudio
        ? getAudioFilePath(sourcePackIdentifier, sourceSticker.audioFileName)
        : null;
    return addStickerToPack(
      packIdentifier: targetPackIdentifier,
      imageBytes: bytes,
      emojis: sourceSticker.emojis,
      tags: sourceSticker.tags,
      sourceAudioFilePath: targetPack.videoAudioStickerPack ? audioPath : null,
      durationMs: sourceSticker.durationMs,
      bratText: sourceSticker.bratText,
      bratWhiteBackground: sourceSticker.bratWhiteBackground,
      bratLowercase: sourceSticker.bratLowercase,
      bratJustify: sourceSticker.bratJustify,
      bratBlur: sourceSticker.bratBlur,
    );
  }

  /// Search across all packs and stickers by name, author, hashtag, category alias, or emoji.
  StickerSearchResult search(String rawQuery) {
    final q = StickerCategories.normalizeTag(rawQuery).toLowerCase();
    if (q.isEmpty) {
      return const StickerSearchResult(packs: [], stickers: []);
    }

    final matchedCategory = StickerCategories.all.where((cat) {
      return cat.id == q ||
          cat.label.toLowerCase().contains(q) ||
          cat.keywords.any((k) => k.contains(q) || q.contains(k));
    }).toList();

    final matchedPacks = <StickerPack>[];
    final matchedStickers = <StickerWithPack>[];

    for (final pack in _packs) {
      final packNameMatch = pack.name.toLowerCase().contains(q) ||
          pack.publisher.toLowerCase().contains(q);
      final packTagMatch = pack.allTags.any(
        (t) =>
            t.toLowerCase().contains(q) ||
            matchedCategory
                .any((cat) => StickerCategories.tagMatchesCategory(t, cat)),
      );
      if (packNameMatch || packTagMatch) {
        matchedPacks.add(pack);
      }

      for (int i = 0; i < pack.stickers.length; i++) {
        final s = pack.stickers[i];
        final stickerTagMatch = s.tags.any(
          (t) =>
              t.toLowerCase().contains(q) ||
              matchedCategory
                  .any((cat) => StickerCategories.tagMatchesCategory(t, cat)),
        );
        final emojiMatch = s.emojis.any((e) => e.contains(q));
        if (stickerTagMatch || emojiMatch || packNameMatch) {
          matchedStickers.add(
            StickerWithPack(pack: pack, sticker: s, indexInPack: i),
          );
        }
      }
    }

    return StickerSearchResult(packs: matchedPacks, stickers: matchedStickers);
  }

  /// Retrieve all stickers matching a given [StickerCategory] across all local packs.
  List<StickerWithPack> getStickersByCategory(StickerCategory category) {
    final results = <StickerWithPack>[];
    for (final pack in _packs) {
      final packMatches = pack.tags.any(
        (t) => StickerCategories.tagMatchesCategory(t, category),
      );

      for (int i = 0; i < pack.stickers.length; i++) {
        final s = pack.stickers[i];
        final stickerMatches = s.tags.any(
          (t) => StickerCategories.tagMatchesCategory(t, category),
        );
        if (stickerMatches || packMatches) {
          results.add(
            StickerWithPack(pack: pack, sticker: s, indexInPack: i),
          );
        }
      }
    }
    return results;
  }

  /// Calculate total disk storage size in bytes for a single pack or all packs.
  int calculateStorageBytes({String? packIdentifier}) {
    final dirPath = _stickersDirectory;
    if (dirPath == null) return 0;
    final targetDir = packIdentifier != null
        ? Directory('$dirPath/$packIdentifier')
        : Directory(dirPath);
    if (!targetDir.existsSync()) return 0;
    int total = 0;
    try {
      for (final entity
          in targetDir.listSync(recursive: true, followLinks: false)) {
        if (entity is File) {
          total += entity.lengthSync();
        }
      }
    } catch (_) {}
    return total;
  }

  /// All distinct tags currently used across stickers + saved custom tags.
  List<String> get allAvailableTags {
    final prefsTags = AppPreferencesService().customTags;
    final usedTags = <String>[];
    for (final pack in _packs) {
      usedTags.addAll(pack.allTags);
    }
    return StickerCategories.deduplicateTags([
      ...prefsTags,
      ...StickerCategories.editorPresetTags,
      ...usedTags,
    ]);
  }

  static String _extractAudioExtension(String path) {
    final dotIdx = path.lastIndexOf('.');
    if (dotIdx == -1 || dotIdx == path.length - 1) return 'm4a';
    final ext = path.substring(dotIdx + 1).trim().toLowerCase();
    return ext.isEmpty ? 'm4a' : ext;
  }

  /// Add a sticker from raw image bytes (and optional companion audio) into an existing pack.
  Future<StickerItem> addStickerToPack({
    required String packIdentifier,
    required Uint8List imageBytes,
    List<String> emojis = const ['😀'],
    List<String> tags = const [],
    String? sourceAudioFilePath,
    int? durationMs,
    String? bratText,
    bool? bratWhiteBackground,
    bool? bratLowercase,
    bool? bratJustify,
    bool? bratBlur,
  }) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) {
      throw Exception('Paket stiker dengan ID $packIdentifier tidak ditemukan.');
    }

    final currentPack = _packs[packIndex];
    if (currentPack.stickers.length >= 30) {
      throw Exception('Paket stiker sudah mencapai batas maksimal 30 stiker.');
    }

    final hasSourceAudio = sourceAudioFilePath != null &&
        sourceAudioFilePath.isNotEmpty &&
        File(sourceAudioFilePath).existsSync();

    if (currentPack.videoAudioStickerPack && !hasSourceAudio) {
      throw Exception(
        'Paket ini adalah Paket Video Audio. Stiker yang ditambahkan harus berasal dari video bersuara (maks 10 detik).',
      );
    }
    if (!currentPack.videoAudioStickerPack && hasSourceAudio) {
      throw Exception(
        'Stiker video bersuara hanya dapat ditambahkan ke Paket Video Audio.',
      );
    }

    final isAnimated = StickerImageProcessor.isAnimatedMedia(imageBytes);
    bool shouldBeAnimated =
        currentPack.animatedStickerPack || currentPack.videoAudioStickerPack;

    if (isAnimated && currentPack.stickers.isEmpty && !currentPack.videoAudioStickerPack) {
      shouldBeAnimated = true;
    } else if (isAnimated && !shouldBeAnimated) {
      throw Exception(
        'WhatsApp tidak mengizinkan mencampur stiker statis dan animasi dalam satu paket. Silakan gunakan atau buat Paket Animasi.',
      );
    } else if (!isAnimated && shouldBeAnimated) {
      throw Exception(
        currentPack.videoAudioStickerPack
            ? 'Paket ini adalah Paket Video Audio. Pilih berkas video (.mp4 dsb.) yang bergerak dan bersuara.'
            : 'Paket ini adalah Paket Animasi. Stiker yang ditambahkan harus berupa animasi .gif.',
      );
    }

    final dirPath = _stickersDirectory ??
        await WhatsAppStickersService.getStickersDirectory();
    final packDirPath = '$dirPath/$packIdentifier';
    final timestamp = DateTime.now().microsecondsSinceEpoch;
    final currentIdx = ++_stickerCounter;
    final fileName = 'sticker_${timestamp}_$currentIdx.webp';

    final prefs = AppPreferencesService();
    final maxBytes = shouldBeAnimated
        ? WhatsAppStickerValidator.maxAnimatedStickerFileSizeBytes
        : prefs.effectiveStaticMaxBytes;

    // 1. Process image to compliant 512x512 WebP (guaranteed <= maxBytes)
    final processed = await StickerImageProcessor.processToStickerWebp(
      imageBytes,
      maxBytes: maxBytes,
      keepTransparency: prefs.keepTransparency,
      dieCutOutline: !shouldBeAnimated &&
          !currentPack.bratStickerPack &&
          prefs.dieCutOutline,
    );
    await StickerImageProcessor.saveStickerFile(
      packDirectoryPath: packDirPath,
      fileName: fileName,
      bytes: processed.webpBytes,
    );

    String? savedAudioFileName;
    if (hasSourceAudio) {
      final ext = _extractAudioExtension(sourceAudioFilePath);
      savedAudioFileName = 'audio_${timestamp}_$currentIdx.$ext';
      File(sourceAudioFilePath).copySync('$packDirPath/$savedAudioFileName');
    }

    // 2. Generate tray icon from this sticker if it doesn't exist yet
    final trayFile = File('$packDirPath/tray.png');
    if (!trayFile.existsSync()) {
      final trayBytes =
          await StickerImageProcessor.generateTrayIcon(imageBytes);
      trayFile.writeAsBytesSync(trayBytes);
    }

    // 3. Increment image_data_version for WhatsApp update sync
    final currentVersion = int.tryParse(currentPack.imageDataVersion) ?? 1;
    final newVersion = (currentVersion + 1).toString();
    final now = DateTime.now();

    final cleanInputTags = StickerCategories.enforceTagLimit(tags);
    final cleanTags = StickerCategories.enforceTagLimit([
      ...cleanInputTags,
      ...currentPack.tags,
    ]);
    final newSticker = StickerItem(
      imageFileName: fileName,
      emojis: emojis,
      tags: cleanTags,
      manualTags: cleanInputTags,
      audioFileName: savedAudioFileName,
      durationMs: durationMs,
      bratText: bratText,
      bratWhiteBackground: bratWhiteBackground,
      bratLowercase: bratLowercase,
      bratJustify: bratJustify,
      bratBlur: bratBlur,
      createdAt: now,
      updatedAt: now,
    );
    final updatedPack = currentPack.copyWith(
      animatedStickerPack: shouldBeAnimated,
      imageDataVersion: newVersion,
      updatedAt: now,
      stickers: [...currentPack.stickers, newSticker],
    );

    _packs[packIndex] = updatedPack;
    await _savePacks();
    notifyListeners();
    if (cleanTags.isNotEmpty) {
      await prefs.rememberCustomTags(cleanTags);
    }
    _triggerAutoBackupIfEnabled();
    GoogleAnalyticsService().logAddSticker(
      packId: packIdentifier,
      stickerCount: currentPack.stickers.length + 1,
      isAnimated: shouldBeAnimated,
    );
    return newSticker;
  }

  /// Add multiple stickers in batch from raw image bytes (and optional audio tracks) into an existing pack.
  /// Automatically processes each to compliant 512x512 WebP (< 100 KB or < 500 KB for animated).
  /// Reports progress via optional [onProgress] callback.
  Future<List<StickerItem>> addMultipleStickersToPack({
    required String packIdentifier,
    required List<Uint8List> imagesBytesList,
    List<String> defaultEmojis = const ['😀'],
    List<String> defaultTags = const [],
    List<String?>? sourceAudioFilePaths,
    List<int?>? durationsMs,
    void Function(int current, int total)? onProgress,
  }) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) {
      throw Exception('Paket stiker dengan ID $packIdentifier tidak ditemukan.');
    }

    final currentPack = _packs[packIndex];
    final remainingSlots = 30 - currentPack.stickers.length;
    if (remainingSlots <= 0) {
      throw Exception('Paket stiker sudah mencapai batas maksimal 30 stiker.');
    }

    final toAddBytes = imagesBytesList.take(remainingSlots).toList();
    final dirPath = _stickersDirectory ??
        await WhatsAppStickersService.getStickersDirectory();
    final packDirPath = '$dirPath/$packIdentifier';
    final prefs = AppPreferencesService();
    final isAnimatedPack =
        currentPack.animatedStickerPack || currentPack.videoAudioStickerPack;
    final maxBytes = isAnimatedPack
        ? WhatsAppStickerValidator.maxAnimatedStickerFileSizeBytes
        : prefs.effectiveStaticMaxBytes;
    final cleanDefaultTags = StickerCategories.enforceTagLimit(defaultTags);
    final mergedBatchTags = StickerCategories.enforceTagLimit([
      ...cleanDefaultTags,
      ...currentPack.tags,
    ]);

    final newStickers = <StickerItem>[];
    final total = toAddBytes.length;

    for (int i = 0; i < total; i++) {
      onProgress?.call(i + 1, total);
      final imageBytes = toAddBytes[i];
      final sourceAudio =
          (sourceAudioFilePaths != null && i < sourceAudioFilePaths.length)
              ? sourceAudioFilePaths[i]
              : null;
      final itemDuration =
          (durationsMs != null && i < durationsMs.length) ? durationsMs[i] : null;

      if (currentPack.videoAudioStickerPack &&
          (sourceAudio == null || !File(sourceAudio).existsSync())) {
        throw Exception(
          'Paket Video Audio mewajibkan setiap stiker memiliki berkas suara (audio).',
        );
      }

      final timestamp = DateTime.now().microsecondsSinceEpoch;
      final currentIdx = ++_stickerCounter;
      final fileName = 'sticker_${timestamp}_$currentIdx.webp';

      // 1. Process image to compliant 512x512 WebP (guaranteed <= maxBytes)
      final processed = await StickerImageProcessor.processToStickerWebp(
        imageBytes,
        maxBytes: maxBytes,
        keepTransparency: prefs.keepTransparency,
        dieCutOutline: !isAnimatedPack && prefs.dieCutOutline,
      );
      await StickerImageProcessor.saveStickerFile(
        packDirectoryPath: packDirPath,
        fileName: fileName,
        bytes: processed.webpBytes,
      );

      String? savedAudioFileName;
      if (sourceAudio != null && File(sourceAudio).existsSync()) {
        final ext = _extractAudioExtension(sourceAudio);
        savedAudioFileName = 'audio_${timestamp}_$currentIdx.$ext';
        File(sourceAudio).copySync('$packDirPath/$savedAudioFileName');
      }

      // 2. Generate tray icon from this sticker if it doesn't exist yet
      final trayFile = File('$packDirPath/tray.png');
      if (!trayFile.existsSync()) {
        final trayBytes =
            await StickerImageProcessor.generateTrayIcon(imageBytes);
        trayFile.writeAsBytesSync(trayBytes);
      }

      final itemNow = DateTime.now();
      newStickers.add(StickerItem(
        imageFileName: fileName,
        emojis: defaultEmojis.isNotEmpty ? defaultEmojis : ['😀'],
        tags: mergedBatchTags,
        manualTags: cleanDefaultTags,
        audioFileName: savedAudioFileName,
        durationMs: itemDuration,
        createdAt: itemNow,
        updatedAt: itemNow,
      ));
    }

    final currentVersion = int.tryParse(currentPack.imageDataVersion) ?? 1;
    final newVersion = (currentVersion + 1).toString();

    final updatedPack = currentPack.copyWith(
      imageDataVersion: newVersion,
      updatedAt: DateTime.now(),
      stickers: [...currentPack.stickers, ...newStickers],
    );

    _packs[packIndex] = updatedPack;
    await _savePacks();
    notifyListeners();
    if (cleanDefaultTags.isNotEmpty) {
      await prefs.rememberCustomTags(cleanDefaultTags);
    }
    _triggerAutoBackupIfEnabled();
    return newStickers;
  }

  /// Remove a sticker from a pack and delete its file.
  Future<void> removeStickerFromPack({
    required String packIdentifier,
    required String fileName,
  }) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) return;

    final currentPack = _packs[packIndex];
    if (DeveloperStickerPacks.isProtectedPack(currentPack)) {
      throw Exception('Stiker pada paket bawaan developer tidak dapat dihapus.');
    }

    final dirPath = _stickersDirectory ??
        await WhatsAppStickersService.getStickersDirectory();
    final removedItem = currentPack.stickers
        .where((s) => s.imageFileName == fileName)
        .firstOrNull;

    final file = File('$dirPath/$packIdentifier/$fileName');
    if (file.existsSync()) {
      file.deleteSync();
    }
    if (removedItem != null && removedItem.hasAudio) {
      final audioPath = '$dirPath/$packIdentifier/${removedItem.audioFileName}';
      if (WhatsAppStickersService.activePlayingAudioPath.value == audioPath) {
        await WhatsAppStickersService.stopStickerAudio();
      }
      final audioFile = File(audioPath);
      if (audioFile.existsSync()) {
        audioFile.deleteSync();
      }
    }

    final currentVersion = int.tryParse(currentPack.imageDataVersion) ?? 1;
    final newVersion = (currentVersion + 1).toString();

    final updatedStickers = currentPack.stickers
        .where((s) => s.imageFileName != fileName)
        .toList();

    _packs[packIndex] = currentPack.copyWith(
      imageDataVersion: newVersion,
      stickers: updatedStickers,
    );

    await _savePacks();
    notifyListeners();
    _triggerAutoBackupIfEnabled();
  }

  /// Reorder a sticker within a pack from [oldIndex] to [newIndex].
  /// Persists the updated order to `contents.json` and increments `imageDataVersion`
  /// so WhatsApp syncs the new sticker order on update.
  Future<void> reorderStickerInPack({
    required String packIdentifier,
    required int oldIndex,
    required int newIndex,
  }) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) return;

    final currentPack = _packs[packIndex];
    final count = currentPack.stickers.length;
    if (oldIndex < 0 ||
        oldIndex >= count ||
        newIndex < 0 ||
        newIndex >= count ||
        oldIndex == newIndex) {
      return;
    }

    final updatedStickers = List<StickerItem>.from(currentPack.stickers);
    final movedSticker = updatedStickers.removeAt(oldIndex);
    updatedStickers.insert(newIndex, movedSticker);

    final currentVersion = int.tryParse(currentPack.imageDataVersion) ?? 1;
    final newVersion = (currentVersion + 1).toString();

    _packs[packIndex] = currentPack.copyWith(
      imageDataVersion: newVersion,
      stickers: updatedStickers,
    );

    await _savePacks();
    notifyListeners();
    _triggerAutoBackupIfEnabled();
  }

  /// Replace an existing sticker in a pack with new image bytes (preserving or updating companion audio & tags).
  Future<StickerItem> replaceStickerInPack({
    required String packIdentifier,
    required String oldFileName,
    required Uint8List newImageBytes,
    List<String>? newEmojis,
    List<String>? newTags,
    String? newSourceAudioFilePath,
    int? newDurationMs,
    String? bratText,
    bool? bratWhiteBackground,
    bool? bratLowercase,
    bool? bratJustify,
    bool? bratBlur,
  }) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) {
      throw Exception('Paket stiker dengan ID $packIdentifier tidak ditemukan.');
    }

    final currentPack = _packs[packIndex];
    final stickerIndex =
        currentPack.stickers.indexWhere((s) => s.imageFileName == oldFileName);
    if (stickerIndex == -1) {
      throw Exception('Stiker $oldFileName tidak ditemukan dalam paket.');
    }

    final oldSticker = currentPack.stickers[stickerIndex];
    final dirPath = _stickersDirectory ??
        await WhatsAppStickersService.getStickersDirectory();
    final packDirPath = '$dirPath/$packIdentifier';

    // Preserve original creation time before deleting old file
    final oldFile = File('$packDirPath/$oldFileName');
    final preservedCreatedAt =
        oldSticker.resolveCreatedAt(oldFile.path) ?? DateTime.now();

    // Delete old sticker file if it exists
    if (oldFile.existsSync()) {
      try {
        oldFile.deleteSync();
      } catch (e) {
        debugPrint('Could not delete old sticker file: $e');
      }
    }

    final now = DateTime.now();
    final timestamp = now.microsecondsSinceEpoch;
    final currentIdx = ++_stickerCounter;
    final newFileName = 'sticker_${timestamp}_$currentIdx.webp';

    final prefs = AppPreferencesService();
    final isAnimatedPack =
        currentPack.animatedStickerPack || currentPack.videoAudioStickerPack;
    final maxBytes = isAnimatedPack
        ? WhatsAppStickerValidator.maxAnimatedStickerFileSizeBytes
        : prefs.effectiveStaticMaxBytes;

    // Process new image into 512x512 WebP (transparent, compliant)
    final processed = await StickerImageProcessor.processToStickerWebp(
      newImageBytes,
      maxBytes: maxBytes,
      keepTransparency: prefs.keepTransparency,
      dieCutOutline: !isAnimatedPack &&
          !currentPack.bratStickerPack &&
          prefs.dieCutOutline,
    );

    await StickerImageProcessor.saveStickerFile(
      packDirectoryPath: packDirPath,
      fileName: newFileName,
      bytes: processed.webpBytes,
    );

    String? finalAudioFileName = oldSticker.audioFileName;
    int? finalDurationMs = newDurationMs ?? oldSticker.durationMs;
    if (newSourceAudioFilePath != null &&
        newSourceAudioFilePath.isNotEmpty &&
        File(newSourceAudioFilePath).existsSync()) {
      if (oldSticker.hasAudio) {
        final oldAudioPath = '$packDirPath/${oldSticker.audioFileName}';
        if (WhatsAppStickersService.activePlayingAudioPath.value == oldAudioPath) {
          await WhatsAppStickersService.stopStickerAudio();
        }
        final oldAudioFile = File(oldAudioPath);
        if (oldAudioFile.existsSync()) {
          try {
            oldAudioFile.deleteSync();
          } catch (_) {}
        }
      }
      final ext = _extractAudioExtension(newSourceAudioFilePath);
      finalAudioFileName = 'audio_${timestamp}_$currentIdx.$ext';
      File(newSourceAudioFilePath).copySync('$packDirPath/$finalAudioFileName');
    }

    final currentVersion = int.tryParse(currentPack.imageDataVersion) ?? 1;
    final newVersion = (currentVersion + 1).toString();

    final resolvedTags = newTags != null
        ? StickerCategories.enforceTagLimit(newTags)
        : oldSticker.tags;
    final resolvedManualTags = newTags != null
        ? _resolveUpdatedManualTags(
            oldSticker: oldSticker,
            nextStickerTags: resolvedTags,
            packTags: currentPack.tags,
          )
        : oldSticker.manualTags;
    final updatedSticker = StickerItem(
      imageFileName: newFileName,
      emojis: newEmojis ?? oldSticker.emojis,
      tags: resolvedTags,
      manualTags: resolvedManualTags,
      audioFileName: finalAudioFileName,
      durationMs: finalDurationMs,
      bratText: bratText ?? oldSticker.bratText,
      bratWhiteBackground:
          bratWhiteBackground ?? oldSticker.bratWhiteBackground,
      bratLowercase: bratLowercase ?? oldSticker.bratLowercase,
      bratJustify: bratJustify ?? oldSticker.bratJustify,
      bratBlur: bratBlur ?? oldSticker.bratBlur,
      createdAt: preservedCreatedAt,
      updatedAt: now,
    );

    final updatedStickers = List<StickerItem>.from(currentPack.stickers);
    updatedStickers[stickerIndex] = updatedSticker;

    _packs[packIndex] = currentPack.copyWith(
      imageDataVersion: newVersion,
      updatedAt: now,
      stickers: updatedStickers,
    );

    await _savePacks();
    notifyListeners();
    if (resolvedTags.isNotEmpty) {
      await prefs.rememberCustomTags(resolvedTags);
    }
    _triggerAutoBackupIfEnabled();
    return updatedSticker;
  }

  /// Delete an entire pack and all its associated files.
  Future<void> deletePack(String packIdentifier) async {
    if (isDeveloperPack(packIdentifier)) {
      throw Exception('Paket bawaan developer tidak dapat dihapus.');
    }

    await WhatsAppStickersService.stopStickerAudio();

    final dirPath = _stickersDirectory ??
        await WhatsAppStickersService.getStickersDirectory();
    final packDir = Directory('$dirPath/$packIdentifier');
    if (packDir.existsSync()) {
      packDir.deleteSync(recursive: true);
    }

    _packs.removeWhere((p) => p.identifier == packIdentifier);
    _installedStatus.remove(packIdentifier);
    await _savePacks();
    notifyListeners();
    _triggerAutoBackupIfEnabled();
  }

  /// Automatically inspect and compress any oversized stickers or tray icon in a pack.
  /// Guarantees that all stickers comply with WhatsApp file size limits (< 100 KB for static, < 500 KB for animated).
  /// Returns the number of stickers/tray icons that were optimized.
  Future<int> autoOptimizePackStickers(String packIdentifier) async {
    final pack = getPack(packIdentifier);
    if (pack == null) return 0;

    final dirPath = _stickersDirectory ??
        await WhatsAppStickersService.getStickersDirectory();
    final packDir = '$dirPath/$packIdentifier';
    final maxBytes = pack.animatedStickerPack
        ? WhatsAppStickerValidator.maxAnimatedStickerFileSizeBytes
        : WhatsAppStickerValidator.maxStickerFileSizeBytes;

    int optimizedCount = 0;

    // 1. Check and optimize tray icon if oversized (> 50 KB)
    final trayFile = File('$packDir/${pack.trayImageFile}');
    if (trayFile.existsSync() &&
        trayFile.lengthSync() > WhatsAppStickerValidator.maxTrayFileSizeBytes) {
      try {
        final trayBytes = trayFile.readAsBytesSync();
        final newTray = await StickerImageProcessor.generateTrayIcon(trayBytes);
        trayFile.writeAsBytesSync(newTray);
        optimizedCount++;
      } catch (e) {
        debugPrint('Failed to optimize tray icon: $e');
      }
    }

    // 2. Check and optimize each sticker if exceeding WhatsApp limits
    for (final sticker in pack.stickers) {
      final stickerFile = File('$packDir/${sticker.imageFileName}');
      if (stickerFile.existsSync() && stickerFile.lengthSync() > maxBytes) {
        final success = await StickerImageProcessor.optimizeStickerFile(
          file: stickerFile,
          maxBytes: maxBytes,
        );
        if (success) {
          optimizedCount++;
        }
      }
    }

    if (optimizedCount > 0) {
      final currentVersion = int.tryParse(pack.imageDataVersion) ?? 1;
      final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
      if (packIndex != -1) {
        _packs[packIndex] = pack.copyWith(
          imageDataVersion: (currentVersion + 1).toString(),
        );
        await _savePacks();
        notifyListeners();
      }
    }

    return optimizedCount;
  }

  /// Returns true if any animated sticker in [packIdentifier] has total WebP
  /// animation duration exceeding WhatsApp's native 10-second importer cap.
  bool packHasAnimatedOver10s(String packIdentifier) {
    final pack = getPack(packIdentifier);
    if (pack == null ||
        (!pack.animatedStickerPack && !pack.videoAudioStickerPack)) {
      return false;
    }
    for (final sticker in pack.stickers) {
      final path = getStickerFilePath(pack.identifier, sticker.imageFileName);
      if (path == null) continue;
      final file = File(path);
      if (!file.existsSync()) continue;
      try {
        final dur = StickerImageProcessor.readAnimatedWebpDurationMs(
          file.readAsBytesSync(),
        );
        if (dur > 10000) return true;
      } catch (_) {}
    }
    return false;
  }

  /// Losslessly time-fits all animated WebP stickers in [packIdentifier] whose
  /// duration exceeds [targetMaxDurationMs] (default 9,900 ms) by adjusting only
  /// `ANMF` frame durations (zero pixel re-encode, full 15s scene preserved).
  /// Returns the number of stickers updated.
  Future<int> fitPackAnimatedDurationForWhatsApp(
    String packIdentifier, {
    int targetMaxDurationMs = 9900,
  }) async {
    final packIndex = _packs.indexWhere((p) => p.identifier == packIdentifier);
    if (packIndex == -1) return 0;
    final pack = _packs[packIndex];
    if (!pack.animatedStickerPack && !pack.videoAudioStickerPack) return 0;

    int updatedCount = 0;
    for (final sticker in pack.stickers) {
      final path = getStickerFilePath(pack.identifier, sticker.imageFileName);
      if (path == null) continue;
      final file = File(path);
      if (!file.existsSync()) continue;
      try {
        final originalBytes = file.readAsBytesSync();
        final dur =
            StickerImageProcessor.readAnimatedWebpDurationMs(originalBytes);
        if (dur > targetMaxDurationMs) {
          final fitted = StickerImageProcessor.scaleAnimatedWebpDuration(
            originalBytes,
            targetMaxDurationMs: targetMaxDurationMs,
          );
          file.writeAsBytesSync(fitted, flush: true);
          updatedCount++;
        }
      } catch (e) {
        debugPrint('Error time-fitting sticker ${sticker.imageFileName}: $e');
      }
    }

    if (updatedCount > 0) {
      final currentVersion = int.tryParse(pack.imageDataVersion) ?? 1;
      _packs[packIndex] = pack.copyWith(
        imageDataVersion: (currentVersion + 1).toString(),
      );
      await _savePacks();
      notifyListeners();
    }
    return updatedCount;
  }

  /// Send or update the pack in WhatsApp.
  /// Automatically optimizes oversized stickers to ensure compliance with WhatsApp limits.
  /// When [isBusiness] and [targetPackage] are omitted, opens the phone's default
  /// Android bottom chooser modal so the user can choose WhatsApp Original, Business, or Clones.
  Future<Map<String, dynamic>> sendPackToWhatsApp(
    String packIdentifier, {
    bool? isBusiness,
    String? targetPackage,
  }) async {
    final pack = getPack(packIdentifier);
    if (pack == null) {
      return {'status': 'error', 'message': 'Paket stiker tidak ditemukan'};
    }

    if (!pack.canAddToWhatsApp) {
      return {
        'status': 'error',
        'message':
            'Syarat minimal 3 stiker belum terpenuhi (kurang ${pack.remainingStickersNeeded} stiker lagi)',
      };
    }

    // Check active Wi-Fi / cellular data signal and internet quota before adding/updating to WhatsApp
    final hasInternet = await WhatsAppStickersService.hasInternetConnection();
    if (!hasInternet) {
      final isAlreadyInstalled = isPackInstalled(pack.identifier);
      return {
        'status': 'error',
        'code': 'offline',
        'message': isAlreadyInstalled
            ? 'Gagal memperbarui stiker ke WhatsApp. Tidak ada sinyal Wi-Fi/data atau kuota internet aktif.'
            : 'Gagal menambahkan stiker ke WhatsApp. Aktifkan Wi-Fi atau data seluler (kuota) terlebih dahulu.',
      };
    }

    final dirPath = _stickersDirectory ??
        await WhatsAppStickersService.getStickersDirectory();

    // 1. Auto-optimize any oversized stickers or tray icon before sending
    await autoOptimizePackStickers(pack.identifier);

    final refreshedPack = getPack(packIdentifier) ?? pack;

    // 2. Pre-flight validation against official WhatsApp rules
    final validation = await WhatsAppStickerValidator.validatePack(
      refreshedPack,
      stickersDirectoryPath: dirPath,
    );
    if (!validation.isValid) {
      return {
        'status': 'error',
        'message': validation.errors.first,
      };
    }

    final preferredTarget = targetPackage ??
        (isBusiness == null
            ? AppPreferencesService().preferredWhatsAppPackage
            : null);
    final result = await WhatsAppStickersService.addStickerPack(
      identifier: refreshedPack.identifier,
      name: refreshedPack.name,
      isBusiness: isBusiness,
      targetPackage: preferredTarget,
    );

    if (result['status'] == 'success') {
      _installedStatus[refreshedPack.identifier] = true;
      notifyListeners();
      await AppUpdateNotificationService().showBackupExportNotification(
        title: 'Paket Tersinkron ke WhatsApp',
        message:
            '"${refreshedPack.name}" (${refreshedPack.stickers.length} stiker) siap digunakan di WhatsApp.',
        action: 'OPEN_PACK',
        packId: refreshedPack.identifier,
      );
    }

    return result;
  }

  /// Get pack by identifier.
  StickerPack? getPack(String identifier) {
    try {
      return _packs.firstWhere((p) => p.identifier == identifier);
    } catch (_) {
      return null;
    }
  }

  /// Save packs to contents.json.
  Future<void> _savePacks() async {
    await WhatsAppStickersService.saveContentsJson(
      _packs,
      directoryPath: _stickersDirectory,
    );
  }

  /// Schedule a debounced local auto-backup snapshot when enabled in preferences.
  void _triggerAutoBackupIfEnabled() {
    final prefs = AppPreferencesService();
    if (!prefs.autoBackupEnabled || _packs.isEmpty) return;

    _autoBackupDebounceTimer?.cancel();
    _autoBackupDebounceTimer = Timer(autoBackupDebounce, () {
      runAutoBackupNow();
    });
  }

  /// Execute an automatic local ZIP backup immediately if enabled, honoring
  /// `backupWifiOnly` (Wi-Fi check) and `backupVersionHistory` (5 vs 1 archive).
  Future<AutoBackupRunResult> runAutoBackupNow({
    String? customBackupDir,
    String? customStickersDir,
  }) async {
    final prefs = AppPreferencesService();
    if (!prefs.autoBackupEnabled) {
      _hasDeferredWifiBackup = false;
      return const AutoBackupRunResult(
        status: AutoBackupRunStatus.skippedDisabled,
      );
    }
    if (_packs.isEmpty) {
      return const AutoBackupRunResult(
        status: AutoBackupRunStatus.skippedEmpty,
      );
    }

    if (prefs.backupWifiOnly) {
      final onWifi = await WhatsAppStickersService.isWifiConnected();
      if (!onWifi) {
        if (!_hasDeferredWifiBackup) {
          _hasDeferredWifiBackup = true;
          notifyListeners();
        }
        return const AutoBackupRunResult(
          status: AutoBackupRunStatus.skippedWifiRequired,
        );
      }
    }

    if (_isAutoBackupRunning) {
      _pendingAutoBackup = true;
      return const AutoBackupRunResult(
        status: AutoBackupRunStatus.completed,
      );
    }

    _isAutoBackupRunning = true;
    _hasDeferredWifiBackup = false;
    notifyListeners();

    try {
      final metadata = await BackupRestoreService().exportBackupZip(
        customBackupDir: customBackupDir,
        customStickersDir: customStickersDir ?? _stickersDirectory,
        packsToExport: List<StickerPack>.from(_packs),
        keepMaxRevisions: 1,
        isAutoBackup: true,
      );
      await prefs.setBackupPreference(lastBackupAt: DateTime.now());
      return AutoBackupRunResult(
        status: AutoBackupRunStatus.completed,
        metadata: metadata,
      );
    } catch (e) {
      debugPrint('Auto local backup skipped: $e');
      return AutoBackupRunResult(
        status: AutoBackupRunStatus.failed,
        error: e.toString(),
      );
    } finally {
      _isAutoBackupRunning = false;
      final shouldRunFollowUp = _pendingAutoBackup;
      _pendingAutoBackup = false;
      notifyListeners();
      if (shouldRunFollowUp && prefs.autoBackupEnabled && _packs.isNotEmpty) {
        _triggerAutoBackupIfEnabled();
      }
    }
  }

  /// Flush a previously deferred Wi-Fi-only auto-backup if conditions are now met.
  Future<AutoBackupRunResult?> flushDeferredAutoBackupIfReady({
    String? customBackupDir,
    String? customStickersDir,
  }) async {
    if (!_hasDeferredWifiBackup) return null;
    return runAutoBackupNow(
      customBackupDir: customBackupDir,
      customStickersDir: customStickersDir,
    );
  }
}
