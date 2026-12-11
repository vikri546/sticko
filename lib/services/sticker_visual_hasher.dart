import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;

/// Per-frame perceptual signature combining structure (pHash),
/// edge gradient (dHash), color distribution, and trimmed content geometry.
class FrameVisualSignature {
  final int pHash;
  final int dHash;
  final Float32List colorHistogram; // 27 bins (3x3x3 quantized RGB)
  final double meanR;
  final double meanG;
  final double meanB;
  final double aspectRatio;
  final bool isLowVariance;

  const FrameVisualSignature({
    required this.pHash,
    required this.dHash,
    required this.colorHistogram,
    required this.meanR,
    required this.meanG,
    required this.meanB,
    required this.aspectRatio,
    required this.isLowVariance,
  });
}

/// Complete offline visual fingerprint for a static or animated sticker.
class StickerVisualSignature {
  final List<FrameVisualSignature> frames;
  final bool isAnimated;

  const StickerVisualSignature({
    required this.frames,
    required this.isAnimated,
  });

  int get primaryPHash => frames.first.pHash;
  bool get isLowVariance => frames.first.isLowVariance;
}

/// Pure-Dart offline perceptual hashing & similarity engine for stickers.
///
/// Combines:
/// - Alpha compositing + content bounding-box auto-trim (handles Fit vs Full padding)
/// - 64-bit 2D-DCT pHash (robust to WebP recompression & resizing)
/// - 64-bit horizontal dHash (sharp on text/meme edges like Brat stickers)
/// - 27-bin RGB histogram + mean RGB (prevents color false-positives)
/// - Multi-keyframe sampling (start/mid/end) for animated WebP/GIF stickers
class StickerVisualHasher {
  static const int _dctSize = 32;
  static const int _dctLowFreq = 8;
  static const int _alphaThreshold = 16;
  static const int _neutralBg = 128;

  // Precomputed DCT-II cosine table: cos((2x + 1) * u * pi / (2 * 32))
  static final List<Float64List> _dctCosTable = _buildDctCosTable();

  static List<Float64List> _buildDctCosTable() {
    return List<Float64List>.generate(_dctLowFreq, (u) {
      final row = Float64List(_dctSize);
      final factor = (u * math.pi) / (2.0 * _dctSize);
      for (int x = 0; x < _dctSize; x++) {
        row[x] = math.cos((2 * x + 1) * factor);
      }
      return row;
    });
  }

  /// Extracts a [StickerVisualSignature] from raw image bytes (WebP, PNG, JPEG, GIF).
  /// Returns null if the bytes cannot be decoded as a valid image.
  static StickerVisualSignature? computeFromBytes(Uint8List bytes) {
    if (bytes.isEmpty) return null;

    try {
      final extractedFrames = _extractKeyframes(bytes);
      if (extractedFrames == null || extractedFrames.isEmpty) return null;

      final signatures = <FrameVisualSignature>[];
      for (final frame in extractedFrames) {
        signatures.add(_computeFrameSignature(frame));
      }

      return StickerVisualSignature(
        frames: signatures,
        isAnimated: signatures.length > 1,
      );
    } catch (_) {
      return null;
    }
  }

  static bool _isWebP(Uint8List bytes) {
    return bytes.length >= 12 &&
        bytes[0] == 0x52 && // R
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x46 && // F
        bytes[8] == 0x57 && // W
        bytes[9] == 0x45 && // E
        bytes[10] == 0x42 && // B
        bytes[11] == 0x50; // P
  }

  /// Decodes 1 frame for static images, or up to 3 keyframes (first/mid/last) for animations.
  static List<img.Image>? _extractKeyframes(Uint8List bytes) {
    if (_isWebP(bytes)) {
      final decoder = img.WebPDecoder();
      final info = decoder.startDecode(bytes);
      if (info != null) {
        final totalFrames = decoder.numFrames();
        if (totalFrames <= 1) {
          final frame = decoder.decodeFrame(0);
          return frame != null ? [frame] : null;
        }

        final indices = _selectKeyframeIndices(totalFrames);
        final frames = <img.Image>[];
        for (final idx in indices) {
          final frame = decoder.decodeFrame(idx);
          if (frame != null) frames.add(frame);
        }
        return frames.isNotEmpty ? frames : null;
      }
    }

    final decoded = img.decodeImage(bytes);
    if (decoded == null) return null;

    final totalFrames = decoded.numFrames;
    if (totalFrames <= 1) {
      return [decoded];
    }

    final indices = _selectKeyframeIndices(totalFrames);
    final frames = <img.Image>[];
    for (final idx in indices) {
      frames.add(decoded.getFrame(idx));
    }
    return frames;
  }

  static List<int> _selectKeyframeIndices(int totalFrames) {
    if (totalFrames <= 1) return const [0];
    if (totalFrames == 2) return const [0, 1];
    return [0, totalFrames ~/ 2, totalFrames - 1];
  }

  static FrameVisualSignature _computeFrameSignature(img.Image source) {
    final trimmed = _trimTransparentBounds(source);
    final aspectRatio = trimmed.height > 0
        ? trimmed.width / trimmed.height
        : 1.0;

    // Resize to 32x32 once for pHash + color signature.
    final resized32 = img.copyResize(
      trimmed,
      width: _dctSize,
      height: _dctSize,
      interpolation: img.Interpolation.average,
    );

    final luminance = Float64List(_dctSize * _dctSize);
    final colorHist = Float32List(27);
    double sumR = 0;
    double sumG = 0;
    double sumB = 0;
    int visiblePixels = 0;
    double minLum = 255.0;
    double maxLum = 0.0;

    for (int y = 0; y < _dctSize; y++) {
      final rowOffset = y * _dctSize;
      for (int x = 0; x < _dctSize; x++) {
        final pixel = resized32.getPixel(x, y);
        final r = pixel.r.toInt();
        final g = pixel.g.toInt();
        final b = pixel.b.toInt();
        final a = pixel.a.toInt();

        // Composite onto neutral gray background for consistent grayscale hashing.
        final compR = a >= 255 ? r : (r * a + _neutralBg * (255 - a)) ~/ 255;
        final compG = a >= 255 ? g : (g * a + _neutralBg * (255 - a)) ~/ 255;
        final compB = a >= 255 ? b : (b * a + _neutralBg * (255 - a)) ~/ 255;

        final lum = 0.299 * compR + 0.587 * compG + 0.114 * compB;
        luminance[rowOffset + x] = lum;
        if (lum < minLum) minLum = lum;
        if (lum > maxLum) maxLum = lum;

        if (a > _alphaThreshold) {
          final rBin = (r * 3) >> 8; // 0..2
          final gBin = (g * 3) >> 8;
          final bBin = (b * 3) >> 8;
          colorHist[rBin * 9 + gBin * 3 + bBin] += 1.0;
          sumR += r;
          sumG += g;
          sumB += b;
          visiblePixels++;
        }
      }
    }

    if (visiblePixels > 0) {
      final inv = 1.0 / visiblePixels;
      for (int i = 0; i < colorHist.length; i++) {
        colorHist[i] *= inv;
      }
      sumR = (sumR * inv) / 255.0;
      sumG = (sumG * inv) / 255.0;
      sumB = (sumB * inv) / 255.0;
    } else {
      // Fully transparent fallback
      colorHist[13] = 1.0;
      sumR = 0.5;
      sumG = 0.5;
      sumB = 0.5;
    }

    final isLowVariance = (maxLum - minLum) < 3.0;
    final pHash = _computePHashFromLuminance(luminance);
    final dHash = _computeDHash(trimmed);

    return FrameVisualSignature(
      pHash: pHash,
      dHash: dHash,
      colorHistogram: colorHist,
      meanR: sumR,
      meanG: sumG,
      meanB: sumB,
      aspectRatio: aspectRatio,
      isLowVariance: isLowVariance,
    );
  }

  /// Auto-trims empty transparent padding around the sticker content.
  static img.Image _trimTransparentBounds(img.Image source) {
    final w = source.width;
    final h = source.height;
    if (w <= 4 || h <= 4) return source;

    int minX = w;
    int minY = h;
    int maxX = -1;
    int maxY = -1;

    // Step by 2 for large images to keep trimming very fast while staying accurate.
    final step = (w >= 128 && h >= 128) ? 2 : 1;

    for (int y = 0; y < h; y += step) {
      for (int x = 0; x < w; x += step) {
        if (source.getPixel(x, y).a > _alphaThreshold) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }

    if (maxX <= minX || maxY <= minY) return source;

    final cropX = math.max(0, minX - step);
    final cropY = math.max(0, minY - step);
    final cropW = math.min(w - cropX, (maxX - cropX) + step + 1);
    final cropH = math.min(h - cropY, (maxY - cropY) + step + 1);

    if (cropW < 4 || cropH < 4) return source;
    if (cropX == 0 && cropY == 0 && cropW == w && cropH == h) return source;

    return img.copyCrop(
      source,
      x: cropX,
      y: cropY,
      width: cropW,
      height: cropH,
    );
  }

  /// Computes 64-bit perceptual hash from top-left 8x8 2D-DCT coefficients.
  static int _computePHashFromLuminance(Float64List lum) {
    // Pass 1: 1D DCT along rows (only first 8 frequencies needed).
    final rowDct = Float64List(_dctSize * _dctLowFreq);
    for (int y = 0; y < _dctSize; y++) {
      final lumRow = y * _dctSize;
      final outRow = y * _dctLowFreq;
      for (int u = 0; u < _dctLowFreq; u++) {
        final cosRow = _dctCosTable[u];
        double sum = 0.0;
        for (int x = 0; x < _dctSize; x++) {
          sum += lum[lumRow + x] * cosRow[x];
        }
        rowDct[outRow + u] = sum;
      }
    }

    // Pass 2: 1D DCT along columns for the 8x8 low-frequency block.
    final coeffs = Float64List(_dctLowFreq * _dctLowFreq);
    for (int v = 0; v < _dctLowFreq; v++) {
      final cosCol = _dctCosTable[v];
      for (int u = 0; u < _dctLowFreq; u++) {
        double sum = 0.0;
        for (int y = 0; y < _dctSize; y++) {
          sum += rowDct[y * _dctLowFreq + u] * cosCol[y];
        }
        coeffs[v * _dctLowFreq + u] = sum;
      }
    }

    // Compute median of the 63 AC coefficients (excluding DC at index 0).
    final acValues = List<double>.generate(63, (i) => coeffs[i + 1])..sort();
    final median = acValues[31];

    int hash = 0;
    for (int i = 1; i < 64; i++) {
      if (coeffs[i] > median) {
        hash |= (1 << i);
      }
    }
    return hash;
  }

  /// Computes 64-bit horizontal difference hash (9x8 luminance comparison).
  static int _computeDHash(img.Image trimmed) {
    final small = img.copyResize(
      trimmed,
      width: 9,
      height: 8,
      interpolation: img.Interpolation.average,
    );

    int hash = 0;
    int bitIndex = 0;
    for (int y = 0; y < 8; y++) {
      double prevLum = _compositedLuminance(small.getPixel(0, y));
      for (int x = 1; x < 9; x++) {
        final curLum = _compositedLuminance(small.getPixel(x, y));
        if (prevLum < curLum) {
          hash |= (1 << bitIndex);
        }
        prevLum = curLum;
        bitIndex++;
      }
    }
    return hash;
  }

  static double _compositedLuminance(img.Pixel pixel) {
    final r = pixel.r.toInt();
    final g = pixel.g.toInt();
    final b = pixel.b.toInt();
    final a = pixel.a.toInt();
    final compR = a >= 255 ? r : (r * a + _neutralBg * (255 - a)) ~/ 255;
    final compG = a >= 255 ? g : (g * a + _neutralBg * (255 - a)) ~/ 255;
    final compB = a >= 255 ? b : (b * a + _neutralBg * (255 - a)) ~/ 255;
    return 0.299 * compR + 0.587 * compG + 0.114 * compB;
  }

  /// Computes Hamming distance between two 64-bit integer hashes.
  static int hammingDistance64(int a, int b) {
    int diff = a ^ b;
    int count = 0;
    while (diff != 0) {
      diff &= diff - 1;
      count++;
    }
    return count;
  }

  /// Computes visual similarity score in [0.0, 1.0] between two sticker signatures.
  static double compareSignatures(
    StickerVisualSignature a,
    StickerVisualSignature b,
  ) {
    // Do not treat static and animated stickers as visual duplicates of each other.
    if (a.isAnimated != b.isAnimated) return 0.0;

    final frameCount = math.min(a.frames.length, b.frames.length);
    if (frameCount == 0) return 0.0;

    double total = 0.0;
    for (int i = 0; i < frameCount; i++) {
      total += compareFrames(a.frames[i], b.frames[i]);
    }
    return (total / frameCount).clamp(0.0, 1.0);
  }

  /// Computes similarity in [0.0, 1.0] between two individual frames.
  static double compareFrames(FrameVisualSignature a, FrameVisualSignature b) {
    final histSim = _histogramIntersection(a.colorHistogram, b.colorHistogram);
    final dr = a.meanR - b.meanR;
    final dg = a.meanG - b.meanG;
    final db = a.meanB - b.meanB;
    final meanDist = math.sqrt((dr * dr + dg * dg + db * db) / 3.0);
    final meanColorSim = (1.0 - meanDist).clamp(0.0, 1.0);
    final colorSim = 0.65 * histSim + 0.35 * meanColorSim;

    final maxAr = math.max(a.aspectRatio, b.aspectRatio);
    final minAr = math.min(a.aspectRatio, b.aspectRatio);
    final arRatio = maxAr > 0 ? (minAr / maxAr) : 1.0;

    // Solid / flat-color stickers have near-zero DCT & gradient energy,
    // so color + geometry must decide similarity to avoid false positives.
    if (a.isLowVariance || b.isLowVariance) {
      if (a.isLowVariance && b.isLowVariance) {
        return (colorSim * (0.75 + 0.25 * arRatio)).clamp(0.0, 1.0);
      }
      return math.min(0.55, colorSim * 0.6);
    }

    final pSim = 1.0 - (hammingDistance64(a.pHash, b.pHash) / 64.0);
    final dSim = 1.0 - (hammingDistance64(a.dHash, b.dHash) / 64.0);

    double score = 0.45 * pSim + 0.35 * dSim + 0.20 * colorSim;

    // Color mismatch guard (e.g., same silhouette in red vs blue).
    if (colorSim < 0.50) {
      score *= 0.55 + 0.90 * colorSim;
    }

    // Content aspect ratio guard.
    if (arRatio < 0.72) {
      score *= 0.65 + 0.35 * arRatio;
    }

    return score.clamp(0.0, 1.0);
  }

  static double _histogramIntersection(Float32List a, Float32List b) {
    double sum = 0.0;
    for (int i = 0; i < a.length; i++) {
      sum += a[i] < b[i] ? a[i] : b[i];
    }
    return sum.clamp(0.0, 1.0);
  }
}

class _BkNode {
  final int hash;
  final List<int> itemIndices;
  final Map<int, _BkNode> children = {};

  _BkNode(this.hash, int firstIndex) : itemIndices = [firstIndex];
}

/// Burkhard-Keller Tree for fast nearest-neighbor perceptual hash lookup
/// using 64-bit Hamming distance.
class PhashBkTree {
  _BkNode? _root;

  void insert(int hash, int itemIndex) {
    if (_root == null) {
      _root = _BkNode(hash, itemIndex);
      return;
    }

    _BkNode current = _root!;
    while (true) {
      final dist = StickerVisualHasher.hammingDistance64(hash, current.hash);
      if (dist == 0) {
        current.itemIndices.add(itemIndex);
        return;
      }
      final next = current.children[dist];
      if (next == null) {
        current.children[dist] = _BkNode(hash, itemIndex);
        return;
      }
      current = next;
    }
  }

  /// Returns all item indices whose pHash is within [maxDistance] of [hash].
  List<int> search(int hash, int maxDistance) {
    final results = <int>[];
    if (_root == null) return results;

    final stack = <_BkNode>[_root!];
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      final dist = StickerVisualHasher.hammingDistance64(hash, node.hash);
      if (dist <= maxDistance) {
        results.addAll(node.itemIndices);
      }

      final minD = dist - maxDistance;
      final maxD = dist + maxDistance;
      for (final entry in node.children.entries) {
        if (entry.key >= minD && entry.key <= maxD) {
          stack.add(entry.value);
        }
      }
    }
    return results;
  }
}
