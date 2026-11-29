import 'dart:math' as math;

/// Categories of sticker processing workloads for cold-start ETA calibration.
enum StickerProcessingKind {
  staticSticker,
  gifSticker,
  audioVideoSticker,
  animatedEditTransform,
  batchSave,
}

/// Immutable UI snapshot produced by [ProcessingEtaEstimator].
class ProcessingEtaSnapshot {
  /// Monotonic visual progress in `[0.0, 1.0]`, capped at `0.95` until complete.
  final double progress;

  /// Estimated remaining time in whole seconds (`0` when [isAlmostDone] is true).
  final int remainingSeconds;

  /// Total elapsed processing time in whole seconds.
  final int elapsedSeconds;

  /// True when processing is still finishing past the final second of the estimate.
  final bool isAlmostDone;

  /// Optional human-readable sub-stage label (e.g. "Mengekstrak frame & audio...").
  final String? stageLabel;

  const ProcessingEtaSnapshot({
    required this.progress,
    required this.remainingSeconds,
    required this.elapsedSeconds,
    required this.isAlmostDone,
    this.stageLabel,
  });

  int get percent => (progress * 100).round().clamp(0, 100);

  /// Fuzzy human-readable horizon (e.g. "Kurang dari 5 menit", "Kurang dari 1 menit").
  String get bucketLabel {
    if (isAlmostDone || remainingSeconds <= 0) {
      return 'Hampir selesai';
    }
    if (remainingSeconds >= 3600) {
      final hours = (remainingSeconds / 3600.0).ceil();
      return 'Kurang dari $hours jam';
    }
    if (remainingSeconds > 60) {
      final mins = (remainingSeconds / 60.0).ceil();
      return remainingSeconds % 60 == 0
          ? 'Sekitar ${remainingSeconds ~/ 60} menit'
          : 'Kurang dari $mins menit';
    }
    if (remainingSeconds == 60) {
      return 'Sekitar 1 menit';
    }
    return 'Kurang dari 1 menit';
  }

  /// Realtime countdown phrase that decrements cleanly every second.
  String get remainingLabel {
    if (isAlmostDone || remainingSeconds <= 0) {
      return 'Hampir selesai, mohon tunggu sebentar...';
    }
    if (remainingSeconds >= 3600) {
      final hours = remainingSeconds ~/ 3600;
      final mins = (remainingSeconds % 3600) ~/ 60;
      final secs = remainingSeconds % 60;
      return 'Tersisa $hours jam ${mins.toString().padLeft(2, '0')} mnt ${secs.toString().padLeft(2, '0')} dtk';
    }
    if (remainingSeconds >= 60) {
      final mins = remainingSeconds ~/ 60;
      final secs = remainingSeconds % 60;
      if (secs == 0) {
        return 'Sekitar $mins menit tersisa';
      }
      return 'Tersisa $mins menit ${secs.toString().padLeft(2, '0')} detik';
    }
    return 'Tersisa $remainingSeconds detik';
  }

  /// Tabular countdown clock string (`MM:SS` or `HH:MM:SS`).
  String get countdownClock {
    if (isAlmostDone || remainingSeconds <= 0) {
      return '•••';
    }
    return formatClock(remainingSeconds);
  }

  /// Tabular elapsed clock string (`MM:SS` or `HH:MM:SS`).
  String get elapsedClock => formatClock(elapsedSeconds);

  static String formatClock(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = safe ~/ 3600;
    final mins = (safe % 3600) ~/ 60;
    final secs = safe % 60;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:'
          '${mins.toString().padLeft(2, '0')}:'
          '${secs.toString().padLeft(2, '0')}';
    }
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }
}

/// Real-time processing ETA estimator combining:
/// 1. Workload-calibrated cold-start heuristic (kind, item count, payload bytes),
/// 2. Exponentially Weighted Moving Average (EWMA, alpha = 0.25) speed smoothing
///    as real processing stages/items report progress,
/// 3. Double-smoothed, monotonic countdown ticks driven by a monotonic clock
///    with an asymptotic tail guardrail (never freezes at "0 detik" or 99%).
class ProcessingEtaEstimator {
  static const double _ewmaAlpha = 0.25;
  static const double _maxRunningVisualProgress = 0.95;

  final Duration Function() _readElapsed;
  final Stopwatch? _stopwatch;

  double _actualProgress = 0.0;
  double _displayProgress = 0.0;
  double _initialEstimateSec = 5.0;
  double _displayedRemainingSec = 5.0;
  double _smoothedRate = 0.2; // progress units per second
  double _lastTickElapsedSec = 0.0;
  double _lastProgressElapsedSec = 0.0;
  double _lastReportedProgress = 0.0;
  bool _isCompleted = false;
  String? _stageLabel;

  ProcessingEtaEstimator._({
    required Duration Function() readElapsed,
    Stopwatch? stopwatch,
  })  : _readElapsed = readElapsed,
        _stopwatch = stopwatch;

  /// Creates an estimator backed by Dart's monotonic [Stopwatch] (or a custom [clock] in tests).
  factory ProcessingEtaEstimator({Duration Function()? clock}) {
    if (clock != null) {
      return ProcessingEtaEstimator._(readElapsed: clock);
    }
    final sw = Stopwatch();
    return ProcessingEtaEstimator._(
      readElapsed: () => sw.elapsed,
      stopwatch: sw,
    );
  }

  /// Estimate cold-start processing duration in seconds from workload parameters.
  static double estimateInitialSeconds({
    required StickerProcessingKind kind,
    int itemCount = 1,
    int totalBytes = 0,
    bool isAnimatedBatch = false,
  }) {
    final safeCount = itemCount < 1 ? 1 : itemCount;
    final totalMb = totalBytes > 0 ? totalBytes / (1024.0 * 1024.0) : 0.0;

    final double rawSeconds;
    switch (kind) {
      case StickerProcessingKind.staticSticker:
        rawSeconds = safeCount * 2.2 + totalMb * 0.6;
      case StickerProcessingKind.gifSticker:
        rawSeconds = safeCount * 6.0 + totalMb * 1.8;
      case StickerProcessingKind.audioVideoSticker:
        rawSeconds = safeCount * 14.0 + totalMb * 2.0;
      case StickerProcessingKind.animatedEditTransform:
        rawSeconds = 9.0 + totalMb * 8.0;
      case StickerProcessingKind.batchSave:
        final perItem = isAnimatedBatch ? 1.8 : 2.5;
        rawSeconds = safeCount * perItem + totalMb * 0.5;
    }

    // Clamp to a practical real-world envelope (min 2s, max 15 minutes).
    return rawSeconds.clamp(2.0, 900.0);
  }

  /// Starts (or restarts) a new processing estimation session.
  void start({
    required StickerProcessingKind kind,
    int itemCount = 1,
    int totalBytes = 0,
    bool isAnimatedBatch = false,
    String? initialStage,
  }) {
    _stopwatch
      ?..reset()
      ..start();
    _initialEstimateSec = estimateInitialSeconds(
      kind: kind,
      itemCount: itemCount,
      totalBytes: totalBytes,
      isAnimatedBatch: isAnimatedBatch,
    );
    _displayedRemainingSec = _initialEstimateSec;
    _smoothedRate = 1.0 / _initialEstimateSec;
    _actualProgress = 0.0;
    _displayProgress = 0.02;
    _lastTickElapsedSec = _nowSec();
    _lastProgressElapsedSec = _lastTickElapsedSec;
    _lastReportedProgress = 0.0;
    _isCompleted = false;
    _stageLabel = initialStage;
  }

  /// Feeds real monotonic progress `[0.0, 1.0]` from processing loops or isolates
  /// and recalibrates the EWMA rate smoothly.
  void reportProgress(double progress, {String? stageLabel}) {
    if (_isCompleted) return;
    if (stageLabel != null) {
      _stageLabel = stageLabel;
    }

    final nowSec = _nowSec();
    _advanceCountdownTo(nowSec);

    final clamped = progress.clamp(_actualProgress, 0.99);
    final deltaProgress = clamped - _lastReportedProgress;
    final deltaTime = nowSec - _lastProgressElapsedSec;
    _actualProgress = clamped;

    // Ignore cold-start micro-ticks (< 0.4s elapsed or tiny delta) to prevent wild rate spikes.
    if (deltaProgress >= 0.03 && deltaTime >= 0.4 && nowSec >= 0.5) {
      final instantRate = deltaProgress / deltaTime;
      final overallRate = clamped / nowSec;
      final observedRate = (0.60 * instantRate + 0.40 * overallRate).clamp(1e-4, 5.0);

      _smoothedRate = (_ewmaAlpha * observedRate) + ((1.0 - _ewmaAlpha) * _smoothedRate);
      _lastReportedProgress = clamped;
      _lastProgressElapsedSec = nowSec;

      final rawRemaining = ((1.0 - clamped) / _smoothedRate).clamp(0.5, 900.0);
      if (rawRemaining < _displayedRemainingSec) {
        // Faster than expected: smoothly pull remaining time down.
        _displayedRemainingSec =
            (0.35 * rawRemaining) + (0.65 * _displayedRemainingSec);
      } else if (clamped < 0.80 &&
          rawRemaining > _displayedRemainingSec * 1.45 &&
          (rawRemaining - _displayedRemainingSec) > 6.0) {
        // Significantly slower on a long job: gently damp upward adjustment so UI never jolts.
        final damped = (0.15 * rawRemaining) + (0.85 * _displayedRemainingSec);
        _displayedRemainingSec = math.min(damped, _displayedRemainingSec * 1.20);
      }
    }

    _displayProgress = math
        .max(_displayProgress, math.min(_actualProgress, _maxRunningVisualProgress))
        .clamp(0.0, _maxRunningVisualProgress);
  }

  /// Marks the operation finished and snaps progress to 100%.
  void complete() {
    _isCompleted = true;
    _actualProgress = 1.0;
    _displayProgress = 1.0;
    _displayedRemainingSec = 0.0;
    _stopwatch?.stop();
  }

  /// Stops internal timing without forcing completion state.
  void stop() {
    _stopwatch?.stop();
  }

  /// Produces the current real-time snapshot, decrementing remaining time smoothly
  /// according to elapsed monotonic wall time.
  ProcessingEtaSnapshot snapshot() {
    final nowSec = _nowSec();
    if (!_isCompleted) {
      _advanceCountdownTo(nowSec);
    }

    final isAlmostDone = !_isCompleted && _displayedRemainingSec < 1.0;
    final remSeconds = _isCompleted
        ? 0
        : (isAlmostDone ? 0 : _displayedRemainingSec.ceil());

    return ProcessingEtaSnapshot(
      progress: _isCompleted ? 1.0 : _displayProgress,
      remainingSeconds: remSeconds,
      elapsedSeconds: nowSec.floor().clamp(0, 86400),
      isAlmostDone: isAlmostDone,
      stageLabel: _stageLabel,
    );
  }

  double _nowSec() => _readElapsed().inMilliseconds / 1000.0;

  void _advanceCountdownTo(double nowSec) {
    final dt = nowSec - _lastTickElapsedSec;
    if (dt <= 0) return;
    _lastTickElapsedSec = nowSec;

    if (_displayedRemainingSec > 0.0) {
      _displayedRemainingSec = math.max(0.0, _displayedRemainingSec - dt);
    }

    // Smoothly interpolate visual progress between real checkpoints using elapsed ratio,
    // strictly monotonic and capped at 95% to prevent the "99% freeze" anti-pattern.
    final totalProjected = math.max(nowSec + _displayedRemainingSec, _initialEstimateSec);
    final timeBasedProgress = totalProjected > 0 ? (nowSec / totalProjected) : 0.0;
    final candidateProgress = math
        .max(_actualProgress, timeBasedProgress * 0.92)
        .clamp(0.02, _maxRunningVisualProgress);
    if (candidateProgress > _displayProgress) {
      _displayProgress = candidateProgress;
    }
  }
}
