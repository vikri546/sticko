import 'dart:io';
import 'package:flutter/material.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';

/// Stitch-styled individual sticker card inside the 4-column Pack Detail grid.
class StickerGridTile extends StatelessWidget {
  final StickerItem sticker;
  final String? filePath;
  final String? audioFilePath;
  final VoidCallback onDelete;
  final VoidCallback? onTap;
  final bool isDragTargetHighlighted;
  final bool showDeleteButton;

  const StickerGridTile({
    super.key,
    required this.sticker,
    required this.filePath,
    this.audioFilePath,
    required this.onDelete,
    this.onTap,
    this.isDragTargetHighlighted = false,
    this.showDeleteButton = true,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final file = filePath != null ? File(filePath!) : null;
    final fileExists = file != null && file.existsSync();

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      decoration: BoxDecoration(
        color: isDragTargetHighlighted
            ? c.secondaryFixed.withAlpha(110)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        border: isDragTargetHighlighted
            ? Border.all(
                color: c.primary,
                width: 1.8,
              )
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Sticker image (transparent, no tile background)
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: fileExists
                  ? RepaintBoundary(
                      child: Image.file(
                        file,
                        fit: BoxFit.contain,
                        cacheWidth: 256,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        errorBuilder: (_, _, _) => Center(
                          child: Icon(
                            Icons.broken_image_outlined,
                            color: c.outline,
                            size: 20,
                          ),
                        ),
                      ),
                    )
                  : const Center(
                      child: SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
            ),
          ),

          // Tap layer
          if (onTap != null)
            Positioned.fill(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey('sticker_tile_tap_${sticker.imageFileName}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: onTap,
                ),
              ),
            ),

          // Tap-to-Play Speaker Badge for Video+Audio Stickers
          if (sticker.hasAudio && audioFilePath != null)
            Positioned(
              bottom: 4,
              right: 4,
              child: ValueListenableBuilder<String?>(
                valueListenable: WhatsAppStickersService.activePlayingAudioPath,
                builder: (context, playingPath, _) {
                  final isPlaying = playingPath == audioFilePath;
                  return Material(
                    color: isPlaying ? c.secondary : c.primary,
                    shape: const CircleBorder(),
                    child: InkWell(
                      key: ValueKey('sticker_audio_btn_${sticker.imageFileName}'),
                      customBorder: const CircleBorder(),
                      onTap: () {
                        WhatsAppStickersService.toggleStickerAudio(
                          audioFilePath!,
                          maxDurationMs: sticker.durationMs ?? 15000,
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(4.5),
                        child: Icon(
                          isPlaying
                              ? Icons.stop_rounded
                              : Icons.volume_up_rounded,
                          size: 12,
                          color: isPlaying ? Colors.white : c.onPrimary,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

          // Top-right close/delete pill matching Stitch (`w-5 h-5 rounded-full bg-surface-container-low/80`)
          if (showDeleteButton)
            Positioned(
              top: 4,
              right: 4,
              child: Material(
                color: c.surfaceContainerLow.withAlpha(225),
                shape: const CircleBorder(),
                child: InkWell(
                  key: ValueKey('sticker_delete_btn_${sticker.imageFileName}'),
                  customBorder: const CircleBorder(),
                  onTap: () => _confirmDelete(context),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.close_rounded,
                      size: 12,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _confirmDelete(BuildContext context) {
    final c = StickoColors.of(context);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Stiker Ini?'),
        content: const Text(
          'Stiker ini akan dihapus dari koleksi paket lokal.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.error),
            onPressed: () {
              Navigator.of(ctx).pop();
              onDelete();
            },
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
  }
}
