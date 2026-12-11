import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';

/// Centered app-logo selector section placed at the bottom of the Profil page
/// (right before Social Media buttons):
/// - Left: classic Sticko logo (`lib/images/sticko-app.png`)
/// - Center: interactive left/right swap arrow control
/// - Right: modern v2 Sticko logo (`lib/images/sticko-app-v2.png`)
///
/// Selecting the inactive logo or tapping the center arrows launches a blurred
/// autofocus 0% -> 100% progress animation, updates all in-app Sticko logos
/// reactively via [AppPreferencesService], and switches the Android APK launcher
/// icon via `<activity-alias>`.
class AppLogoSwitcherSection extends StatefulWidget {
  const AppLogoSwitcherSection({super.key});

  @override
  State<AppLogoSwitcherSection> createState() => _AppLogoSwitcherSectionState();
}

class _AppLogoSwitcherSectionState extends State<AppLogoSwitcherSection> {
  final _prefs = AppPreferencesService();
  bool _isSwitching = false;

  Future<void> _switchToVariant(AppLogoVariant target) async {
    if (_isSwitching || _prefs.appLogoVariant == target) return;

    final previous = _prefs.appLogoVariant;
    setState(() => _isSwitching = true);
    HapticFeedback.selectionClick();

    try {
      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierLabel: 'Mengubah Logo Sticko',
        barrierColor: Colors.black.withAlpha(135),
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (dialogCtx, _, _) {
          return _AppLogoAutofocusOverlay(
            fromVariant: previous,
            toVariant: target,
            onApplyPreference: () async {
              await _prefs.setAppLogoVariant(target);
            },
          );
        },
        transitionBuilder: (ctx, animation, _, child) {
          final eased = Curves.easeOutCubic.transform(animation.value);
          return FadeTransition(
            opacity: AlwaysStoppedAnimation<double>(eased),
            child: Transform.scale(
              scale: 0.94 + (0.06 * eased),
              child: child,
            ),
          );
        },
      );

      // Apply native Android launcher icon alias after 100% animation completes
      // and preference is safely persisted to disk.
      await WhatsAppStickersService.setAppLauncherIcon(target.key);

      if (mounted) {
        AppNotification.show(
          context,
          message: 'Logo Sticko diubah ke ${target.label}',
          isSuccess: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSwitching = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: _prefs,
      builder: (context, _) {
        final active = _prefs.appLogoVariant;
        final isClassic = active == AppLogoVariant.classic;
        final isModern = active == AppLogoVariant.modern;

        return Column(
          children: [
            Text(
              'Tampilan Logo APK',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: c.onSurface,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Pilih logo lama atau logo baru',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            StickoCard(
              key: const Key('app_logo_switcher_card'),
              showShadow: false,
              color: Colors.transparent,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _LogoChoiceTile(
                    tileKey: const Key('app_logo_classic_option'),
                    variant: AppLogoVariant.classic,
                    isSelected: isClassic,
                    colors: c,
                    onTap: () => _switchToVariant(AppLogoVariant.classic),
                  ),
                  const SizedBox(width: 18),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 22),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: const Key('app_logo_swap_btn'),
                        onTap: () => _switchToVariant(
                          isClassic
                              ? AppLogoVariant.modern
                              : AppLogoVariant.classic,
                        ),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 44,
                          height: 36,
                          decoration: BoxDecoration(
                            color: c.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: c.outlineVariant.withAlpha(110),
                            ),
                          ),
                          alignment: Alignment.center,
                          child: AnimatedRotation(
                            turns: isModern ? 0.5 : 0.0,
                            duration: const Duration(milliseconds: 280),
                            curve: Curves.easeOutCubic,
                            child: Icon(
                              Icons.swap_horiz_rounded,
                              size: 22,
                              color: c.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 18),
                  _LogoChoiceTile(
                    tileKey: const Key('app_logo_modern_option'),
                    variant: AppLogoVariant.modern,
                    isSelected: isModern,
                    colors: c,
                    onTap: () => _switchToVariant(AppLogoVariant.modern),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _LogoChoiceTile extends StatelessWidget {
  final Key tileKey;
  final AppLogoVariant variant;
  final bool isSelected;
  final StickoColors colors;
  final VoidCallback onTap;

  const _LogoChoiceTile({
    required this.tileKey,
    required this.variant,
    required this.isSelected,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: tileKey,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            width: 72,
            height: 72,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isSelected
                    ? colors.primary
                    : colors.outlineVariant.withAlpha(90),
                width: isSelected ? 2 : 1,
              ),
            ),
            child: Stack(
              children: [
                Center(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: isSelected ? 1.0 : 0.68,
                    child: StickoBrandLogo(
                      size: 60,
                      borderRadius: 13,
                      variantOverride: variant,
                    ),
                  ),
                ),
                if (isSelected)
                  Positioned(
                    right: 1,
                    bottom: 1,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: colors.surfaceContainerLowest,
                          width: 1.5,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.check_rounded,
                        size: 11,
                        color: colors.onPrimary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          Text(
            variant.label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? colors.onSurface : colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen blurred autofocus loading overlay showing 0% -> 100% progress,
/// corner autofocus brackets tightening onto the new logo, and a sleek linear
/// progress bar indicator underneath.
class _AppLogoAutofocusOverlay extends StatefulWidget {
  final AppLogoVariant fromVariant;
  final AppLogoVariant toVariant;
  final Future<void> Function() onApplyPreference;

  const _AppLogoAutofocusOverlay({
    required this.fromVariant,
    required this.toVariant,
    required this.onApplyPreference,
  });

  @override
  State<_AppLogoAutofocusOverlay> createState() =>
      _AppLogoAutofocusOverlayState();
}

class _AppLogoAutofocusOverlayState extends State<_AppLogoAutofocusOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _applied = false;
  bool _didCompleteHaptic = false;

  // 0.0 -> 0.82 ramps 0%..100% smoothly (~1380ms); 0.82 -> 1.0 holds at 100% (~300ms)
  static const double _rampEnd = 0.82;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1680),
    )
      ..addListener(_onTick)
      ..addStatusListener(_onStatus)
      ..forward();
  }

  void _onTick() {
    final p = _easedProgress(_controller.value);
    if (!_applied && p >= 0.62) {
      _applied = true;
      widget.onApplyPreference();
    }
    if (!_didCompleteHaptic && p >= 1.0) {
      _didCompleteHaptic = true;
      HapticFeedback.mediumImpact();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onTick);
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  double _easedProgress(double raw) {
    final normalized = (raw / _rampEnd).clamp(0.0, 1.0);
    return Curves.easeInOutCubic.transform(normalized);
  }

  String _stageCaption(int percent) {
    if (percent >= 100) return '${widget.toVariant.label} aktif';
    if (percent >= 72) return 'Menyelaraskan ikon APK...';
    if (percent >= 35) return 'Memperbarui tampilan aplikasi...';
    return 'Menyiapkan tampilan logo...';
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return PopScope(
      canPop: false,
      child: Material(
        type: MaterialType.transparency,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Center(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                final progress = _easedProgress(_controller.value);
                final percent = (progress * 100).round().clamp(0, 100);
                final isDone = percent >= 100;

                // Morph crossfade between old logo (0..45%) and new logo (45..100%)
                final showNew = progress >= 0.45;
                final phaseT = showNew
                    ? ((progress - 0.45) / 0.55).clamp(0.0, 1.0)
                    : (progress / 0.45).clamp(0.0, 1.0);
                final logoScale = showNew
                    ? 0.84 +
                        (0.16 * Curves.easeOutBack.transform(phaseT).clamp(0.0, 1.12))
                    : 1.0 - (0.14 * Curves.easeInCubic.transform(phaseT));
                final logoOpacity = showNew
                    ? Curves.easeOutCubic.transform(phaseT).clamp(0.0, 1.0)
                    : (1.0 - phaseT).clamp(0.0, 1.0);

                // Autofocus corner brackets lock smoothly in as progress nears 100%
                final holdT =
                    ((_controller.value - _rampEnd) / (1.0 - _rampEnd))
                        .clamp(0.0, 1.0);
                final checkScale = isDone
                    ? Curves.easeOutBack.transform(
                        math.min(1.0, holdT * 2.4),
                      )
                    : 0.0;

                return Container(
                  key: const Key('app_logo_autofocus_overlay'),
                  width: 276,
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: c.outlineVariant.withAlpha(90),
                      width: 1,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Autofocus viewfinder frame + morphing hero logo
                      SizedBox(
                        width: 118,
                        height: 118,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Positioned.fill(
                              child: CustomPaint(
                                painter: _AutofocusBracketsPainter(
                                  progress: progress,
                                  color: isDone ? c.primary : c.onSurface,
                                ),
                              ),
                            ),
                            Opacity(
                              opacity: logoOpacity,
                              child: Transform.scale(
                                scale: logoScale,
                                child: StickoBrandLogo(
                                  size: 84,
                                  borderRadius: 20,
                                  variantOverride: showNew
                                      ? widget.toVariant
                                      : widget.fromVariant,
                                ),
                              ),
                            ),
                            if (checkScale > 0.01)
                              Positioned(
                                right: 12,
                                bottom: 12,
                                child: Transform.scale(
                                  scale: checkScale,
                                  child: Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      color: c.primary,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: c.surfaceContainerLowest,
                                        width: 2,
                                      ),
                                    ),
                                    alignment: Alignment.center,
                                    child: Icon(
                                      Icons.check_rounded,
                                      size: 14,
                                      color: c.onPrimary,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),

                      // Crisp tabular 0% -> 100% percentage counter
                      Text(
                        '$percent%',
                        key: const Key('app_logo_loading_percent'),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: c.onSurface,
                          letterSpacing: -0.6,
                          height: 1.0,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Minimalist linear progress indicator directly underneath
                      ClipRRect(
                        key: const Key('app_logo_loading_bar'),
                        borderRadius: BorderRadius.circular(999),
                        child: Container(
                          width: 212,
                          height: 5,
                          color: c.surfaceContainerHigh,
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: progress.clamp(0.0, 1.0),
                            child: Container(
                              decoration: BoxDecoration(
                                color: c.primary,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      // Concise live status caption
                      Text(
                        _stageCaption(percent),
                        textAlign: TextAlign.center,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight:
                              isDone ? FontWeight.w600 : FontWeight.w500,
                          color: isDone ? c.onSurface : c.onSurfaceVariant,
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
    );
  }
}

/// Paints 4 minimalist camera-style autofocus corner brackets that tighten
/// cleanly onto the hero logo as progress advances from 0% to 100%.
class _AutofocusBracketsPainter extends CustomPainter {
  final double progress;
  final Color color;

  _AutofocusBracketsPainter({
    required this.progress,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final eased = Curves.easeOutCubic.transform(progress);
    final inset = 2.0 + (8.0 * eased);
    final cornerLen = 14.0 + (4.0 * eased);
    final alpha = ((0.30 + 0.70 * eased) * 255).round().clamp(0, 255);

    final paint = Paint()
      ..color = color.withAlpha(alpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final left = inset;
    final top = inset;
    final right = size.width - inset;
    final bottom = size.height - inset;

    // Top-left bracket
    canvas.drawPath(
      Path()
        ..moveTo(left, top + cornerLen)
        ..lineTo(left, top)
        ..lineTo(left + cornerLen, top),
      paint,
    );
    // Top-right bracket
    canvas.drawPath(
      Path()
        ..moveTo(right - cornerLen, top)
        ..lineTo(right, top)
        ..lineTo(right, top + cornerLen),
      paint,
    );
    // Bottom-left bracket
    canvas.drawPath(
      Path()
        ..moveTo(left, bottom - cornerLen)
        ..lineTo(left, bottom)
        ..lineTo(left + cornerLen, bottom),
      paint,
    );
    // Bottom-right bracket
    canvas.drawPath(
      Path()
        ..moveTo(right - cornerLen, bottom)
        ..lineTo(right, bottom)
        ..lineTo(right, bottom - cornerLen),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _AutofocusBracketsPainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
