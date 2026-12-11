import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Uint8List makeFramePng(int seed) {
    final frame = img.Image(width: 64, height: 64, numChannels: 4);
    img.fill(
      frame,
      color: img.ColorRgba8(
        (seed * 17) % 255,
        (seed * 31) % 255,
        (seed * 47) % 255,
        255,
      ),
    );
    img.fillRect(
      frame,
      x1: (seed * 3) % 40,
      y1: 12,
      x2: ((seed * 3) % 40) + 18,
      y2: 48,
      color: img.ColorRgba8(255, 255, 255, 255),
    );
    return Uint8List.fromList(img.encodePng(frame));
  }

  test('StickerImageProcessor preserves 14.5s animation without 10s clipping and stays <= 500 KB', () async {
    expect(StickerImageProcessor.maxAnimatedDurationSeconds, equals(15));
    expect(StickerImageProcessor.maxAnimatedDurationMs, equals(15000));

    // 145 frames x 100ms = 14,500 ms (14.5s)
    final frames = List<Uint8List>.generate(145, makeFramePng);
    final durations = List<int>.filled(145, 100);

    final result = await StickerImageProcessor.processAnimatedToStickerWebp(
      frames: frames,
      frameDurations: durations,
    );

    expect(result.width, equals(512));
    expect(result.height, equals(512));
    expect(result.byteSize, lessThanOrEqualTo(StickerImageProcessor.maxAnimatedFileSizeBytes));

    final decoded = img.decodeWebP(result.webpBytes);
    expect(decoded, isNotNull);
    final totalMs = decoded!.frames.fold<int>(0, (sum, f) => sum + f.frameDuration);
    // Must retain the full ~14.5s duration (well above old 10,000 ms cap) and <= 15,000 ms
    expect(totalMs, greaterThanOrEqualTo(14000));
    expect(totalMs, lessThanOrEqualTo(15000));

    // Fast header duration reader matches decoded frame durations
    final headerMs = StickerImageProcessor.readAnimatedWebpDurationMs(result.webpBytes);
    expect(headerMs, equals(totalMs));

    // Lossless ANMF time-fit to 9,900 ms preserves exact byte length and all frames
    final fittedBytes = StickerImageProcessor.scaleAnimatedWebpDuration(
      result.webpBytes,
      targetMaxDurationMs: 9900,
    );
    expect(fittedBytes.lengthInBytes, equals(result.webpBytes.lengthInBytes));
    final fittedHeaderMs = StickerImageProcessor.readAnimatedWebpDurationMs(fittedBytes);
    expect(fittedHeaderMs, lessThanOrEqualTo(9900));
    expect(fittedHeaderMs, greaterThanOrEqualTo(9500));

    final fittedDecoded = img.decodeWebP(fittedBytes);
    expect(fittedDecoded, isNotNull);
    expect(fittedDecoded!.numFrames, equals(decoded.numFrames));
  });

  test('AudioStickerBridgeItem allows durationMs up to 15,000 ms in payload', () {
    final item = AudioStickerBridgeItem(
      webpBytes: Uint8List.fromList([1, 2, 3]),
      audioBytes: Uint8List.fromList([4, 5, 6]),
      audioExt: 'm4a',
      durationMs: 14800,
    );
    final json = item.toJson();
    expect(json['durationMs'], equals(14800));

    final clamped = AudioStickerBridgeItem(
      webpBytes: Uint8List.fromList([1, 2, 3]),
      audioBytes: Uint8List.fromList([4, 5, 6]),
      audioExt: 'm4a',
      durationMs: 22000,
    );
    expect(clamped.toJson()['durationMs'], equals(15000));
  });
}
