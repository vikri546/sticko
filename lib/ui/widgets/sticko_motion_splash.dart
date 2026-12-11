import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

/// Tactile 60/120fps studio motion-graphics splash intro for Sticko.
///
/// Choreography (1650ms total — crisp sub-2s editorial stinger):
/// - Beat 1 (0.00–0.30): Studio cutting-mat crop marks draw in; die-cut Sticko
///   sticker mark lands with 3D perspective tilt, critically-damped physical
///   placement settle, registration ring pulse, and 3 signature pop-ticks.
/// - Beat 2 (0.30–0.56): Diagonal glossy laminate foil sweep across the sticker.
/// - Beat 3 (0.38–0.70): Masked baseline-up kinetic typography ("Sticko") +
///   monochrome studio caption ("STICKER STUDIO").
/// - Beat 4 (0.70–0.80): Crisp editorial lockup hold.
/// - Beat 5 (0.80–1.00): Tactile diagonal sticker-peel wipe from bottom-right
///   to top-left with curled matte paper lip & crease shadow, revealing the
///   already-hydrated [HomeScreen] underneath.
///
/// Automatically falls back to a clean 220ms opacity fade when OS reduced-motion
/// (`MediaQuery.disableAnimationsOf`) is enabled.
class StickoMotionSplash extends StatefulWidget {
  final VoidCallback onComplete;
  final Duration duration;

  const StickoMotionSplash({
    super.key,
    required this.onComplete,
    this.duration = const Duration(milliseconds: 1650),
  });

  @override
  State<StickoMotionSplash> createState() => _StickoMotionSplashState();
}

class _StickoMotionSplashState extends State<StickoMotionSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _started = false;
  bool _reducedMotion = false;
  bool _completed = false;

  // Bespoke studio curves (no sluggish raw ease-in-out on entrances)
  static const Curve _expoOut = Cubic(0.16, 1.0, 0.3, 1.0);
  static const Curve _snapOut = Cubic(0.22, 1.0, 0.36, 1.0);
  static const Curve _peelEase = Cubic(0.72, 0.0, 0.24, 1.0);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.duration,
    )..addStatusListener(_onAnimationStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion) {
      _controller.duration = const Duration(milliseconds: 220);
    }
    _controller.forward();
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && !_completed) {
      _completed = true;
      widget.onComplete();
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  /// Normalized sub-interval helper: maps [t] from `[start, end]` into `[0, 1]`.
  double _seg(double t, double start, double end, [Curve curve = Curves.linear]) {
    if (t <= start) return 0.0;
    if (t >= end) return 1.0;
    return curve.transform(((t - start) / (end - start)).clamp(0.0, 1.0));
  }

  static const String _splashLogoAsset = 'lib/images/sticko-app-v2.png';

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return RepaintBoundary(
      child: IgnorePointer(
        ignoring: false,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;

            // Reduced motion accessibility path: clean instant mark + gentle fade-out
            if (_reducedMotion) {
              return Opacity(
                opacity: (1.0 - _seg(t, 0.35, 1.0, Curves.easeOut))
                    .clamp(0.0, 1.0),
                child: Material(
                  key: const Key('sticko_motion_splash_root'),
                  color: c.surface,
                  child: Center(
                    child: _buildStaticReducedLockup(c, isDark),
                  ),
                ),
              );
            }

            // Beat 1: Cutting-mat stage & tactile sticker slap landing
            final stageIn = _seg(t, 0.00, 0.24, _expoOut);
            final slapT = _seg(t, 0.04, 0.30, _expoOut);
            final impactSettleT = _seg(t, 0.24, 0.40, _snapOut);
            final ticksT = _seg(t, 0.22, 0.48, Curves.linear);
            final ringT = _seg(t, 0.20, 0.44, _expoOut);

            // Physical sticker placement: lands from tilted hovering position onto flat surface
            final tiltX = ui.lerpDouble(0.36, 0.0, slapT)!;
            final rotZ = ui.lerpDouble(-0.14, 0.0, slapT)!;
            final dropY = ui.lerpDouble(-26.0, 0.0, slapT)!;
            // Critically-damped physical slap squash (1.20 -> 0.965 -> 1.0)
            final double logoScale = t < 0.26
                ? ui.lerpDouble(1.22, 0.965, _seg(t, 0.04, 0.26, _expoOut))!
                : ui.lerpDouble(0.965, 1.0, impactSettleT)!;
            final logoOpacity = _seg(t, 0.02, 0.14, Curves.easeOut);

            // Dynamic air-to-surface contact shadow tightens as sticker touches down
            final elevationFactor = (1.0 - slapT).clamp(0.0, 1.0);

            // Beat 2: Glossy vinyl laminate foil sweep across mark
            final sheenT = _seg(t, 0.31, 0.57, _snapOut);

            // Beat 3: Swiss kinetic wordmark + studio subtitle
            final subtitleT = _seg(t, 0.52, 0.70, _expoOut);
            final footerT = _seg(t, 0.58, 0.74, _expoOut);

            // Beat 5: Tactile diagonal sticker-peel wipe exit
            final peelT = _seg(t, 0.80, 1.00, _peelEase);

            final splashStage = Material(
              key: const Key('sticko_motion_splash_root'),
              color: c.surface,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final focalY = constraints.maxHeight * 0.43;
                  final focal = Offset(constraints.maxWidth / 2, focalY);

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      // Backmost layer: horizontal & vertical autofocus axes (fading out away from center)
                      // + autofocus lock reticle, corner crop brackets, impact ring & 3 pop-ticks
                      CustomPaint(
                        key: const Key('sticko_splash_autofocus_stage'),
                        painter: _StickoStudioStagePainter(
                          focal: focal,
                          stageIn: stageIn,
                          focusLock: slapT,
                          ringProgress: ringT,
                          ticksProgress: ticksT,
                          inkColor: c.onSurface,
                          lineColor: c.outlineVariant,
                          accentColor: c.secondary,
                          isDark: isDark,
                        ),
                      ),

                      // Logo centered mathematically on the horizontal & vertical autofocus intersection
                      Positioned(
                        top: focalY - 59,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Opacity(
                            opacity: logoOpacity,
                            child: Transform(
                              alignment: Alignment.center,
                              transform: Matrix4.identity()
                                ..setEntry(3, 2, 0.0018)
                                ..translateByDouble(0.0, dropY, 0.0, 1.0)
                                ..rotateX(tiltX)
                                ..rotateZ(rotZ)
                                ..scaleByDouble(logoScale, logoScale, 1.0, 1.0),
                              child: SizedBox(
                                width: 118,
                                height: 118,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  alignment: Alignment.center,
                                  children: [
                                    // Persistent shape-accurate silhouette drop shadow behind logo
                                    _buildLogoShadow(
                                      size: 112,
                                      elevationFactor: elevationFactor,
                                      isDark: isDark,
                                    ),

                                    // Crisp sticker asset + single diagonal laminate foil sheen
                                    _buildLogoWithSheen(
                                      sheenT: sheenT,
                                      isDark: isDark,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Kinetic wordmark ("Sticko") + studio caption directly beneath focal zone
                      Positioned(
                        top: focalY + 80,
                        left: 0,
                        right: 0,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildKineticWordmark(t, c),
                            const SizedBox(height: 8),
                            Opacity(
                              opacity: subtitleT,
                              child: Transform.translate(
                                offset: Offset(0, (1.0 - subtitleT) * 8.0),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 14 * subtitleT,
                                      height: 1,
                                      color: c.outlineVariant,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'STICKER STUDIO',
                                      style: GoogleFonts.plusJakartaSans(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing:
                                            ui.lerpDouble(3.8, 2.3, subtitleT),
                                        color: c.onSurfaceVariant,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      width: 14 * subtitleT,
                                      height: 1,
                                      color: c.outlineVariant,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Restrained bottom brand credit
                      SafeArea(
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 24),
                            child: Opacity(
                              opacity: footerT * 0.72,
                              child: Text(
                                'pkri • Sticko',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.4,
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            );

            if (peelT <= 0.001) {
              return splashStage;
            }

            // Beat 5: Peel the entire studio mat diagonally from bottom-right -> top-left
            return Stack(
              fit: StackFit.expand,
              children: [
                ClipPath(
                  clipper: _StickerPeelClipper(progress: peelT),
                  child: splashStage,
                ),
                IgnorePointer(
                  child: CustomPaint(
                    painter: _StickerPeelLipPainter(
                      progress: peelT,
                      backingLight: c.surfaceContainerLowest,
                      backingMid: c.surfaceContainer,
                      backingEdge: c.surfaceContainerHigh,
                      creaseColor: c.outlineVariant,
                      isDark: isDark,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Two-pass shape-accurate silhouette shadow (soft ambient cast + tight
  /// grounding contact) following the die-cut sticker contour instead of a box.
  Widget _buildLogoShadow({
    required double size,
    required double elevationFactor,
    required bool isDark,
  }) {
    final ambientSigma = 10.0 + elevationFactor * 7.0;
    final ambientAlpha = ui.lerpDouble(
      isDark ? 185.0 : 74.0,
      isDark ? 115.0 : 46.0,
      elevationFactor,
    )!.round();
    final contactSigma = 3.5 + elevationFactor * 3.5;
    final contactAlpha = ui.lerpDouble(
      isDark ? 150.0 : 44.0,
      isDark ? 75.0 : 20.0,
      elevationFactor,
    )!.round();

    Widget silhouette(Offset offset, double sigma, int alpha) {
      return Transform.translate(
        offset: offset,
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: ui.TileMode.decal,
          ),
          child: Image.asset(
            _splashLogoAsset,
            width: size,
            height: size,
            fit: BoxFit.contain,
            color: Colors.black.withAlpha(alpha),
            colorBlendMode: BlendMode.srcIn,
            excludeFromSemantics: true,
          ),
        ),
      );
    }

    return IgnorePointer(
      key: const Key('sticko_motion_splash_logo_shadow'),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          silhouette(
            Offset(1.0 + elevationFactor * 3.0, 9.0 + elevationFactor * 11.0),
            ambientSigma,
            ambientAlpha,
          ),
          silhouette(
            Offset(0.0, 3.0 + elevationFactor * 4.0),
            contactSigma,
            contactAlpha,
          ),
        ],
      ),
    );
  }

  Widget _buildLogoWithSheen({
    required double sheenT,
    required bool isDark,
  }) {
    final image = Image.asset(
      _splashLogoAsset,
      key: const Key('sticko_motion_splash_logo'),
      width: 112,
      height: 112,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
    );

    if (sheenT <= 0.0 || sheenT >= 1.0) {
      return image;
    }

    // Crisp vinyl laminate sheen sweeping diagonally across the sticker surface
    final sweepPos = ui.lerpDouble(-1.4, 1.4, sheenT)!;
    final sheenAlpha = isDark ? 115 : 155;

    return ShaderMask(
      blendMode: BlendMode.srcATop,
      shaderCallback: (bounds) {
        return LinearGradient(
          begin: Alignment(sweepPos - 0.55, -1.0),
          end: Alignment(sweepPos + 0.55, 1.0),
          colors: [
            Colors.white.withAlpha(0),
            Colors.white.withAlpha(sheenAlpha),
            Colors.white.withAlpha(0),
          ],
          stops: const [0.35, 0.50, 0.65],
        ).createShader(bounds);
      },
      child: image,
    );
  }

  Widget _buildKineticWordmark(double t, StickoColors c) {
    const word = 'Sticko';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(word.length, (i) {
        // Tight 22ms editorial stagger per glyph inside 0.36..0.64
        final start = 0.36 + (i * 0.024);
        final end = (start + 0.16).clamp(0.0, 1.0);
        final glyphT = _seg(t, start, end, _expoOut);
        return ClipRect(
          child: Transform.translate(
            offset: Offset(0, (1.0 - glyphT) * 34.0),
            child: Opacity(
              opacity: glyphT.clamp(0.0, 1.0),
              child: Text(
                word[i],
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1.1,
                  height: 1.08,
                  color: c.onSurface,
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildStaticReducedLockup(StickoColors c, bool isDark) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 104,
          height: 104,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              _buildLogoShadow(
                size: 104,
                elevationFactor: 0.0,
                isDark: isDark,
              ),
              Image.asset(
                _splashLogoAsset,
                width: 104,
                height: 104,
                fit: BoxFit.contain,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Sticko',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 30,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.0,
            color: c.onSurface,
          ),
        ),
      ],
    );
  }
}

/// Paints the backmost studio autofocus axes (full horizontal & vertical center
/// lines fading smoothly to transparent away from the focal logo), snapping
/// autofocus reticle brackets, outer crop marks, impact ring, and 3 pop-ticks.
class _StickoStudioStagePainter extends CustomPainter {
  final Offset focal;
  final double stageIn;
  final double focusLock;
  final double ringProgress;
  final double ticksProgress;
  final Color inkColor;
  final Color lineColor;
  final Color accentColor;
  final bool isDark;

  const _StickoStudioStagePainter({
    required this.focal,
    required this.stageIn,
    required this.focusLock,
    required this.ringProgress,
    required this.ticksProgress,
    required this.inkColor,
    required this.lineColor,
    required this.accentColor,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // 1. Horizontal & vertical autofocus center axes (behind the logo):
    //    Sharpest right at the autofocus focal center, smoothly fading to 0 alpha
    //    as each axis extends farther outward toward the screen edges.
    if (stageIn > 0.01) {
      final axisColor = isDark ? inkColor : inkColor;
      final peakAlpha = ((isDark ? 120 : 105) * stageIn).round().clamp(0, 255);
      final midAlpha = ((isDark ? 48 : 42) * stageIn).round().clamp(0, 255);
      final tailAlpha = ((isDark ? 12 : 10) * stageIn).round().clamp(0, 255);

      final axisStops = const [0.0, 0.16, 0.34, 0.50, 0.66, 0.84, 1.0];
      final axisColors = [
        axisColor.withAlpha(0),
        axisColor.withAlpha(tailAlpha),
        axisColor.withAlpha(midAlpha),
        axisColor.withAlpha(peakAlpha),
        axisColor.withAlpha(midAlpha),
        axisColor.withAlpha(tailAlpha),
        axisColor.withAlpha(0),
      ];

      // Horizontal axis spanning from focal center toward left & right edges
      final halfW = (size.width * 0.5) * stageIn;
      if (halfW > 1.0) {
        final hStart = Offset(focal.dx - halfW, focal.dy);
        final hEnd = Offset(focal.dx + halfW, focal.dy);
        final hPaint = Paint()
          ..shader = ui.Gradient.linear(hStart, hEnd, axisColors, axisStops)
          ..strokeWidth = 1.05;
        canvas.drawLine(hStart, hEnd, hPaint);
      }

      // Vertical axis spanning from focal center toward top & bottom edges
      final maxHalfH = math.max(focal.dy, size.height - focal.dy);
      final halfH = maxHalfH * stageIn;
      if (halfH > 1.0) {
        final vStart = Offset(focal.dx, focal.dy - halfH);
        final vEnd = Offset(focal.dx, focal.dy + halfH);
        final vPaint = Paint()
          ..shader = ui.Gradient.linear(vStart, vEnd, axisColors, axisStops)
          ..strokeWidth = 1.05;
        canvas.drawLine(vStart, vEnd, vPaint);
      }
    }

    // 2. Autofocus lock reticle brackets snapping tightly around the logo center
    if (stageIn > 0.05) {
      final halfBox = ui.lerpDouble(86.0, 66.0, focusLock)!;
      const armLen = 13.0;
      final reticleAlpha =
          ((isDark ? 140 : 120) * stageIn).round().clamp(0, 255);
      final reticlePaint = Paint()
        ..color = inkColor.withAlpha(reticleAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25
        ..strokeCap = StrokeCap.square;

      final left = focal.dx - halfBox;
      final right = focal.dx + halfBox;
      final top = focal.dy - halfBox;
      final bottom = focal.dy + halfBox;

      // Top-left focus corner
      canvas.drawLine(Offset(left, top), Offset(left + armLen, top), reticlePaint);
      canvas.drawLine(Offset(left, top), Offset(left, top + armLen), reticlePaint);
      // Top-right focus corner
      canvas.drawLine(Offset(right, top), Offset(right - armLen, top), reticlePaint);
      canvas.drawLine(Offset(right, top), Offset(right, top + armLen), reticlePaint);
      // Bottom-left focus corner
      canvas.drawLine(Offset(left, bottom), Offset(left + armLen, bottom), reticlePaint);
      canvas.drawLine(Offset(left, bottom), Offset(left, bottom - armLen), reticlePaint);
      // Bottom-right focus corner
      canvas.drawLine(Offset(right, bottom), Offset(right - armLen, bottom), reticlePaint);
      canvas.drawLine(Offset(right, bottom), Offset(right, bottom - armLen), reticlePaint);
    }

    // 3. Subtle outer studio crop marks at the 4 screen corners
    const margin = 24.0;
    final arm = 14.0 * stageIn;
    final bracketPaint = Paint()
      ..color = lineColor.withAlpha(((isDark ? 72 : 92) * stageIn).round())
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.square;

    if (arm > 0.5) {
      // Top-left
      canvas.drawLine(
        const Offset(margin, margin),
        Offset(margin + arm, margin),
        bracketPaint,
      );
      canvas.drawLine(
        const Offset(margin, margin),
        Offset(margin, margin + arm),
        bracketPaint,
      );
      // Top-right
      canvas.drawLine(
        Offset(size.width - margin, margin),
        Offset(size.width - margin - arm, margin),
        bracketPaint,
      );
      canvas.drawLine(
        Offset(size.width - margin, margin),
        Offset(size.width - margin, margin + arm),
        bracketPaint,
      );
      // Bottom-left
      canvas.drawLine(
        Offset(margin, size.height - margin),
        Offset(margin + arm, size.height - margin),
        bracketPaint,
      );
      canvas.drawLine(
        Offset(margin, size.height - margin),
        Offset(margin, size.height - margin - arm),
        bracketPaint,
      );
      // Bottom-right
      canvas.drawLine(
        Offset(size.width - margin, size.height - margin),
        Offset(size.width - margin - arm, size.height - margin),
        bracketPaint,
      );
      canvas.drawLine(
        Offset(size.width - margin, size.height - margin),
        Offset(size.width - margin, size.height - margin - arm),
        bracketPaint,
      );
    }

    // 4. Crisp die-cut registration ring expanding subtly on sticker touchdown
    if (ringProgress > 0.0 && ringProgress < 1.0) {
      final radius = ui.lerpDouble(54.0, 88.0, ringProgress)!;
      final alpha = ((1.0 - ringProgress) * (isDark ? 92 : 76)).round();
      final ringPaint = Paint()
        ..color = inkColor.withAlpha(alpha.clamp(0, 255))
        ..style = PaintingStyle.stroke
        ..strokeWidth = ui.lerpDouble(1.8, 0.6, ringProgress)!;
      canvas.drawCircle(focal, radius, ringPaint);
    }

    // 5. Signature 3 kinetic pop-ticks shooting off the top-right shoulder
    //    (mirroring Sticko's iconic 3 radial ticks on the S logo)
    if (ticksProgress > 0.0 && ticksProgress < 1.0) {
      // Trim-path draw-in (0..0.48) then clean retract (0.34..1.0)
      final head = (ticksProgress / 0.48).clamp(0.0, 1.0);
      final tail = ((ticksProgress - 0.34) / 0.66).clamp(0.0, 1.0);
      if (head > tail) {
        final tickPaint = Paint()
          ..color = accentColor.withAlpha(
            ((1.0 - tail) * (isDark ? 210 : 190)).round().clamp(0, 255),
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round;

        const angles = [-1.05, -0.52, -0.02]; // top-right radial burst
        for (int i = 0; i < angles.length; i++) {
          final a = angles[i];
          final rStart = 58.0 + (i == 1 ? 4.0 : 0.0);
          const rTravel = 24.0;
          final inner = rStart + tail * rTravel;
          final outer = rStart + head * rTravel;
          canvas.drawLine(
            Offset(focal.dx + math.cos(a) * inner, focal.dy + math.sin(a) * inner),
            Offset(focal.dx + math.cos(a) * outer, focal.dy + math.sin(a) * outer),
            tickPaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StickoStudioStagePainter old) {
    return old.focal != focal ||
        old.stageIn != stageIn ||
        old.focusLock != focusLock ||
        old.ringProgress != ringProgress ||
        old.ticksProgress != ticksProgress ||
        old.isDark != isDark;
  }
}

/// Shared diagonal peel math (36° ergonomic sticker-peel vector from bottom-right -> top-left).
class _PeelGeometry {
  static const double _theta = 0.6283185; // 36 deg
  static final double ux = math.cos(_theta);
  static final double uy = math.sin(_theta);

  /// Signed threshold `L` where unpeeled sheet satisfies `x*ux + y*uy <= L`.
  static double foldThreshold(Size size, double progress) {
    final dMax = size.width * ux + size.height * uy;
    return dMax * (1.0 - progress * 1.18);
  }

  /// Clips the screen rectangle `[0,w]x[0,h]` to the half-plane `x*ux + y*uy <= L`.
  static List<Offset> clipRectHalfPlane(Size size, double threshold) {
    final rect = <Offset>[
      Offset.zero,
      Offset(size.width, 0),
      Offset(size.width, size.height),
      Offset(0, size.height),
    ];
    final out = <Offset>[];
    for (int i = 0; i < rect.length; i++) {
      final a = rect[i];
      final b = rect[(i + 1) % rect.length];
      final da = a.dx * ux + a.dy * uy - threshold;
      final db = b.dx * ux + b.dy * uy - threshold;
      final aIn = da <= 0;
      final bIn = db <= 0;
      if (aIn) out.add(a);
      if (aIn != bIn) {
        final frac = da / (da - db);
        out.add(Offset(a.dx + (b.dx - a.dx) * frac, a.dy + (b.dy - a.dy) * frac));
      }
    }
    return out;
  }

  /// Returns the two endpoints `(p0, p1)` where the fold line `x*ux + y*uy = L`
  /// intersects the rectangle `[0,w]x[0,h]`, or `null` when off-screen.
  static (Offset, Offset)? foldSegment(Size size, double threshold) {
    final pts = <Offset>[];
    // Top edge y = 0
    final xTop = threshold / ux;
    if (xTop >= 0 && xTop <= size.width) pts.add(Offset(xTop, 0));
    // Bottom edge y = h
    final xBot = (threshold - size.height * uy) / ux;
    if (xBot >= 0 && xBot <= size.width) pts.add(Offset(xBot, size.height));
    // Left edge x = 0
    final yLeft = threshold / uy;
    if (yLeft > 0 && yLeft < size.height) pts.add(Offset(0, yLeft));
    // Right edge x = w
    final yRight = (threshold - size.width * ux) / uy;
    if (yRight > 0 && yRight < size.height) pts.add(Offset(size.width, yRight));

    if (pts.length < 2) return null;
    return (pts[0], pts[1]);
  }
}

/// Clips the splash sheet along the accelerating diagonal sticker peel line.
class _StickerPeelClipper extends CustomClipper<Path> {
  final double progress;

  const _StickerPeelClipper({required this.progress});

  @override
  Path getClip(Size size) {
    final threshold = _PeelGeometry.foldThreshold(size, progress);
    final poly = _PeelGeometry.clipRectHalfPlane(size, threshold);
    final path = Path();
    if (poly.length >= 3) {
      path.addPolygon(poly, true);
    }
    return path;
  }

  @override
  bool shouldReclip(covariant _StickerPeelClipper oldClipper) =>
      oldClipper.progress != progress;
}

/// Renders the physical curled matte sticker backing lip & soft cast crease
/// shadow right along the moving peel seam.
class _StickerPeelLipPainter extends CustomPainter {
  final double progress;
  final Color backingLight;
  final Color backingMid;
  final Color backingEdge;
  final Color creaseColor;
  final bool isDark;

  const _StickerPeelLipPainter({
    required this.progress,
    required this.backingLight,
    required this.backingMid,
    required this.backingEdge,
    required this.creaseColor,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0.0 || progress >= 1.0) return;
    final threshold = _PeelGeometry.foldThreshold(size, progress);
    final seg = _PeelGeometry.foldSegment(size, threshold);
    if (seg == null) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    final (a, b) = seg;
    final ux = _PeelGeometry.ux;
    final uy = _PeelGeometry.uy;

    // Physical curl thickness ramps in smoothly then tapers cleanly as it leaves top-left
    final envelope = math.sin(progress.clamp(0.0, 1.0) * math.pi);
    final lipDepth = (54.0 * envelope).clamp(14.0, 56.0);
    final shadowDepth = lipDepth + 24.0;

    // 1. Soft shadow cast by the curled lip onto the unpeeled splash surface (-u side)
    final shadowPath = Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(b.dx - ux * shadowDepth, b.dy - uy * shadowDepth)
      ..lineTo(a.dx - ux * shadowDepth, a.dy - uy * shadowDepth)
      ..close();

    final mid = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
    final shadowPaint = Paint()
      ..shader = ui.Gradient.linear(
        mid,
        Offset(mid.dx - ux * shadowDepth, mid.dy - uy * shadowDepth),
        [
          Colors.black.withAlpha(isDark ? 115 : 54),
          Colors.black.withAlpha(isDark ? 45 : 18),
          Colors.black.withAlpha(0),
        ],
        const [0.0, 0.55, 1.0],
      );
    canvas.drawPath(shadowPath, shadowPaint);

    // 2. Curled matte sticker underside flap folding over (-u side)
    final lipPath = Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(b.dx - ux * lipDepth, b.dy - uy * lipDepth)
      ..lineTo(a.dx - ux * lipDepth, a.dy - uy * lipDepth)
      ..close();

    final lipPaint = Paint()
      ..shader = ui.Gradient.linear(
        mid,
        Offset(mid.dx - ux * lipDepth, mid.dy - uy * lipDepth),
        [
          backingEdge,
          backingLight,
          backingMid,
        ],
        const [0.0, 0.38, 1.0],
      );
    canvas.drawPath(lipPath, lipPaint);

    // 3. Crisp hairline highlight right along the peel crease
    final creasePaint = Paint()
      ..color = creaseColor.withAlpha(isDark ? 120 : 140)
      ..strokeWidth = 1.0;
    canvas.drawLine(a, b, creasePaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StickerPeelLipPainter old) =>
      old.progress != progress || old.isDark != isDark;
}
