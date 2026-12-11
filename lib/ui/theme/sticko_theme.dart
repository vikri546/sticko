import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Semantic color tokens derived directly from `sticko_stitch_design/design_system.md`
/// and the Stitch HTML Tailwind palettes (Light default + clean monochrome Dark).
@immutable
class StickoColors extends ThemeExtension<StickoColors> {
  final Color surface;
  final Color surfaceContainerLowest;
  final Color surfaceContainerLow;
  final Color surfaceContainer;
  final Color surfaceContainerHigh;
  final Color surfaceContainerHighest;
  final Color primary;
  final Color onPrimary;
  final Color primaryContainer;
  final Color secondary;
  final Color secondaryFixed;
  final Color onSecondaryFixed;
  final Color secondaryContainer;
  final Color onSecondaryContainer;
  final Color tertiaryFixed;
  final Color onTertiaryFixed;
  final Color onSurface;
  final Color onSurfaceVariant;
  final Color outline;
  final Color outlineVariant;
  final Color inverseSurface;
  final Color inverseOnSurface;
  final Color error;
  final Color errorContainer;
  final Color success;
  final Color hotBadgeBg;
  final Color hotBadgeText;

  const StickoColors({
    required this.surface,
    required this.surfaceContainerLowest,
    required this.surfaceContainerLow,
    required this.surfaceContainer,
    required this.surfaceContainerHigh,
    required this.surfaceContainerHighest,
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.secondary,
    required this.secondaryFixed,
    required this.onSecondaryFixed,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.tertiaryFixed,
    required this.onTertiaryFixed,
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.outline,
    required this.outlineVariant,
    required this.inverseSurface,
    required this.inverseOnSurface,
    required this.error,
    required this.errorContainer,
    required this.success,
    required this.hotBadgeBg,
    required this.hotBadgeText,
  });

  static const StickoColors light = StickoColors(
    surface: Color(0xFFF8F9FA),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF3F4F5),
    surfaceContainer: Color(0xFFEDEEEF),
    surfaceContainerHigh: Color(0xFFE7E8E9),
    surfaceContainerHighest: Color(0xFFE1E3E4),
    primary: Color(0xFF000000),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFF1B1B1F),
    secondary: Color(0xFF476179),
    secondaryFixed: Color(0xFFCDE5FF),
    onSecondaryFixed: Color(0xFF001D32),
    secondaryContainer: Color(0xFFC8E2FF),
    onSecondaryContainer: Color(0xFF4C657E),
    tertiaryFixed: Color(0xFFECE1D5),
    onTertiaryFixed: Color(0xFF201B13),
    onSurface: Color(0xFF191C1D),
    onSurfaceVariant: Color(0xFF46464B),
    outline: Color(0xFF76777B),
    outlineVariant: Color(0xFFC7C6CB),
    inverseSurface: Color(0xFF2E3132),
    inverseOnSurface: Color(0xFFF0F1F2),
    error: Color(0xFFBA1A1A),
    errorContainer: Color(0xFFFFDAD6),
    success: Color(0xFF10B981),
    hotBadgeBg: Color(0xFFFEF2F2),
    hotBadgeText: Color(0xFFDC2626),
  );

  static const StickoColors dark = StickoColors(
    surface: Color(0xFF111315),
    surfaceContainerLowest: Color(0xFF1A1D20),
    surfaceContainerLow: Color(0xFF202428),
    surfaceContainer: Color(0xFF262B30),
    surfaceContainerHigh: Color(0xFF2E343A),
    surfaceContainerHighest: Color(0xFF363D44),
    primary: Color(0xFFFFFFFF),
    onPrimary: Color(0xFF121316),
    primaryContainer: Color(0xFFE3E2E6),
    secondary: Color(0xFF9EC5E8),
    secondaryFixed: Color(0xFF1E364D),
    onSecondaryFixed: Color(0xFFCDE5FF),
    secondaryContainer: Color(0xFF213A52),
    onSecondaryContainer: Color(0xFFC8E2FF),
    tertiaryFixed: Color(0xFF332D24),
    onTertiaryFixed: Color(0xFFECE1D5),
    onSurface: Color(0xFFF0F2F4),
    onSurfaceVariant: Color(0xFFA7ADB5),
    outline: Color(0xFF7A828C),
    outlineVariant: Color(0xFF343A42),
    inverseSurface: Color(0xFFF0F1F2),
    inverseOnSurface: Color(0xFF191C1D),
    error: Color(0xFFF87171),
    errorContainer: Color(0xFF4C1D1D),
    success: Color(0xFF34D399),
    hotBadgeBg: Color(0xFF3F1D1D),
    hotBadgeText: Color(0xFFFCA5A5),
  );

  static StickoColors of(BuildContext context) {
    final ext = Theme.of(context).extension<StickoColors>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  @override
  StickoColors copyWith({
    Color? surface,
    Color? surfaceContainerLowest,
    Color? surfaceContainerLow,
    Color? surfaceContainer,
    Color? surfaceContainerHigh,
    Color? surfaceContainerHighest,
    Color? primary,
    Color? onPrimary,
    Color? primaryContainer,
    Color? secondary,
    Color? secondaryFixed,
    Color? onSecondaryFixed,
    Color? secondaryContainer,
    Color? onSecondaryContainer,
    Color? tertiaryFixed,
    Color? onTertiaryFixed,
    Color? onSurface,
    Color? onSurfaceVariant,
    Color? outline,
    Color? outlineVariant,
    Color? inverseSurface,
    Color? inverseOnSurface,
    Color? error,
    Color? errorContainer,
    Color? success,
    Color? hotBadgeBg,
    Color? hotBadgeText,
  }) {
    return StickoColors(
      surface: surface ?? this.surface,
      surfaceContainerLowest:
          surfaceContainerLowest ?? this.surfaceContainerLowest,
      surfaceContainerLow: surfaceContainerLow ?? this.surfaceContainerLow,
      surfaceContainer: surfaceContainer ?? this.surfaceContainer,
      surfaceContainerHigh: surfaceContainerHigh ?? this.surfaceContainerHigh,
      surfaceContainerHighest:
          surfaceContainerHighest ?? this.surfaceContainerHighest,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      primaryContainer: primaryContainer ?? this.primaryContainer,
      secondary: secondary ?? this.secondary,
      secondaryFixed: secondaryFixed ?? this.secondaryFixed,
      onSecondaryFixed: onSecondaryFixed ?? this.onSecondaryFixed,
      secondaryContainer: secondaryContainer ?? this.secondaryContainer,
      onSecondaryContainer: onSecondaryContainer ?? this.onSecondaryContainer,
      tertiaryFixed: tertiaryFixed ?? this.tertiaryFixed,
      onTertiaryFixed: onTertiaryFixed ?? this.onTertiaryFixed,
      onSurface: onSurface ?? this.onSurface,
      onSurfaceVariant: onSurfaceVariant ?? this.onSurfaceVariant,
      outline: outline ?? this.outline,
      outlineVariant: outlineVariant ?? this.outlineVariant,
      inverseSurface: inverseSurface ?? this.inverseSurface,
      inverseOnSurface: inverseOnSurface ?? this.inverseOnSurface,
      error: error ?? this.error,
      errorContainer: errorContainer ?? this.errorContainer,
      success: success ?? this.success,
      hotBadgeBg: hotBadgeBg ?? this.hotBadgeBg,
      hotBadgeText: hotBadgeText ?? this.hotBadgeText,
    );
  }

  @override
  StickoColors lerp(ThemeExtension<StickoColors>? other, double t) {
    if (other is! StickoColors) return this;
    return StickoColors(
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceContainerLowest: Color.lerp(
        surfaceContainerLowest,
        other.surfaceContainerLowest,
        t,
      )!,
      surfaceContainerLow:
          Color.lerp(surfaceContainerLow, other.surfaceContainerLow, t)!,
      surfaceContainer:
          Color.lerp(surfaceContainer, other.surfaceContainer, t)!,
      surfaceContainerHigh:
          Color.lerp(surfaceContainerHigh, other.surfaceContainerHigh, t)!,
      surfaceContainerHighest: Color.lerp(
        surfaceContainerHighest,
        other.surfaceContainerHighest,
        t,
      )!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      primaryContainer:
          Color.lerp(primaryContainer, other.primaryContainer, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      secondaryFixed: Color.lerp(secondaryFixed, other.secondaryFixed, t)!,
      onSecondaryFixed:
          Color.lerp(onSecondaryFixed, other.onSecondaryFixed, t)!,
      secondaryContainer:
          Color.lerp(secondaryContainer, other.secondaryContainer, t)!,
      onSecondaryContainer:
          Color.lerp(onSecondaryContainer, other.onSecondaryContainer, t)!,
      tertiaryFixed: Color.lerp(tertiaryFixed, other.tertiaryFixed, t)!,
      onTertiaryFixed: Color.lerp(onTertiaryFixed, other.onTertiaryFixed, t)!,
      onSurface: Color.lerp(onSurface, other.onSurface, t)!,
      onSurfaceVariant:
          Color.lerp(onSurfaceVariant, other.onSurfaceVariant, t)!,
      outline: Color.lerp(outline, other.outline, t)!,
      outlineVariant: Color.lerp(outlineVariant, other.outlineVariant, t)!,
      inverseSurface: Color.lerp(inverseSurface, other.inverseSurface, t)!,
      inverseOnSurface:
          Color.lerp(inverseOnSurface, other.inverseOnSurface, t)!,
      error: Color.lerp(error, other.error, t)!,
      errorContainer: Color.lerp(errorContainer, other.errorContainer, t)!,
      success: Color.lerp(success, other.success, t)!,
      hotBadgeBg: Color.lerp(hotBadgeBg, other.hotBadgeBg, t)!,
      hotBadgeText: Color.lerp(hotBadgeText, other.hotBadgeText, t)!,
    );
  }
}

/// Centralized Sticko theme builder matching the Stitch monochrome tactile system.
class StickoTheme {
  StickoTheme._();

  static const double pageHorizontalMargin = 20.0;
  static const double cardRadius = 16.0;
  static const double dialogRadius = 24.0;

  static ThemeData light() => _build(Brightness.light, StickoColors.light);
  static ThemeData dark() => _build(Brightness.dark, StickoColors.dark);

  static ThemeData _build(Brightness brightness, StickoColors c) {
    final base = brightness == Brightness.dark
        ? ThemeData.dark(useMaterial3: true)
        : ThemeData.light(useMaterial3: true);

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.primary,
      onPrimary: c.onPrimary,
      primaryContainer: c.primaryContainer,
      onPrimaryContainer: c.onPrimary,
      secondary: c.secondary,
      onSecondary: Colors.white,
      secondaryContainer: c.secondaryContainer,
      onSecondaryContainer: c.onSecondaryContainer,
      surface: c.surface,
      onSurface: c.onSurface,
      surfaceContainerLowest: c.surfaceContainerLowest,
      surfaceContainerLow: c.surfaceContainerLow,
      surfaceContainer: c.surfaceContainer,
      surfaceContainerHigh: c.surfaceContainerHigh,
      surfaceContainerHighest: c.surfaceContainerHighest,
      onSurfaceVariant: c.onSurfaceVariant,
      outline: c.outline,
      outlineVariant: c.outlineVariant,
      error: c.error,
      onError: Colors.white,
      errorContainer: c.errorContainer,
      onErrorContainer: c.error,
      inverseSurface: c.inverseSurface,
      onInverseSurface: c.inverseOnSurface,
    );

    final textTheme = GoogleFonts.plusJakartaSansTextTheme(base.textTheme)
        .apply(bodyColor: c.onSurface, displayColor: c.onSurface);

    return base.copyWith(
      colorScheme: colorScheme,
      scaffoldBackgroundColor: c.surface,
      cardColor: c.surfaceContainerLowest,
      dividerColor: c.surfaceContainerLow,
      splashFactory: InkRipple.splashFactory,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: c.surface,
        foregroundColor: c.onSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: GoogleFonts.plusJakartaSans(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: c.onSurface,
          letterSpacing: -0.15,
        ),
      ),
      cardTheme: CardThemeData(
        color: c.surfaceContainerLowest,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(cardRadius),
          side: BorderSide(color: c.outlineVariant.withAlpha(65)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(dialogRadius),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.primary,
          foregroundColor: c.onPrimary,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: GoogleFonts.plusJakartaSans(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      extensions: [c],
    );
  }
}

/// Tactile flat/subtle-shadow surface container matching Stitch cards (`bg-surface-container-lowest`).
class StickoCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double borderRadius;
  final Color? color;
  final bool showBorder;
  final bool showShadow;

  const StickoCard({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = 16,
    this.color,
    this.showBorder = true,
    this.showShadow = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: color ?? c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(borderRadius),
        border: showBorder
            ? Border.all(
                color: c.outlineVariant.withAlpha(isDark ? 90 : 70),
                width: 1,
              )
            : null,
        boxShadow: (!showShadow || isDark)
            ? null
            : [
                BoxShadow(
                  color: const Color(0xFF191C1D).withAlpha(10),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      clipBehavior: Clip.antiAlias,
      child: padding != null ? Padding(padding: padding!, child: child) : child,
    );
  }
}

/// Contextual header for secondary screens matching Stitch (`arrow_back` + title + subtitle + trailing).
class StickoSubPageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final bool showBackButton;
  final VoidCallback? onBack;

  const StickoSubPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.showBackButton = true,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        StickoTheme.pageHorizontalMargin,
        12,
        StickoTheme.pageHorizontalMargin,
        14,
      ),
      child: Row(
        children: [
          if (showBackButton) ...[
            SizedBox(
              width: 36,
              height: 36,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: onBack ?? () => Navigator.of(context).maybePop(),
                child: Icon(
                  Icons.arrow_back_rounded,
                  size: 22,
                  color: c.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: c.onSurface,
                    letterSpacing: -0.15,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      color: c.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Reusable Stitch list row with rounded-xl icon tile, title, subtitle, and chevron/trailing.
class StickoMenuRow extends StatelessWidget {
  final IconData icon;
  final Widget? leadingIcon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool highlightIcon;

  const StickoMenuRow({
    super.key,
    required this.icon,
    this.leadingIcon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
    this.highlightIcon = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: highlightIcon ? c.primary : c.surfaceContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: leadingIcon ??
                    Icon(
                      icon,
                      size: 20,
                      color: highlightIcon ? c.onPrimary : c.onSurface,
                    ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: c.onSurface,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: c.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              trailing ??
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: c.onSurfaceVariant,
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Reusable Stitch toggle row (`w-11 h-6` rounded pill switch).
class StickoSwitchRow extends StatelessWidget {
  final IconData icon;
  final Widget? leadingIcon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Key? switchKey;

  const StickoSwitchRow({
    super.key,
    required this.icon,
    this.leadingIcon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.switchKey,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: leadingIcon ?? Icon(icon, size: 20, color: c.onSurface),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.onSurface,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: c.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          StickoPillSwitch(
            key: switchKey,
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

/// Custom pill toggle switch matching Stitch's `peer-checked:bg-primary` toggle.
class StickoPillSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const StickoPillSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return GestureDetector(
      onTap: () => onChanged(!value),
      behavior: HitTestBehavior.opaque,
      child: Semantics(
        toggled: value,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          width: 44,
          height: 24,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: value ? c.primary : c.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(999),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: value ? c.onPrimary : c.surfaceContainerLowest,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(24),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Subtle hairline divider used inside grouped Stitch cards.
class StickoDivider extends StatelessWidget {
  final double indent;

  const StickoDivider({super.key, this.indent = 0});

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return Divider(
      height: 1,
      thickness: 1,
      indent: indent,
      endIndent: indent,
      color: c.surfaceContainerLow,
    );
  }
}
