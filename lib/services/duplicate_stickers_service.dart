import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:sticker_flutter/services/google_analytics_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/sticker_visual_hasher.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';

/// Sensitivity presets for offline visual duplicate detection.
enum DuplicateScanSensitivity {
  strict(
    label: 'Ketat',
    similarityThreshold: 0.94,
    pHashRadius: 8,
  ),
  balanced(
    label: 'Seimbang',
    similarityThreshold: 0.88,
    pHashRadius: 12,
  ),
  relaxed(
    label: 'Longgar',
    similarityThreshold: 0.82,
    pHashRadius: 16,
  );

  final String label;
  final double similarityThreshold;
  final int pHashRadius;

  const DuplicateScanSensitivity({
    required this.label,
    required this.similarityThreshold,
    required this.pHashRadius,
  });
}

/// Represents an individual appearance of a duplicate sticker inside a specific pack.
class DuplicateStickerOccurrence {
  final String packIdentifier;
  final String packName;
  final StickerItem sticker;
  final String filePath;
  final int fileSizeBytes;
  final bool isOriginal;

  /// Visual similarity score against the group's original sticker (0.0 - 1.0).
  final double similarity;

  /// True if the file shares the exact same SHA-256 bytes as the original sticker.
  final bool isExactMatch;

  const DuplicateStickerOccurrence({
    required this.packIdentifier,
    required this.packName,
    required this.sticker,
    required this.filePath,
    required this.fileSizeBytes,
    this.isOriginal = false,
    this.similarity = 1.0,
    this.isExactMatch = true,
  });

  int get similarityPercent => (similarity * 100).round().clamp(0, 100);

  DuplicateStickerOccurrence copyWith({
    String? packIdentifier,
    String? packName,
    StickerItem? sticker,
    String? filePath,
    int? fileSizeBytes,
    bool? isOriginal,
    double? similarity,
    bool? isExactMatch,
  }) {
    return DuplicateStickerOccurrence(
      packIdentifier: packIdentifier ?? this.packIdentifier,
      packName: packName ?? this.packName,
      sticker: sticker ?? this.sticker,
      filePath: filePath ?? this.filePath,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      isOriginal: isOriginal ?? this.isOriginal,
      similarity: similarity ?? this.similarity,
      isExactMatch: isExactMatch ?? this.isExactMatch,
    );
  }
}

/// Represents a group of 2 or more stickers that are exact or visually similar duplicates.
class DuplicateGroup {
  final String hash;
  final Uint8List? previewBytes;
  final int fileSizeBytes;
  final List<DuplicateStickerOccurrence> occurrences;

  /// True when every sticker in this group is byte-for-byte identical.
  final bool isExactGroup;

  /// Average visual similarity of duplicate items compared to the original (0.0 - 1.0).
  final double averageSimilarity;

  const DuplicateGroup({
    required this.hash,
    this.previewBytes,
    required this.fileSizeBytes,
    required this.occurrences,
    this.isExactGroup = true,
    this.averageSimilarity = 1.0,
  });

  /// The number of redundant duplicates beyond the single original/master copy.
  int get duplicateCount => occurrences.length > 1 ? occurrences.length - 1 : 0;

  /// Total copies in this group across all packs.
  int get totalCount => occurrences.length;

  /// Rounded percentage of average similarity (0 - 100).
  int get similarityPercent => (averageSimilarity * 100).round().clamp(0, 100);

  /// Space in bytes that can be recovered if all redundant duplicates are removed.
  int get potentialSavedBytes {
    if (occurrences.length <= 1) return 0;
    return occurrences
        .skip(1)
        .fold<int>(0, (sum, item) => sum + item.fileSizeBytes);
  }

  /// Formatted size string (e.g., "78.4 KB").
  String get formattedSize => DuplicateStickersService.formatBytes(fileSizeBytes);

  /// Formatted potential savings string.
  String get formattedPotentialSavings =>
      DuplicateStickersService.formatBytes(potentialSavedBytes);
}

class _StickerFingerprint {
  final String sha256Hash;
  final int fileSizeBytes;
  final StickerVisualSignature? visualSignature;

  const _StickerFingerprint({
    required this.sha256Hash,
    required this.fileSizeBytes,
    required this.visualSignature,
  });
}

class _ScannedStickerEntry {
  final String packIdentifier;
  final String packName;
  final StickerItem sticker;
  final String filePath;
  final String cacheKey;
  final _StickerFingerprint fingerprint;

  const _ScannedStickerEntry({
    required this.packIdentifier,
    required this.packName,
    required this.sticker,
    required this.filePath,
    required this.cacheKey,
    required this.fingerprint,
  });
}

class _DisjointSet {
  final List<int> _parent;

  _DisjointSet(int size) : _parent = List<int>.generate(size, (i) => i);

  int find(int x) {
    while (_parent[x] != x) {
      _parent[x] = _parent[_parent[x]];
      x = _parent[x];
    }
    return x;
  }

  void union(int a, int b) {
    final ra = find(a);
    final rb = find(b);
    if (ra == rb) return;
    // Always keep the lower index as root so original ordering stays deterministic.
    if (ra < rb) {
      _parent[rb] = ra;
    } else {
      _parent[ra] = rb;
    }
  }
}

/// Top-level batch worker for Isolate.run so visual decoding never blocks the UI thread.
Map<String, _StickerFingerprint?> _computeFingerprintsBatch(
  Map<String, String> cacheKeyToPath,
) {
  final results = <String, _StickerFingerprint?>{};
  for (final entry in cacheKeyToPath.entries) {
    try {
      final file = File(entry.value);
      if (!file.existsSync()) {
        results[entry.key] = null;
        continue;
      }
      final bytes = file.readAsBytesSync();
      if (bytes.isEmpty) {
        results[entry.key] = null;
        continue;
      }
      final hash = sha256.convert(bytes).toString();
      final visual = StickerVisualHasher.computeFromBytes(bytes);
      results[entry.key] = _StickerFingerprint(
        sha256Hash: hash,
        fileSizeBytes: bytes.length,
        visualSignature: visual,
      );
    } catch (_) {
      results[entry.key] = null;
    }
  }
  return results;
}

/// Service that scans, identifies, groups, and manages exact & visually similar
/// duplicate stickers across user packs completely offline.
class DuplicateStickersService extends ChangeNotifier {
  static final DuplicateStickersService _instance =
      DuplicateStickersService._internal();
  factory DuplicateStickersService() => _instance;
  DuplicateStickersService._internal();

  static const int _isolateBatchThreshold = 6;

  final Map<String, _StickerFingerprint> _fingerprintCache = {};
  List<DuplicateGroup> _duplicateGroups = [];
  bool _isScanning = false;
  DateTime? _lastScanTime;
  DuplicateScanSensitivity _sensitivity = DuplicateScanSensitivity.balanced;

  List<DuplicateGroup> get duplicateGroups =>
      List.unmodifiable(_duplicateGroups);
  bool get isScanning => _isScanning;
  DateTime? get lastScanTime => _lastScanTime;
  DuplicateScanSensitivity get sensitivity => _sensitivity;

  /// Reset state for test isolation.
  @visibleForTesting
  void resetForTesting() {
    _duplicateGroups = [];
    _fingerprintCache.clear();
    _isScanning = false;
    _lastScanTime = null;
    _sensitivity = DuplicateScanSensitivity.balanced;
  }

  /// Scans all packs for exact and visually similar duplicate stickers offline.
  Future<List<DuplicateGroup>> scanDuplicates({
    StickerPackManager? packManager,
    DuplicateScanSensitivity? sensitivity,
    bool useIsolate = true,
  }) async {
    if (sensitivity != null) {
      _sensitivity = sensitivity;
    }
    _isScanning = true;
    notifyListeners();

    try {
      final manager = packManager ?? StickerPackManager();
      final packs = manager.packs;

      // 1. Collect all existing sticker files and determine which need fingerprinting.
      final pendingMeta =
          <({
            String packId,
            String packName,
            StickerItem sticker,
            String filePath,
            String cacheKey,
          })>[];
      final uncachedToCompute = <String, String>{};
      final activeCacheKeys = <String>{};

      for (final pack in packs) {
        for (final sticker in pack.stickers) {
          final filePath =
              manager.getStickerFilePath(pack.identifier, sticker.imageFileName);
          if (filePath == null) continue;

          final file = File(filePath);
          if (!file.existsSync()) continue;

          try {
            final stat = file.statSync();
            if (stat.size <= 0) continue;

            final cacheKey =
                '$filePath|${stat.size}|${stat.modified.millisecondsSinceEpoch}';
            activeCacheKeys.add(cacheKey);

            pendingMeta.add((
              packId: pack.identifier,
              packName: pack.name,
              sticker: sticker,
              filePath: filePath,
              cacheKey: cacheKey,
            ));

            if (!_fingerprintCache.containsKey(cacheKey)) {
              uncachedToCompute[cacheKey] = filePath;
            }
          } catch (e) {
            debugPrint('Error reading sticker stat $filePath: $e');
          }
        }
      }

      // Prune stale cache entries from deleted/modified files.
      _fingerprintCache.removeWhere((k, _) => !activeCacheKeys.contains(k));

      // 2. Compute missing fingerprints (offload to background Isolate for larger batches).
      if (uncachedToCompute.isNotEmpty) {
        final computed = (useIsolate &&
                uncachedToCompute.length >= _isolateBatchThreshold)
            ? await Isolate.run(
                () => _computeFingerprintsBatch(uncachedToCompute),
              )
            : _computeFingerprintsBatch(uncachedToCompute);

        for (final entry in computed.entries) {
          if (entry.value != null) {
            _fingerprintCache[entry.key] = entry.value!;
          }
        }
      }

      final scannedEntries = <_ScannedStickerEntry>[];
      for (final meta in pendingMeta) {
        final fp = _fingerprintCache[meta.cacheKey];
        if (fp == null) continue;
        scannedEntries.add(
          _ScannedStickerEntry(
            packIdentifier: meta.packId,
            packName: meta.packName,
            sticker: meta.sticker,
            filePath: meta.filePath,
            cacheKey: meta.cacheKey,
            fingerprint: fp,
          ),
        );
      }

      // 3. Stage 1: Group exact SHA-256 matches first.
      final exactBuckets = <String, List<int>>{};
      final repShaList = <String>[];
      final repSignatureList = <StickerVisualSignature?>[];

      for (int i = 0; i < scannedEntries.length; i++) {
        final sha = scannedEntries[i].fingerprint.sha256Hash;
        final bucket = exactBuckets[sha];
        if (bucket == null) {
          exactBuckets[sha] = [i];
          repShaList.add(sha);
          repSignatureList.add(scannedEntries[i].fingerprint.visualSignature);
        } else {
          bucket.add(i);
        }
      }

      // 4. Stage 2: Visual similarity clustering across unique representatives via BK-Tree + Union-Find.
      final repCount = repShaList.length;
      final dsu = _DisjointSet(repCount);
      final bkTree = PhashBkTree();
      final lowVarianceIndices = <int>[];

      for (int i = 0; i < repCount; i++) {
        final sig = repSignatureList[i];
        if (sig == null) continue;

        final candidates = sig.isLowVariance
            ? lowVarianceIndices
            : bkTree.search(sig.primaryPHash, _sensitivity.pHashRadius);

        for (final j in candidates) {
          final otherSig = repSignatureList[j];
          if (otherSig == null) continue;
          final sim = StickerVisualHasher.compareSignatures(sig, otherSig);
          if (sim >= _sensitivity.similarityThreshold) {
            dsu.union(j, i);
          }
        }

        if (sig.isLowVariance) {
          lowVarianceIndices.add(i);
        } else {
          bkTree.insert(sig.primaryPHash, i);
        }
      }

      // 5. Merge connected representative buckets into final DuplicateGroups.
      final clusters = <int, List<int>>{};
      for (int r = 0; r < repCount; r++) {
        final root = dsu.find(r);
        final entryIndices = exactBuckets[repShaList[r]]!;
        clusters.putIfAbsent(root, () => []).addAll(entryIndices);
      }

      final results = <DuplicateGroup>[];
      for (final memberIndices in clusters.values) {
        if (memberIndices.length < 2) continue;
        memberIndices.sort();

        final originalEntry = scannedEntries[memberIndices.first];
        final originalSha = originalEntry.fingerprint.sha256Hash;
        final originalSig = originalEntry.fingerprint.visualSignature;

        final occurrences = <DuplicateStickerOccurrence>[];
        bool allExact = true;
        double duplicateSimSum = 0.0;

        for (int idx = 0; idx < memberIndices.length; idx++) {
          final entry = scannedEntries[memberIndices[idx]];
          final isOriginal = idx == 0;
          final isExact =
              isOriginal || entry.fingerprint.sha256Hash == originalSha;

          double sim = 1.0;
          if (!isExact) {
            allExact = false;
            final otherSig = entry.fingerprint.visualSignature;
            if (originalSig != null && otherSig != null) {
              sim = StickerVisualHasher.compareSignatures(
                originalSig,
                otherSig,
              );
              // Keep transitive cluster members above threshold floor for display clarity.
              if (sim < _sensitivity.similarityThreshold) {
                sim = _sensitivity.similarityThreshold;
              }
            } else {
              sim = _sensitivity.similarityThreshold;
            }
          }

          if (!isOriginal) {
            duplicateSimSum += sim;
          }

          occurrences.add(
            DuplicateStickerOccurrence(
              packIdentifier: entry.packIdentifier,
              packName: entry.packName,
              sticker: entry.sticker,
              filePath: entry.filePath,
              fileSizeBytes: entry.fingerprint.fileSizeBytes,
              isOriginal: isOriginal,
              similarity: sim,
              isExactMatch: isExact,
            ),
          );
        }

        Uint8List? previewBytes;
        try {
          previewBytes = File(originalEntry.filePath).readAsBytesSync();
        } catch (_) {
          previewBytes = null;
        }

        final avgSim = occurrences.length > 1
            ? (duplicateSimSum / (occurrences.length - 1)).clamp(0.0, 1.0)
            : 1.0;

        results.add(
          DuplicateGroup(
            hash: originalSha,
            previewBytes: previewBytes,
            fileSizeBytes: originalEntry.fingerprint.fileSizeBytes,
            occurrences: occurrences,
            isExactGroup: allExact,
            averageSimilarity: avgSim,
          ),
        );
      }

      // Sort exact duplicates and highest space savings first.
      results.sort((a, b) {
        final bySavings = b.potentialSavedBytes.compareTo(a.potentialSavedBytes);
        if (bySavings != 0) return bySavings;
        return b.averageSimilarity.compareTo(a.averageSimilarity);
      });

      _duplicateGroups = results;
      _lastScanTime = DateTime.now();
      GoogleAnalyticsService().logScanDuplicates(
        duplicatesFound: totalDuplicateCount,
      );
      return _duplicateGroups;
    } finally {
      _isScanning = false;
      notifyListeners();
    }
  }

  /// Delete a specific duplicate sticker from its pack.
  Future<bool> deleteDuplicate(
    DuplicateStickerOccurrence occurrence, {
    StickerPackManager? packManager,
  }) async {
    final manager = packManager ?? StickerPackManager();
    if (manager.isDeveloperPack(occurrence.packIdentifier)) {
      return false;
    }
    try {
      await manager.removeStickerFromPack(
        packIdentifier: occurrence.packIdentifier,
        fileName: occurrence.sticker.imageFileName,
      );
      await scanDuplicates(packManager: manager);
      return true;
    } catch (e) {
      debugPrint('Error deleting duplicate sticker: $e');
      return false;
    }
  }

  /// Replace a specific duplicate sticker in its pack with new image bytes.
  Future<StickerItem?> replaceDuplicate(
    DuplicateStickerOccurrence occurrence,
    Uint8List newImageBytes, {
    StickerPackManager? packManager,
    List<String>? newEmojis,
  }) async {
    final manager = packManager ?? StickerPackManager();
    try {
      final updated = await manager.replaceStickerInPack(
        packIdentifier: occurrence.packIdentifier,
        oldFileName: occurrence.sticker.imageFileName,
        newImageBytes: newImageBytes,
        newEmojis: newEmojis,
      );
      await scanDuplicates(packManager: manager);
      return updated;
    } catch (e) {
      debugPrint('Error replacing duplicate sticker: $e');
      return null;
    }
  }

  /// Automatically clean redundant duplicates while retaining 1 original copy per group.
  /// If [preserveThreeStickersRule] is true, avoids deleting if it drops a pack below 3 stickers.
  /// Returns the number of duplicates successfully removed.
  Future<int> autoCleanDuplicates({
    bool preserveThreeStickersRule = true,
    StickerPackManager? packManager,
  }) async {
    final manager = packManager ?? StickerPackManager();
    int cleanedCount = 0;

    for (final group in _duplicateGroups) {
      final redundantItems = group.occurrences.skip(1).toList();
      for (final item in redundantItems) {
        final pack = manager.getPack(item.packIdentifier);
        if (pack == null || manager.isDeveloperPack(item.packIdentifier)) {
          continue;
        }

        if (preserveThreeStickersRule && pack.stickers.length <= 3) {
          continue;
        }

        try {
          await manager.removeStickerFromPack(
            packIdentifier: item.packIdentifier,
            fileName: item.sticker.imageFileName,
          );
          cleanedCount++;
        } catch (e) {
          debugPrint(
            'Error in autoClean for sticker ${item.sticker.imageFileName}: $e',
          );
        }
      }
    }

    await scanDuplicates(packManager: manager);
    GoogleAnalyticsService().logCleanDuplicates(
      cleanedCount: cleanedCount,
      savedBytes: totalPotentialSavedBytes,
    );
    return cleanedCount;
  }

  /// Total count of redundant duplicate stickers found.
  int get totalDuplicateCount =>
      _duplicateGroups.fold<int>(0, (sum, g) => sum + g.duplicateCount);

  /// Total potential storage savings in bytes.
  int get totalPotentialSavedBytes =>
      _duplicateGroups.fold<int>(0, (sum, g) => sum + g.potentialSavedBytes);

  /// Helper to format byte counts into human-readable strings.
  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
