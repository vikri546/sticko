import 'package:flutter/material.dart';
import 'package:sticker_flutter/ui/widgets/sticko_new_year_fireworks.dart';
import 'package:winter_theme/winter_theme.dart';

/// Automatic seasonal schedule for Sticko's Winter snow theme.
///
/// Strictly active ONLY from **December 24 through December 27** (inclusive,
/// local device date). On December 31 – January 1 Sticko automatically switches
/// to the New Year fireworks theme, and on all other dates Sticko renders its
/// standard monochrome theme with zero seasonal overlays scheduled.
abstract final class StickoWinterSeason {
  static const int seasonMonth = DateTime.december;
  static const int startDay = 24;
  static const int endDay = 27;

  static DateTime? _debugNowOverride;

  /// Optional test-only date override (`null` in production -> uses [DateTime.now]).
  @visibleForTesting
  static DateTime? get debugNowOverride => _debugNowOverride;

  @visibleForTesting
  static set debugNowOverride(DateTime? value) {
    _debugNowOverride = value;
    StickoNewYearSeason.fallbackDebugNowProvider = () => _debugNowOverride;
  }

  /// Returns `true` strictly on December 24, 25, 26, and 27.
  static bool isActive([DateTime? now]) {
    final date = now ?? _debugNowOverride ?? StickoNewYearSeason.resolveNow();
    return date.month == seasonMonth &&
        date.day >= startDay &&
        date.day <= endDay;
  }
}

/// Adaptive winter color palettes tuned specifically for Sticko's
/// monochrome Light (`#F8F9FA` / `#FFFFFF`) and Dark (`#111315` / `#1A1D20`) surfaces.
abstract final class StickoWinterPalette {
  /// Visible, refined cool ice-blue flakes for Sticko Light Mode.
  static const List<Color> lightFlakeColors = [
    Color(0xFF8CB9E0),
    Color(0xFFA7CCEC),
    Color(0xFF72A0CB),
    Color(0xFFC2DEF6),
  ];

  /// Crisp frosty white & glacial blue flakes for Sticko Dark Mode.
  static const List<Color> darkFlakeColors = [
    Color(0xFFFFFFFF),
    Color(0xFFE3F2FF),
    Color(0xFFB8DCFA),
  ];

  /// Snow cap top & underside tones on white Light Mode cards.
  static const Color lightCapTop = Color(0xFFF2F8FF);
  static const Color lightCapShade = Color(0xFFA8C8E6);

  /// Bright snow cap top & underside tones on Dark Mode cards or dark spotlight cards.
  static const Color darkCapTop = Color(0xFFFFFFFF);
  static const Color darkCapShade = Color(0xFFBDD6EE);
}

/// Full-screen falling snow overlay built on `winter_theme`'s [Snowfall].
///
/// Automatically activates strictly from **December 24–27** on `BerandaTab`,
/// `KoleksiTab`, `CreatePackDialog`, and `AccountScreen`:
/// - Touch-passthrough (never blocks taps, scrolling, or pull-to-refresh).
/// - Respects tab [isActive], system `MediaQuery.disableAnimationsOf(context)`,
///   and refreshes automatically when the app resumes across date boundaries.
/// - Automatically adapts flake contrast for Light and Dark mode.
class StickoWinterSurface extends StatefulWidget {
  final Widget child;
  final bool isActive;
  final double bottomInset;
  final int numberOfSnowflakes;
  final int? seed;

  const StickoWinterSurface({
    super.key,
    required this.child,
    this.isActive = true,
    this.bottomInset = 82,
    this.numberOfSnowflakes = 54,
    this.seed,
  });

  @override
  State<StickoWinterSurface> createState() => _StickoWinterSurfaceState();
}

class _StickoWinterSurfaceState extends State<StickoWinterSurface>
    with WidgetsBindingObserver {
  bool _inWinterSeason = StickoWinterSeason.isActive();
  bool _inNewYearSeason = StickoNewYearSeason.isActive();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final nowWinter = StickoWinterSeason.isActive();
      final nowNewYear = StickoNewYearSeason.isActive();
      if ((nowWinter != _inWinterSeason || nowNewYear != _inNewYearSeason) &&
          mounted) {
        setState(() {
          _inWinterSeason = nowWinter;
          _inNewYearSeason = nowNewYear;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _inWinterSeason = StickoWinterSeason.isActive();
    _inNewYearSeason = StickoNewYearSeason.isActive();

    if (!_inWinterSeason) {
      if (_inNewYearSeason) {
        return StickoNewYearSurface(
          isActive: widget.isActive,
          bottomInset: widget.bottomInset,
          compact: widget.numberOfSnowflakes <= 36,
          seed: widget.seed,
          child: widget.child,
        );
      }
      return widget.child;
    }

    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final active = widget.isActive && !disableAnimations;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Snowfall(
      enabled: active,
      numberOfSnowflakes: widget.numberOfSnowflakes,
      colors: isDark
          ? StickoWinterPalette.darkFlakeColors
          : StickoWinterPalette.lightFlakeColors,
      opacity: isDark ? 0.86 : 0.78,
      shape: SnowflakeShape.crystal,
      crystalFraction: 0.42,
      minSize: 1.8,
      maxSize: 6.6,
      minSpeed: 22,
      maxSpeed: 62,
      wind: 9,
      gustiness: 22,
      sway: 0.9,
      spin: 0.8,
      fadeExtent: 48,
      padding: EdgeInsets.only(bottom: widget.bottomInset),
      seed: widget.seed,
      child: widget.child,
    );
  }
}

/// Adaptive snow accumulation cap built on `winter_theme`'s [SnowCap].
///
/// Automatically activates strictly from **December 24–27**; outside that window
/// it returns [child] untouched with zero overhead.
class StickoSnowCap extends StatefulWidget {
  final Widget child;
  final double borderRadius;
  final double thickness;
  final double overlap;
  final double chunkSize;
  final Duration settleTime;
  final bool startSettled;
  final bool isActive;

  /// Set `true` for cards that always render with a dark background even in Light Mode
  /// (for example the Beranda Creator Spotlight banner).
  final bool onDarkSurface;

  /// Optional explicit surface brightness override when a card inverts against
  /// the active theme (e.g., a black selected card in Light Mode or a white
  /// selected card in Dark Mode). When non-null, overrides [onDarkSurface] and
  /// ambient [Theme.of(context).brightness].
  final bool? surfaceIsDark;
  final int? seed;

  const StickoSnowCap({
    super.key,
    required this.child,
    this.borderRadius = 16,
    this.thickness = 9.0,
    this.overlap = 2.0,
    this.chunkSize = 18,
    this.settleTime = const Duration(seconds: 8),
    this.startSettled = false,
    this.isActive = true,
    this.onDarkSurface = false,
    this.surfaceIsDark,
    this.seed,
  });

  @override
  State<StickoSnowCap> createState() => _StickoSnowCapState();
}

class _StickoSnowCapState extends State<StickoSnowCap>
    with WidgetsBindingObserver {
  bool _inSeason = StickoWinterSeason.isActive();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final nowActive = StickoWinterSeason.isActive();
      if (nowActive != _inSeason && mounted) {
        setState(() => _inSeason = nowActive);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _inSeason = StickoWinterSeason.isActive();
    if (!_inSeason) return widget.child;

    final isDark = widget.surfaceIsDark ??
        (widget.onDarkSurface ||
            Theme.of(context).brightness == Brightness.dark);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final animate = widget.isActive && !disableAnimations;

    return SnowCap(
      enabled: true,
      borderRadius: BorderRadius.circular(widget.borderRadius),
      thickness: widget.thickness,
      overlap: widget.overlap,
      chunkSize: widget.chunkSize,
      settleTime: widget.settleTime,
      startSettled: widget.startSettled || !animate,
      accumulating: animate,
      shedding: animate,
      shedRate: 0.72,
      fallSpeed: 0.85,
      color: isDark
          ? StickoWinterPalette.darkCapTop
          : StickoWinterPalette.lightCapTop,
      shadeColor: isDark
          ? StickoWinterPalette.darkCapShade
          : StickoWinterPalette.lightCapShade,
      seed: widget.seed,
      child: widget.child,
    );
  }
}
