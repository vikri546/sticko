import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/services/app_update_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';

/// Non-dismissible Stitch Force Update Modal matching `modal_force_update_polos_stickers/code.html`.
class ForceUpdateDialog extends StatefulWidget {
  final String title;
  final String message;
  final String updateUrl;
  final String targetVersion;
  final List<String> changelog;
  final VoidCallback? onUpdatePressed;

  const ForceUpdateDialog({
    super.key,
    this.title = 'Pembaruan Diperlukan',
    this.message =
        'Perbarui ke versi terbaru untuk terus menggunakan Sticko dengan performa terbaik.',
    this.updateUrl = AppUpdateService.defaultStoreUrl,
    this.targetVersion = AppUpdateService.defaultCurrentVersion,
    this.changelog = const [],
    this.onUpdatePressed,
  });

  @override
  State<ForceUpdateDialog> createState() => _ForceUpdateDialogState();
}

class _ForceUpdateDialogState extends State<ForceUpdateDialog> {
  bool _isDownloading = false;
  double _downloadProgress = 0.0;
  String? _errorMessage;

  Future<void> _startDownloadAndInstall() async {
    if (widget.onUpdatePressed != null) {
      widget.onUpdatePressed!();
      return;
    }

    setState(() {
      _isDownloading = true;
      _downloadProgress = 0.0;
      _errorMessage = null;
    });

    try {
      await AppUpdateService.downloadAndInstallApk(
        apkUrl: widget.updateUrl,
        targetVersion: widget.targetVersion,
        onProgress: (progress) {
          if (mounted) {
            setState(() => _downloadProgress = progress);
          }
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _errorMessage = 'Gagal mengunduh pembaruan. Silakan coba lagi.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final currentVer =
        AppUpdateService.cleanVersionName(AppUpdateService.defaultCurrentVersion);
    final targetVer = AppUpdateService.cleanVersionName(widget.targetVersion);

    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        elevation: 0,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 332),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: c.surfaceContainerLowest,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: c.outlineVariant.withAlpha(65)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withAlpha(55),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Sticko Brand Logo + Update Badge
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    const StickoBrandLogo(size: 52, borderRadius: 16),
                    Positioned(
                      right: -4,
                      bottom: -4,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: c.primary,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: c.surfaceContainerLowest,
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          Icons.arrow_downward_rounded,
                          size: 12,
                          color: c.onPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Title & Version
                Text(
                  widget.title,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: c.onSurface,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'v$currentVer → v$targetVer',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  widget.message,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    height: 1.45,
                    color: c.onSurfaceVariant,
                  ),
                ),

                if (widget.changelog.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.only(top: 14),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: c.surfaceContainerLow),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: widget.changelog.take(4).map((item) {
                        final clean =
                            item.trim().replaceFirst(RegExp(r'^[-•*]\s*'), '');
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 7),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: c.onSurfaceVariant,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  clean,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12,
                                    height: 1.35,
                                    color: c.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],

                if (_errorMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      color: c.error,
                    ),
                  ),
                ],

                const SizedBox(height: 18),

                // Authoritative Single CTA or Download Progress Bar
                if (_isDownloading)
                  Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value:
                              _downloadProgress > 0 ? _downloadProgress : null,
                          minHeight: 6,
                          backgroundColor: c.surfaceContainerHigh,
                          valueColor: AlwaysStoppedAnimation<Color>(c.primary),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _downloadProgress > 0
                            ? 'Mengunduh ${(100 * _downloadProgress).toStringAsFixed(0)}%...'
                            : 'Menyiapkan unduhan APK...',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11.5,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ],
                  )
                else
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: FilledButton.icon(
                      key: const Key('force_update_cta_btn'),
                      onPressed: _startDownloadAndInstall,
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(
                        _errorMessage != null
                            ? 'Coba Lagi'
                            : 'Perbarui Sekarang',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
