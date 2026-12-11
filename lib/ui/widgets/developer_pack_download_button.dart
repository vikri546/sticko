import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

/// Full-width action button that transitions smoothly into a horizontal
/// 0% -> 100% fill progress bar with live percentage text while downloading
/// a developer sticker pack on demand.
class DeveloperPackDownloadButton extends StatelessWidget {
  final double? progress;
  final VoidCallback? onPressed;
  final String idleLabel;
  final double height;
  final double borderRadius;

  const DeveloperPackDownloadButton({
    super.key,
    required this.progress,
    required this.onPressed,
    this.idleLabel = 'Unduh Paket',
    this.height = 40,
    this.borderRadius = 7,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDownloading = progress != null;
    final clamped = (progress ?? 0.0).clamp(0.0, 1.0);
    final pct = (clamped * 100).round().clamp(0, 100);

    if (!isDownloading) {
      return SizedBox(
        width: double.infinity,
        height: height,
        child: FilledButton.icon(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: c.onSurface,
            foregroundColor: c.surface,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(borderRadius),
            ),
          ),
          icon: const Icon(Icons.download_rounded, size: 17),
          label: Text(
            idleLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      );
    }

    Widget buildLabel(Color fg) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(fg),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'Mengunduh $pct%',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      );
    }

    return Semantics(
      label: 'Mengunduh $pct persen',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final fullWidth = constraints.maxWidth;
          return Container(
            width: fullWidth,
            height: height,
            decoration: BoxDecoration(
              color: c.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(borderRadius),
              border: Border.all(
                color: c.outlineVariant.withAlpha(110),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Base track label (visible on the unfilled right portion)
                Center(child: buildLabel(c.onSurface)),
                // Expanding left-to-right fill bar with inverted high-contrast text
                TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: clamped),
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  builder: (context, animatedValue, _) {
                    return ClipRect(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: animatedValue.clamp(0.0, 1.0),
                        child: Container(
                          width: fullWidth,
                          height: height,
                          color: c.onSurface,
                          alignment: Alignment.center,
                          child: buildLabel(c.surface),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
