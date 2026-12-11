import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/services/whatsapp_sticker_validator.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';

/// Konfigurasi satu paket stiker bawaan (default) dari developer.
///
/// Cara menambah koleksi paket stiker baru di kemudian hari:
/// 1. Buat folder baru di `lib/images/` (misal: `lib/images/template-4/`) berisi 3-30 gambar
///    (atau file `.gif` animasi jika [animatedStickerPack] = `true`).
/// 2. Daftarkan folder tersebut pada `pubspec.yaml` di bagian `flutter -> assets:`.
/// 3. Tambahkan 1 entri [DeveloperStickerPackTemplate] baru ke list [DeveloperStickerPacks.packs].
///    Secara otomatis seluruh gambar template akan di-zoom & auto-crop 1:1 (512x512 penuh
///    tanpa background tambahan) karena [autoCropSquare] bernilai `true` secara bawaan.
class DeveloperStickerPackTemplate {
  /// ID unik & stabil untuk WhatsApp ContentProvider (hanya huruf, angka, `_`, `-`, maks 128 karakter).
  final String identifier;

  /// Nama paket stiker yang tampil di Explore, Koleksi Kreator, dan WhatsApp.
  final String name;

  /// Nama pembuat / author paket stiker.
  final String publisher;

  /// Path folder aset Flutter (contoh: `lib/images/template-1`).
  final String assetFolder;

  /// `false` untuk stiker statis (< 100 KB), `true` untuk paket animasi `.gif` (< 500 KB).
  final bool animatedStickerPack;

  /// Emoji bawaan untuk setiap stiker dalam paket ini (1-3 emoji).
  final List<String> defaultEmojis;

  /// Tagar kategori bawaan untuk pencarian & jelajah kategori.
  final List<String> defaultTags;

  /// Deskripsi singkat yang tampil pada Hero Carousel Beranda.
  final String description;

  /// Opsional: daftar path aset spesifik bila ingin urutan manual.
  /// Jika `null`, semua berkas gambar valid di [assetFolder] dimuat otomatis (maks 30).
  final List<String>? assetFiles;

  /// Otomatis zoom & center-crop gambar potrait/landscape menjadi rasio 1:1 penuh (512x512)
  /// tanpa menambahkan background atau margin tambahan. Bawaan `true` untuk semua template.
  final bool autoCropSquare;

  const DeveloperStickerPackTemplate({
    required this.identifier,
    required this.name,
    this.publisher = 'pkri',
    required this.assetFolder,
    this.animatedStickerPack = false,
    this.defaultEmojis = const ['😀'],
    this.defaultTags = const [],
    this.description = 'Koleksi stiker pilihan kurasi tim Sticko.',
    this.assetFiles,
    this.autoCropSquare = true,
  });
}

/// Registry & seeder lokal untuk koleksi paket stiker bawaan developer.
///
/// Paket bawaan otomatis muncul di halaman Explore, dapat diedit/diurutkan/diekspor ke WhatsApp
/// seperti paket biasa, tetapi paket maupun stiker di dalamnya tidak dapat dihapus.
class DeveloperStickerPacks {
  DeveloperStickerPacks._();

  static const int _maxStickersPerPack = 30;
  static const int _processBatchSize = 2;
  static const String _squareCropMarkerFileName = '.crop_1x1_v1';
  static final Map<String, List<String>> _previewAssetCache = {};

  static const Map<String, List<String>> _legacyAutoSeededTags = {
    'dev_stiker_kucing_1': ['Kucing', 'Hewan', 'Populer', 'Ekspresi'],
    'dev_stiker_anime_1': ['Anime', 'Kartun', 'Populer', 'Ekspresi'],
  };

  static bool _matchesTagList(List<String> actual, List<String> expected) {
    if (actual.length != expected.length) return false;
    for (int i = 0; i < actual.length; i++) {
      if (actual[i].toLowerCase() != expected[i].toLowerCase()) return false;
    }
    return true;
  }

  /// Daftar koleksi paket stiker bawaan developer.
  /// Tambahkan entri baru di sini untuk merilis paket stiker lokal baru pada pembaruan aplikasi.
  static const List<DeveloperStickerPackTemplate> packs = [
    DeveloperStickerPackTemplate(
      identifier: 'dev_stiker_kucing_1',
      name: 'Stiker-Kucing-1',
      publisher: 'pkri',
      assetFolder: 'lib/images/template-1',
      animatedStickerPack: false,
      defaultEmojis: ['🐱'],
      defaultTags: ['Kucing'],
      description: '30 stiker kucing menggemaskan siap pakai untuk chat harian.',
    ),
    DeveloperStickerPackTemplate(
      identifier: 'dev_stiker_anime_1',
      name: 'Stiker-Anime-1',
      publisher: 'pkri',
      assetFolder: 'lib/images/template-2',
      animatedStickerPack: false,
      defaultEmojis: ['✨'],
      defaultTags: ['Anime'],
      description: '30 stiker anime ekspresif kurasi pilihan developer.',
    ),
    DeveloperStickerPackTemplate(
      identifier: 'dev_stiker_kartun_1',
      name: 'Stiker-Kartun-1',
      publisher: 'pkri',
      assetFolder: 'lib/images/template-3',
      animatedStickerPack: false,
      defaultEmojis: ['😂'],
      defaultTags: ['Kartun'],
      description: '30 stiker kartun reaksi kocak siap pakai untuk chat harian.',
    ),
    DeveloperStickerPackTemplate(
      identifier: 'dev_stiker_gif_1',
      name: 'Stiker-Gif-1',
      publisher: 'pkri',
      assetFolder: 'lib/images/template-4(gif)',
      animatedStickerPack: true,
      defaultEmojis: ['🔥'],
      defaultTags: [],
      description: '30 stiker GIF animasi reaksi seru siap pakai untuk chat harian.',
    ),
    DeveloperStickerPackTemplate(
      identifier: 'dev_stiker_gif_2',
      name: 'Stiker-Gif-2',
      publisher: 'pkri',
      assetFolder: 'lib/images/template-5(gif)',
      animatedStickerPack: true,
      defaultEmojis: ['😆'],
      defaultTags: [],
      description: '30 stiker GIF animasi ekspresif kurasi pilihan developer.',
    ),
  ];

  /// Ambil template developer berdasarkan [identifier], jika ada.
  static DeveloperStickerPackTemplate? templateById(String identifier) {
    for (final p in packs) {
      if (p.identifier == identifier) return p;
    }
    return null;
  }

  /// Cek apakah [identifier] termasuk ID paket bawaan developer.
  static bool isDeveloperPackId(String identifier) {
    return packs.any((p) => p.identifier == identifier);
  }

  /// Cek apakah [pack] dilindungi dari penghapusan (paket bawaan developer).
  static bool isProtectedPack(StickerPack pack) {
    return pack.isDeveloperPack || isDeveloperPackId(pack.identifier);
  }

  /// Daftar tagar bawaan terkunci (tidak dapat dihapus) untuk paket developer tertentu.
  static List<String> lockedDefaultTagsForPack(String packIdentifier) {
    return templateById(packIdentifier)?.defaultTags ?? const [];
  }

  /// Cek apakah [tag] merupakan tagar bawaan terkunci pada paket developer [packIdentifier].
  static bool isLockedDefaultTag(String packIdentifier, String tag) {
    final lower = tag.trim().replaceFirst(RegExp(r'^#+'), '').toLowerCase();
    if (lower.isEmpty) return false;
    return lockedDefaultTagsForPack(packIdentifier)
        .any((t) => t.toLowerCase() == lower);
  }

  static bool _isSupportedAsset(String assetPath, {required bool animatedOnly}) {
    final lower = assetPath.toLowerCase();
    if (animatedOnly) {
      return lower.endsWith('.gif');
    }
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp');
  }

  static Future<List<String>> _resolveAssetPaths(
    DeveloperStickerPackTemplate template,
    AssetBundle bundle,
    AssetManifest? manifest,
  ) async {
    if (template.assetFiles != null && template.assetFiles!.isNotEmpty) {
      return template.assetFiles!.take(_maxStickersPerPack).toList();
    }

    if (manifest == null) return const [];

    final prefix = template.assetFolder.endsWith('/')
        ? template.assetFolder
        : '${template.assetFolder}/';

    final matched = manifest
        .listAssets()
        .where((key) {
          if (!key.startsWith(prefix)) return false;
          final relative = key.substring(prefix.length);
          if (relative.isEmpty || relative.contains('/')) return false;
          return _isSupportedAsset(
            relative,
            animatedOnly: template.animatedStickerPack,
          );
        })
        .toList()
      ..sort();

    return matched.take(_maxStickersPerPack).toList();
  }

  /// Resolves up to 30 valid asset paths inside [template.assetFolder] for lightweight
  /// locked preview rendering (cached per template so Beranda & PackDetail render instantly).
  static Future<List<String>> resolvePreviewAssetPaths(
    DeveloperStickerPackTemplate template, {
    AssetBundle? bundle,
  }) async {
    if (template.assetFiles != null && template.assetFiles!.isNotEmpty) {
      return template.assetFiles!.take(_maxStickersPerPack).toList();
    }
    final cached = _previewAssetCache[template.identifier];
    if (cached != null && cached.isNotEmpty) {
      return cached;
    }

    final activeBundle = bundle ?? rootBundle;
    AssetManifest? manifest;
    try {
      manifest = await AssetManifest.loadFromAssetBundle(activeBundle);
    } catch (e) {
      debugPrint('Failed to load AssetManifest for developer preview: $e');
    }
    final resolved = await _resolveAssetPaths(template, activeBundle, manifest);
    if (resolved.isNotEmpty) {
      _previewAssetCache[template.identifier] = resolved;
    }
    return resolved;
  }

  /// Clear cached preview asset lists (used on manager reset).
  static void clearPreviewCache() => _previewAssetCache.clear();

  /// Returns `true` if [pack] has its tray icon and first sticker intact on disk.
  static bool isPackIntactOnDisk(
    StickerPack pack,
    String stickersDirectory, {
    bool requireSquareCropMarker = false,
  }) {
    if (pack.stickers.isEmpty) return false;
    final packDir = '$stickersDirectory/${pack.identifier}';
    final trayFile = File('$packDir/${pack.trayImageFile}');
    if (!trayFile.existsSync()) return false;
    final firstSticker = File('$packDir/${pack.stickers.first.imageFileName}');
    if (!firstSticker.existsSync()) return false;
    if (requireSquareCropMarker) {
      final marker = File('$packDir/$_squareCropMarkerFileName');
      if (!marker.existsSync()) return false;
    }
    return true;
  }

  /// Synchronize `isDeveloperPack` flags and migrate legacy default tags on already
  /// downloaded developer packs without eagerly seeding/downloading locked packs.
  static ({List<StickerPack> packs, bool changed}) syncExistingPacksMetadata({
    required List<StickerPack> existingPacks,
    List<DeveloperStickerPackTemplate>? templates,
  }) {
    final activeTemplates = templates ?? packs;
    final updatedPacks = List<StickerPack>.from(existingPacks);
    bool changed = false;

    for (int i = 0; i < updatedPacks.length; i++) {
      var pack = updatedPacks[i];
      DeveloperStickerPackTemplate? matchingTemplate;
      for (final t in activeTemplates) {
        if (t.identifier == pack.identifier) {
          matchingTemplate = t;
          break;
        }
      }
      if (!pack.isDeveloperPack &&
          (matchingTemplate != null || isDeveloperPackId(pack.identifier))) {
        pack = pack.copyWith(isDeveloperPack: true);
        changed = true;
      }
      if (matchingTemplate != null && matchingTemplate.defaultTags.isNotEmpty) {
        bool tagsUpdated = false;
        final legacyTags = _legacyAutoSeededTags[pack.identifier];
        final shouldResetPackTags = pack.tags.isEmpty ||
            (legacyTags != null && _matchesTagList(pack.tags, legacyTags));
        final updatedPackTags =
            shouldResetPackTags ? matchingTemplate.defaultTags : pack.tags;
        if (shouldResetPackTags) {
          tagsUpdated = true;
        }
        final allStickersEmpty = pack.stickers.every((s) => s.tags.isEmpty);
        final updatedStickers = pack.stickers.map((s) {
          final isLegacy =
              legacyTags != null && _matchesTagList(s.tags, legacyTags);
          if (isLegacy || allStickersEmpty) {
            tagsUpdated = true;
            return s.copyWith(tags: matchingTemplate!.defaultTags);
          }
          return s;
        }).toList();
        if (tagsUpdated) {
          pack = pack.copyWith(
            tags: updatedPackTags,
            stickers: updatedStickers,
          );
          changed = true;
        }
      }
      updatedPacks[i] = pack;
    }

    return (packs: updatedPacks, changed: changed);
  }

  /// Build and install a single developer sticker pack on demand (manual user download),
  /// emitting live percentage progress (`0.0..1.0`) via [onProgress] and honoring
  /// cooperative cancellation via [isCancelled].
  static Future<StickerPack?> buildPackOnDemand({
    required DeveloperStickerPackTemplate template,
    required String stickersDirectory,
    AssetBundle? bundle,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() == true) return null;
    final activeBundle = bundle ?? rootBundle;
    AssetManifest? manifest;
    try {
      manifest = await AssetManifest.loadFromAssetBundle(activeBundle);
    } catch (e) {
      debugPrint('Failed to load AssetManifest for developer pack download: $e');
    }
    if (isCancelled?.call() == true) return null;
    return _buildAndWritePack(
      template: template,
      stickersDirectory: stickersDirectory,
      bundle: activeBundle,
      manifest: manifest,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
  }

  /// Menjamin semua paket bawaan developer sudah tersedia secara lokal dalam format WebP WhatsApp.
  ///
  /// Paket yang sudah ada di [existingPacks] dan utuh di disk tidak akan ditimpa,
  /// sehingga seluruh hasil edit stiker oleh pengguna tetap tersimpan.
  static Future<({List<StickerPack> packs, bool changed})> seedMissingPacks({
    required String stickersDirectory,
    required List<StickerPack> existingPacks,
    List<DeveloperStickerPackTemplate>? templates,
    AssetBundle? bundle,
  }) async {
    final activeTemplates = templates ?? packs;
    if (activeTemplates.isEmpty) {
      return (packs: existingPacks, changed: false);
    }

    final synced = syncExistingPacksMetadata(
      existingPacks: existingPacks,
      templates: activeTemplates,
    );
    final updatedPacks = List<StickerPack>.from(synced.packs);
    bool changed = synced.changed;

    // Kumpulkan template yang belum ada, berkas lokalnya belum terbentuk,
    // atau belum dimigrasi ke format auto-crop 1:1.
    final pendingTemplates = <DeveloperStickerPackTemplate>[];
    for (final template in activeTemplates) {
      final existingIdx =
          updatedPacks.indexWhere((p) => p.identifier == template.identifier);
      if (existingIdx == -1 ||
          !isPackIntactOnDisk(
            updatedPacks[existingIdx],
            stickersDirectory,
            requireSquareCropMarker: template.autoCropSquare,
          )) {
        pendingTemplates.add(template);
      }
    }

    if (pendingTemplates.isEmpty) {
      return (packs: updatedPacks, changed: changed);
    }

    final activeBundle = bundle ?? rootBundle;
    AssetManifest? manifest;
    try {
      manifest = await AssetManifest.loadFromAssetBundle(activeBundle);
    } catch (e) {
      debugPrint('Failed to load AssetManifest for developer packs: $e');
    }

    for (final template in pendingTemplates) {
      final seededPack = await _buildAndWritePack(
        template: template,
        stickersDirectory: stickersDirectory,
        bundle: activeBundle,
        manifest: manifest,
      );
      if (seededPack == null) continue;

      final existingIdx =
          updatedPacks.indexWhere((p) => p.identifier == template.identifier);
      if (existingIdx >= 0) {
        final previous = updatedPacks[existingIdx];
        final nextVersion =
            ((int.tryParse(previous.imageDataVersion) ?? 1) + 1).toString();
        final mergedTags = <String>[...template.defaultTags];
        for (final t in previous.tags) {
          if (!mergedTags.any((m) => m.toLowerCase() == t.toLowerCase())) {
            mergedTags.add(t);
          }
        }
        updatedPacks[existingIdx] = seededPack.copyWith(
          imageDataVersion: nextVersion,
          tags: mergedTags,
        );
      } else {
        updatedPacks.add(seededPack);
      }
      changed = true;
    }

    return (packs: updatedPacks, changed: changed);
  }

  static Future<StickerPack?> _buildAndWritePack({
    required DeveloperStickerPackTemplate template,
    required String stickersDirectory,
    required AssetBundle bundle,
    required AssetManifest? manifest,
    void Function(double progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (isCancelled?.call() == true) return null;
    final assetPaths = await _resolveAssetPaths(template, bundle, manifest);
    if (assetPaths.isEmpty) {
      debugPrint(
        'DeveloperStickerPacks: no assets found in ${template.assetFolder}',
      );
      return null;
    }

    onProgress?.call(0.02);

    final packDirPath = '$stickersDirectory/${template.identifier}';
    final packDir = Directory(packDirPath);
    if (!packDir.existsSync()) {
      packDir.createSync(recursive: true);
    }

    void cleanupCancelledDir() {
      try {
        if (packDir.existsSync()) {
          packDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    }

    final maxBytes = template.animatedStickerPack
        ? WhatsAppStickerValidator.maxAnimatedStickerFileSizeBytes
        : WhatsAppStickerValidator.maxStickerFileSizeBytes;

    // Stream asset loading & processing per batch to keep mobile RAM low (1 GIF at a time
    // for animated packs; 2 static images at a time for smooth live percentage progress).
    final batchSize = template.animatedStickerPack ? 1 : _processBatchSize;
    final totalAssets = assetPaths.length;
    final now = DateTime.now();
    final stickers = <StickerItem>[];
    bool trayWritten = false;
    int completedAssets = 0;

    for (int start = 0; start < totalAssets; start += batchSize) {
      if (isCancelled?.call() == true) {
        cleanupCancelledDir();
        return null;
      }
      final end = (start + batchSize < totalAssets)
          ? start + batchSize
          : totalAssets;
      final batchResults = List<({ProcessedStickerResult? processed, Uint8List? raw})?>.filled(
        end - start,
        null,
      );

      final futures = <Future<void>>[];
      for (int offset = 0; offset < end - start; offset++) {
        final idx = start + offset;
        final assetPath = assetPaths[idx];
        futures.add(() async {
          if (isCancelled?.call() == true) return;
          try {
            final data = await bundle.load(assetPath);
            if (isCancelled?.call() == true) return;
            final rawBytes = data.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            );
            final processed = template.animatedStickerPack
                ? await StickerImageProcessor.processGifToStickerWebp(
                    gifBytes: rawBytes,
                    maxDurationMs: 10000,
                    maxBytes: maxBytes,
                    centerCropSquare: template.autoCropSquare,
                  )
                : await StickerImageProcessor.processToStickerWebp(
                    rawBytes,
                    maxBytes: maxBytes,
                    centerCropSquare: template.autoCropSquare,
                  );
            batchResults[offset] = (processed: processed, raw: rawBytes);
          } catch (e) {
            debugPrint(
              'DeveloperStickerPacks: failed processing sticker #$idx ($assetPath) for ${template.identifier}: $e',
            );
          } finally {
            completedAssets++;
            if (isCancelled?.call() != true) {
              final ratio = (completedAssets / totalAssets).clamp(0.03, 0.94);
              onProgress?.call(ratio);
            }
          }
        }());
      }
      await Future.wait(futures);

      if (isCancelled?.call() == true) {
        cleanupCancelledDir();
        return null;
      }

      for (final entry in batchResults) {
        final processed = entry?.processed;
        final rawBytes = entry?.raw;
        if (processed == null) continue;

        final fileIndex = (stickers.length + 1).toString().padLeft(2, '0');
        final fileName = 'dev_sticker_$fileIndex.webp';
        await StickerImageProcessor.saveStickerFile(
          packDirectoryPath: packDirPath,
          fileName: fileName,
          bytes: processed.webpBytes,
        );

        if (!trayWritten && rawBytes != null) {
          final trayBytes = await StickerImageProcessor.generateTrayIcon(
            rawBytes,
            centerCropSquare: template.autoCropSquare,
          );
          File('$packDirPath/tray.png').writeAsBytesSync(trayBytes);
          trayWritten = true;
        }

        stickers.add(
          StickerItem(
            imageFileName: fileName,
            emojis: template.defaultEmojis.isNotEmpty
                ? template.defaultEmojis
                : const ['😀'],
            tags: template.defaultTags,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
    }

    if (isCancelled?.call() == true) {
      cleanupCancelledDir();
      return null;
    }

    if (stickers.isEmpty || !trayWritten) return null;

    if (template.autoCropSquare) {
      File('$packDirPath/$_squareCropMarkerFileName').writeAsStringSync('1');
    }
    onProgress?.call(1.0);

    return StickerPack(
      identifier: template.identifier,
      name: template.name,
      publisher: template.publisher,
      trayImageFile: 'tray.png',
      imageDataVersion: '1',
      animatedStickerPack: template.animatedStickerPack,
      isDeveloperPack: true,
      tags: template.defaultTags,
      updatedAt: now,
      stickers: stickers,
    );
  }
}
