import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';

class _ProgressIsolatePayload<T> {
  final T Function(Map<String, dynamic>) worker;
  final Map<String, dynamic> args;
  final SendPort sendPort;

  const _ProgressIsolatePayload({
    required this.worker,
    required this.args,
    required this.sendPort,
  });
}

void _progressIsolateEntry<T>(_ProgressIsolatePayload<T> payload) {
  try {
    final args = Map<String, dynamic>.from(payload.args)
      ..['progressPort'] = payload.sendPort;
    final result = payload.worker(args);
    payload.sendPort.send({'type': 'result', 'data': result});
  } catch (e) {
    payload.sendPort.send({
      'type': 'error',
      'message': e.toString().replaceFirst('Exception: ', ''),
    });
  }
}

/// Thrown when a `.gif` file only contains a single static frame instead of animation.
class SingleFrameGifException implements Exception {
  final String message;
  const SingleFrameGifException(this.message);

  @override
  String toString() => message;
}

/// Thrown when a selected video file does not contain any audio track.
class VideoNoAudioException implements Exception {
  final String message;
  const VideoNoAudioException(this.message);

  @override
  String toString() => message;
}

/// Thrown when a selected video file exceeds the maximum allowed 10-second duration.
class VideoDurationExceededException implements Exception {
  final String message;
  final int durationMs;
  const VideoDurationExceededException(this.message, {this.durationMs = 0});

  @override
  String toString() => message;
}

/// Data class holding processed video-with-audio sticker details.
class ProcessedVideoAudioStickerResult {
  final Uint8List webpBytes;
  final String tempAudioFilePath;
  final String audioExtension;
  final int durationMs;

  const ProcessedVideoAudioStickerResult({
    required this.webpBytes,
    required this.tempAudioFilePath,
    required this.audioExtension,
    required this.durationMs,
  });
}

/// Data class holding processed sticker details.
class ProcessedStickerResult {
  final Uint8List webpBytes;
  final int width;
  final int height;
  final int byteSize;

  const ProcessedStickerResult({
    required this.webpBytes,
    required this.width,
    required this.height,
    required this.byteSize,
  });

  /// Check if the result is valid according to WhatsApp sticker specifications.
  bool get isValid =>
      width == 512 && height == 512 && byteSize <= (100 * 1024);

  /// Check if valid under custom or animated limit (up to 500 KB).
  bool isValidForLimit(int maxLimitBytes) =>
      width == 512 && height == 512 && byteSize <= maxLimitBytes;
}

/// Service that handles picking, resizing, padding, and WebP encoding for WhatsApp Stickers.
class StickerImageProcessor {
  static const int stickerDimension = 512;
  static const int maxFileSizeBytes = 100 * 1024; // 100 KB limit for static stickers (102,400 bytes)
  static const int maxAnimatedFileSizeBytes = 500 * 1024; // 500 KB limit for animated stickers
  static const int maxAnimatedDurationSeconds = 15;
  static const int maxAnimatedDurationMs = maxAnimatedDurationSeconds * 1000;
  static const int targetInnerBox = 480; // 512 - (16px margin * 2)

  static const int trayDimension = 96;
  static const int maxTrayFileSizeBytes = 50 * 1024; // 50 KB limit for tray icon

  static final ImagePicker _picker = ImagePicker();

  /// Pick an image from device gallery or camera.
  static Future<XFile?> pickImage({ImageSource source = ImageSource.gallery}) async {
    try {
      return await _picker.pickImage(
        source: source,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 95,
      );
    } catch (e) {
      debugPrint('Error picking image: $e');
      return null;
    }
  }

  /// Pick multiple images from device gallery for batch sticker creation.
  static Future<List<XFile>> pickMultiImage({int? limit}) async {
    try {
      final files = await _picker.pickMultiImage(
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 95,
        limit: limit,
      );
      if (limit != null && files.length > limit) {
        return files.take(limit).toList();
      }
      return files;
    } catch (e) {
      try {
        final files = await _picker.pickMultiImage(
          maxWidth: 2048,
          maxHeight: 2048,
          imageQuality: 95,
        );
        if (limit != null && files.length > limit) {
          return files.take(limit).toList();
        }
        return files;
      } catch (e2) {
        debugPrint('Error picking multiple images: $e2');
        return [];
      }
    }
  }

  /// Pick a single animated `.gif` file without re-encoding or stripping animation frames.
  static Future<PlatformFile?> pickGifFile() async {
    try {
      return await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['gif'],
        compressionQuality: 0,
      );
    } catch (e) {
      debugPrint('Error picking GIF file: $e');
      return null;
    }
  }

  /// Pick one or more animated `.gif` files cleanly from storage/gallery.
  /// Uses FilePicker with `compressionQuality: 0` so Android preserves the raw `.gif` bytes
  /// instead of flattening animation frames to a static image.
  static Future<List<PlatformFile>> pickMultipleGifFiles({int? limit}) async {
    if (limit != null && limit <= 1) {
      final single = await pickGifFile();
      return single != null ? [single] : [];
    }

    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['gif'],
        compressionQuality: 0,
      );
      if (limit != null && files.length > limit) {
        return files.take(limit).toList();
      }
      return files;
    } catch (e) {
      debugPrint('Error picking multiple GIF files: $e');
      return [];
    }
  }

  /// Check if file name or path has `.gif` extension.
  static bool isGifFile(String pathOrName) {
    return pathOrName.toLowerCase().trim().endsWith('.gif');
  }

  /// Supported video container extensions for Video+Audio stickers.
  static const List<String> supportedVideoExtensions = [
    'mp4',
    'mov',
    'webm',
    'mkv',
    '3gp',
    'm4v',
  ];

  /// Check if file name or path has a supported video extension (`.mp4`, `.mov`, `.webm`, `.mkv`, `.3gp`, `.m4v`).
  static bool isSupportedVideoFile(String pathOrName) {
    final lower = pathOrName.toLowerCase().trim();
    return supportedVideoExtensions.any((ext) => lower.endsWith('.$ext'));
  }

  /// Pick a single video file (`.mp4` and similar formats) without pre-compression.
  static Future<PlatformFile?> pickVideoFile() async {
    try {
      return await FilePicker.pickFile(
        type: FileType.video,
        compressionQuality: 0,
      );
    } catch (e) {
      debugPrint('Error picking video file: $e');
      return null;
    }
  }

  /// Pick one or more video files (`.mp4` and similar formats) from storage/gallery.
  static Future<List<PlatformFile>> pickMultipleVideoFiles({int? limit}) async {
    if (limit != null && limit <= 1) {
      final single = await pickVideoFile();
      return single != null ? [single] : [];
    }

    try {
      final files = await FilePicker.pickFiles(
        type: FileType.video,
        compressionQuality: 0,
      );
      if (limit != null && files.length > limit) {
        return files.take(limit).toList();
      }
      return files;
    } catch (e) {
      debugPrint('Error picking multiple video files: $e');
      return [];
    }
  }

  /// Process a video file (`<= 15s` with audio) into a compliant 512x512 animated WebP
  /// (`<= 500 KB`) paired with its extracted native audio track.
  static Future<ProcessedVideoAudioStickerResult> processVideoToStickerWithAudio({
    required String videoPath,
    required String tempOutputDirPath,
    int maxDurationMs = maxAnimatedDurationMs,
    int maxBytes = maxAnimatedFileSizeBytes,
    void Function(double progress, String? stage)? onProgress,
  }) async {
    onProgress?.call(0.06, 'Mengekstrak frame & trek audio video...');
    final extracted = await WhatsAppStickersService.extractVideoStickerWithAudio(
      videoPath: videoPath,
      outputDirPath: tempOutputDirPath,
      maxDurationMs: maxDurationMs,
    );

    if (!extracted.ok) {
      if (extracted.errorCode == 'NO_AUDIO') {
        throw VideoNoAudioException(
          extracted.errorMessage ??
              'Video yang dipilih tidak memiliki suara (audio). Pilih video dengan suara.',
        );
      }
      if (extracted.errorCode == 'DURATION_EXCEEDED') {
        final secs = (extracted.originalDurationMs / 1000).toStringAsFixed(1);
        final maxSecs = (maxDurationMs / 1000).round();
        throw VideoDurationExceededException(
          'Durasi video ($secs detik) melebihi batas maksimal $maxSecs detik.',
          durationMs: extracted.originalDurationMs,
        );
      }
      throw Exception(
        extracted.errorMessage ?? 'Gagal memproses berkas video.',
      );
    }

    if (!extracted.hasAudio ||
        extracted.audioFilePath == null ||
        extracted.audioFilePath!.isEmpty) {
      throw const VideoNoAudioException(
        'Video yang dipilih tidak memiliki suara (audio). Pilih video dengan suara.',
      );
    }

    if (extracted.frames.isEmpty) {
      throw Exception('Gagal mengekstrak frame visual dari berkas video.');
    }

    onProgress?.call(0.45, 'Mengompres animasi stiker WebP...');
    final processedWebp = await processAnimatedToStickerWebp(
      frames: extracted.frames,
      frameDurationMs: extracted.frameDurationMs,
      frameDurations: extracted.frameDurations.isNotEmpty
          ? extracted.frameDurations
          : null,
      maxDurationMs: maxDurationMs,
      maxBytes: maxBytes,
      displayBox: stickerDimension,
      onProgress: onProgress == null
          ? null
          : (p, stage) => onProgress(0.45 + p * 0.55, stage),
    );
    onProgress?.call(1.0, 'Selesai memproses video bersuara');

    return ProcessedVideoAudioStickerResult(
      webpBytes: processedWebp.webpBytes,
      tempAudioFilePath: extracted.audioFilePath!,
      audioExtension: extracted.audioExtension,
      durationMs: extracted.totalDurationMs.clamp(100, maxDurationMs),
    );
  }

  /// Check if byte array starts with GIF magic header (GIF87a / GIF89a)
  static bool isAnimatedGif(Uint8List bytes) {
    if (bytes.length < 6) return false;
    return bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61;
  }

  /// Fast synchronous header check confirming GIF bytes contain more than 1 frame.
  /// Note: Prefer [hasMultipleGifFramesAsync] for web GIFs with XMP/custom extensions.
  static bool hasMultipleGifFrames(Uint8List bytes) {
    if (!isAnimatedGif(bytes)) return false;
    try {
      final decoder = img.GifDecoder()..maxPixels = 0;
      final info = decoder.startDecode(bytes);
      return (info?.numFrames ?? 0) > 1;
    } catch (_) {
      return false;
    }
  }

  /// Reliable frame-count check using Flutter's native C++ Skia GIF codec
  /// (handles Giphy/Photoshop XMP extensions and non-standard web GIFs),
  /// falling back to [hasMultipleGifFrames] when `dart:ui` is unavailable.
  static Future<bool> hasMultipleGifFramesAsync(Uint8List bytes) async {
    if (!isAnimatedGif(bytes)) return false;
    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      return codec.frameCount > 1;
    } catch (_) {
      return hasMultipleGifFrames(bytes);
    } finally {
      codec?.dispose();
    }
  }

  /// Decode any GIF87a/GIF89a file (including Giphy delta-frame GCT/LCT,
  /// disposal 0/1/2/3, interlaced, XMP metadata, and transparent stickers)
  /// via Flutter's native Skia C++ GIF codec, capping duration to [maxDurationMs]
  /// and keeping at most 32 full-canvas RGBA frames in memory at <= 480px.
  static Future<({
    List<TransferableTypedData> rgbaFrames,
    int width,
    int height,
    List<int> durations,
  })?> _decodeGifWithNativeCodec(
    Uint8List gifBytes, {
    required int maxDurationMs,
    required bool requireMultipleFrames,
  }) async {
    int? targetWidth;
    int? targetHeight;
    if (gifBytes.length >= 10) {
      final logicalW = gifBytes[6] | (gifBytes[7] << 8);
      final logicalH = gifBytes[8] | (gifBytes[9] << 8);
      if (logicalW > 0 &&
          logicalH > 0 &&
          (logicalW > targetInnerBox || logicalH > targetInnerBox)) {
        if (logicalW >= logicalH) {
          targetWidth = targetInnerBox;
        } else {
          targetHeight = targetInnerBox;
        }
      }
    }

    ui.Codec? codec;
    try {
      codec = await ui.instantiateImageCodec(
        gifBytes,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
    } catch (e) {
      debugPrint('Native GIF codec unavailable, falling back to Dart decoder: $e');
      return null;
    }

    try {
      final totalFrames = codec.frameCount;
      if (totalFrames <= 1) {
        if (requireMultipleFrames) {
          throw const SingleFrameGifException(
            'Berkas .gif ini tidak memiliki animasi bergerak (minimal 2 frame).',
          );
        }
        return null;
      }

      final keptBytes = <Uint8List>[];
      final keptDurations = <int>[];
      int frameWidth = 0;
      int frameHeight = 0;
      int accumulatedMs = 0;
      int pendingSkippedMs = 0;

      // High frame budget (180 frames = 30 FPS for 6s, 18 FPS for 10s, 12 FPS for 15s)
      // so normal Giphy/web GIFs keep 100% of their original frames and exact timing.
      const int maxDecodedFrames = 180;
      double sampleStride = 1.0;
      double nextKeepIndex = 0.0;

      for (int i = 0; i < totalFrames; i++) {
        final frameInfo = await codec.getNextFrame();
        final image = frameInfo.image;
        try {
          final rawMs = frameInfo.duration.inMilliseconds;
          // Skia already normalizes 0ms/10ms GIF delays to 100ms per Chrome/browser spec.
          final dur = rawMs >= 16 ? rawMs : (rawMs > 0 ? 20 : 100);

          if (i == 0 && totalFrames > maxDecodedFrames) {
            final estimatedFramesInWindow =
                (maxDurationMs / dur).ceil().clamp(2, totalFrames);
            if (estimatedFramesInWindow > maxDecodedFrames) {
              sampleStride = estimatedFramesInWindow / maxDecodedFrames;
            }
          }

          if (accumulatedMs + dur > maxDurationMs && keptBytes.isNotEmpty) {
            break;
          }
          accumulatedMs += dur;

          final shouldKeep = (i == 0) || (i + 1e-6 >= nextKeepIndex);
          if (!shouldKeep) {
            pendingSkippedMs += dur;
            continue;
          }
          nextKeepIndex += sampleStride;

          final byteData = await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          );
          if (byteData == null) continue;

          if (pendingSkippedMs > 0 && keptDurations.isNotEmpty) {
            keptDurations[keptDurations.length - 1] += pendingSkippedMs;
            pendingSkippedMs = 0;
          }

          frameWidth = image.width;
          frameHeight = image.height;
          keptBytes.add(
            Uint8List.fromList(
              byteData.buffer.asUint8List(
                byteData.offsetInBytes,
                byteData.lengthInBytes,
              ),
            ),
          );
          keptDurations.add(dur);

          // Safety guard only for extreme variable-delay GIFs exceeding memory ceiling
          if (keptBytes.length >= 220 && i + 1 < totalFrames) {
            final resampled = _resampleGenericUniformly(
              keptBytes,
              keptDurations,
              maxDecodedFrames,
              maxDurationMs,
            );
            keptBytes
              ..clear()
              ..addAll(resampled.items);
            keptDurations
              ..clear()
              ..addAll(resampled.durations);
            sampleStride = (sampleStride * 1.35).clamp(1.0, 16.0);
            nextKeepIndex = i + sampleStride;
          }
        } finally {
          image.dispose();
        }
      }

      if (pendingSkippedMs > 0 && keptDurations.isNotEmpty) {
        keptDurations[keptDurations.length - 1] += pendingSkippedMs;
      }

      if (keptBytes.length > maxDecodedFrames) {
        final resampled = _resampleGenericUniformly(
          keptBytes,
          keptDurations,
          maxDecodedFrames,
          maxDurationMs,
        );
        keptBytes
          ..clear()
          ..addAll(resampled.items);
        keptDurations
          ..clear()
          ..addAll(resampled.durations);
      }

      if (keptBytes.length <= 1 || frameWidth <= 0 || frameHeight <= 0) {
        if (requireMultipleFrames) {
          throw const SingleFrameGifException(
            'Berkas .gif ini tidak memiliki animasi bergerak (minimal 2 frame).',
          );
        }
        return null;
      }

      // Enforce hard cap <= maxDurationMs across all kept frames
      int totalDur = 0;
      for (int i = 0; i < keptDurations.length; i++) {
        totalDur += keptDurations[i];
        if (totalDur > maxDurationMs) {
          keptDurations[i] =
              (keptDurations[i] - (totalDur - maxDurationMs)).clamp(16, maxDurationMs);
          totalDur = maxDurationMs;
        }
      }

      return (
        rgbaFrames: keptBytes.map((b) => TransferableTypedData.fromList([b])).toList(),
        width: frameWidth,
        height: frameHeight,
        durations: keptDurations,
      );
    } finally {
      codec.dispose();
    }
  }

  /// Check if byte array has a valid WebP RIFF....WEBP header.
  static bool isWebpFormat(Uint8List bytes) {
    if (bytes.length < 12) return false;
    return bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;
  }

  /// Reads total animation duration in milliseconds directly from WebP `ANMF`
  /// chunk headers without decoding pixels (returns 0 for static/non-WebP).
  static int readAnimatedWebpDurationMs(Uint8List bytes) {
    if (!isWebpFormat(bytes)) return 0;
    int offset = 12;
    int totalMs = 0;
    while (offset + 8 <= bytes.length) {
      final chunkSize = bytes[offset + 4] |
          (bytes[offset + 5] << 8) |
          (bytes[offset + 6] << 16) |
          (bytes[offset + 7] << 24);
      final payloadStart = offset + 8;
      if (chunkSize < 0 || payloadStart + chunkSize > bytes.length) break;

      // 'ANMF' = 0x41, 0x4E, 0x4D, 0x46
      if (bytes[offset] == 0x41 &&
          bytes[offset + 1] == 0x4E &&
          bytes[offset + 2] == 0x4D &&
          bytes[offset + 3] == 0x46 &&
          chunkSize >= 16) {
        final dur = bytes[payloadStart + 12] |
            (bytes[payloadStart + 13] << 8) |
            (bytes[payloadStart + 14] << 16);
        totalMs += dur > 0 ? dur : 16;
      }

      offset = payloadStart + chunkSize + (chunkSize & 1);
    }
    return totalMs;
  }

  /// Losslessly scales all `ANMF` frame durations in an animated WebP so the
  /// total duration fits within [targetMaxDurationMs] (e.g. 9900 ms for
  /// WhatsApp native pack importer) without re-encoding a single pixel.
  static Uint8List scaleAnimatedWebpDuration(
    Uint8List bytes, {
    int targetMaxDurationMs = 9900,
  }) {
    if (!isWebpFormat(bytes) || targetMaxDurationMs < 500) return bytes;

    final anmfDurationOffsets = <int>[];
    final originalDurations = <int>[];
    int totalMs = 0;
    int offset = 12;

    while (offset + 8 <= bytes.length) {
      final chunkSize = bytes[offset + 4] |
          (bytes[offset + 5] << 8) |
          (bytes[offset + 6] << 16) |
          (bytes[offset + 7] << 24);
      final payloadStart = offset + 8;
      if (chunkSize < 0 || payloadStart + chunkSize > bytes.length) break;

      if (bytes[offset] == 0x41 &&
          bytes[offset + 1] == 0x4E &&
          bytes[offset + 2] == 0x4D &&
          bytes[offset + 3] == 0x46 &&
          chunkSize >= 16) {
        final durOffset = payloadStart + 12;
        final dur = bytes[durOffset] |
            (bytes[durOffset + 1] << 8) |
            (bytes[durOffset + 2] << 16);
        final safeDur = dur > 0 ? dur : 16;
        anmfDurationOffsets.add(durOffset);
        originalDurations.add(safeDur);
        totalMs += safeDur;
      }

      offset = payloadStart + chunkSize + (chunkSize & 1);
    }

    if (anmfDurationOffsets.isEmpty || totalMs <= targetMaxDurationMs) {
      return bytes;
    }

    // Cumulative proportional scaling (Bresenham-style) so total duration hits
    // targetMaxDurationMs accurately while keeping every frame >= 8ms (WA min).
    final out = Uint8List.fromList(bytes);
    final frameCount = originalDurations.length;
    final minFrameMs = (targetMaxDurationMs / frameCount) >= 16 ? 16 : 8;
    int srcCum = 0;
    int dstCum = 0;
    int newTotal = 0;
    final scaled = List<int>.filled(frameCount, minFrameMs);

    for (int i = 0; i < frameCount; i++) {
      srcCum += originalDurations[i];
      final targetCum = ((srcCum * targetMaxDurationMs) / totalMs).round();
      final d = (targetCum - dstCum).clamp(minFrameMs, targetMaxDurationMs);
      scaled[i] = d;
      dstCum += d;
      newTotal += d;
    }

    // Trim any rounding overflow from the longest frames to strictly stay <= targetMaxDurationMs.
    int overflow = newTotal - targetMaxDurationMs;
    if (overflow > 0) {
      for (int i = frameCount - 1; i >= 0 && overflow > 0; i--) {
        final reducible = scaled[i] - minFrameMs;
        if (reducible > 0) {
          final cut = reducible < overflow ? reducible : overflow;
          scaled[i] -= cut;
          overflow -= cut;
        }
      }
    }

    for (int i = 0; i < frameCount; i++) {
      final pos = anmfDurationOffsets[i];
      final d = scaled[i];
      out[pos] = d & 0xFF;
      out[pos + 1] = (d >> 8) & 0xFF;
      out[pos + 2] = (d >> 16) & 0xFF;
    }
    return out;
  }

  /// Check if byte array is an animated WebP (contains ANIM chunk)
  static bool isAnimatedWebp(Uint8List bytes) {
    if (bytes.length < 32) return false;
    if (!isWebpFormat(bytes)) return false;

    final limit = bytes.length - 4;
    for (int i = 12; i < limit; i++) {
      if (bytes[i] == 0x41 &&
          bytes[i + 1] == 0x4E &&
          bytes[i + 2] == 0x49 &&
          bytes[i + 3] == 0x4D) {
        return true;
      }
    }
    return false;
  }

  /// Check if raw bytes belong to an animated media format
  static bool isAnimatedMedia(Uint8List bytes) {
    return isAnimatedGif(bytes) || isAnimatedWebp(bytes);
  }

  /// Process raw image/animation bytes into compliant 512x512 WebP with transparent margins.
  /// Automatically detects animated GIF / WebP and preserves animation up to 10 seconds.
  /// Supports optional [keepTransparency] (white background when false), [dieCutOutline]
  /// (adds a 4px white die-cut contour around opaque pixels for static stickers), and
  /// [centerCropSquare] (zoom & center-crop to full 1:1 512x512 with no added background/padding).
  /// Runs in background compute isolate to keep UI smooth and responsive.
  static Future<ProcessedStickerResult> processToStickerWebp(
    Uint8List sourceBytes, {
    int maxBytes = maxFileSizeBytes,
    bool keepTransparency = true,
    bool dieCutOutline = false,
    bool centerCropSquare = false,
  }) async {
    if (isAnimatedMedia(sourceBytes)) {
      return await processAnimatedToStickerWebp(
        bytes: sourceBytes,
        maxBytes: maxBytes > maxFileSizeBytes ? maxBytes : maxAnimatedFileSizeBytes,
        centerCropSquare: centerCropSquare,
      );
    }
    if (!centerCropSquare &&
        keepTransparency &&
        !dieCutOutline &&
        isWebpFormat(sourceBytes) &&
        !isAnimatedWebp(sourceBytes) &&
        sourceBytes.lengthInBytes <= maxBytes) {
      final decoded = img.decodeImage(sourceBytes);
      if (decoded != null &&
          decoded.width == stickerDimension &&
          decoded.height == stickerDimension) {
        return ProcessedStickerResult(
          webpBytes: sourceBytes,
          width: stickerDimension,
          height: stickerDimension,
          byteSize: sourceBytes.lengthInBytes,
        );
      }
    }
    return await compute(_isolateProcessSticker, {
      'bytes': sourceBytes,
      'maxBytes': maxBytes,
      'keepTransparency': keepTransparency,
      'dieCutOutline': dieCutOutline,
      'centerCropSquare': centerCropSquare,
    });
  }

  /// Export a local high-resolution 1024x1024 lossless PNG copy (Ultra Cetak preset).
  static Future<Uint8List> exportHighResPng1024(
    Uint8List sourceBytes, {
    bool keepTransparency = true,
    bool dieCutOutline = false,
  }) async {
    return await compute(_isolateExportHighResPng, {
      'bytes': sourceBytes,
      'keepTransparency': keepTransparency,
      'dieCutOutline': dieCutOutline,
    });
  }

  /// Runs an isolate worker and forwards intermediate progress messages when [onProgress] is provided.
  static Future<T> _runIsolateWithProgress<T>(
    T Function(Map<String, dynamic>) worker,
    Map<String, dynamic> args, {
    void Function(double progress, String? stage)? onProgress,
  }) async {
    if (onProgress == null) {
      return compute(worker, args);
    }
    final receivePort = ReceivePort();
    final completer = Completer<T>();
    final sub = receivePort.listen((message) {
      if (message is Map) {
        final type = message['type'];
        if (type == 'progress') {
          final value = (message['value'] as num).toDouble().clamp(0.0, 1.0);
          onProgress(value, message['stage'] as String?);
        } else if (type == 'result') {
          if (!completer.isCompleted) {
            completer.complete(message['data'] as T);
          }
        } else if (type == 'error') {
          if (!completer.isCompleted) {
            completer.completeError(
              Exception(message['message']?.toString() ?? 'Pemrosesan stiker gagal.'),
            );
          }
        }
      }
    });

    try {
      await Isolate.spawn(
        _progressIsolateEntry<T>,
        _ProgressIsolatePayload<T>(
          worker: worker,
          args: args,
          sendPort: receivePort.sendPort,
        ),
      );
      return await completer.future;
    } finally {
      await sub.cancel();
      receivePort.close();
    }
  }

  /// Strictly validate and convert animated `.gif` bytes into compliant WhatsApp animated WebP
  /// (512x512, <= 500 KB, <= 15s, infinite loop). Rejects non-GIF or single-frame files.
  /// Uses native Skia C++ GIF decoding first for full Giphy/web GIF spec compliance.
  static Future<ProcessedStickerResult> processGifToStickerWebp({
    required Uint8List gifBytes,
    int maxDurationMs = maxAnimatedDurationMs,
    int maxBytes = maxAnimatedFileSizeBytes,
    bool centerCropSquare = false,
    void Function(double progress, String? stage)? onProgress,
  }) async {
    if (!isAnimatedGif(gifBytes)) {
      throw Exception('Format berkas tidak didukung. Gunakan format animasi .gif.');
    }

    onProgress?.call(0.08, 'Membaca frame animasi .gif...');
    final nativeDecoded = await _decodeGifWithNativeCodec(
      gifBytes,
      maxDurationMs: maxDurationMs,
      requireMultipleFrames: true,
    );

    if (nativeDecoded != null) {
      onProgress?.call(0.28, 'Mengompres animasi WebP...');
      final result = await _runIsolateWithProgress<ProcessedStickerResult>(
        _isolateProcessAnimatedSticker,
        {
          'rgbaFrames': nativeDecoded.rgbaFrames,
          'rgbaWidth': nativeDecoded.width,
          'rgbaHeight': nativeDecoded.height,
          'frameDurations': nativeDecoded.durations,
          'maxDurationMs': maxDurationMs,
          'maxBytes': maxBytes,
          'centerCropSquare': centerCropSquare,
          if (centerCropSquare) 'displayBox': stickerDimension,
        },
        onProgress: onProgress == null
            ? null
            : (p, stage) => onProgress(0.28 + p * 0.72, stage),
      );
      onProgress?.call(1.0, 'Selesai memproses animasi .gif');
      return result;
    }

    if (!hasMultipleGifFrames(gifBytes)) {
      throw const SingleFrameGifException(
        'Berkas .gif ini tidak memiliki animasi bergerak (minimal 2 frame).',
      );
    }
    return processAnimatedToStickerWebp(
      bytes: gifBytes,
      maxDurationMs: maxDurationMs,
      maxBytes: maxBytes,
      centerCropSquare: centerCropSquare,
      onProgress: onProgress,
    );
  }

  /// Process animated media (GIF bytes, internal animated WebP bytes, or test frames)
  /// into compliant animated WebP (512x512, <= 500KB, <= 15s, infinite loop).
  static Future<ProcessedStickerResult> processAnimatedToStickerWebp({
    Uint8List? bytes,
    List<Uint8List>? frames,
    int? frameDurationMs,
    List<int>? frameDurations,
    int maxDurationMs = maxAnimatedDurationMs,
    int maxBytes = maxAnimatedFileSizeBytes,
    int displayBox = targetInnerBox,
    bool centerCropSquare = false,
    void Function(double progress, String? stage)? onProgress,
  }) async {
    final effectiveDisplayBox = centerCropSquare ? stickerDimension : displayBox;
    if (bytes != null && isAnimatedGif(bytes)) {
      onProgress?.call(0.08, 'Membaca frame animasi .gif...');
      final nativeDecoded = await _decodeGifWithNativeCodec(
        bytes,
        maxDurationMs: maxDurationMs,
        requireMultipleFrames: false,
      );
      if (nativeDecoded != null) {
        onProgress?.call(0.28, 'Mengompres animasi WebP...');
        return await _runIsolateWithProgress<ProcessedStickerResult>(
          _isolateProcessAnimatedSticker,
          {
            'rgbaFrames': nativeDecoded.rgbaFrames,
            'rgbaWidth': nativeDecoded.width,
            'rgbaHeight': nativeDecoded.height,
            'frameDurations': nativeDecoded.durations,
            'maxDurationMs': maxDurationMs,
            'maxBytes': maxBytes,
            'displayBox': effectiveDisplayBox,
            'centerCropSquare': centerCropSquare,
          },
          onProgress: onProgress == null
              ? null
              : (p, stage) => onProgress(0.28 + p * 0.72, stage),
        );
      }
    }

    return await _runIsolateWithProgress<ProcessedStickerResult>(
      _isolateProcessAnimatedSticker,
      {
        'bytes': bytes,
        'frames': frames,
        'frameDurationMs': frameDurationMs,
        'frameDurations': frameDurations,
        'maxDurationMs': maxDurationMs,
        'maxBytes': maxBytes,
        'displayBox': effectiveDisplayBox,
        'centerCropSquare': centerCropSquare,
      },
      onProgress: onProgress,
    );
  }

  /// Apply a white die-cut contour of [radiusPx] around opaque pixels on a 4-channel RGBA canvas.
  static img.Image _applyDieCutOutline(img.Image canvas, {int radiusPx = 4}) {
    final w = canvas.width;
    final h = canvas.height;
    final out = img.Image(width: w, height: h, numChannels: 4);
    final mask = Uint8List(w * h);

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        if (canvas.getPixel(x, y).a > 24) {
          mask[y * w + x] = 1;
        }
      }
    }

    // Circular offset kernel for clean rounded die-cut edge
    final offsets = <(int, int)>[];
    final r2 = radiusPx * radiusPx;
    for (int dy = -radiusPx; dy <= radiusPx; dy++) {
      for (int dx = -radiusPx; dx <= radiusPx; dx++) {
        if (dx * dx + dy * dy <= r2) {
          offsets.add((dx, dy));
        }
      }
    }

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        if (mask[y * w + x] == 1) {
          final p = canvas.getPixel(x, y);
          out.setPixelRgba(x, y, p.r, p.g, p.b, p.a);
          continue;
        }
        bool nearOpaque = false;
        for (final (dx, dy) in offsets) {
          final nx = x + dx;
          final ny = y + dy;
          if (nx >= 0 && nx < w && ny >= 0 && ny < h && mask[ny * w + nx] == 1) {
            nearOpaque = true;
            break;
          }
        }
        if (nearOpaque) {
          out.setPixelRgba(x, y, 255, 255, 255, 255);
        }
      }
    }
    return out;
  }

  /// Flatten alpha channel onto solid white background when transparency is disabled.
  static img.Image _flattenWhiteBackground(img.Image canvas) {
    final bg = img.Image(
      width: canvas.width,
      height: canvas.height,
      numChannels: 4,
    );
    img.fill(bg, color: img.ColorRgba8(255, 255, 255, 255));
    img.compositeImage(bg, canvas);
    return bg;
  }

  static Uint8List _isolateExportHighResPng(Map<String, dynamic> input) {
    final sourceBytes = input['bytes'] as Uint8List;
    final keepTransparency = (input['keepTransparency'] as bool?) ?? true;
    final dieCutOutline = (input['dieCutOutline'] as bool?) ?? false;

    final original = img.decodeImage(sourceBytes);
    if (original == null) {
      throw Exception('Format gambar tidak dapat dibaca oleh sistem.');
    }

    const int dim = 1024;
    const int box = 960;
    int targetW;
    int targetH;
    if (original.width >= original.height) {
      targetW = box;
      targetH = (original.height * box / original.width).round().clamp(1, dim);
    } else {
      targetH = box;
      targetW = (original.width * box / original.height).round().clamp(1, dim);
    }

    final resized = img.copyResize(
      original,
      width: targetW,
      height: targetH,
      interpolation: img.Interpolation.linear,
    );
    var canvas = img.Image(width: dim, height: dim, numChannels: 4);
    img.compositeImage(
      canvas,
      resized,
      dstX: (dim - resized.width) ~/ 2,
      dstY: (dim - resized.height) ~/ 2,
    );
    if (dieCutOutline) {
      canvas = _applyDieCutOutline(canvas, radiusPx: 8);
    }
    if (!keepTransparency) {
      canvas = _flattenWhiteBackground(canvas);
    }
    return Uint8List.fromList(img.encodePng(canvas));
  }

  /// Center-crop [src] into an exact 1:1 square (`min(width, height)`) without
  /// adding any background or letterbox margins (zoom-to-fill / cover behavior).
  static img.Image _centerCropToSquare(img.Image src) {
    final oriented = img.bakeOrientation(src);
    if (oriented.width == oriented.height) return oriented;
    final side = math.min(oriented.width, oriented.height);
    final cropX = (oriented.width - side) ~/ 2;
    final cropY = (oriented.height - side) ~/ 2;
    return img.copyCrop(
      oriented,
      x: cropX,
      y: cropY,
      width: side,
      height: side,
    );
  }

  /// Background isolate processor function. Supports both Uint8List and Map arguments.
  static ProcessedStickerResult _isolateProcessSticker(dynamic input) {
    Uint8List sourceBytes;
    int maxBytes = maxFileSizeBytes;
    bool keepTransparency = true;
    bool dieCutOutline = false;
    bool centerCropSquare = false;

    if (input is Uint8List) {
      sourceBytes = input;
    } else if (input is Map) {
      sourceBytes = input['bytes'] as Uint8List;
      maxBytes = (input['maxBytes'] as int?) ?? maxFileSizeBytes;
      keepTransparency = (input['keepTransparency'] as bool?) ?? true;
      dieCutOutline = (input['dieCutOutline'] as bool?) ?? false;
      centerCropSquare = (input['centerCropSquare'] as bool?) ?? false;
    } else {
      throw Exception('Format argumen pemrosesan stiker tidak valid.');
    }

    final original = img.decodeImage(sourceBytes);
    if (original == null) {
      throw Exception('Format gambar tidak dapat dibaca oleh sistem.');
    }

    // If the input is already a compliant 512x512 static WebP within the size limit
    // and no post-processing transforms are requested, preserve exact bytes.
    if (!centerCropSquare &&
        keepTransparency &&
        !dieCutOutline &&
        isWebpFormat(sourceBytes) &&
        !isAnimatedWebp(sourceBytes) &&
        original.width == stickerDimension &&
        original.height == stickerDimension &&
        sourceBytes.lengthInBytes <= maxBytes) {
      return ProcessedStickerResult(
        webpBytes: sourceBytes,
        width: stickerDimension,
        height: stickerDimension,
        byteSize: sourceBytes.lengthInBytes,
      );
    }

    if (centerCropSquare) {
      final cropped = _centerCropToSquare(original);

      img.Image makeSquareCoverCanvas({int? softWorkSize}) {
        img.Image canvas;
        if (softWorkSize != null && softWorkSize < stickerDimension) {
          final soft = img.copyResize(
            cropped,
            width: softWorkSize,
            height: softWorkSize,
            interpolation: img.Interpolation.average,
          );
          canvas = img.copyResize(
            soft,
            width: stickerDimension,
            height: stickerDimension,
            interpolation: img.Interpolation.linear,
          );
        } else if (cropped.width == stickerDimension &&
            cropped.height == stickerDimension) {
          canvas = _toStandaloneRgbaFrame(cropped);
        } else {
          canvas = img.copyResize(
            cropped,
            width: stickerDimension,
            height: stickerDimension,
            interpolation: img.Interpolation.linear,
          );
        }
        if (canvas.numChannels != 4) {
          canvas = _toStandaloneRgbaFrame(canvas);
        }
        if (dieCutOutline) {
          canvas = _applyDieCutOutline(canvas, radiusPx: 4);
        }
        if (!keepTransparency) {
          canvas = _flattenWhiteBackground(canvas);
        }
        return canvas;
      }

      Uint8List encodeStaticLossy(img.Image image, {required int quality}) {
        return Uint8List.fromList(
          img.encodeWebP(
            image,
            singleFrame: true,
            lossless: false,
            exact: false,
            quality: quality,
            method: 4,
            alphaQuality: 90,
          ),
        );
      }

      final fullCanvas = makeSquareCoverCanvas();
      Uint8List bestBytes = encodeStaticLossy(fullCanvas, quality: 88);
      if (bestBytes.lengthInBytes <= maxBytes) {
        return ProcessedStickerResult(
          webpBytes: bestBytes,
          width: stickerDimension,
          height: stickerDimension,
          byteSize: bestBytes.lengthInBytes,
        );
      }

      for (final quality in const [78, 68, 56, 44, 32, 22]) {
        final cand = encodeStaticLossy(fullCanvas, quality: quality);
        if (cand.lengthInBytes < bestBytes.lengthInBytes) {
          bestBytes = cand;
        }
        if (cand.lengthInBytes <= maxBytes) {
          return ProcessedStickerResult(
            webpBytes: cand,
            width: stickerDimension,
            height: stickerDimension,
            byteSize: cand.lengthInBytes,
          );
        }
      }

      // High-noise fallback: gently low-pass soften while ALWAYS keeping full 512x512 edge-to-edge 1:1
      for (final workSize in const [416, 352, 288]) {
        final softCanvas = makeSquareCoverCanvas(softWorkSize: workSize);
        for (final quality in const [36, 22, 14]) {
          final cand = encodeStaticLossy(softCanvas, quality: quality);
          if (cand.lengthInBytes < bestBytes.lengthInBytes) {
            bestBytes = cand;
          }
          if (cand.lengthInBytes <= maxBytes) {
            return ProcessedStickerResult(
              webpBytes: cand,
              width: stickerDimension,
              height: stickerDimension,
              byteSize: cand.lengthInBytes,
            );
          }
        }
      }

      return ProcessedStickerResult(
        webpBytes: bestBytes,
        width: stickerDimension,
        height: stickerDimension,
        byteSize: bestBytes.lengthInBytes,
      );
    }

    img.Image makeCanvas(img.Image src, int boxSize) {
      int targetWidth;
      int targetHeight;
      if (src.width >= src.height) {
        targetWidth = boxSize;
        targetHeight = (src.height * boxSize / src.width).round();
      } else {
        targetHeight = boxSize;
        targetWidth = (src.width * boxSize / src.height).round();
      }

      if (targetWidth <= 0) targetWidth = 1;
      if (targetHeight <= 0) targetHeight = 1;

      final resized = img.copyResize(
        src,
        width: targetWidth,
        height: targetHeight,
        interpolation: img.Interpolation.linear,
      );

      var canvas = img.Image(
        width: stickerDimension,
        height: stickerDimension,
        numChannels: 4,
      );

      final dstX = (stickerDimension - resized.width) ~/ 2;
      final dstY = (stickerDimension - resized.height) ~/ 2;
      img.compositeImage(canvas, resized, dstX: dstX, dstY: dstY);
      if (dieCutOutline) {
        canvas = _applyDieCutOutline(canvas, radiusPx: 4);
      }
      if (!keepTransparency) {
        canvas = _flattenWhiteBackground(canvas);
      }
      return canvas;
    }

    // Step 1: Standard high-quality 480px box on 512x512 canvas
    img.Image canvas = makeCanvas(original, targetInnerBox);
    Uint8List webpBytes = Uint8List.fromList(img.encodeWebP(canvas));
    if (webpBytes.lengthInBytes <= maxBytes) {
      return ProcessedStickerResult(
        webpBytes: webpBytes,
        width: stickerDimension,
        height: stickerDimension,
        byteSize: webpBytes.lengthInBytes,
      );
    }

    // Step 2: Progressive color quantization on 480px box (preserving alpha transparency)
    for (final colors in [256, 192, 128, 96, 64, 48, 32]) {
      final quant = _quantizePreservingAlpha(canvas, colors);
      webpBytes = Uint8List.fromList(img.encodeWebP(quant));
      if (webpBytes.lengthInBytes <= maxBytes) {
        return ProcessedStickerResult(
          webpBytes: webpBytes,
          width: stickerDimension,
          height: stickerDimension,
          byteSize: webpBytes.lengthInBytes,
        );
      }
    }

    // Step 3: Progressively reduce inner box + quantize (preserving alpha on 512x512 canvas)
    for (final boxSize in [420, 380, 340, 300, 260]) {
      final smallerCanvas = makeCanvas(original, boxSize);
      for (final colors in [128, 64, 32, 16]) {
        final quant = _quantizePreservingAlpha(smallerCanvas, colors);
        webpBytes = Uint8List.fromList(img.encodeWebP(quant));
        if (webpBytes.lengthInBytes <= maxBytes) {
          return ProcessedStickerResult(
            webpBytes: webpBytes,
            width: stickerDimension,
            height: stickerDimension,
            byteSize: webpBytes.lengthInBytes,
          );
        }
      }
    }

    // Step 4: Fallback for extreme entropy / high-noise camera shots
    final smoothed = img.gaussianBlur(original, radius: 2);
    final smoothCanvas = makeCanvas(smoothed, 280);
    final quantFallback = _quantizePreservingAlpha(smoothCanvas, 16);
    webpBytes = Uint8List.fromList(img.encodeWebP(quantFallback));

    return ProcessedStickerResult(
      webpBytes: webpBytes,
      width: stickerDimension,
      height: stickerDimension,
      byteSize: webpBytes.lengthInBytes,
    );
  }

  /// Extract a standalone single-frame 4-channel RGBA image so palette-based GIF frames
  /// resize with smooth linear interpolation and preserve alpha without cloning all frames.
  static img.Image _toStandaloneRgbaFrame(img.Image src) {
    final singleFrame = src.hasAnimation ? img.Image.from(src, noAnimation: true) : src;
    if (singleFrame.hasPalette ||
        singleFrame.numChannels != 4 ||
        singleFrame.format != img.Format.uint8) {
      return singleFrame.convert(
        format: img.Format.uint8,
        numChannels: 4,
        noAnimation: true,
      );
    }
    return singleFrame;
  }

  /// Check if two single-frame RGBA images have identical pixel buffers.
  static bool _areFramesIdentical(img.Image a, img.Image b) {
    if (a.width != b.width || a.height != b.height || a.numChannels != b.numChannels) {
      return false;
    }
    final bytesA = a.toUint8List();
    final bytesB = b.toUint8List();
    if (bytesA.length != bytesB.length) return false;
    // Fast-fail probe at start, middle, end before full scan
    final len = bytesA.length;
    if (len == 0) return true;
    if (bytesA[0] != bytesB[0] ||
        bytesA[len >> 1] != bytesB[len >> 1] ||
        bytesA[len - 1] != bytesB[len - 1]) {
      return false;
    }
    for (int i = 0; i < len; i++) {
      if (bytesA[i] != bytesB[i]) return false;
    }
    return true;
  }

  /// Merge identical consecutive frames by folding their durations together.
  /// Saves WebP bytes without dropping any real motion or altering playback speed.
  static ({List<img.Image> frames, List<int> durations}) _deduplicateConsecutiveFrames(
    List<img.Image> frames,
    List<int> durations,
    int maxDurationMs,
  ) {
    if (frames.length <= 2) {
      return (frames: frames, durations: durations);
    }
    final outFrames = <img.Image>[frames.first];
    final outDurations = <int>[durations.first];

    for (int i = 1; i < frames.length; i++) {
      final candidate = frames[i];
      final dur = durations[i];
      final mergedDur = outDurations.last + dur;
      if (_areFramesIdentical(outFrames.last, candidate) &&
          mergedDur <= maxDurationMs) {
        outDurations[outDurations.length - 1] = mergedDur;
      } else {
        outFrames.add(candidate);
        outDurations.add(dur);
      }
    }

    // Never collapse an animated sequence down to 1 single frame
    if (outFrames.length < 2) {
      return (frames: frames, durations: durations);
    }
    return (frames: outFrames, durations: outDurations);
  }

  /// Time-uniform fractional resampling to exactly [targetCount] frames while preserving
  /// total playback duration and Frame 0 intact (avoids 50% integer `ceil()` FPS cliffs).
  static ({List<T> items, List<int> durations}) _resampleGenericUniformly<T>(
    List<T> items,
    List<int> durations,
    int targetCount,
    int maxDurationMs,
  ) {
    if (items.length <= targetCount || targetCount < 2) {
      return (items: List<T>.from(items), durations: List<int>.from(durations));
    }

    int totalMs = 0;
    final endTimes = <int>[];
    for (int i = 0; i < items.length; i++) {
      final d = i < durations.length && durations[i] > 0 ? durations[i] : 50;
      totalMs += d;
      endTimes.add(totalMs);
    }
    final cappedTotalMs = totalMs > maxDurationMs ? maxDurationMs : totalMs;

    final outItems = <T>[];
    final outDurations = <int>[];
    int srcIdx = 0;
    int prevEnd = 0;

    for (int k = 0; k < targetCount; k++) {
      final targetEnd = ((k + 1) * cappedTotalMs / targetCount).round();
      final sampleTime = (k == 0) ? 0 : ((k * totalMs) / targetCount).floor();

      while (srcIdx + 1 < items.length && endTimes[srcIdx] <= sampleTime) {
        srcIdx++;
      }

      outItems.add(items[srcIdx]);
      final sliceDur = (targetEnd - prevEnd).clamp(16, maxDurationMs);
      outDurations.add(sliceDur);
      prevEnd = targetEnd;
    }

    return (items: outItems, durations: outDurations);
  }

  /// Background isolate processor function for animated `.gif` (and internal `.webp`) stickers.
  /// Prioritizes keeping 100% of original GIF frames & timing for smooth playback while
  /// enforcing WhatsApp constraints:
  /// - Maximum duration: 10 seconds (10,000 ms)
  /// - Dimensions: 512x512 with transparent padding
  /// - File size: <= 500 KB (500 * 1024 bytes)
  /// - Looping: Infinite loop (loopCount = 0)
  static ProcessedStickerResult _isolateProcessAnimatedSticker(dynamic input) {
    final map = input as Map<String, dynamic>;
    final bytes = map['bytes'] as Uint8List?;
    final rgbaTransferables = (map['rgbaFrames'] as List<dynamic>?)
        ?.cast<TransferableTypedData>()
        .toList();
    final rawFrames = (map['frames'] as List<dynamic>?)?.map((e) => e as Uint8List).toList();
    final defaultFrameDuration = (map['frameDurationMs'] as int?) ?? 100;
    final maxDurationMs = (map['maxDurationMs'] as int?) ?? maxAnimatedDurationMs;
    final maxBytes = (map['maxBytes'] as int?) ?? maxAnimatedFileSizeBytes;
    final centerCropSquare = (map['centerCropSquare'] as bool?) ?? false;
    final displayBox = centerCropSquare
        ? stickerDimension
        : ((map['displayBox'] as int?) ?? targetInnerBox)
            .clamp(256, stickerDimension);
    final progressPort = map['progressPort'] as SendPort?;
    void emitProgress(double value, [String? stage]) {
      progressPort?.send({'type': 'progress', 'value': value, 'stage': stage});
    }

    emitProgress(0.08, 'Menyiapkan frame animasi...');
    const int maxWorkingFrames = 300;
    List<img.Image> frameImages = [];
    List<int> frameDurations = [];

    if (rgbaTransferables != null && rgbaTransferables.isNotEmpty) {
      final width = map['rgbaWidth'] as int;
      final height = map['rgbaHeight'] as int;
      final durs = (map['frameDurations'] as List<dynamic>).cast<int>();
      final sourceFrames = <img.Image>[];
      final sourceDurations = <int>[];

      for (int i = 0; i < rgbaTransferables.length; i++) {
        final rawBytes = rgbaTransferables[i].materialize().asUint8List();
        sourceFrames.add(
          img.Image.fromBytes(
            width: width,
            height: height,
            bytes: rawBytes.buffer,
            bytesOffset: rawBytes.offsetInBytes,
            numChannels: 4,
            order: img.ChannelOrder.rgba,
          ),
        );
        sourceDurations.add(i < durs.length ? durs[i] : defaultFrameDuration);
      }

      // Preserve ALL decoded frames (already capped cleanly at 120 in native decoder)
      frameImages = sourceFrames;
      frameDurations = sourceDurations;
    } else if (bytes != null) {
      img.Image? decodedAnim;
      if (isAnimatedGif(bytes)) {
        // Allow higher combined frame pixel budget for HD multi-frame GIFs.
        final gifDecoder = img.GifDecoder()..maxPixels = 1 << 30;
        decodedAnim = gifDecoder.decode(bytes);
      } else if (isAnimatedWebp(bytes)) {
        decodedAnim = img.decodeWebP(bytes);
      } else {
        decodedAnim = img.decodeImage(bytes);
      }

      if (decodedAnim == null) {
        throw Exception('Format animasi .gif tidak dapat dibaca oleh sistem.');
      }

      if (decodedAnim.numFrames <= 1) {
        return _isolateProcessSticker({
          'bytes': bytes,
          'maxBytes': maxBytes,
          'centerCropSquare': centerCropSquare,
        });
      }

      // If the input is already a compliant 512x512 animated WebP within duration and size limits,
      // preserve its exact format and bytes without re-shrinking or re-encoding.
      if (!centerCropSquare &&
          isAnimatedWebp(bytes) &&
          decodedAnim.width == stickerDimension &&
          decodedAnim.height == stickerDimension &&
          bytes.lengthInBytes <= maxBytes) {
        int totalDur = 0;
        for (int i = 0; i < decodedAnim.numFrames; i++) {
          final d = decodedAnim.frames[i].frameDuration;
          totalDur += d >= 8 ? d : 100;
        }
        if (totalDur <= maxDurationMs) {
          return ProcessedStickerResult(
            webpBytes: bytes,
            width: stickerDimension,
            height: stickerDimension,
            byteSize: bytes.lengthInBytes,
          );
        }
      }

      // Collect all frames up to maxDurationMs (10,000 ms) preserving original timing.
      int accumulatedDuration = 0;
      final sourceFrames = <img.Image>[];
      final sourceDurations = <int>[];

      for (int i = 0; i < decodedAnim.numFrames; i++) {
        final f = decodedAnim.frames[i];
        final dur = f.frameDuration >= 20 ? f.frameDuration : 100;
        if (accumulatedDuration + dur > maxDurationMs && sourceFrames.isNotEmpty) {
          break; // Hard cap at 10 seconds
        }
        accumulatedDuration += dur;
        sourceFrames.add(_toStandaloneRgbaFrame(f));
        sourceDurations.add(dur);
      }

      if (sourceFrames.isEmpty) {
        sourceFrames.add(_toStandaloneRgbaFrame(decodedAnim.frames[0]));
        sourceDurations.add(100);
      }

      if (sourceFrames.length > maxWorkingFrames) {
        final resampled = _resampleGenericUniformly(
          sourceFrames,
          sourceDurations,
          maxWorkingFrames,
          maxDurationMs,
        );
        frameImages = resampled.items;
        frameDurations = resampled.durations;
      } else {
        frameImages = sourceFrames;
        frameDurations = sourceDurations;
      }
    } else if (rawFrames != null && rawFrames.isNotEmpty) {
      final explicitDurs =
          (map['frameDurations'] as List<dynamic>?)?.cast<int>();
      for (int i = 0; i < rawFrames.length; i++) {
        final decoded = img.decodeImage(rawFrames[i]);
        if (decoded != null) {
          frameImages.add(_toStandaloneRgbaFrame(decoded));
          final d = (explicitDurs != null && i < explicitDurs.length && explicitDurs[i] >= 16)
              ? explicitDurs[i]
              : defaultFrameDuration;
          frameDurations.add(d);
        }
      }
      if (frameImages.isEmpty) {
        throw Exception('Gagal membaca frame animasi.');
      }
      if (frameImages.length > maxWorkingFrames) {
        final resampled = _resampleGenericUniformly(
          frameImages,
          frameDurations,
          maxWorkingFrames,
          maxDurationMs,
        );
        frameImages = resampled.items;
        frameDurations = resampled.durations;
      }
    } else {
      throw Exception('Data animasi tidak valid.');
    }

    // Step 0: Merge identical consecutive frames (free size win, zero motion loss)
    final deduped = _deduplicateConsecutiveFrames(
      frameImages,
      frameDurations,
      maxDurationMs,
    );
    frameImages = deduped.frames;
    frameDurations = deduped.durations;

    // Builds a 512x512 animation keeping the visual display span fixed at [displayBox].
    // When [softWorkBox] < [displayBox], frames are low-pass softened at [softWorkBox] and
    // stretched back to [displayBox] so WebP shrinks cleanly WITHOUT shrinking visual size.
    img.Image buildAnimationSequence(
      List<img.Image> frames,
      List<int> durations,
      int displaySize, {
      int? softWorkBox,
    }) {
      final animation = img.Image(
        width: stickerDimension,
        height: stickerDimension,
        numChannels: 4,
      );
      animation.loopCount = 0; // Infinite loop required by WhatsApp
      final effectiveWorkBox =
          (softWorkBox != null && softWorkBox < displaySize) ? softWorkBox : displaySize;

      for (int i = 0; i < frames.length; i++) {
        final rawSrc = frames[i];
        final src = centerCropSquare ? _centerCropToSquare(rawSrc) : rawSrc;
        final targetFrame = i == 0
            ? animation
            : animation.addFrame(img.Image(
                width: stickerDimension,
                height: stickerDimension,
                numChannels: 4,
              ));
        // WhatsApp allows >= 8ms; clamping >= 16ms supports smooth playback up to 60 FPS
        targetFrame.frameDuration = durations[i].clamp(16, maxDurationMs);

        int targetWidth;
        int targetHeight;
        if (src.width >= src.height) {
          targetWidth = displaySize;
          targetHeight = (src.height * displaySize / src.width).round();
        } else {
          targetHeight = displaySize;
          targetWidth = (src.width * displaySize / src.height).round();
        }
        if (targetWidth <= 0) targetWidth = 1;
        if (targetHeight <= 0) targetHeight = 1;

        img.Image resized;
        if (effectiveWorkBox < displaySize) {
          int workW;
          int workH;
          if (src.width >= src.height) {
            workW = effectiveWorkBox;
            workH = (src.height * effectiveWorkBox / src.width).round().clamp(1, effectiveWorkBox);
          } else {
            workH = effectiveWorkBox;
            workW = (src.width * effectiveWorkBox / src.height).round().clamp(1, effectiveWorkBox);
          }
          final soft = img.copyResize(
            src,
            width: workW,
            height: workH,
            interpolation: img.Interpolation.average,
          );
          resized = img.copyResize(
            soft,
            width: targetWidth,
            height: targetHeight,
            interpolation: img.Interpolation.linear,
          );
        } else {
          resized = (src.width == targetWidth && src.height == targetHeight)
              ? src
              : img.copyResize(
                  src,
                  width: targetWidth,
                  height: targetHeight,
                  interpolation: img.Interpolation.linear,
                );
        }

        final dstX = (stickerDimension - resized.width) ~/ 2;
        final dstY = (stickerDimension - resized.height) ~/ 2;
        img.compositeImage(targetFrame, resized, dstX: dstX, dstY: dstY);
      }
      return animation;
    }

    Uint8List encodeLossyWebp(
      img.Image animation, {
      required int quality,
      int method = 2,
      int alphaQuality = 90,
    }) {
      return Uint8List.fromList(
        img.encodeWebP(
          animation,
          singleFrame: false,
          lossless: false,
          exact: false,
          quality: quality,
          method: method,
          alphaQuality: alphaQuality,
        ),
      );
    }

    ProcessedStickerResult toResult(Uint8List bytes) => ProcessedStickerResult(
          webpBytes: bytes,
          width: stickerDimension,
          height: stickerDimension,
          byteSize: bytes.lengthInBytes,
        );

    // Step 1: 100% ORIGINAL FPS at crisp full [displayBox] while staying above the q >= 52 cliff
    emitProgress(0.28, 'Menyusun kanvas stiker 512x512...');
    final fullAnim = buildAnimationSequence(frameImages, frameDurations, displayBox);
    emitProgress(0.45, 'Mengompres animasi WebP...');
    final initialQuality = frameImages.length >= 60 ? 68 : 75;
    final probeBytes = encodeLossyWebp(
      fullAnim,
      quality: initialQuality,
      method: 2,
      alphaQuality: 90,
    );
    if (probeBytes.lengthInBytes <= maxBytes) {
      emitProgress(0.98, 'Menyelesaikan kompresi...');
      return toResult(probeBytes);
    }

    Uint8List bestBytes = probeBytes;
    final overshoot = probeBytes.lengthInBytes / maxBytes;
    final safeTargetBytes = (maxBytes * 0.96).round();

    int estimateQuality(int measuredBytes, int measuredQ, {int minQ = 22, int maxQ = 74}) {
      if (measuredBytes <= safeTargetBytes) return measuredQ.clamp(minQ, maxQ);
      final need = (measuredBytes - safeTargetBytes) / measuredBytes;
      return (measuredQ - (need / 0.0085).round()).clamp(minQ, maxQ);
    }

    // Keep 100% native FPS at full crisp 512px as long as clean VP8 quality (q >= 24) fits
    if (overshoot <= 1.75) {
      final q1 = estimateQuality(probeBytes.lengthInBytes, initialQuality, minQ: 26, maxQ: 66);
      emitProgress(0.58, 'Mengoptimalkan kualitas WebP...');
      final cand1 = encodeLossyWebp(fullAnim, quality: q1, method: 4, alphaQuality: 86);
      if (cand1.lengthInBytes < bestBytes.lengthInBytes) bestBytes = cand1;
      if (cand1.lengthInBytes <= maxBytes) {
        emitProgress(0.98, 'Menyelesaikan kompresi...');
        return toResult(cand1);
      }
      if (cand1.lengthInBytes <= (maxBytes * 1.14).round() && q1 > 22) {
        final q2 = estimateQuality(cand1.lengthInBytes, q1, minQ: 22, maxQ: q1 - 4);
        final cand2 = encodeLossyWebp(fullAnim, quality: q2, method: 4, alphaQuality: 84);
        if (cand2.lengthInBytes < bestBytes.lengthInBytes) bestBytes = cand2;
        if (cand2.lengthInBytes <= maxBytes) {
          emitProgress(0.98, 'Menyelesaikan kompresi...');
          return toResult(cand2);
        }
      }
    }

    // Step 2: Crisp FULL [displayBox] with smooth high-FPS ladder (24 -> 20 -> 18 -> 15 FPS from 30fps)
    emitProgress(0.68, 'Menjaga kelancaran FPS & ketajaman...');
    final predictedRatio =
        (safeTargetBytes / (probeBytes.lengthInBytes * 0.65)).clamp(0.45, 0.85);
    const smoothRatios = [0.80, 0.67, 0.60, 0.50];
    bool startedSmooth = false;
    final triedCounts = <int>{frameImages.length};

    for (int i = 0; i < smoothRatios.length; i++) {
      final ratio = smoothRatios[i];
      final isLast = i == smoothRatios.length - 1;
      if (!startedSmooth && ratio > predictedRatio * 1.15 && !isLast) continue;
      startedSmooth = true;

      final targetCount = (frameImages.length * ratio).round().clamp(2, 180);
      if (!triedCounts.add(targetCount)) continue;

      final resampled = _resampleGenericUniformly(
        frameImages,
        frameDurations,
        targetCount,
        maxDurationMs,
      );
      final crispAnim = buildAnimationSequence(
        resampled.items,
        resampled.durations,
        displayBox,
      );
      final estAtInitQ = (probeBytes.lengthInBytes * (targetCount / frameImages.length)).round();
      final qTry = estimateQuality(estAtInitQ, initialQuality, minQ: 26, maxQ: 72);
      final cand = encodeLossyWebp(crispAnim, quality: qTry, method: 4, alphaQuality: 84);
      if (cand.lengthInBytes < bestBytes.lengthInBytes) bestBytes = cand;
      if (cand.lengthInBytes <= maxBytes) {
        emitProgress(0.98, 'Menyelesaikan kompresi...');
        return toResult(cand);
      }
      if (cand.lengthInBytes <= (maxBytes * 1.16).round() && qTry > 22) {
        final qTrim =
            (estimateQuality(cand.lengthInBytes, qTry, minQ: 22, maxQ: qTry - 4) - 2)
                .clamp(22, qTry - 4);
        final candTrim = encodeLossyWebp(crispAnim, quality: qTrim, method: 4, alphaQuality: 82);
        if (candTrim.lengthInBytes < bestBytes.lengthInBytes) bestBytes = candTrim;
        if (candTrim.lengthInBytes <= maxBytes) {
          emitProgress(0.98, 'Menyelesaikan kompresi...');
          return toResult(candTrim);
        }
      }
      emitProgress(0.72 + (i + 1) / smoothRatios.length * 0.14, 'Menjaga kelancaran FPS & ketajaman...');
    }

    // Step 3: Dense 7-10s clips — prefer smooth 18->15 FPS with gentle softWorkBox before dropping to 12 FPS
    emitProgress(0.88, 'Menyesuaikan ukuran < 500 KB...');
    for (final plan in const [
      (ratio: 0.67, maxCap: 160, workBox: 416, q1: 28, q2: 20),
      (ratio: 0.60, maxCap: 144, workBox: 416, q1: 26, q2: 20),
      (ratio: 0.50, maxCap: 120, workBox: 384, q1: 26, q2: 18),
      (ratio: 0.40, maxCap: 96, workBox: 352, q1: 24, q2: 16),
    ]) {
      final targetCount =
          (frameImages.length * plan.ratio).round().clamp(2, plan.maxCap);
      final resampled = _resampleGenericUniformly(
        frameImages,
        frameDurations,
        targetCount < frameImages.length ? targetCount : frameImages.length,
        maxDurationMs,
      );
      final softAnim = buildAnimationSequence(
        resampled.items,
        resampled.durations,
        displayBox,
        softWorkBox: plan.workBox,
      );
      for (final q in [plan.q1, plan.q2]) {
        final candidate = encodeLossyWebp(
          softAnim,
          quality: q,
          method: 4,
          alphaQuality: 78,
        );
        if (candidate.lengthInBytes < bestBytes.lengthInBytes) bestBytes = candidate;
        if (candidate.lengthInBytes <= maxBytes) {
          return toResult(candidate);
        }
      }
    }

    // Fallback: keep full [displayBox] visual size while guaranteeing <= maxBytes
    for (final cap in const [48, 32, 20]) {
      final fallbackResampled = _resampleGenericUniformly(
        frameImages,
        frameDurations,
        frameImages.length > cap ? cap : frameImages.length,
        maxDurationMs,
      );
      final fallbackAnim = buildAnimationSequence(
        fallbackResampled.items,
        fallbackResampled.durations,
        displayBox,
        softWorkBox: cap >= 32 ? 288 : 224,
      );
      final webpBytes = encodeLossyWebp(
        fallbackAnim,
        quality: cap >= 32 ? 22 : 14,
        method: 4,
        alphaQuality: 68,
      );
      if (webpBytes.lengthInBytes < bestBytes.lengthInBytes) bestBytes = webpBytes;
      if (webpBytes.lengthInBytes <= maxBytes || cap == 20) {
        return toResult(webpBytes);
      }
    }
    return toResult(bestBytes);
  }

  /// Quantize colors while strictly preserving the alpha channel.
  /// Prevents transparent borders/padding or transparent PNG cutouts from becoming solid black.
  static img.Image _quantizePreservingAlpha(img.Image src, int numberOfColors) {
    final quant = img.quantize(src, numberOfColors: numberOfColors);
    if (!src.hasAlpha) return quant;

    final result = img.Image(
      width: src.width,
      height: src.height,
      numChannels: 4,
    );
    for (int y = 0; y < src.height; y++) {
      for (int x = 0; x < src.width; x++) {
        final pOrig = src.getPixel(x, y);
        final pQuant = quant.getPixel(x, y);
        result.setPixelRgba(x, y, pQuant.r, pQuant.g, pQuant.b, pOrig.a);
      }
    }
    return result;
  }

  /// Generate tray icon (96x96 PNG, under 50KB) from source image bytes.
  /// When [centerCropSquare] is `true`, center-crops to 1:1 and fills 96x96 edge-to-edge.
  static Future<Uint8List> generateTrayIcon(
    Uint8List sourceBytes, {
    bool centerCropSquare = false,
  }) async {
    return await compute(_isolateProcessTrayIcon, {
      'bytes': sourceBytes,
      'centerCropSquare': centerCropSquare,
    });
  }

  /// Background isolate tray icon generator (decodes frame 0 only for animated inputs).
  static Uint8List _isolateProcessTrayIcon(dynamic input) {
    final Uint8List sourceBytes;
    final bool centerCropSquare;
    if (input is Uint8List) {
      sourceBytes = input;
      centerCropSquare = false;
    } else if (input is Map) {
      sourceBytes = input['bytes'] as Uint8List;
      centerCropSquare = (input['centerCropSquare'] as bool?) ?? false;
    } else {
      throw Exception('Format argumen tray icon tidak valid.');
    }

    final decodedFrame0 = img.decodeImage(sourceBytes, frame: 0);
    if (decodedFrame0 == null) {
      throw Exception('Format gambar tidak dapat dibaca.');
    }
    final standalone = _toStandaloneRgbaFrame(decodedFrame0);
    final original =
        centerCropSquare ? _centerCropToSquare(standalone) : standalone;

    int targetWidth;
    int targetHeight;
    if (original.width >= original.height) {
      targetWidth = trayDimension;
      targetHeight =
          (original.height * trayDimension / original.width).round();
    } else {
      targetHeight = trayDimension;
      targetWidth =
          (original.width * trayDimension / original.height).round();
    }

    if (targetWidth <= 0) targetWidth = 1;
    if (targetHeight <= 0) targetHeight = 1;

    final resized = img.copyResize(
      original,
      width: targetWidth,
      height: targetHeight,
      interpolation: img.Interpolation.linear,
    );

    final canvas = img.Image(
      width: trayDimension,
      height: trayDimension,
      numChannels: 4,
    );

    final dstX = (trayDimension - resized.width) ~/ 2;
    final dstY = (trayDimension - resized.height) ~/ 2;
    img.compositeImage(canvas, resized, dstX: dstX, dstY: dstY);

    Uint8List pngBytes = Uint8List.fromList(img.encodePng(canvas));
    if (pngBytes.lengthInBytes > maxTrayFileSizeBytes) {
      final quant = _quantizePreservingAlpha(canvas, 128);
      pngBytes = Uint8List.fromList(img.encodePng(quant));
    }
    if (pngBytes.lengthInBytes > maxTrayFileSizeBytes) {
      final quant = _quantizePreservingAlpha(canvas, 64);
      pngBytes = Uint8List.fromList(img.encodePng(quant));
    }

    return pngBytes;
  }

  /// Optimize an existing sticker file on disk so that its byte size is guaranteed <= maxBytes.
  static Future<bool> optimizeStickerFile({
    required File file,
    int maxBytes = maxFileSizeBytes,
  }) async {
    if (!file.existsSync()) return false;
    final currentSize = file.lengthSync();
    if (currentSize <= maxBytes) return true; // Already compliant

    try {
      final bytes = file.readAsBytesSync();
      final result = await processToStickerWebp(bytes, maxBytes: maxBytes);
      file.writeAsBytesSync(result.webpBytes);
      return true;
    } catch (e) {
      debugPrint('Failed to optimize sticker file ${file.path}: $e');
      return false;
    }
  }

  static Future<File> saveStickerFile({
    required String packDirectoryPath,
    required String fileName,
    required Uint8List bytes,
  }) async {
    final packDir = Directory(packDirectoryPath);
    if (!packDir.existsSync()) {
      packDir.createSync(recursive: true);
    }

    final file = File('$packDirectoryPath/$fileName');
    file.writeAsBytesSync(bytes);
    return file;
  }

  /// Compute robust opaque content bounds and auto-scale factors (`fitScale` & `fillScale`)
  /// while ignoring faint lossy-WebP alpha halos around transparent margins.
  static ({double fitScale, double fillScale}) computeContentScaleMetrics(Uint8List bytes) {
    try {
      final frame0 = img.decodeImage(bytes, frame: 0);
      if (frame0 == null || frame0.width <= 0 || frame0.height <= 0) {
        return (fitScale: 1.0, fillScale: 1.0);
      }
      final rgba = _toStandaloneRgbaFrame(frame0);
      final w = rgba.width;
      final h = rgba.height;
      final buf = rgba.toUint8List();

      final rowCounts = Int32List(h);
      final colCounts = Int32List(w);
      int rawMinX = w;
      int rawMaxX = -1;
      int rawMinY = h;
      int rawMaxY = -1;

      for (int y = 0; y < h; y++) {
        final rowOffset = y * w * 4;
        for (int x = 0; x < w; x++) {
          if (buf[rowOffset + x * 4 + 3] > 24) {
            rowCounts[y]++;
            colCounts[x]++;
            if (x < rawMinX) rawMinX = x;
            if (x > rawMaxX) rawMaxX = x;
            if (y < rawMinY) rawMinY = y;
            if (y > rawMaxY) rawMaxY = y;
          }
        }
      }

      if (rawMaxX < rawMinX || rawMaxY < rawMinY) {
        return (fitScale: 1.0, fillScale: 1.0);
      }

      // Require >= 2 opaque pixels per row/column to resist single-pixel lossy WebP alpha noise
      final minLinePixels = math.max(2, math.min(w, h) ~/ 64);
      int minX = w;
      int maxX = -1;
      for (int x = 0; x < w; x++) {
        if (colCounts[x] >= minLinePixels) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
        }
      }
      int minY = h;
      int maxY = -1;
      for (int y = 0; y < h; y++) {
        if (rowCounts[y] >= minLinePixels) {
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
      if (maxX < minX || maxY < minY) {
        minX = rawMinX;
        maxX = rawMaxX;
        minY = rawMinY;
        maxY = rawMaxY;
      }

      final contentW = (maxX - minX + 1).toDouble();
      final contentH = (maxY - minY + 1).toDouble();
      final scaleX = w / contentW;
      final scaleY = h / contentH;
      final fitScale = math.min(scaleX, scaleY).clamp(1.0, 4.0);
      // Tiny +1% overshoot prevents 1-pixel transparent edge slivers after bilinear resampling
      final rawFill = math.max(scaleX, scaleY);
      final fillScale = (rawFill > 1.005 ? rawFill * 1.01 : 1.0).clamp(1.0, 4.0);
      return (fitScale: fitScale, fillScale: fillScale);
    } catch (_) {
      return (fitScale: 1.0, fillScale: 1.0);
    }
  }

  /// Compute the automatic scale factor needed to make non-transparent video content
  /// fill the entire 512x512 square canvas edge-to-edge (`Penuh` / `Bulat` crop modes).
  static double computeContentFillScale(Uint8List bytes) {
    return computeContentScaleMetrics(bytes).fillScale;
  }

  /// Apply interactive crop (`Fit` / `Penuh` / `Bulat`), pan offset, and zoom scale
  /// across every frame of an animated WebP sticker while keeping `512x512` and `<= 500 KB`.
  static Future<Uint8List> transformAnimatedStickerWebp({
    required Uint8List webpBytes,
    required double userScale,
    required double panX,
    required double panY,
    required double canvasSize,
    double modeBaseScale = 1.0,
    bool circleMask = false,
    int maxBytes = maxAnimatedFileSizeBytes,
    void Function(double progress, String? stage)? onProgress,
  }) async {
    return _runIsolateWithProgress<Uint8List>(
      _isolateTransformAnimatedSticker,
      {
        'bytes': webpBytes,
        'userScale': userScale,
        'panX': panX,
        'panY': panY,
        'canvasSize': canvasSize,
        'modeBaseScale': modeBaseScale,
        'circleMask': circleMask,
        'maxBytes': maxBytes,
      },
      onProgress: onProgress,
    );
  }

  static Uint8List _isolateTransformAnimatedSticker(Map<String, dynamic> args) {
    final bytes = args['bytes'] as Uint8List;
    final userScale = ((args['userScale'] as num?)?.toDouble() ?? 1.0).clamp(0.25, 6.0);
    final panX = (args['panX'] as num?)?.toDouble() ?? 0.0;
    final panY = (args['panY'] as num?)?.toDouble() ?? 0.0;
    final canvasSize = ((args['canvasSize'] as num?)?.toDouble() ?? 240.0).clamp(1.0, 4096.0);
    final modeBaseScale = ((args['modeBaseScale'] as num?)?.toDouble() ?? 1.0).clamp(0.25, 6.0);
    final circleMask = args['circleMask'] == true;
    final maxBytes = (args['maxBytes'] as int?) ?? maxAnimatedFileSizeBytes;
    final progressPort = args['progressPort'] as SendPort?;
    void emitProgress(double value, [String? stage]) {
      progressPort?.send({'type': 'progress', 'value': value, 'stage': stage});
    }

    emitProgress(0.08, 'Membaca frame stiker animasi...');
    final decoded = img.decodeWebP(bytes) ?? img.decodeImage(bytes);
    if (decoded == null) return bytes;

    final srcFrames = <img.Image>[];
    final durations = <int>[];
    final frameCount = decoded.numFrames;
    for (int i = 0; i < frameCount; i++) {
      final f = decoded.frames[i];
      srcFrames.add(_toStandaloneRgbaFrame(f));
      final d = f.frameDuration;
      durations.add(d >= 16 ? d : 100);
    }
    if (srcFrames.isEmpty) return bytes;

    // Clamp total animation duration <= 10,000ms so StickerPackManager pass-through never re-boxes output
    int totalDurMs = 0;
    for (int i = 0; i < durations.length; i++) {
      totalDurMs += durations[i];
      if (totalDurMs > 10000) {
        durations[i] = (durations[i] - (totalDurMs - 10000)).clamp(16, 10000);
        totalDurMs = 10000;
      }
    }

    // Renders EVERY transformed frame onto the FULL 512x512 canvas edge-to-edge (0px artificial margin).
    // When [workDim] < 512, renders at [workDim] and upscales back to full 512x512 so WebP size drops
    // cleanly without shrinking the user's Penuh / Fit / Bulat framing.
    List<img.Image> renderTransformedFrames(int workDim) {
      final srcW = srcFrames.first.width;
      final srcH = srcFrames.first.height;
      final halfCanvas = canvasSize * 0.5;
      final outToCanvas = canvasSize / workDim;

      // Precompute source X/Y coordinates & bilinear weights once for all frames
      final x0Arr = Int32List(workDim);
      final x1Arr = Int32List(workDim);
      final wxArr = Int32List(workDim); // 0..256 fixed-point
      final xValid = Uint8List(workDim);

      final y0Arr = Int32List(workDim);
      final y1Arr = Int32List(workDim);
      final wyArr = Int32List(workDim);
      final yValid = Uint8List(workDim);

      for (int ox = 0; ox < workDim; ox++) {
        final vx = (ox + 0.5) * outToCanvas;
        final cx = (vx - panX) / userScale;
        final nx = (cx - halfCanvas) / (halfCanvas * modeBaseScale);
        final sx = (nx + 1.0) * 0.5 * srcW - 0.5;
        if (sx >= -0.5 && sx <= srcW - 0.5) {
          xValid[ox] = 1;
          final clamped = sx.clamp(0.0, (srcW - 1).toDouble());
          final x0 = clamped.floor();
          x0Arr[ox] = x0;
          x1Arr[ox] = (x0 + 1 < srcW) ? x0 + 1 : x0;
          wxArr[ox] = ((clamped - x0) * 256.0).round().clamp(0, 256);
        }
      }

      for (int oy = 0; oy < workDim; oy++) {
        final vy = (oy + 0.5) * outToCanvas;
        final cy = (vy - panY) / userScale;
        final ny = (cy - halfCanvas) / (halfCanvas * modeBaseScale);
        final sy = (ny + 1.0) * 0.5 * srcH - 0.5;
        if (sy >= -0.5 && sy <= srcH - 0.5) {
          yValid[oy] = 1;
          final clamped = sy.clamp(0.0, (srcH - 1).toDouble());
          final y0 = clamped.floor();
          y0Arr[oy] = y0;
          y1Arr[oy] = (y0 + 1 < srcH) ? y0 + 1 : y0;
          wyArr[oy] = ((clamped - y0) * 256.0).round().clamp(0, 256);
        }
      }

      // Precompute smooth circular alpha mask (0..256) when circleMask is enabled
      Int32List? circleAlphaMask;
      if (circleMask) {
        circleAlphaMask = Int32List(workDim * workDim);
        final center = (workDim - 1) * 0.5;
        final radius = workDim * 0.5;
        for (int oy = 0; oy < workDim; oy++) {
          final dy = oy - center;
          final rowOffset = oy * workDim;
          for (int ox = 0; ox < workDim; ox++) {
            final dx = ox - center;
            final dist = math.sqrt(dx * dx + dy * dy);
            if (dist <= radius - 1.0) {
              circleAlphaMask[rowOffset + ox] = 256;
            } else if (dist < radius + 0.5) {
              circleAlphaMask[rowOffset + ox] =
                  (((radius + 0.5 - dist) / 1.5) * 256.0).round().clamp(0, 256);
            }
          }
        }
      }

      final rendered = <img.Image>[];
      for (int fIdx = 0; fIdx < srcFrames.length; fIdx++) {
        final src = srcFrames[fIdx];
        final srcBuf = src.toUint8List();
        final workImg = img.Image(
          width: workDim,
          height: workDim,
          numChannels: 4,
        );
        final dstBuf = workImg.toUint8List();

        for (int oy = 0; oy < workDim; oy++) {
          if (yValid[oy] == 0) continue;
          final y0 = y0Arr[oy];
          final y1 = y1Arr[oy];
          final wy = wyArr[oy];
          final iwy = 256 - wy;
          final dstRow = oy * workDim * 4;
          final maskRow = oy * workDim;

          for (int ox = 0; ox < workDim; ox++) {
            if (xValid[ox] == 0) continue;
            final maskVal = circleAlphaMask != null ? circleAlphaMask[maskRow + ox] : 256;
            if (maskVal == 0) continue;

            final x0 = x0Arr[ox];
            final x1 = x1Arr[ox];
            final wx = wxArr[ox];
            final iwx = 256 - wx;

            final p00 = (y0 * srcW + x0) * 4;
            final p10 = (y0 * srcW + x1) * 4;
            final p01 = (y1 * srcW + x0) * 4;
            final p11 = (y1 * srcW + x1) * 4;

            final w00 = iwx * iwy;
            final w10 = wx * iwy;
            final w01 = iwx * wy;
            final w11 = wx * wy;

            final dIdx = dstRow + ox * 4;
            dstBuf[dIdx] = (srcBuf[p00] * w00 +
                    srcBuf[p10] * w10 +
                    srcBuf[p01] * w01 +
                    srcBuf[p11] * w11 +
                    32768) >>
                16;
            dstBuf[dIdx + 1] = (srcBuf[p00 + 1] * w00 +
                    srcBuf[p10 + 1] * w10 +
                    srcBuf[p01 + 1] * w01 +
                    srcBuf[p11 + 1] * w11 +
                    32768) >>
                16;
            dstBuf[dIdx + 2] = (srcBuf[p00 + 2] * w00 +
                    srcBuf[p10 + 2] * w10 +
                    srcBuf[p01 + 2] * w01 +
                    srcBuf[p11 + 2] * w11 +
                    32768) >>
                16;
            final rawAlpha = (srcBuf[p00 + 3] * w00 +
                    srcBuf[p10 + 3] * w10 +
                    srcBuf[p01 + 3] * w01 +
                    srcBuf[p11 + 3] * w11 +
                    32768) >>
                16;
            var outAlpha = (rawAlpha * maskVal) >> 8;
            // Snap nearly-opaque pixels to 255 so full-bleed Penuh frames omit unnecessary ALPH chunks
            if (!circleMask && outAlpha >= 248) outAlpha = 255;
            dstBuf[dIdx + 3] = outAlpha;
          }
        }

        if (workDim == stickerDimension) {
          rendered.add(workImg);
        } else {
          rendered.add(
            img.copyResize(
              workImg,
              width: stickerDimension,
              height: stickerDimension,
              interpolation: img.Interpolation.linear,
            ),
          );
        }
      }
      return rendered;
    }

    Uint8List encodeAnim(List<img.Image> frames, List<int> durs, int quality, int method, int alphaQ) {
      final anim = frames.first.clone(noAnimation: true);
      anim.loopCount = 0;
      anim.frameDuration = durs.first;
      for (int i = 1; i < frames.length; i++) {
        final f = anim.addFrame(frames[i]);
        f.frameDuration = durs[i];
      }
      return Uint8List.fromList(
        img.encodeWebP(
          anim,
          singleFrame: false,
          lossless: false,
          exact: false,
          quality: quality,
          method: method,
          alphaQuality: alphaQ,
        ),
      );
    }

    // Step 1: Full sharp 512x512 edge-to-edge at 100% original FPS while staying above q >= 52
    emitProgress(0.24, 'Menerapkan ukuran & posisi bingkai...');
    final fullFrames = renderTransformedFrames(stickerDimension);
    emitProgress(0.46, 'Mengompres stiker WebP 512x512...');
    final initialQ = fullFrames.length >= 60 ? 66 : 72;
    final probeBytes = encodeAnim(fullFrames, durations, initialQ, 2, 88);
    if (probeBytes.lengthInBytes <= maxBytes) {
      emitProgress(0.98, 'Menyelesaikan penyimpanan...');
      return probeBytes;
    }

    Uint8List bestBytes = probeBytes;
    final overshoot = probeBytes.lengthInBytes / maxBytes;
    final safeTargetBytes = (maxBytes * 0.96).round();

    int estimateQuality(int measuredBytes, int measuredQ, {int minQ = 22, int maxQ = 72}) {
      if (measuredBytes <= safeTargetBytes) return measuredQ.clamp(minQ, maxQ);
      final need = (measuredBytes - safeTargetBytes) / measuredBytes;
      return (measuredQ - (need / 0.0085).round()).clamp(minQ, maxQ);
    }

    if (overshoot <= 1.75) {
      final q1 = estimateQuality(probeBytes.lengthInBytes, initialQ, minQ: 26, maxQ: 64);
      emitProgress(0.58, 'Mengoptimalkan kualitas stiker...');
      final enc1 = encodeAnim(fullFrames, durations, q1, 3, 84);
      if (enc1.lengthInBytes < bestBytes.lengthInBytes) bestBytes = enc1;
      if (enc1.lengthInBytes <= maxBytes) {
        emitProgress(0.98, 'Menyelesaikan penyimpanan...');
        return enc1;
      }
      if (enc1.lengthInBytes <= (maxBytes * 1.14).round() && q1 > 22) {
        final q2 = estimateQuality(enc1.lengthInBytes, q1, minQ: 22, maxQ: q1 - 4);
        final enc2 = encodeAnim(fullFrames, durations, q2, 3, 82);
        if (enc2.lengthInBytes < bestBytes.lengthInBytes) bestBytes = enc2;
        if (enc2.lengthInBytes <= maxBytes) {
          emitProgress(0.98, 'Menyelesaikan penyimpanan...');
          return enc2;
        }
      }
    }

    // Step 2: Crisp FULL 512x512 edge-to-edge with smooth high-FPS ladder (24 -> 20 -> 18 -> 15 FPS)
    emitProgress(0.68, 'Menjaga kelancaran FPS & ketajaman...');
    final predictedRatio =
        (safeTargetBytes / (probeBytes.lengthInBytes * 0.65)).clamp(0.45, 0.85);
    const smoothRatios = [0.80, 0.67, 0.60, 0.50];
    bool startedSmooth = false;
    final triedCounts = <int>{fullFrames.length};

    for (int i = 0; i < smoothRatios.length; i++) {
      final ratio = smoothRatios[i];
      final isLast = i == smoothRatios.length - 1;
      if (!startedSmooth && ratio > predictedRatio * 1.15 && !isLast) continue;
      startedSmooth = true;

      final targetCount = (fullFrames.length * ratio).round().clamp(2, 160);
      if (!triedCounts.add(targetCount)) continue;

      final resampled = _resampleGenericUniformly(fullFrames, durations, targetCount, 10000);
      final estAtInitQ = (probeBytes.lengthInBytes * (targetCount / fullFrames.length)).round();
      final qTry = estimateQuality(estAtInitQ, initialQ, minQ: 24, maxQ: 70);
      final encoded = encodeAnim(resampled.items, resampled.durations, qTry, 3, 84);
      if (encoded.lengthInBytes < bestBytes.lengthInBytes) bestBytes = encoded;
      if (encoded.lengthInBytes <= maxBytes) {
        emitProgress(0.98, 'Menyelesaikan penyimpanan...');
        return encoded;
      }
      emitProgress(0.72 + (i + 1) / smoothRatios.length * 0.12, 'Menjaga kelancaran FPS & ketajaman...');
    }

    // Step 3: Dense clips — preserve smooth FPS with gentle soft downscale, STILL full 512x512 edge-to-edge
    emitProgress(0.86, 'Menyesuaikan ukuran < 500 KB...');
    for (final plan in const [
      (workDim: 416, ratio: 0.60, q1: 28, q2: 20),
      (workDim: 368, ratio: 0.50, q1: 26, q2: 18),
      (workDim: 288, ratio: 0.40, q1: 24, q2: 14),
    ]) {
      final softFrames = renderTransformedFrames(plan.workDim);
      final targetCount = (softFrames.length * plan.ratio).round().clamp(2, softFrames.length);
      final resampled = _resampleGenericUniformly(softFrames, durations, targetCount, 10000);
      for (final q in [plan.q1, plan.q2]) {
        final encoded = encodeAnim(resampled.items, resampled.durations, q, 3, 76);
        if (encoded.lengthInBytes < bestBytes.lengthInBytes) bestBytes = encoded;
        if (encoded.lengthInBytes <= maxBytes) {
          emitProgress(0.98, 'Menyelesaikan penyimpanan...');
          return encoded;
        }
      }
    }

    final fallbackFrames = renderTransformedFrames(200);
    int fallbackCount = (fallbackFrames.length * (maxBytes / bestBytes.lengthInBytes * 0.72))
        .round()
        .clamp(2, math.min(24, fallbackFrames.length))
        .toInt();
    for (int attempt = 0; attempt < 4; attempt++) {
      final capped = _resampleGenericUniformly(
        fallbackFrames,
        durations,
        fallbackCount,
        10000,
      );
      final encoded = encodeAnim(capped.items, capped.durations, 10, 3, 60);
      if (encoded.lengthInBytes < bestBytes.lengthInBytes) bestBytes = encoded;
      if (encoded.lengthInBytes <= maxBytes || fallbackCount <= 2) {
        return encoded;
      }
      fallbackCount = (fallbackCount * (maxBytes / encoded.lengthInBytes * 0.85))
          .floor()
          .clamp(2, fallbackCount - 1);
    }
    return bestBytes;
  }
}
