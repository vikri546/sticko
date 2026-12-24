import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:workfire/workfire.dart';

/// Automatic seasonal schedule for Sticko's New Year fireworks theme.
///
/// Strictly active ONLY from **December 31 through January 1** (inclusive,
/// local device date). On all other dates (outside December 24–27 Winter)
/// Sticko automatically renders its standard monochrome theme.
abstract final class StickoNewYearSeason {
  static DateTime? _debugNowOverride;

  /// Optional test-only date override (`null` in production -> uses [DateTime.now]).
  @visibleForTesting
  static DateTime? get debugNowOverride => _debugNowOverride;

  @visibleForTesting
  static set debugNowOverride(DateTime? value) => _debugNowOverride = value;

  /// Optional test-only shared clock reader injected by `StickoWinterSeason`
  /// so off-season widget tests pinning a single date evaluate both seasonal
  /// schedules consistently against that pinned clock.
  static DateTime? Function()? fallbackDebugNowProvider;

  /// Resolves the effective local clock shared across seasonal themes.
  static DateTime resolveNow([DateTime? now]) =>
      now ??
      _debugNowOverride ??
      fallbackDebugNowProvider?.call() ??
      DateTime.now();

  /// Returns `true` strictly on December 31 and January 1 only.
  static bool isActive([DateTime? now]) {
    final date = resolveNow(now);
    return (date.month == DateTime.december && date.day == 31) ||
        (date.month == DateTime.january && date.day == 1);
  }
}

/// Curated celebratory color sets for Sticko's monochrome Light and Dark UI.
///
/// Pure firework particles & rings with zero year text or watermarks.
class StickoFireworkPalette {
  final Color rocketColor;
  final Color ringColor;
  final List<Color> particleColors;

  const StickoFireworkPalette({
    required this.rocketColor,
    required this.ringColor,
    required this.particleColors,
  });

  /// Crisp, jewel-toned festive bursts tuned for Sticko Light Mode (`#F8F9FA`).
  static const List<StickoFireworkPalette> lightPalettes = [
    StickoFireworkPalette(
      rocketColor: Color(0xFFD97706),
      ringColor: Color(0xFFF59E0B),
      particleColors: [
        Color(0xFFD97706),
        Color(0xFFF59E0B),
        Color(0xFFB45309),
      ],
    ),
    StickoFireworkPalette(
      rocketColor: Color(0xFFE11D48),
      ringColor: Color(0xFFF43F5E),
      particleColors: [
        Color(0xFFE11D48),
        Color(0xFFF43F5E),
        Color(0xFFFB7185),
      ],
    ),
    StickoFireworkPalette(
      rocketColor: Color(0xFF2563EB),
      ringColor: Color(0xFF0EA5E9),
      particleColors: [
        Color(0xFF2563EB),
        Color(0xFF0EA5E9),
        Color(0xFF6366F1),
      ],
    ),
    StickoFireworkPalette(
      rocketColor: Color(0xFF0D9488),
      ringColor: Color(0xFF14B8A6),
      particleColors: [
        Color(0xFF0D9488),
        Color(0xFF10B981),
        Color(0xFF0284C7),
      ],
    ),
    StickoFireworkPalette(
      rocketColor: Color(0xFF7C3AED),
      ringColor: Color(0xFFA855F7),
      particleColors: [
        Color(0xFF7C3AED),
        Color(0xFFA855F7),
        Color(0xFFD97706),
      ],
    ),
  ];

  /// Luminous champagne, cyan, rose, and starlight bursts tuned for Dark Mode (`#111315`).
  static const List<StickoFireworkPalette> darkPalettes = [
    StickoFireworkPalette(
      rocketColor: Color(0xFFFFE082),
      ringColor: Color(0xFFFFF8E1),
      particleColors: [
        Color(0xFFFFE082),
        Color(0xFFFFCA28),
        Color(0xFFFFB300),
      ],
    ),
    StickoFireworkPalette(
      rocketColor: Color(0xFFFF6B8B),
      ringColor: Color(0xFFFFB3C1),
      particleColors: [
        Color(0xFFFF6B8B),
        Color(0xFFFF8FA3),
        Color(0xFFFFD166),
      ],
    ),
    StickoFireworkPalette(
      rocketColor: Color(0xFF67E8F9),
      ringColor: Color(0xFFBAE6FD),
      particleColors: [
        Color(0xFF67E8F9),
        Color(0xFF38BDF8),
        Color(0xFFE0F2FE),
      ],
    ),
    StickoFireworkPalette(
      rocketColor: Color(0xFF5EEAD4),
      ringColor: Color(0xFF99F6E4),
      particleColors: [
        Color(0xFF5EEAD4),
        Color(0xFF34D399),
        Color(0xFFFDE68A),
      ],
    ),
    StickoFireworkPalette(
      rocketColor: Color(0xFFC4B5FD),
      ringColor: Color(0xFFDDD6FE),
      particleColors: [
        Color(0xFFC4B5FD),
        Color(0xFFA78BFA),
        Color(0xFFFFE082),
      ],
    ),
  ];
}

class _LaunchedFirework {
  final int id;
  final Offset start;
  final Offset end;
  final int paletteIndex;
  final bool spiral;
  final double spiralIntensity;
  final double spiralFrequency;
  final Duration rocketDuration;
  final double ringSpeed;
  final double ringThickness;
  final double ringFadeSpeed;
  final int particleCount;
  final double particleSpeed;
  final double particleFadeSpeed;
  final double particleLength;
  final double particleWidth;
  final double gravity;

  const _LaunchedFirework({
    required this.id,
    required this.start,
    required this.end,
    required this.paletteIndex,
    required this.spiral,
    required this.spiralIntensity,
    required this.spiralFrequency,
    required this.rocketDuration,
    required this.ringSpeed,
    required this.ringThickness,
    required this.ringFadeSpeed,
    required this.particleCount,
    required this.particleSpeed,
    required this.particleFadeSpeed,
    required this.particleLength,
    required this.particleWidth,
    required this.gravity,
  });
}

/// Touch-passthrough ambient New Year fireworks overlay powered by `workfire`.
///
/// Renders pure festive rockets & radial bursts with zero year text across
/// Sticko screens and modals:
/// - Completely click-through (`IgnorePointer`) so taps, scroll, and pull-to-refresh
///   never get blocked.
/// - Automatically pauses and clears active rockets when [isActive] is `false`,
///   when the app enters background, or when reduced-motion accessibility is enabled.
/// - Adapts particle contrast and glow between Light Mode and Dark Mode.
class StickoNewYearSurface extends StatefulWidget {
  final Widget child;
  final bool isActive;
  final double bottomInset;
  final bool compact;
  final int? seed;

  const StickoNewYearSurface({
    super.key,
    required this.child,
    this.isActive = true,
    this.bottomInset = 82,
    this.compact = false,
    this.seed,
  });

  @override
  State<StickoNewYearSurface> createState() => _StickoNewYearSurfaceState();
}

class _StickoNewYearSurfaceState extends State<StickoNewYearSurface>
    with WidgetsBindingObserver {
  late final math.Random _random;
  final List<_LaunchedFirework> _activeFireworks = [];
  Timer? _spawnTimer;
  Size _overlaySize = Size.zero;
  int _nextId = 0;
  int _launchCount = 0;
  int _waveLaunchCount = 0;
  bool _inSeason = StickoNewYearSeason.isActive();
  bool _appResumed = true;
  bool _disableAnimations = false;

  int get _maxConcurrent => widget.compact ? 2 : 3;

  @override
  void initState() {
    super.initState();
    _random = widget.seed != null ? math.Random(widget.seed) : math.Random();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disableAnimations = MediaQuery.disableAnimationsOf(context);
    _syncPlayback(allowSetState: false);
  }

  @override
  void didUpdateWidget(covariant StickoNewYearSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isActive != widget.isActive ||
        oldWidget.compact != widget.compact) {
      _syncPlayback(allowSetState: false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed) {
      final nowSeason = StickoNewYearSeason.isActive();
      if (nowSeason != _inSeason && mounted) {
        setState(() => _inSeason = nowSeason);
      } else {
        _inSeason = nowSeason;
      }
    }
    if (resumed != _appResumed || resumed) {
      _appResumed = resumed;
      _syncPlayback(allowSetState: mounted);
    }
  }

  @override
  void dispose() {
    _stopAndClear(notify: false);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool get _shouldPlay =>
      _inSeason && widget.isActive && _appResumed && !_disableAnimations;

  bool get _hasValidOverlaySize =>
      _overlaySize.isFinite &&
      _overlaySize.width > 40 &&
      _overlaySize.height > 60;

  void _syncPlayback({required bool allowSetState}) {
    if (!_shouldPlay) {
      _stopAndClear(notify: allowSetState);
      return;
    }
    if (_spawnTimer == null && _hasValidOverlaySize) {
      _scheduleNextSpawn(initial: _activeFireworks.isEmpty);
    }
  }

  void _stopAndClear({required bool notify}) {
    _spawnTimer?.cancel();
    _spawnTimer = null;
    _waveLaunchCount = 0;
    if (_activeFireworks.isEmpty) return;
    if (notify && mounted) {
      setState(() => _activeFireworks.clear());
    } else {
      _activeFireworks.clear();
    }
  }

  void _onOverlaySizeMeasured(Size size) {
    if (size == _overlaySize) return;
    _overlaySize = size;
    if (_shouldPlay && _spawnTimer == null && _hasValidOverlaySize) {
      _scheduleNextSpawn(initial: _activeFireworks.isEmpty);
    }
  }

  void _scheduleNextSpawn({bool initial = false}) {
    _spawnTimer?.cancel();
    if (!_shouldPlay) {
      _spawnTimer = null;
      return;
    }

    final Duration delay;
    if (initial || _waveLaunchCount == 0) {
      delay = const Duration(milliseconds: 220);
    } else if (_waveLaunchCount == 1) {
      delay = Duration(milliseconds: widget.compact ? 950 : 750);
    } else {
      final minMs = widget.compact ? 2100 : 1650;
      final spreadMs = widget.compact ? 1200 : 1150;
      delay = Duration(milliseconds: minMs + _random.nextInt(spreadMs));
    }

    _spawnTimer = Timer(delay, () {
      _spawnTimer = null;
      if (!mounted) return;
      final stillInSeason = StickoNewYearSeason.isActive();
      if (!stillInSeason) {
        _stopAndClear(notify: false);
        setState(() => _inSeason = false);
        return;
      }
      if (!_shouldPlay) return;
      if (_hasValidOverlaySize && _activeFireworks.length < _maxConcurrent) {
        _launchFirework();
      }
      _scheduleNextSpawn();
    });
  }

  void _launchFirework() {
    final width = _overlaySize.width;
    final height = _overlaySize.height;
    final id = _nextId++;
    final launchIndex = _launchCount++;
    _waveLaunchCount++;

    // Alternate left / center / right sky lanes so bursts stay balanced and readable.
    final lane = launchIndex % 3;
    final double endXFraction;
    if (lane == 0) {
      endXFraction = 0.62 + _random.nextDouble() * 0.24; // upper right
    } else if (lane == 1) {
      endXFraction = 0.14 + _random.nextDouble() * 0.24; // upper left
    } else {
      endXFraction = 0.34 + _random.nextDouble() * 0.32; // upper center
    }

    final startXFraction =
        (endXFraction + (_random.nextDouble() - 0.5) * 0.18).clamp(0.12, 0.88);
    final startYFraction = widget.compact
        ? 0.84 + _random.nextDouble() * 0.12
        : 0.80 + _random.nextDouble() * 0.16;
    final endYFraction = widget.compact
        ? 0.16 + _random.nextDouble() * 0.26
        : 0.12 + _random.nextDouble() * 0.32;

    final spiral = _random.nextDouble() < 0.35;
    final paletteCount = StickoFireworkPalette.lightPalettes.length;

    final firework = _LaunchedFirework(
      id: id,
      start: Offset(width * startXFraction, height * startYFraction),
      end: Offset(width * endXFraction, height * endYFraction),
      paletteIndex: (launchIndex + _random.nextInt(2)) % paletteCount,
      spiral: spiral,
      spiralIntensity: 0.9 + _random.nextDouble() * 0.6,
      spiralFrequency: 1.4 + _random.nextDouble() * 0.8,
      rocketDuration: Duration(
        milliseconds: (widget.compact ? 540 : 620) + _random.nextInt(240),
      ),
      ringSpeed: (widget.compact ? 72.0 : 92.0) + _random.nextDouble() * 34.0,
      ringThickness: widget.compact ? 1.8 : 2.2,
      ringFadeSpeed: 3.4 + _random.nextDouble() * 0.8,
      particleCount:
          (widget.compact ? 14 : 18) + _random.nextInt(widget.compact ? 5 : 8),
      particleSpeed:
          (widget.compact ? 58.0 : 76.0) + _random.nextDouble() * 36.0,
      particleFadeSpeed: 1.65 + _random.nextDouble() * 0.45,
      particleLength: (widget.compact ? 5.5 : 6.5) + _random.nextDouble() * 3.0,
      particleWidth: widget.compact ? 2.6 : 3.1,
      gravity: (widget.compact ? 58.0 : 72.0) + _random.nextDouble() * 24.0,
    );

    setState(() {
      _activeFireworks.add(firework);
    });
  }

  void _removeFirework(int id) {
    if (!mounted) return;
    setState(() {
      _activeFireworks.removeWhere((fw) => fw.id == id);
    });
  }

  @override
  Widget build(BuildContext context) {
    _inSeason = StickoNewYearSeason.isActive();
    if (!_inSeason) return widget.child;

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final palettes = isDark
        ? StickoFireworkPalette.darkPalettes
        : StickoFireworkPalette.lightPalettes;
    final overlayOpacity = isDark ? 0.90 : 0.78;

    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(bottom: widget.bottomInset),
            child: IgnorePointer(
              child: RepaintBoundary(
                child: ClipRect(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      _onOverlaySizeMeasured(constraints.biggest);
                      if (_activeFireworks.isEmpty) {
                        return const SizedBox.expand();
                      }
                      return Opacity(
                        opacity: overlayOpacity,
                        child: Stack(
                          children: [
                            for (final fw in _activeFireworks)
                              Positioned.fill(
                                key: ValueKey<int>(fw.id),
                                child: Firework(
                                  startingPosition: fw.start,
                                  endingPosition: fw.end,
                                  curve: Curves.easeOutCubic,
                                  rocketColor:
                                      palettes[fw.paletteIndex].rocketColor,
                                  rocketSpiral: fw.spiral,
                                  rocketSpiralIntensity: fw.spiralIntensity,
                                  rocketSpiralFrequency: fw.spiralFrequency,
                                  rocketDuration: fw.rocketDuration,
                                  ringSpeed: fw.ringSpeed,
                                  ringThickness: fw.ringThickness,
                                  ringFadeSpeed: fw.ringFadeSpeed,
                                  ringColor:
                                      palettes[fw.paletteIndex].ringColor,
                                  particleCount: fw.particleCount,
                                  particleFadeSpeed: fw.particleFadeSpeed,
                                  particleFadeVariance: 0.16,
                                  particleLength: fw.particleLength,
                                  particleWidth: fw.particleWidth,
                                  particleRingGlow: isDark,
                                  particleSpeed: fw.particleSpeed,
                                  particleSpeedVariance: 0.18,
                                  particleColors:
                                      palettes[fw.paletteIndex].particleColors,
                                  gravity: fw.gravity,
                                  onComplete: () => _removeFirework(fw.id),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
