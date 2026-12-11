import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

/// Minimalist, studio-grade floating bottom navigation dock with GSAP-inspired
/// Flip & elastic stretch choreography.
///
/// 4 balanced slots on a single optical baseline:
/// - Slot 0: Beranda (`selectedIndex == 0`)
/// - Slot 1: Koleksi (`selectedIndex == 1`)
/// - Slot 2: Buat (monochrome squircle action trigger with 90° spring kick)
/// - Slot 3: Profil (`selectedIndex == 2`)
class FloatingPillNavBar extends StatefulWidget {
  final int selectedIndex;
  final ValueChanged<int> onTabSelected;
  final VoidCallback? onCreatePressed;

  const FloatingPillNavBar({
    super.key,
    required this.selectedIndex,
    required this.onTabSelected,
    this.onCreatePressed,
  });

  @override
  State<FloatingPillNavBar> createState() => _FloatingPillNavBarState();
}

class _FloatingPillNavBarState extends State<FloatingPillNavBar>
    with TickerProviderStateMixin {
  late final AnimationController _slideController;
  late final AnimationController _createController;

  double _fromSlot = 0.0;
  int _targetSlot = 0;

  // GSAP-style damped back.out curve for crisp elastic landing without edge clip
  static const Curve _gsapBackOut = _GsapBackOutCurve(overshoot: 0.92);

  static int _tabToSlot(int tabIndex) {
    switch (tabIndex.clamp(0, 2)) {
      case 0:
        return 0;
      case 1:
        return 1;
      case 2:
      default:
        return 3;
    }
  }

  @override
  void initState() {
    super.initState();
    _fromSlot = _tabToSlot(widget.selectedIndex).toDouble();
    _targetSlot = _tabToSlot(widget.selectedIndex);

    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
      value: 1.0,
    );

    _createController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
  }

  @override
  void didUpdateWidget(covariant FloatingPillNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextSlot = _tabToSlot(widget.selectedIndex);
    if (nextSlot != _targetSlot) {
      // Capture current visual slot cleanly even if tapped mid-flight
      final currentT = _gsapBackOut.transform(_slideController.value);
      final currentVisualSlot =
          lerpDouble(_fromSlot, _targetSlot.toDouble(), currentT) ??
              _targetSlot.toDouble();
      _fromSlot = currentVisualSlot.clamp(0.0, 3.0);
      _targetSlot = nextSlot;
      _slideController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _slideController.dispose();
    _createController.dispose();
    super.dispose();
  }

  void _handleTabTap(int tabIndex) {
    if (tabIndex != widget.selectedIndex) {
      HapticFeedback.selectionClick();
    }
    widget.onTabSelected(tabIndex);
  }

  void _handleCreateTap() {
    HapticFeedback.lightImpact();
    _createController.forward(from: 0.0);
    widget.onCreatePressed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        StickoTheme.pageHorizontalMargin,
        0,
        StickoTheme.pageHorizontalMargin,
        12,
      ),
      child: RepaintBoundary(
        child: Container(
          height: 60,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF0E1012).withAlpha(isDark ? 92 : 18),
                blurRadius: 24,
                spreadRadius: -2,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: c.surfaceContainerLowest.withAlpha(isDark ? 240 : 246),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: c.outlineVariant.withAlpha(isDark ? 88 : 74),
                  width: 1,
                ),
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return Stack(
                    children: [
                      // GSAP Flip-style gliding elastic indicator + top accent bar
                      Positioned.fill(
                        child: IgnorePointer(
                          child: AnimatedBuilder(
                            animation: _slideController,
                            builder: (context, _) {
                              return CustomPaint(
                                key: const Key('nav_gsap_indicator'),
                                painter: _GsapDockIndicatorPainter(
                                  fromSlot: _fromSlot,
                                  targetSlot: _targetSlot,
                                  rawProgress: _slideController.value,
                                  easedProgress: _gsapBackOut
                                      .transform(_slideController.value),
                                  pillColor: isDark
                                      ? Colors.white.withAlpha(20)
                                      : Colors.black.withAlpha(11),
                                  accentBarColor: c.primary,
                                ),
                              );
                            },
                          ),
                        ),
                      ),

                      // 4 equal-width interactive dock slots on a unified optical baseline
                      Row(
                        children: [
                          Expanded(
                            child: _NavTabButton(
                              key: const Key('nav_tab_beranda'),
                              activeIcon: Icons.home_rounded,
                              inactiveIcon: Icons.home_outlined,
                              label: 'Beranda',
                              isSelected: widget.selectedIndex == 0,
                              onTap: () => _handleTabTap(0),
                            ),
                          ),
                          Expanded(
                            child: _NavTabButton(
                              key: const Key('nav_tab_koleksi'),
                              activeIcon: Icons.grid_view_rounded,
                              inactiveIcon: Icons.grid_view_outlined,
                              label: 'Koleksi',
                              isSelected: widget.selectedIndex == 1,
                              onTap: () => _handleTabTap(1),
                            ),
                          ),
                          Expanded(
                            child: _CreateActionNavButton(
                              key: const Key('add_pack_fab'),
                              animation: _createController,
                              onTap: _handleCreateTap,
                            ),
                          ),
                          Expanded(
                            child: _NavTabButton(
                              key: const Key('nav_tab_profil'),
                              activeIcon: Icons.person_rounded,
                              inactiveIcon: Icons.person_outline_rounded,
                              label: 'Profil',
                              isSelected: widget.selectedIndex == 2,
                              onTap: () => _handleTabTap(2),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Custom GSAP `back.out` easing curve for crisp elastic settle.
class _GsapBackOutCurve extends Curve {
  final double overshoot;

  const _GsapBackOutCurve({this.overshoot = 1.0});

  @override
  double transformInternal(double t) {
    final p = t - 1.0;
    return 1.0 + p * p * ((overshoot + 1.0) * p + overshoot);
  }
}

/// Paints the GSAP-inspired elastic gliding pill backdrop and synchronized
/// top accent micro-bar with velocity-based squash & stretch.
class _GsapDockIndicatorPainter extends CustomPainter {
  final double fromSlot;
  final int targetSlot;
  final double rawProgress;
  final double easedProgress;
  final Color pillColor;
  final Color accentBarColor;

  _GsapDockIndicatorPainter({
    required this.fromSlot,
    required this.targetSlot,
    required this.rawProgress,
    required this.easedProgress,
    required this.pillColor,
    required this.accentBarColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final slotWidth = size.width / 4.0;
    final basePillWidth = (slotWidth - 8.0).clamp(46.0, 96.0);
    final distanceSlots = (targetSlot - fromSlot).abs();
    final direction = targetSlot >= fromSlot ? 1.0 : -1.0;

    // Velocity-proportional mid-flight elastic stretch (GSAP squash & stretch)
    final isTraveling = distanceSlots > 0.01 && rawProgress < 1.0;
    final burst = (isTraveling && rawProgress < 0.62)
        ? math.sin((rawProgress / 0.62) * math.pi)
        : 0.0;

    final pillStretch =
        math.min(20.0, 8.5 * distanceSlots.clamp(1.0, 3.0)) * burst;
    final currentPillWidth = basePillWidth + pillStretch;

    final startCenter = (fromSlot + 0.5) * slotWidth;
    final endCenter = (targetSlot + 0.5) * slotWidth;
    final centerX = lerpDouble(startCenter, endCenter, easedProgress)!;

    // Slight trailing bias during stretch for fluid momentum feel
    final biasedCenterX = centerX - (pillStretch * 0.14 * direction);
    final minLeft = 2.0;
    final maxLeft = math.max(minLeft, size.width - currentPillWidth - 2.0);
    final pillLeft =
        (biasedCenterX - currentPillWidth / 2).clamp(minLeft, maxLeft);

    const pillTop = 6.0;
    final pillHeight = math.max(0.0, size.height - 12.0);
    final pillRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(pillLeft, pillTop, currentPillWidth, pillHeight),
      const Radius.circular(14),
    );

    final pillPaint = Paint()
      ..color = pillColor
      ..style = PaintingStyle.fill;
    canvas.drawRRect(pillRect, pillPaint);

    // Precision minimalist top micro-bar gliding & stretching in sync
    final barWidth = 18.0 + (14.0 * burst);
    final double barCenterX = centerX
        .clamp(
          barWidth / 2 + 6.0,
          math.max(barWidth / 2 + 6.0, size.width - barWidth / 2 - 6.0),
        )
        .toDouble();
    final barRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(barCenterX, 2.2),
        width: barWidth,
        height: 2.5,
      ),
      const Radius.circular(999),
    );
    final barPaint = Paint()
      ..color = accentBarColor
      ..style = PaintingStyle.fill;
    canvas.drawRRect(barRect, barPaint);
  }

  @override
  bool shouldRepaint(covariant _GsapDockIndicatorPainter oldDelegate) {
    return oldDelegate.fromSlot != fromSlot ||
        oldDelegate.targetSlot != targetSlot ||
        oldDelegate.rawProgress != rawProgress ||
        oldDelegate.easedProgress != easedProgress ||
        oldDelegate.pillColor != pillColor ||
        oldDelegate.accentBarColor != accentBarColor;
  }
}

class _NavTabButton extends StatefulWidget {
  final IconData activeIcon;
  final IconData inactiveIcon;
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _NavTabButton({
    super.key,
    required this.activeIcon,
    required this.inactiveIcon,
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_NavTabButton> createState() => _NavTabButtonState();
}

class _NavTabButtonState extends State<_NavTabButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounceController;
  bool _isPressed = false;

  @override
  void initState() {
    super.initState();
    _bounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
      value: 1.0,
    );
  }

  @override
  void didUpdateWidget(covariant _NavTabButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!oldWidget.isSelected && widget.isSelected) {
      _bounceController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _bounceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final targetColor =
        widget.isSelected ? c.primary : c.onSurfaceVariant.withAlpha(190);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) => setState(() => _isPressed = false),
      onTapCancel: () => setState(() => _isPressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _isPressed ? 0.92 : 1.0,
        duration: const Duration(milliseconds: 95),
        curve: Curves.easeOutQuad,
        child: SizedBox(
          height: double.infinity,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // GSAP back.out icon lift & micro-bounce on activation
              AnimatedBuilder(
                animation: _bounceController,
                builder: (context, child) {
                  final t = _bounceController.value;
                  final activeBounce = widget.isSelected && t < 1.0
                      ? math.sin(Curves.easeOutCubic.transform(t) * math.pi)
                      : 0.0;
                  final iconScale = 1.0 + (0.14 * activeBounce);
                  final iconDy = -2.2 * activeBounce;

                  return Transform.translate(
                    offset: Offset(0, iconDy),
                    child: Transform.scale(
                      scale: iconScale,
                      child: child,
                    ),
                  );
                },
                child: SizedBox(
                  height: 24,
                  child: Center(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      child: Icon(
                        widget.isSelected
                            ? widget.activeIcon
                            : widget.inactiveIcon,
                        key: ValueKey<bool>(widget.isSelected),
                        size: 21,
                        color: targetColor,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 3),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 10.5,
                  height: 1.15,
                  fontWeight:
                      widget.isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: targetColor,
                  letterSpacing: widget.isSelected ? 0.15 : 0.1,
                ),
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CreateActionNavButton extends StatefulWidget {
  final AnimationController animation;
  final VoidCallback onTap;

  const _CreateActionNavButton({
    super.key,
    required this.animation,
    required this.onTap,
  });

  @override
  State<_CreateActionNavButton> createState() => _CreateActionNavButtonState();
}

class _CreateActionNavButtonState extends State<_CreateActionNavButton> {
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _isPressed = true),
      onTapUp: (_) => setState(() => _isPressed = false),
      onTapCancel: () => setState(() => _isPressed = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _isPressed ? 0.91 : 1.0,
        duration: const Duration(milliseconds: 95),
        curve: Curves.easeOutQuad,
        child: SizedBox(
          height: double.infinity,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedBuilder(
                animation: widget.animation,
                builder: (context, child) {
                  final t = widget.animation.value;
                  final pulse = t > 0.0 && t < 1.0
                      ? math.sin(Curves.easeOutCubic.transform(t) * math.pi)
                      : 0.0;
                  final rotation =
                      Curves.easeOutBack.transform(t).clamp(0.0, 1.18) *
                          (math.pi / 2);

                  return Transform.scale(
                    scale: 1.0 + (0.09 * pulse),
                    child: Container(
                      width: 34,
                      height: 24,
                      decoration: BoxDecoration(
                        color: c.primary,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Center(
                        child: Transform.rotate(
                          angle: rotation,
                          child: Icon(
                            Icons.add_rounded,
                            size: 17,
                            color: c.onPrimary,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 3),
              Text(
                'Buat',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 10.5,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  color: c.onSurfaceVariant.withAlpha(210),
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
