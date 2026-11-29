import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sticker_flutter/services/processing_eta_estimator.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/ui/widgets/add_sticker_sheet.dart';

Uint8List _makeSolidPngFrame(int w, int h, int r, int g, int b) {
  final image = img.Image(width: w, height: h, numChannels: 4);
  img.fill(image, color: img.ColorRgba8(r, g, b, 255));
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  group('ProcessingEtaEstimator (EWMA + Monotonic Realtime Countdown)', () {
    test('calibrates cold-start duration by sticker workload (static < gif < audio)', () {
      final staticSec = ProcessingEtaEstimator.estimateInitialSeconds(
        kind: StickerProcessingKind.staticSticker,
        itemCount: 1,
        totalBytes: 300 * 1024,
      );
      final gifSec = ProcessingEtaEstimator.estimateInitialSeconds(
        kind: StickerProcessingKind.gifSticker,
        itemCount: 1,
        totalBytes: 1500 * 1024,
      );
      final audioSec = ProcessingEtaEstimator.estimateInitialSeconds(
        kind: StickerProcessingKind.audioVideoSticker,
        itemCount: 1,
        totalBytes: 4 * 1024 * 1024,
      );

      expect(staticSec, greaterThanOrEqualTo(2.0));
      expect(gifSec, greaterThan(staticSec));
      expect(audioSec, greaterThan(gifSec));
    });

    test('counts down every second in real time and updates minute buckets smoothly', () {
      var elapsed = Duration.zero;
      final estimator = ProcessingEtaEstimator(clock: () => elapsed);

      // 14 videos x ~3MB -> ~280s (~4m 40s -> "Kurang dari 5 menit")
      estimator.start(
        kind: StickerProcessingKind.audioVideoSticker,
        itemCount: 14,
        totalBytes: 42 * 1024 * 1024,
        initialStage: 'Mengekstrak frame & trek audio video...',
      );

      final s0 = estimator.snapshot();
      expect(s0.remainingSeconds, inInclusiveRange(241, 300));
      expect(s0.bucketLabel, 'Kurang dari 5 menit');
      expect(s0.remainingLabel, contains('Tersisa 4 menit'));
      expect(s0.countdownClock, startsWith('04:'));

      // Every second ticks down strictly by 1 second
      elapsed += const Duration(seconds: 1);
      final s1 = estimator.snapshot();
      expect(s1.remainingSeconds, s0.remainingSeconds - 1);
      expect(s1.elapsedSeconds, 1);

      elapsed += const Duration(seconds: 1);
      final s2 = estimator.snapshot();
      expect(s2.remainingSeconds, s1.remainingSeconds - 1);
      expect(s2.elapsedSeconds, 2);

      // Crossing below 4 minutes updates bucket to "Kurang dari 4 menit"
      elapsed += Duration(seconds: s2.remainingSeconds - 220);
      final s3 = estimator.snapshot();
      expect(s3.remainingSeconds, 220);
      expect(s3.bucketLabel, 'Kurang dari 4 menit');
      expect(s3.countdownClock, '03:40');

      // Crossing below 1 minute updates bucket to "Kurang dari 1 menit"
      elapsed += const Duration(seconds: 175);
      final s4 = estimator.snapshot();
      expect(s4.remainingSeconds, 45);
      expect(s4.bucketLabel, 'Kurang dari 1 menit');
      expect(s4.remainingLabel, 'Tersisa 45 detik');
      expect(s4.countdownClock, '00:45');
    });

    test('adapts dynamically via EWMA when actual processing finishes faster and stays monotonic', () {
      var elapsed = Duration.zero;
      final estimator = ProcessingEtaEstimator(clock: () => elapsed);
      estimator.start(
        kind: StickerProcessingKind.audioVideoSticker,
        itemCount: 2,
        totalBytes: 10 * 1024 * 1024,
      );

      final startSnap = estimator.snapshot();
      final initialRem = startSnap.remainingSeconds;
      expect(initialRem, greaterThan(30));

      // Device processes 50% in just 4 seconds (much faster than initial estimate)
      elapsed += const Duration(seconds: 4);
      estimator.reportProgress(0.50, stageLabel: 'Mengompres animasi WebP...');
      final fastSnap = estimator.snapshot();

      // Remaining time drops substantially below pure wall-clock subtraction (initialRem - 4)
      expect(fastSnap.remainingSeconds, lessThan(initialRem - 6));
      expect(fastSnap.progress, greaterThanOrEqualTo(0.50));
      expect(fastSnap.progress, lessThanOrEqualTo(0.95));

      // Progress never moves backwards even if lower progress is erroneously reported
      estimator.reportProgress(0.30);
      final afterOutOfOrder = estimator.snapshot();
      expect(afterOutOfOrder.progress, greaterThanOrEqualTo(fastSnap.progress));
    });

    test('triggers asymptotic almost-done guardrail instead of freezing at 0 seconds', () {
      var elapsed = Duration.zero;
      final estimator = ProcessingEtaEstimator(clock: () => elapsed);
      estimator.start(
        kind: StickerProcessingKind.staticSticker,
        itemCount: 1,
      );

      // Advance well past initial estimate without calling complete()
      elapsed += const Duration(seconds: 25);
      final stallSnap = estimator.snapshot();
      expect(stallSnap.isAlmostDone, isTrue);
      expect(stallSnap.remainingSeconds, 0);
      expect(stallSnap.bucketLabel, 'Hampir selesai');
      expect(stallSnap.remainingLabel, contains('Hampir selesai'));
      expect(stallSnap.progress, lessThanOrEqualTo(0.95));
      expect(stallSnap.elapsedSeconds, 25);

      estimator.complete();
      final doneSnap = estimator.snapshot();
      expect(doneSnap.progress, 1.0);
      expect(doneSnap.isAlmostDone, isFalse);
    });
  });

  group('StickerImageProcessor progress streaming', () {
    test('streams monotonic progress events from animated WebP encode & transform isolates', () async {
      final frames = [
        _makeSolidPngFrame(160, 120, 220, 40, 40),
        _makeSolidPngFrame(160, 120, 40, 180, 90),
        _makeSolidPngFrame(160, 120, 40, 90, 220),
      ];

      final encodeProgress = <double>[];
      final processed = await StickerImageProcessor.processAnimatedToStickerWebp(
        frames: frames,
        frameDurationMs: 120,
        displayBox: 512,
        onProgress: (p, _) => encodeProgress.add(p),
      );

      expect(processed.width, 512);
      expect(processed.height, 512);
      expect(encodeProgress, isNotEmpty);
      for (int i = 1; i < encodeProgress.length; i++) {
        expect(encodeProgress[i], greaterThanOrEqualTo(encodeProgress[i - 1]));
      }

      final transformProgress = <double>[];
      final transformed = await StickerImageProcessor.transformAnimatedStickerWebp(
        webpBytes: processed.webpBytes,
        userScale: 1.0,
        panX: 0.0,
        panY: 0.0,
        canvasSize: 240.0,
        modeBaseScale: 1.25,
        onProgress: (p, _) => transformProgress.add(p),
      );

      expect(transformed, isNotEmpty);
      expect(transformProgress, isNotEmpty);
      for (int i = 1; i < transformProgress.length; i++) {
        expect(transformProgress[i], greaterThanOrEqualTo(transformProgress[i - 1]));
      }
    });
  });

  group('StickerProcessingEtaPanel Widget (Realtime Countdown UI)', () {
    testWidgets('updates remaining time every second in real time without overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var elapsed = Duration.zero;
      final estimator = ProcessingEtaEstimator(clock: () => elapsed);
      estimator.start(
        kind: StickerProcessingKind.audioVideoSticker,
        itemCount: 14,
        totalBytes: 42 * 1024 * 1024,
        initialStage: 'Mengekstrak frame & trek audio video...',
      );

      Timer? ticker;
      StateSetter? triggerRebuild;
      addTearDown(() => ticker?.cancel());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: StatefulBuilder(
                builder: (context, setState) {
                  triggerRebuild = setState;
                  return StickerProcessingEtaPanel(
                    snapshot: estimator.snapshot(),
                    title: 'Memproses 14 berkas video bersuara...',
                    subtitle: estimator.snapshot().stageLabel,
                    accentColor: const Color(0xFFF09A06),
                    compact: false,
                  );
                },
              ),
            ),
          ),
        ),
      );

      ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        elapsed += const Duration(seconds: 1);
        triggerRebuild?.call(() {});
      });

      final initialClockWidget =
          tester.widget<Text>(find.byKey(const Key('processing_eta_clock_text')));
      final initialClock = initialClockWidget.data!;
      expect(find.byKey(const Key('processing_eta_card')), findsOneWidget);
      expect(find.text('tersisa'), findsOneWidget);
      expect(initialClock, startsWith('04:'));

      // Advance 1 second -> clock decrements in real time
      await tester.pump(const Duration(seconds: 1));
      final after1sClock =
          tester.widget<Text>(find.byKey(const Key('processing_eta_clock_text'))).data!;
      expect(after1sClock, isNot(equals(initialClock)));

      // Advance another second -> clock keeps decreasing
      await tester.pump(const Duration(seconds: 1));
      final after2sClock =
          tester.widget<Text>(find.byKey(const Key('processing_eta_clock_text'))).data!;
      expect(after2sClock, isNot(equals(after1sClock)));

      ticker.cancel();
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('renders minimal compact time pill and almost-done state cleanly on narrow viewport', (tester) async {
      tester.view.physicalSize = const Size(340, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const snap = ProcessingEtaSnapshot(
        progress: 0.42,
        remainingSeconds: 18,
        elapsedSeconds: 12,
        isAlmostDone: false,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: StickerProcessingEtaPanel(
                snapshot: snap,
                accentColor: Color(0xFF00A884),
                compact: true,
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('processing_eta_card')), findsOneWidget);
      expect(find.text('00:18'), findsOneWidget);
      expect(find.text('tersisa'), findsOneWidget);

      // Almost-done fallback stays clean without showing 00:00
      const almostDoneSnap = ProcessingEtaSnapshot(
        progress: 0.95,
        remainingSeconds: 0,
        elapsedSeconds: 20,
        isAlmostDone: true,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: StickerProcessingEtaPanel(
                snapshot: almostDoneSnap,
                accentColor: Color(0xFF25D366),
                compact: true,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Hampir selesai'), findsOneWidget);
    });
  });
}
