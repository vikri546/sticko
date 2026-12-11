import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

enum _RefreshPhase {
  idle,
  dragging,
  armed,
  refreshing,
  completed,
}

/// Minimalist, GSAP-inspired borderless pull-to-refresh for Sticko Beranda.
///
/// Renders strictly centered at the top with icon + text only (no background,
/// no border, no shadow):
/// 1. Dragging  : incomplete circular arc indicator + "Tarik untuk segarkan"
/// 2. Armed     : full circular indicator (pop + haptic) + "Lepas untuk segarkan"
/// 3. Refreshing: "Menyegarkan" + 3 horizontal dots bouncing up & down in wave
/// 4. Completed : animated checkmark icon + "Diperbarui", then smooth collapse
class StickoPullToRefresh extends StatefulWidget {
  final Future<void> Function() onRefresh;
  final Widget child;
  final double triggerDistance;
  final double maxPullDistance;
  final double refreshingHeight;
  final Duration minRefreshDuration;
  final Duration completeHoldDuration;

  const StickoPullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.triggerDistance = 64.0,
    this.maxPullDistance = 96.0,
    this.refreshingHeight = 48.0,
    this.minRefreshDuration = const Duration(milliseconds: 520),
    this.completeHoldDuration = const Duration(milliseconds: 280),
  });

  @override
  State<StickoPullToRefresh> createState() => _StickoPullToRefreshState();
}

class _StickoPullToRefreshState extends State<StickoPullToRefresh>
    with TickerProviderStateMixin {
  _RefreshPhase _phase = _RefreshPhase.idle;
  double _rawDrag = 0.0;
  double _extent = 0.0;
  bool _canTriggerPull = false;

  late final AnimationController _settleController;
  Animation<double>? _settleAnimation;
  double _settleTarget = 0.0;

  late final AnimationController _armedPulseController;
  late final AnimationController _dotsController;
  late final AnimationController _completeController;

  Timer? _minDurationTimer;

  static const int _checkmarkDrawMs = 340;

  @override
  void initState() {
    super.initState();

    _settleController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    )..addListener(_onSettleTick);

    _armedPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );

    _dotsController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 920),
    );

    _completeController = AnimationController(
      vsync: this,
      duration: Duration(
        milliseconds:
            _checkmarkDrawMs + widget.completeHoldDuration.inMilliseconds,
      ),
    );
  }

  @override
  void dispose() {
    _minDurationTimer?.cancel();
    _settleController.removeListener(_onSettleTick);
    _settleController.dispose();
    _armedPulseController.dispose();
    _dotsController.dispose();
    _completeController.dispose();
    super.dispose();
  }

  void _onSettleTick() {
    final anim = _settleAnimation;
    if (anim == null || !mounted) return;
    setState(() {
      _extent = anim.value;
    });
  }

  double _applyRubberBand(double raw) {
    if (raw <= 0) return 0.0;
    final damped = (raw * 0.62) / (1.0 + raw / 320.0);
    return damped.clamp(0.0, widget.maxPullDistance);
  }

  Future<void> _animateExtentTo(
    double target, {
    Duration duration = const Duration(milliseconds: 260),
    Curve curve = Curves.easeOutCubic,
  }) async {
    _settleController.stop();
    _settleTarget = target;
    _settleController.duration = duration;
    _settleAnimation = Tween<double>(
      begin: _extent,
      end: target,
    ).animate(CurvedAnimation(parent: _settleController, curve: curve));
    await _settleController.forward(from: 0.0);
  }

  Future<void> _cancellableDelay(
    Duration duration,
    void Function(Timer?) assign,
  ) {
    if (duration <= Duration.zero) return Future<void>.value();
    final completer = Completer<void>();
    final timer = Timer(duration, () {
      assign(null);
      if (!completer.isCompleted) completer.complete();
    });
    assign(timer);
    return completer.future;
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification.metrics.axis != Axis.vertical) return false;

    if (_phase == _RefreshPhase.refreshing ||
        _phase == _RefreshPhase.completed) {
      return false;
    }

    if (notification is ScrollStartNotification) {
      _canTriggerPull = notification.metrics.extentBefore <= 0.5;
    } else if (notification is OverscrollNotification) {
      if (_canTriggerPull &&
          notification.dragDetails != null &&
          notification.overscroll < 0) {
        _handlePullDelta(-notification.overscroll);
      } else if (_rawDrag > 0 && notification.overscroll > 0) {
        _handlePullDelta(-notification.overscroll);
      }
    } else if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta ?? 0.0;
      if (_canTriggerPull &&
          notification.metrics.pixels < 0 &&
          notification.dragDetails != null) {
        _handlePullDelta(-delta);
      } else if (_rawDrag > 0 && delta > 0) {
        _handlePullDelta(-delta);
      }
    } else if (notification is ScrollEndNotification) {
      _canTriggerPull = false;
      _handleRelease();
    }

    return false;
  }

  void _handlePullDelta(double delta) {
    if (_settleController.isAnimating) {
      _settleController.stop();
    }

    final nextRaw = math.max(0.0, _rawDrag + delta);
    final nextExtent = _applyRubberBand(nextRaw);

    if (nextExtent <= 0.5) {
      if (_phase != _RefreshPhase.idle || _extent != 0.0) {
        setState(() {
          _rawDrag = 0.0;
          _extent = 0.0;
          _phase = _RefreshPhase.idle;
        });
      }
      return;
    }

    final crossedIntoArmed =
        nextExtent >= widget.triggerDistance && _phase != _RefreshPhase.armed;
    final nextPhase = nextExtent >= widget.triggerDistance
        ? _RefreshPhase.armed
        : _RefreshPhase.dragging;

    if (crossedIntoArmed) {
      HapticFeedback.lightImpact();
      _armedPulseController.forward(from: 0.0);
    }

    setState(() {
      _rawDrag = nextRaw;
      _extent = nextExtent;
      _phase = nextPhase;
    });
  }

  void _handleRelease() {
    if (_phase == _RefreshPhase.armed) {
      _startRefresh();
    } else if (_phase == _RefreshPhase.dragging) {
      _cancelPull();
    }
  }

  Future<void> _cancelPull() async {
    if (_settleController.isAnimating && _settleTarget == 0.0) return;
    _rawDrag = 0.0;
    await _animateExtentTo(
      0.0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;
    if (_phase == _RefreshPhase.dragging || _phase == _RefreshPhase.armed) {
      setState(() {
        _extent = 0.0;
        _phase = _RefreshPhase.idle;
      });
    }
  }

  Future<void> _startRefresh() async {
    _rawDrag = 0.0;
    setState(() {
      _phase = _RefreshPhase.refreshing;
    });

    _dotsController.repeat();

    final settleFuture = _animateExtentTo(
      widget.refreshingHeight,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOutCubic,
    );

    final minDelay = _cancellableDelay(
      widget.minRefreshDuration,
      (t) => _minDurationTimer = t,
    );

    try {
      await Future.wait<void>([
        settleFuture,
        minDelay,
        widget.onRefresh(),
      ]);
    } catch (_) {
      // Ensure visual teardown completes even if refresh throws.
    }

    if (!mounted) return;

    _dotsController.stop();
    HapticFeedback.selectionClick();
    setState(() {
      _phase = _RefreshPhase.completed;
    });

    await _completeController.forward(from: 0.0);
    if (!mounted) return;

    await _animateExtentTo(
      0.0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeInOutCubic,
    );
    if (!mounted) return;

    _completeController.reset();
    _armedPulseController.reset();
    setState(() {
      _extent = 0.0;
      _rawDrag = 0.0;
      _phase = _RefreshPhase.idle;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final progress = (_extent / widget.triggerDistance).clamp(0.0, 1.0);
    final showHeader = _extent > 2.0 || _phase != _RefreshPhase.idle;

    final entrance = _phase == _RefreshPhase.refreshing ||
            _phase == _RefreshPhase.completed
        ? (_extent / widget.refreshingHeight).clamp(0.0, 1.0)
        : Curves.easeOutCubic.transform(progress);
    final headerOpacity = (entrance * 1.25).clamp(0.0, 1.0);
    final headerScale = 0.92 + (0.08 * entrance);

    final completeDrawFraction = _checkmarkDrawMs /
        math.max(
          1,
          _checkmarkDrawMs + widget.completeHoldDuration.inMilliseconds,
        );

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerUp: (_) {
        _canTriggerPull = false;
        if (_phase == _RefreshPhase.dragging || _phase == _RefreshPhase.armed) {
          _handleRelease();
        }
      },
      onPointerCancel: (_) {
        _canTriggerPull = false;
        if (_phase == _RefreshPhase.dragging || _phase == _RefreshPhase.armed) {
          _cancelPull();
        }
      },
      child: ClipRect(
        child: Stack(
          children: [
            Transform.translate(
              offset: Offset(0, _extent),
              child: NotificationListener<OverscrollIndicatorNotification>(
                onNotification: (notification) {
                  if (notification.depth == 0 && notification.leading) {
                    notification.disallowIndicator();
                  }
                  return false;
                },
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleScrollNotification,
                  child: widget.child,
                ),
              ),
            ),
            if (showHeader)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: _extent,
                child: ClipRect(
                  child: OverflowBox(
                    minHeight: 0,
                    maxHeight: widget.maxPullDistance,
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      height: math.max(_extent, widget.refreshingHeight),
                      child: Center(
                        child: Opacity(
                          opacity: headerOpacity,
                          child: Transform.scale(
                            scale: headerScale,
                            child: _MinimalRefreshHeader(
                              key: const Key('sticko_pull_refresh_indicator'),
                              colors: c,
                              phase: _phase,
                              progress: progress,
                              armedPulse: _armedPulseController,
                              dotsLoop: _dotsController,
                              completeProgress: _completeController,
                              completeDrawFraction: completeDrawFraction,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Pure borderless, background-free, shadow-free top centered indicator.
class _MinimalRefreshHeader extends StatelessWidget {
  final StickoColors colors;
  final _RefreshPhase phase;
  final double progress;
  final Animation<double> armedPulse;
  final Animation<double> dotsLoop;
  final Animation<double> completeProgress;
  final double completeDrawFraction;

  const _MinimalRefreshHeader({
    super.key,
    required this.colors,
    required this.phase,
    required this.progress,
    required this.armedPulse,
    required this.dotsLoop,
    required this.completeProgress,
    required this.completeDrawFraction,
  });

  String _nonRefreshingLabel() {
    switch (phase) {
      case _RefreshPhase.idle:
      case _RefreshPhase.dragging:
        return 'Tarik untuk segarkan';
      case _RefreshPhase.armed:
        return 'Lepas untuk segarkan';
      case _RefreshPhase.completed:
        return 'Diperbarui';
      case _RefreshPhase.refreshing:
        return 'Menyegarkan';
    }
  }

  TextStyle _textStyle(bool emphasized) {
    return GoogleFonts.plusJakartaSans(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
      color: emphasized ? colors.onSurface : colors.onSurfaceVariant,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isRefreshing = phase == _RefreshPhase.refreshing;

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutExpo,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.35),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        );
      },
      child: isRefreshing
          ? Row(
              key: const ValueKey<String>('refreshing_row'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(
                  'Menyegarkan',
                  maxLines: 1,
                  softWrap: false,
                  style: _textStyle(true),
                ),
                const SizedBox(width: 7),
                AnimatedBuilder(
                  animation: dotsLoop,
                  builder: (context, _) {
                    return SizedBox(
                      width: 24,
                      height: 16,
                      child: CustomPaint(
                        painter: _BouncingDotsPainter(
                          t: dotsLoop.value,
                          color: colors.primary,
                        ),
                      ),
                    );
                  },
                ),
              ],
            )
          : Row(
              key: const ValueKey<String>('icon_label_row'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                AnimatedBuilder(
                  animation: Listenable.merge([armedPulse, completeProgress]),
                  builder: (context, _) {
                    final pulseT = armedPulse.value;
                    final popScale = phase == _RefreshPhase.armed && pulseT > 0
                        ? 1.0 +
                            0.16 *
                                math.sin(
                                  Curves.easeOutCubic.transform(pulseT) *
                                      math.pi,
                                )
                        : 1.0;

                    return Transform.scale(
                      scale: popScale,
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CustomPaint(
                          painter: _MinimalIndicatorPainter(
                            phase: phase,
                            progress: progress,
                            armedPulse: pulseT,
                            completeValue: (completeProgress.value /
                                    completeDrawFraction)
                                .clamp(0.0, 1.0),
                            primaryColor: colors.primary,
                            mutedColor: colors.onSurfaceVariant,
                            trackColor: colors.outlineVariant.withAlpha(90),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(width: 8),
                AnimatedSize(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.centerLeft,
                  child: ClipRect(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      switchInCurve: Curves.easeOutExpo,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) {
                        final label = _nonRefreshingLabel();
                        final isIncoming = child.key == ValueKey<String>(label);
                        final offsetTween = isIncoming
                            ? Tween<Offset>(
                                begin: const Offset(0, 0.72),
                                end: Offset.zero,
                              )
                            : Tween<Offset>(
                                begin: const Offset(0, -0.72),
                                end: Offset.zero,
                              );
                        return FadeTransition(
                          opacity: animation,
                          child: SlideTransition(
                            position: offsetTween.animate(animation),
                            child: child,
                          ),
                        );
                      },
                      child: Text(
                        _nonRefreshingLabel(),
                        key: ValueKey<String>(_nonRefreshingLabel()),
                        maxLines: 1,
                        softWrap: false,
                        style: _textStyle(phase != _RefreshPhase.dragging),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// Draws state 1 (not-full arc), state 2 (full ring + subtle wave), and state 4 (checkmark).
class _MinimalIndicatorPainter extends CustomPainter {
  final _RefreshPhase phase;
  final double progress;
  final double armedPulse;
  final double completeValue;
  final Color primaryColor;
  final Color mutedColor;
  final Color trackColor;

  _MinimalIndicatorPainter({
    required this.phase,
    required this.progress,
    required this.armedPulse,
    required this.completeValue,
    required this.primaryColor,
    required this.mutedColor,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 1.8;
    final rect = Rect.fromCircle(center: center, radius: radius);

    if (phase == _RefreshPhase.completed) {
      _paintCheckmark(canvas, center);
      return;
    }

    // Subtle track ring for dragging/armed indicator
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawCircle(center, radius, trackPaint);

    if (phase == _RefreshPhase.armed) {
      // Subtle GSAP expo.out ripple on crossing threshold
      if (armedPulse > 0.0 && armedPulse < 1.0) {
        final waveT = Curves.easeOutExpo.transform(armedPulse);
        final wavePaint = Paint()
          ..color = primaryColor.withAlpha(((1.0 - waveT) * 75).round())
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1;
        canvas.drawCircle(center, radius + (waveT * 3.8), wavePaint);
      }

      // State 2: Full circular indicator
      final fullPaint = Paint()
        ..color = primaryColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.9;
      canvas.drawCircle(center, radius, fullPaint);
      return;
    }

    // State 1: Incomplete circular arc scrubbed smoothly with pull progress (capped < full)
    final eased = Curves.easeOutCubic.transform(progress);
    final sweepAngle = (0.1 + eased * 0.76) * (math.pi * 2.0);
    final startAngle = -math.pi / 2 + (eased * math.pi * 0.45);
    final arcPaint = Paint()
      ..color = Color.lerp(mutedColor, primaryColor, eased)!
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, startAngle, sweepAngle, false, arcPaint);
  }

  void _paintCheckmark(Canvas canvas, Offset center) {
    final t = Curves.easeOutCubic.transform(completeValue);
    if (t <= 0.0) return;

    final checkPath = Path()
      ..moveTo(center.dx - 5.2, center.dy + 0.4)
      ..lineTo(center.dx - 1.5, center.dy + 4.1)
      ..lineTo(center.dx + 5.6, center.dy - 3.6);

    final partial = Path();
    for (final metric in checkPath.computeMetrics()) {
      partial.addPath(
        metric.extractPath(0.0, metric.length * t),
        Offset.zero,
      );
    }

    final checkPaint = Paint()
      ..color = primaryColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(partial, checkPaint);
  }

  @override
  bool shouldRepaint(covariant _MinimalIndicatorPainter oldDelegate) {
    return oldDelegate.phase != phase ||
        oldDelegate.progress != progress ||
        oldDelegate.armedPulse != armedPulse ||
        oldDelegate.completeValue != completeValue ||
        oldDelegate.primaryColor != primaryColor ||
        oldDelegate.mutedColor != mutedColor ||
        oldDelegate.trackColor != trackColor;
  }
}

/// Draws 3 horizontal minimalist dots animating smoothly up and down in a staggered wave.
class _BouncingDotsPainter extends CustomPainter {
  final double t;
  final Color color;

  _BouncingDotsPainter({
    required this.t,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final baseY = size.height * 0.64;
    const dotSpacing = 7.2;
    final startX = (size.width - (dotSpacing * 2)) / 2;

    for (int i = 0; i < 3; i++) {
      // GSAP-style staggered wave with crisp upward bounce and clean settle
      final local = (t - (i * 0.16) + 1.0) % 1.0;
      double lift = 0.0;
      if (local < 0.56) {
        final u = local / 0.56;
        lift = math.pow(math.sin(u * math.pi), 1.35).toDouble();
      }

      final cx = startX + (i * dotSpacing);
      final cy = baseY - (4.6 * lift);
      final radius = 1.85 + (0.3 * lift);
      final alpha = ((0.42 + 0.58 * lift) * 255).round().clamp(0, 255);

      final paint = Paint()
        ..color = color.withAlpha(alpha)
        ..style = PaintingStyle.fill;
      canvas.drawCircle(Offset(cx, cy), radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BouncingDotsPainter oldDelegate) {
    return oldDelegate.t != t || oldDelegate.color != color;
  }
}
