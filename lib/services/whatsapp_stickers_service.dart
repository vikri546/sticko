import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sticker_flutter/services/google_analytics_service.dart';
import 'package:url_launcher/url_launcher.dart';

/// Model representing a single sticker item in a pack.
class StickerItem {
  final String imageFileName;
  final List<String> emojis;
  final String? audioFileName;
  final int? durationMs;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const StickerItem({
    required this.imageFileName,
    this.emojis = const ['😀'],
    this.audioFileName,
    this.durationMs,
    this.createdAt,
    this.updatedAt,
  });

  bool get hasAudio => audioFileName != null && audioFileName!.isNotEmpty;

  /// Resolves the creation timestamp from [createdAt], filename microsecond pattern, or file metadata.
  DateTime? resolveCreatedAt([String? filePath]) {
    if (createdAt != null) return createdAt;
    final match = RegExp(r'sticker_(\d+)_').firstMatch(imageFileName);
    if (match != null) {
      final micros = int.tryParse(match.group(1)!);
      if (micros != null && micros > 1000000000000000) {
        return DateTime.fromMicrosecondsSinceEpoch(micros);
      }
    }
    if (filePath != null) {
      try {
        final file = File(filePath);
        if (file.existsSync()) {
          return file.statSync().modified;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Resolves the last modification timestamp from [updatedAt], [createdAt], or file metadata.
  DateTime? resolveUpdatedAt([String? filePath]) {
    if (updatedAt != null) return updatedAt;
    if (filePath != null) {
      try {
        final file = File(filePath);
        if (file.existsSync()) {
          return file.statSync().modified;
        }
      } catch (_) {}
    }
    return resolveCreatedAt(filePath);
  }

  Map<String, dynamic> toJson() => {
        'image_file': imageFileName,
        'emojis': emojis,
        if (audioFileName != null && audioFileName!.isNotEmpty)
          'audio_file': audioFileName,
        if (durationMs != null) 'duration_ms': durationMs,
        if (createdAt != null) 'created_at': createdAt!.toIso8601String(),
        if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
      };

  factory StickerItem.fromJson(Map<String, dynamic> json) {
    final createdRaw = json['created_at'] as String?;
    final updatedRaw = json['updated_at'] as String?;
    return StickerItem(
      imageFileName: json['image_file'] as String,
      emojis: (json['emojis'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          ['😀'],
      audioFileName: json['audio_file'] as String?,
      durationMs: (json['duration_ms'] as num?)?.toInt(),
      createdAt: createdRaw != null ? DateTime.tryParse(createdRaw) : null,
      updatedAt: updatedRaw != null ? DateTime.tryParse(updatedRaw) : null,
    );
  }
}

/// Represents a detected WhatsApp clone / duplicate / mod app.
class WhatsAppCloneItem {
  final String packageName;
  final String name;
  final String version;

  const WhatsAppCloneItem({
    required this.packageName,
    required this.name,
    this.version = '',
  });

  Map<String, dynamic> toJson() => {
        'packageName': packageName,
        'name': name,
        'version': version,
      };

  factory WhatsAppCloneItem.fromJson(Map<String, dynamic> json) {
    return WhatsAppCloneItem(
      packageName: json['packageName'] as String? ?? '',
      name: json['name'] as String? ?? 'WhatsApp Duplikat',
      version: json['version'] as String? ?? '',
    );
  }
}

/// Comprehensive status of all detected WhatsApp applications on the device.
class WhatsAppDetailedStatus {
  final bool isWhatsAppInstalled;
  final String whatsAppVersion;
  final bool isBusinessInstalled;
  final String businessVersion;
  final List<WhatsAppCloneItem> clones;

  const WhatsAppDetailedStatus({
    this.isWhatsAppInstalled = false,
    this.whatsAppVersion = '',
    this.isBusinessInstalled = false,
    this.businessVersion = '',
    this.clones = const [],
  });

  bool get hasAnyWhatsAppInstalled =>
      isWhatsAppInstalled || isBusinessInstalled || clones.isNotEmpty;

  int get totalInstalledCount =>
      (isWhatsAppInstalled ? 1 : 0) +
      (isBusinessInstalled ? 1 : 0) +
      clones.length;
}

/// Model representing a WhatsApp sticker pack.
class StickerPack {
  final String identifier;
  final String name;
  final String publisher;
  final String trayImageFile;
  final String imageDataVersion;
  final bool avoidCache;
  final bool animatedStickerPack;
  final bool videoAudioStickerPack;
  final bool isDeveloperPack;
  final List<StickerItem> stickers;

  const StickerPack({
    required this.identifier,
    required this.name,
    this.publisher = 'Sticker Maker',
    this.trayImageFile = 'tray.png',
    this.imageDataVersion = '1',
    this.avoidCache = false,
    this.animatedStickerPack = false,
    this.videoAudioStickerPack = false,
    this.isDeveloperPack = false,
    this.stickers = const [],
  });

  bool get canAddToWhatsApp => stickers.length >= 3 && stickers.length <= 30;

  int get remainingStickersNeeded =>
      stickers.length < 3 ? 3 - stickers.length : 0;

  StickerPack copyWith({
    String? identifier,
    String? name,
    String? publisher,
    String? trayImageFile,
    String? imageDataVersion,
    bool? avoidCache,
    bool? animatedStickerPack,
    bool? videoAudioStickerPack,
    bool? isDeveloperPack,
    List<StickerItem>? stickers,
  }) {
    return StickerPack(
      identifier: identifier ?? this.identifier,
      name: name ?? this.name,
      publisher: publisher ?? this.publisher,
      trayImageFile: trayImageFile ?? this.trayImageFile,
      imageDataVersion: imageDataVersion ?? this.imageDataVersion,
      avoidCache: avoidCache ?? this.avoidCache,
      animatedStickerPack: animatedStickerPack ?? this.animatedStickerPack,
      videoAudioStickerPack:
          videoAudioStickerPack ?? this.videoAudioStickerPack,
      isDeveloperPack: isDeveloperPack ?? this.isDeveloperPack,
      stickers: stickers ?? this.stickers,
    );
  }

  Map<String, dynamic> toJson() => {
        'identifier': identifier,
        'name': name,
        'publisher': publisher,
        'tray_image_file': trayImageFile,
        'image_data_version': imageDataVersion,
        'avoid_cache': avoidCache,
        'animated_sticker_pack': animatedStickerPack || videoAudioStickerPack,
        'video_audio_sticker_pack': videoAudioStickerPack,
        'is_developer_pack': isDeveloperPack,
        'stickers': stickers.map((s) => s.toJson()).toList(),
      };

  factory StickerPack.fromJson(Map<String, dynamic> json) {
    final isVideoAudio = json['video_audio_sticker_pack'] as bool? ?? false;
    final isAnimated =
        (json['animated_sticker_pack'] as bool? ?? false) || isVideoAudio;
    return StickerPack(
      identifier: json['identifier'] as String,
      name: json['name'] as String,
      publisher: json['publisher'] as String? ?? 'Sticker Maker',
      trayImageFile: json['tray_image_file'] as String? ?? 'tray.png',
      imageDataVersion: json['image_data_version'] as String? ?? '1',
      avoidCache: json['avoid_cache'] as bool? ?? false,
      animatedStickerPack: isAnimated,
      videoAudioStickerPack: isVideoAudio,
      isDeveloperPack: json['is_developer_pack'] as bool? ?? false,
      stickers: (json['stickers'] as List<dynamic>?)
              ?.map((s) => StickerItem.fromJson(s as Map<String, dynamic>))
              .toList() ??
          [],
    );
  }
}

/// Structured result from native Android video frame & audio track extraction.
class ExtractedVideoStickerData {
  final bool ok;
  final bool hasAudio;
  final List<Uint8List> frames;
  final int frameDurationMs;
  final List<int> frameDurations;
  final int totalDurationMs;
  final int originalDurationMs;
  final String? audioFilePath;
  final String audioExtension;
  final String? errorCode;
  final String? errorMessage;

  const ExtractedVideoStickerData({
    required this.ok,
    this.hasAudio = false,
    this.frames = const [],
    this.frameDurationMs = 100,
    this.frameDurations = const [],
    this.totalDurationMs = 0,
    this.originalDurationMs = 0,
    this.audioFilePath,
    this.audioExtension = 'm4a',
    this.errorCode,
    this.errorMessage,
  });
}

/// Service that communicates directly with Android native WhatsApp Sticker Protocol via MethodChannel.
class WhatsAppStickersService {
  static const MethodChannel _channel =
      MethodChannel('com.pkri.sticko/stickers');

  /// Optional override for testing internet connectivity / quota status.
  @visibleForTesting
  static Future<bool> Function()? mockConnectivityChecker;

  /// Reactive path of the sticker audio currently playing (null when stopped).
  static final ValueNotifier<String?> activePlayingAudioPath =
      ValueNotifier<String?>(null);

  static Timer? _audioResetTimer;
  static bool _audioCallbackRegistered = false;

  static void _ensureAudioCallbackHandler() {
    if (_audioCallbackRegistered) return;
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onStickerAudioStopped') {
          _audioResetTimer?.cancel();
          _audioResetTimer = null;
          activePlayingAudioPath.value = null;
        }
      });
      _audioCallbackRegistered = true;
    } catch (_) {
      // Binding may not be initialized in pure Dart unit tests
    }
  }

  /// Reset test overrides.
  static void resetForTesting() {
    mockConnectivityChecker = null;
    _audioResetTimer?.cancel();
    _audioResetTimer = null;
    activePlayingAudioPath.value = null;
  }

  /// Show native Android system Toast for double-back-to-exit prompt.
  static Future<void> showExitToast([
    String message = 'Tekan sekali lagi untuk keluar',
  ]) async {
    try {
      await _channel.invokeMethod<bool>('showExitToast', {'message': message});
    } catch (_) {}
  }

  /// Cancel any active native Android exit Toast before closing the app.
  static Future<void> cancelExitToast() async {
    try {
      await _channel.invokeMethod<bool>('cancelExitToast');
    } catch (_) {}
  }

  /// Checks whether the device has an active Wi-Fi or cellular data signal
  /// with usable internet quota.
  static Future<bool> hasInternetConnection() async {
    if (mockConnectivityChecker != null) {
      return await mockConnectivityChecker!();
    }

    try {
      final bool? res =
          await _channel.invokeMethod<bool>('checkInternetConnection');
      if (res != null) {
        return res;
      }
      // If MethodChannel returns null (e.g., unmocked in existing tests), default to true.
      return true;
    } on MissingPluginException {
      return true;
    } catch (_) {
      try {
        final lookup = await InternetAddress.lookup('whatsapp.com')
            .timeout(const Duration(seconds: 3));
        return lookup.isNotEmpty && lookup.first.rawAddress.isNotEmpty;
      } catch (_) {
        return false;
      }
    }
  }

  /// Get the directory path where sticker packs and files must be saved.
  static Future<String> getStickersDirectory() async {
    final String? path =
        await _channel.invokeMethod<String>('getStickersDirectory');
    if (path == null) {
      throw Exception('Failed to resolve stickers directory path');
    }
    return path;
  }

  /// Check whether standard WhatsApp and/or WhatsApp Business are installed on the device.
  static Future<Map<String, bool>> checkWhatsAppInstalled() async {
    try {
      final Map<dynamic, dynamic>? result =
          await _channel.invokeMethod<Map<dynamic, dynamic>>('checkWhatsAppInstalled');
      return {
        'whatsapp': result?['whatsapp'] == true,
        'whatsapp_business': result?['whatsapp_business'] == true,
      };
    } catch (_) {
      return {'whatsapp': false, 'whatsapp_business': false};
    }
  }

  /// Check detailed installation status including versions and duplicate/mod clones.
  static Future<WhatsAppDetailedStatus> checkDetailedWhatsAppStatus() async {
    try {
      final Map<dynamic, dynamic>? result = await _channel
          .invokeMethod<Map<dynamic, dynamic>>('checkDetailedWhatsAppStatus');

      if (result == null) {
        return const WhatsAppDetailedStatus();
      }

      final rawClones = result['clones'] as List<dynamic>? ?? [];
      final clones = rawClones
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => WhatsAppCloneItem.fromJson(Map<String, dynamic>.from(m)))
          .toList();

      return WhatsAppDetailedStatus(
        isWhatsAppInstalled: result['whatsapp'] == true,
        whatsAppVersion: result['whatsappVersion'] as String? ?? '',
        isBusinessInstalled: result['whatsappBusiness'] == true,
        businessVersion: result['whatsappBusinessVersion'] as String? ?? '',
        clones: clones,
      );
    } catch (_) {
      return const WhatsAppDetailedStatus();
    }
  }

  /// Launch application in Google Play Store for downloading/installing.
  static Future<bool> openPlayStore(String packageName) async {
    try {
      final bool? res = await _channel.invokeMethod<bool>(
        'openPlayStore',
        {'packageName': packageName},
      );
      if (res == true) return true;
    } catch (_) {}

    try {
      final marketUri = Uri.parse('market://details?id=$packageName');
      final webUri =
          Uri.parse('https://play.google.com/store/apps/details?id=$packageName');
      if (await canLaunchUrl(marketUri)) {
        return await launchUrl(marketUri, mode: LaunchMode.externalApplication);
      } else if (await canLaunchUrl(webUri)) {
        return await launchUrl(webUri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
    return false;
  }

  /// Open installed WhatsApp or WhatsApp Business / Clone app.
  static Future<bool> openWhatsAppApp([String packageName = 'com.whatsapp']) async {
    try {
      final bool? res = await _channel.invokeMethod<bool>(
        'openWhatsAppApp',
        {'packageName': packageName},
      );
      if (res == true) return true;
    } catch (_) {}

    try {
      final uri = Uri.parse('whatsapp://');
      if (await canLaunchUrl(uri)) {
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
    return false;
  }

  /// Check if a specific sticker pack is already added/whitelisted in WhatsApp.
  /// When [isBusiness] and [targetPackage] are omitted, checks across all installed
  /// WhatsApp variants (Original, Business, and Clones).
  static Future<bool> isStickerPackAdded(
    String identifier, {
    bool? isBusiness,
    String? targetPackage,
  }) async {
    final bool? isAdded = await _channel.invokeMethod<bool>(
      'isStickerPackAdded',
      {
        'identifier': identifier,
        'isBusiness': ?isBusiness,
        'targetPackage': ?targetPackage,
      },
    );
    return isAdded ?? false;
  }

  /// Launch intent to add the sticker pack to WhatsApp.
  /// When [targetPackage] and [isBusiness] are omitted (default), opens the phone's
  /// native Android bottom chooser modal so the user can pick WhatsApp Original,
  /// WhatsApp Business, or any Duplicate/Cloned WhatsApp app.
  /// Returns a map with 'status' ('success', 'error', 'cancelled') and 'message'.
  static Future<Map<String, dynamic>> addStickerPack({
    required String identifier,
    required String name,
    bool? isBusiness,
    String? targetPackage,
  }) async {
    final Map<dynamic, dynamic>? result =
        await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'addStickerPack',
      {
        'identifier': identifier,
        'name': name,
        'isBusiness': ?isBusiness,
        'targetPackage': ?targetPackage,
      },
    );

    final status = result?['status'] ?? 'error';
    final message = result?['message'] ?? 'Unknown error occurred';

    GoogleAnalyticsService().logAddToWhatsApp(
      packId: identifier,
      stickerCount: 0,
      success: status == 'success',
    );

    return {
      'status': status,
      'message': message,
    };
  }

  /// Save or update the `contents.json` metadata file in the stickers directory.
  /// This file is read by [StickerContentProvider] whenever WhatsApp queries the app.
  static Future<void> saveContentsJson(
    List<StickerPack> packs, {
    String? directoryPath,
  }) async {
    final stickersDirPath = directoryPath ?? await getStickersDirectory();
    final file = File('$stickersDirPath/contents.json');
    if (!file.parent.existsSync()) {
      file.parent.createSync(recursive: true);
    }

    final data = {
      'android_play_store_link': '',
      'ios_app_store_link': '',
      'sticker_packs': packs.map((p) => p.toJson()).toList(),
    };

    file.writeAsStringSync(jsonEncode(data));
  }

  /// Read the `contents.json` file if it exists, returning the list of saved packs.
  static Future<List<StickerPack>> loadContentsJson({
    String? directoryPath,
  }) async {
    try {
      final stickersDirPath = directoryPath ?? await getStickersDirectory();
      final file = File('$stickersDirPath/contents.json');
      if (!file.existsSync()) {
        return [];
      }
      final content = file.readAsStringSync();
      final data = jsonDecode(content) as Map<String, dynamic>;
      final packsJson = data['sticker_packs'] as List<dynamic>? ?? [];
      return packsJson
          .map((p) => StickerPack.fromJson(p as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Extract visual frames and audio track (<= 10s) from a video file natively on Android.
  static Future<ExtractedVideoStickerData> extractVideoStickerWithAudio({
    required String videoPath,
    required String outputDirPath,
    int maxDurationMs = 10000,
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'extractVideoStickerWithAudio',
        {
          'videoPath': videoPath,
          'outputDirPath': outputDirPath,
          'maxDurationMs': maxDurationMs,
        },
      );
      if (res == null) {
        return const ExtractedVideoStickerData(
          ok: false,
          errorCode: 'UNAVAILABLE',
          errorMessage: 'Layanan pemrosesan video tidak tersedia.',
        );
      }

      final ok = res['ok'] == true;
      final hasAudio = res['hasAudio'] == true;
      final rawFrames = res['frames'] as List<dynamic>? ?? const [];
      final frames = rawFrames
          .whereType<Uint8List>()
          .toList();
      final frameDurationMs = (res['frameDurationMs'] as num?)?.toInt() ?? 100;
      final rawFrameDurations = res['frameDurations'] as List<dynamic>?;
      final frameDurations = rawFrameDurations == null
          ? const <int>[]
          : rawFrameDurations
              .whereType<num>()
              .map((n) => n.toInt().clamp(16, maxDurationMs))
              .toList();
      final totalDurationMs = (res['totalDurationMs'] as num?)?.toInt() ?? 0;
      final originalDurationMs =
          (res['originalDurationMs'] as num?)?.toInt() ?? totalDurationMs;

      return ExtractedVideoStickerData(
        ok: ok,
        hasAudio: hasAudio,
        frames: frames,
        frameDurationMs: frameDurationMs,
        frameDurations: frameDurations,
        totalDurationMs: totalDurationMs,
        originalDurationMs: originalDurationMs,
        audioFilePath: res['audioFilePath'] as String?,
        audioExtension: (res['audioExtension'] as String?)?.trim().isNotEmpty == true
            ? (res['audioExtension'] as String).trim()
            : 'm4a',
        errorCode: res['errorCode'] as String?,
        errorMessage: res['errorMessage'] as String?,
      );
    } catch (e) {
      return ExtractedVideoStickerData(
        ok: false,
        errorCode: 'EXTRACTION_ERROR',
        errorMessage: 'Gagal memproses berkas video: $e',
      );
    }
  }

  /// Play a sticker's companion audio track natively (capped at [maxDurationMs], default 10s).
  static Future<bool> playStickerAudio(
    String audioPath, {
    int maxDurationMs = 10000,
  }) async {
    _ensureAudioCallbackHandler();
    _audioResetTimer?.cancel();
    _audioResetTimer = null;

    try {
      final cappedMs = maxDurationMs.clamp(500, 10000);
      final started = await _channel.invokeMethod<bool>(
            'playStickerAudio',
            {
              'audioPath': audioPath,
              'maxDurationMs': cappedMs,
            },
          ) ??
          false;

      if (started) {
        activePlayingAudioPath.value = audioPath;
        _audioResetTimer = Timer(Duration(milliseconds: cappedMs + 150), () {
          if (activePlayingAudioPath.value == audioPath) {
            activePlayingAudioPath.value = null;
          }
        });
      } else {
        activePlayingAudioPath.value = null;
      }
      return started;
    } catch (_) {
      activePlayingAudioPath.value = null;
      return false;
    }
  }

  /// Stop any currently playing sticker audio track.
  static Future<void> stopStickerAudio() async {
    _audioResetTimer?.cancel();
    _audioResetTimer = null;
    activePlayingAudioPath.value = null;
    try {
      await _channel.invokeMethod<bool>('stopStickerAudio');
    } catch (_) {}
  }

  /// Toggle tap-to-play audio for a sticker (plays if stopped, stops if already playing).
  static Future<bool> toggleStickerAudio(
    String audioPath, {
    int maxDurationMs = 10000,
  }) async {
    if (activePlayingAudioPath.value == audioPath) {
      await stopStickerAudio();
      return false;
    }
    return playStickerAudio(audioPath, maxDurationMs: maxDurationMs);
  }
}
