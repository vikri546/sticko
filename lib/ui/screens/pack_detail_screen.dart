import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/services/audio_sticker_bot_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/add_sticker_sheet.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/audio_bot_bridge_sheet.dart';
import 'package:sticker_flutter/ui/widgets/brat_sticker_sheet.dart';
import 'package:sticker_flutter/ui/widgets/developer_pack_download_button.dart';
import 'package:sticker_flutter/ui/widgets/edit_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:sticker_flutter/ui/widgets/sticker_grid_tile.dart';
import 'package:sticker_flutter/ui/widgets/sticker_preview_sheet.dart';

/// Pack Detail screen (`Isi Paket Stiker`) matching `kelola_isi_paket_polos_stickers/code.html`.
///
/// Behavior difference for Developer Packs (A1: Kurasi + Edit Ringan):
/// - Hides delete pack button, delete sticker (`×`), edit info pack (`edit_note`),
///   and `+ Tambah` / empty placeholder slots.
/// - Shows `Bawaan Developer` badge & subtle read-only curation info note.
/// - Tapping any sticker opens [StickerPreviewSheet] to preview, edit/add hashtags,
///   or copy into a personal user pack.
/// - Supports Favorite toggle & Pasang ke WhatsApp just like normal packs.
class PackDetailScreen extends StatefulWidget {
  final String packIdentifier;

  /// Hold duration required (1.5 seconds) to activate sticker drag-and-drop reordering.
  static const Duration stickerDragHoldDuration = Duration(milliseconds: 1500);

  const PackDetailScreen({
    super.key,
    required this.packIdentifier,
  });

  @override
  State<PackDetailScreen> createState() => _PackDetailScreenState();
}

class _PackDetailScreenState extends State<PackDetailScreen> {
  final _manager = StickerPackManager();
  final ScrollController _gridScrollController = ScrollController();
  final GlobalKey _gridViewKey = GlobalKey();
  bool _isExporting = false;
  bool _isSendingViaBot = false;

  @override
  void initState() {
    super.initState();
    final template = _manager.getDeveloperTemplate(widget.packIdentifier);
    if (template != null &&
        !_manager.isDeveloperPackDownloaded(widget.packIdentifier)) {
      _manager.ensureDeveloperPreviewAssetsLoaded(widget.packIdentifier);
    }
  }

  Future<void> _downloadLockedDeveloperPack(
    DeveloperStickerPackTemplate template,
  ) async {
    if (_manager.isDownloadingDeveloperPack(template.identifier)) return;
    final downloaded = await _manager.downloadDeveloperPack(template.identifier);
    if (!mounted) return;
    final cancelled = _manager.wasDeveloperDownloadCancelled(template.identifier);
    AppNotification.show(
      context,
      message: downloaded != null
          ? '${template.name} berhasil diunduh dan siap dipakai!'
          : cancelled
              ? 'Unduhan ${template.name} dibatalkan.'
              : 'Gagal mengunduh ${template.name}. Coba lagi.',
      isSuccess: downloaded != null,
    );
  }

  @override
  void dispose() {
    WhatsAppStickersService.stopStickerAudio();
    _gridScrollController.dispose();
    super.dispose();
  }

  void _handleDragAutoScroll(DragUpdateDetails details) {
    if (!_gridScrollController.hasClients) return;
    final renderBox =
        _gridViewKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null) return;

    final localPos = renderBox.globalToLocal(details.globalPosition);
    const edgeThreshold = 64.0;
    const scrollStep = 8.0;
    final pos = _gridScrollController.position;

    if (localPos.dy < edgeThreshold && pos.pixels > pos.minScrollExtent) {
      _gridScrollController.jumpTo(
        (pos.pixels - scrollStep).clamp(pos.minScrollExtent, pos.maxScrollExtent),
      );
    } else if (localPos.dy > renderBox.size.height - edgeThreshold &&
        pos.pixels < pos.maxScrollExtent) {
      _gridScrollController.jumpTo(
        (pos.pixels + scrollStep).clamp(pos.minScrollExtent, pos.maxScrollExtent),
      );
    }
  }

  void _openAddStickerSheet() {
    final pack = _manager.getPack(widget.packIdentifier);
    if (pack == null || DeveloperStickerPacks.isProtectedPack(pack)) return;

    if (pack.stickers.length >= 30) {
      AppNotification.show(
        context,
        message: 'Paket ini sudah penuh (maksimal 30 stiker).',
        isSuccess: false,
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => pack.bratStickerPack
          ? BratStickerSheet(packIdentifier: widget.packIdentifier)
          : AddStickerSheet(packIdentifier: widget.packIdentifier),
    );
  }

  void _openEditStickerSheet(
    StickerPack pack,
    StickerItem sticker,
    String? filePath,
  ) {
    if (DeveloperStickerPacks.isProtectedPack(pack)) {
      StickerPreviewSheet.show(
        context,
        packIdentifier: pack.identifier,
        stickerFileName: sticker.imageFileName,
        showOpenPackButton: false,
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => pack.bratStickerPack
          ? BratStickerSheet(
              packIdentifier: pack.identifier,
              editingSticker: sticker,
              editingStickerFilePath: filePath,
            )
          : AddStickerSheet(
              packIdentifier: pack.identifier,
              editingSticker: sticker,
              editingStickerFilePath: filePath,
            ),
    );
  }

  Future<void> _openEditPackDialog(StickerPack pack) async {
    if (DeveloperStickerPacks.isProtectedPack(pack)) return;
    final result = await EditPackDialog.show(context, pack: pack);
    if (result == 'deleted' && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleExportToWhatsAppTap(StickerPack pack) async {
    if (pack.videoAudioStickerPack) {
      final proceed = await _confirmVideoAudioExportWithoutSound();
      if (proceed != true || !mounted) return;
    }
    await _exportToWhatsApp(pack);
  }

  Future<bool?> _confirmVideoAudioExportWithoutSound() {
    final c = StickoColors.of(context);
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const Key('video_audio_no_sound_export_dialog'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Icon(Icons.volume_off_rounded, color: c.onSurface, size: 24),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'Stiker Tanpa Suara',
                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        content: const Text(
          'Menekan "Pasang ke WhatsApp" hanya akan memasukkan stiker ini sebagai stiker animasi (GIF) biasa tanpa suara.\n\nUntuk mengirim stiker bersuara ke WhatsApp, gunakan tombol "Kirim Stiker Bersuara via Bot WA".',
          style: TextStyle(fontSize: 13.5, height: 1.45),
        ),
        actions: [
          TextButton(
            key: const Key('video_audio_no_sound_cancel_button'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batalkan'),
          ),
          FilledButton(
            key: const Key('video_audio_no_sound_continue_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Lanjutkan'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportToWhatsApp(StickerPack pack) async {
    setState(() => _isExporting = true);
    try {
      final result = await _manager.sendPackToWhatsApp(pack.identifier);
      final status = result['status'] as String?;
      final message = result['message'] as String? ?? '';

      if (!mounted) return;

      if (status == 'success') {
        final c = StickoColors.of(context);
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            title: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: c.success, size: 26),
                const SizedBox(width: 10),
                const Expanded(child: Text('Stiker Tersimpan!')),
              ],
            ),
            content: Text(
              'Paket stiker "${pack.name}" berhasil ditambahkan ke WhatsApp.\n\nBuka WhatsApp Anda sekarang, masuk ke chat, dan cek di tab keyboard stiker.',
              style: const TextStyle(fontSize: 13.5, height: 1.45),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Oke, Mengerti'),
              ),
            ],
          ),
        );
      } else if (status == 'cancelled') {
        AppNotification.show(
          context,
          message: 'Penambahan stiker dibatalkan oleh pengguna.',
          isSuccess: false,
        );
      } else {
        if (result['code'] != 'offline' &&
            _manager.packHasAnimatedOver10s(pack.identifier)) {
          await _showOver10sWhatsAppRecoveryDialog(pack, message);
        } else {
          AppNotification.show(
            context,
            message: message.isNotEmpty
                ? message
                : 'Gagal menambahkan stiker ke WhatsApp',
            isSuccess: false,
          );
        }
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Terjadi kesalahan: $e',
          isSuccess: false,
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _showOver10sWhatsAppRecoveryDialog(
    StickerPack pack,
    String waErrorMessage,
  ) async {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final line = c.outlineVariant.withAlpha(isDark ? 95 : 85);

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: line),
        ),
        title: Text(
          'Durasi > 10 Detik Ditolak WhatsApp',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: c.onSurface,
          ),
        ),
        content: Text(
          'WhatsApp membatasi impor paket animasi langsung maksimal 10 detik.\n\n'
          '• Sesuaikan ke 10 Detik: seluruh adegan 15 detik tetap utuh (kecepatan disesuaikan halus ke 9,9 detik tanpa potong & tanpa turun kualitas) lalu langsung dipasang ke WhatsApp.\n'
          '${pack.videoAudioStickerPack ? '• Kirim via Bot WA: kirim stiker 15 detik penuh bersuara langsung ke chat WhatsApp Anda.\n' : ''}'
          '${waErrorMessage.isNotEmpty ? '\nInfo WA: $waErrorMessage' : ''}',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 12.5,
            color: c.onSurfaceVariant,
            height: 1.45,
          ),
        ),
        actions: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 42,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: c.primary,
                    foregroundColor: c.onPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  onPressed: () => Navigator.of(ctx).pop('fit10s'),
                  child: Text(
                    'Sesuaikan ke 10 Detik & Pasang',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (pack.videoAudioStickerPack) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 40,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: c.onSurface,
                      side: BorderSide(color: line),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                    onPressed: () => Navigator.of(ctx).pop('bot15s'),
                    child: Text(
                      'Kirim 15 Detik Penuh via Bot WA',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(null),
                child: Text(
                  'Tutup',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == 'bot15s') {
      await _sendPackViaAudioBot(pack);
      return;
    }
    if (choice == 'fit10s') {
      final count =
          await _manager.fitPackAnimatedDurationForWhatsApp(pack.identifier);
      if (!mounted) return;
      if (count > 0) {
        AppNotification.show(
          context,
          message:
              '$count stiker disesuaikan ke 9,9 detik (adegan utuh). Memasang ke WhatsApp...',
          isSuccess: true,
        );
      }
      final updated = _manager.getPack(pack.identifier) ?? pack;
      await _exportToWhatsApp(updated);
    }
  }

  void _confirmDeletePack(StickerPack pack) {
    if (DeveloperStickerPacks.isProtectedPack(pack)) {
      AppNotification.show(
        context,
        message: 'Paket bawaan developer tidak dapat dihapus.',
        isSuccess: false,
      );
      return;
    }

    final c = StickoColors.of(context);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Seluruh Paket?'),
        content: Text(
          'Paket "${pack.name}" dan semua ${pack.stickers.length} stiker di dalamnya akan dihapus secara permanen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.error),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _manager.deletePack(pack.identifier);
              if (mounted) {
                Navigator.of(context).pop();
              }
            },
            child: const Text('Hapus Paket'),
          ),
        ],
      ),
    );
  }

  List<AudioStickerBridgeItem> _collectAudioBridgeItems(StickerPack pack) {
    final items = <AudioStickerBridgeItem>[];
    for (final sticker in pack.stickers) {
      if (!sticker.hasAudio) continue;
      final webpPath =
          _manager.getStickerFilePath(pack.identifier, sticker.imageFileName);
      final audioPath =
          _manager.getAudioFilePath(pack.identifier, sticker.audioFileName);
      if (webpPath == null || audioPath == null) continue;
      final webpFile = File(webpPath);
      final audioFile = File(audioPath);
      if (!webpFile.existsSync() || !audioFile.existsSync()) continue;

      final dotIdx = audioPath.lastIndexOf('.');
      final ext = (dotIdx != -1 && dotIdx < audioPath.length - 1)
          ? audioPath.substring(dotIdx + 1).toLowerCase()
          : 'm4a';

      items.add(
        AudioStickerBridgeItem(
          webpBytes: webpFile.readAsBytesSync(),
          audioBytes: audioFile.readAsBytesSync(),
          audioExt: ext,
          durationMs: sticker.durationMs ?? 5000,
          emojis: sticker.emojis,
        ),
      );
    }
    return items;
  }

  Future<void> _sendPackViaAudioBot(
    StickerPack pack, {
    bool forceConfigSheet = false,
  }) async {
    await WhatsAppStickersService.stopStickerAudio();
    final items = _collectAudioBridgeItems(pack);

    if (forceConfigSheet) {
      if (!mounted) return;
      await AudioBotBridgeSheet.show(
        context,
        title: 'Pengaturan Chatbot Stiker Audio WA',
        itemsToSend: items.isNotEmpty ? items : null,
      );
      return;
    }

    if (items.isEmpty) {
      if (!mounted) return;
      AppNotification.show(
        context,
        message: 'Tambahkan minimal 1 stiker video bersuara terlebih dahulu.',
        isSuccess: false,
      );
      return;
    }

    final botService = AudioStickerBotService();
    await botService.loadConfig();
    if (!botService.isConfigured) {
      if (!mounted) return;
      await AudioBotBridgeSheet.show(
        context,
        title: 'Kirim "${pack.name}" via Chatbot WA',
        itemsToSend: items,
      );
      return;
    }

    setState(() => _isSendingViaBot = true);
    final res = await botService.sendItemsViaBridge(items: items);
    if (!mounted) return;
    setState(() => _isSendingViaBot = false);

    AppNotification.show(
      context,
      message: res.message,
      isSuccess: res.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: _manager,
      builder: (context, _) {
        final pack = _manager.getPack(widget.packIdentifier);
        final lockedTemplate = (pack == null ||
                (DeveloperStickerPacks.isProtectedPack(pack) &&
                    !_manager.isDeveloperPackDownloaded(pack.identifier)))
            ? _manager.getDeveloperTemplate(widget.packIdentifier)
            : null;
        if (lockedTemplate != null) {
          return _buildLockedDeveloperPackScaffold(lockedTemplate, c);
        }
        if (pack == null) {
          return Scaffold(
            backgroundColor: c.surface,
            appBar: AppBar(title: const Text('Isi Paket Stiker')),
            body: const Center(child: Text('Paket tidak ditemukan.')),
          );
        }

        final isInstalled = _manager.isPackInstalled(pack.identifier);
        final canAdd = pack.canAddToWhatsApp;
        final totalStickers = pack.stickers.length;
        final isDeveloperPack = DeveloperStickerPacks.isProtectedPack(pack);

        // User packs: slot 0 (+ Tambah) + stickers + placeholders up to 8 slots
        final int userMinSlots = totalStickers < 7 ? 8 : totalStickers + 1;
        final int gridItemCount =
            isDeveloperPack ? totalStickers : userMinSlots;

        return Scaffold(
          backgroundColor: c.surface,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                // Top Header matching Stitch (`Isi Paket Stiker` + Favorite + Delete[user only])
                StickoSubPageHeader(
                  title: isDeveloperPack
                      ? 'Paket Kurasi Developer'
                      : 'Isi Paket Stiker',
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: const Key('pack_detail_favorite_btn'),
                        tooltip: pack.isFavorite
                            ? 'Hapus dari Favorit'
                            : 'Tandai Favorit',
                        onPressed: () async {
                          final nowFav = await _manager
                              .toggleFavoritePack(pack.identifier);
                          if (context.mounted) {
                            AppNotification.show(
                              context,
                              message: nowFav
                                  ? '"${pack.name}" ditambahkan ke Favorit.'
                                  : '"${pack.name}" dihapus dari Favorit.',
                              isSuccess: true,
                            );
                          }
                        },
                        icon: Icon(
                          pack.isFavorite
                              ? Icons.star_rounded
                              : Icons.star_outline_rounded,
                          size: 21,
                          color: pack.isFavorite
                              ? c.primary
                              : c.onSurfaceVariant,
                        ),
                      ),
                      if (!isDeveloperPack)
                        IconButton(
                          key: const Key('pack_detail_delete_btn'),
                          tooltip: 'Hapus Paket Stiker',
                          onPressed: () => _confirmDeletePack(pack),
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 21,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),

                // Scrollable Summary Card + 4-Column Sticker Grid
                Expanded(
                  child: ListView(
                    key: _gridViewKey,
                    controller: _gridScrollController,
                    padding: const EdgeInsets.fromLTRB(
                      StickoTheme.pageHorizontalMargin,
                      0,
                      StickoTheme.pageHorizontalMargin,
                      24,
                    ),
                    children: [
                      // Pack Summary Card
                      _buildPackSummaryCard(
                        pack: pack,
                        isInstalled: isInstalled,
                        isDeveloperPack: isDeveloperPack,
                        c: c,
                      ),
                      const SizedBox(height: 18),

                      // Lembar Stiker Header
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Lembar Stiker',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: c.onSurface,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              isDeveloperPack
                                  ? 'Ketuk stiker untuk pratinjau'
                                  : 'Tahan stiker untuk mengatur urutan',
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),

                      // 4-Column Responsive Grid
                      GridView.builder(
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 1.0,
                        ),
                        itemCount: gridItemCount,
                        itemBuilder: (context, index) {
                          if (!isDeveloperPack) {
                            if (index == 0) {
                              return _buildAddStickerSlot(totalStickers, c);
                            }
                            final stickerIndex = index - 1;
                            if (stickerIndex >= totalStickers) {
                              return _buildPlaceholderSlot(c);
                            }
                            final sticker = pack.stickers[stickerIndex];
                            final filePath = _manager.getStickerFilePath(
                              pack.identifier,
                              sticker.imageFileName,
                            );
                            return _buildReorderableStickerTile(
                              pack: pack,
                              sticker: sticker,
                              stickerIndex: stickerIndex,
                              filePath: filePath,
                            );
                          }

                          // Developer pack grid: clean 4-column view (no +Tambah, no delete)
                          final sticker = pack.stickers[index];
                          final filePath = _manager.getStickerFilePath(
                            pack.identifier,
                            sticker.imageFileName,
                          );
                          final audioPath = _manager.getAudioFilePath(
                            pack.identifier,
                            sticker.audioFileName,
                          );
                          return StickerGridTile(
                            sticker: sticker,
                            filePath: filePath,
                            audioFilePath: audioPath,
                            showDeleteButton: false,
                            onDelete: () {},
                            onTap: () =>
                                _openEditStickerSheet(pack, sticker, filePath),
                          );
                        },
                      ),
                    ],
                  ),
                ),

                // Bottom Export Dock
                _buildBottomActionBar(pack, canAdd, isInstalled, c),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildLockedDeveloperPackScaffold(
    DeveloperStickerPackTemplate template,
    StickoColors c,
  ) {
    final previewAssets = _manager.getDeveloperPreviewAssets(template.identifier);
    final downloadProgress =
        _manager.getDeveloperDownloadProgress(template.identifier);
    final isDownloading = downloadProgress != null;
    final total = previewAssets.isNotEmpty ? previewAssets.length : 30;
    final firstAsset = previewAssets.isNotEmpty ? previewAssets.first : null;

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const StickoSubPageHeader(
              title: 'Paket Kurasi Developer',
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  StickoTheme.pageHorizontalMargin,
                  0,
                  StickoTheme.pageHorizontalMargin,
                  24,
                ),
                children: [
                  // Locked Pack Summary Card
                  StickoCard(
                    key: const Key('pack_detail_summary_card'),
                    padding: const EdgeInsets.all(16),
                    borderRadius: 7,
                    showShadow: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Stack(
                                  children: [
                                    Container(
                                      key: const Key('pack_detail_cover_box'),
                                      width: 64,
                                      height: 64,
                                      decoration: BoxDecoration(
                                        color: c.surfaceContainerLow,
                                        borderRadius: BorderRadius.circular(7),
                                      ),
                                      clipBehavior: Clip.antiAlias,
                                      child: firstAsset != null
                                          ? Opacity(
                                              opacity: 0.65,
                                              child: Image.asset(
                                                firstAsset,
                                                fit: BoxFit.cover,
                                                cacheWidth: 160,
                                                gaplessPlayback: true,
                                              ),
                                            )
                                          : Icon(
                                              Icons.collections_outlined,
                                              color: c.outline,
                                              size: 26,
                                            ),
                                    ),
                                    Positioned(
                                      right: 4,
                                      bottom: 4,
                                      child: Container(
                                        padding: const EdgeInsets.all(3.5),
                                        decoration: BoxDecoration(
                                          color: c.surfaceContainerLowest
                                              .withAlpha(235),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          Icons.lock_outline_rounded,
                                          size: 12,
                                          color: c.onSurface,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  key: const Key('pack_detail_type_badge'),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: c.primary,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    template.animatedStickerPack
                                        ? 'GIF'
                                        : 'STATIS',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w700,
                                      color: c.onPrimary,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    template.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: c.onSurface,
                                    ),
                                  ),
                                  Text(
                                    'oleh ${template.publisher}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      color: c.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        '$total / 30 Stiker',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: c.onSurface,
                                        ),
                                      ),
                                      Flexible(
                                        child: Text(
                                          isDownloading
                                              ? 'Mengunduh...'
                                              : 'Terkunci • Perlu diunduh',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w700,
                                            color: c.onSurfaceVariant,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: c.surfaceContainerLow,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.lock_outline_rounded,
                                          size: 14,
                                          color: c.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            'Unduh paket ini dulu untuk memakai atau menambahkan ke WhatsApp.',
                                            style: GoogleFonts.plusJakartaSans(
                                              fontSize: 11,
                                              height: 1.35,
                                              color: c.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  // Lembar Stiker Header
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Lembar Stiker',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: c.onSurface,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Pratinjau terkunci',
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  // 4-Column Locked Preview Grid (visible content, locked from use)
                  if (previewAssets.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 36),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else
                    GridView.builder(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 4,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1.0,
                      ),
                      itemCount: previewAssets.length,
                      itemBuilder: (context, index) {
                        final assetPath = previewAssets[index];
                        return Material(
                          color: c.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(10),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: ValueKey('locked_sticker_tile_$index'),
                            onTap: () {
                              AppNotification.show(
                                context,
                                message:
                                    'Unduh paket "${template.name}" terlebih dahulu untuk menggunakan stiker ini.',
                                isSuccess: false,
                              );
                            },
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Opacity(
                                  opacity: 0.72,
                                  child: Image.asset(
                                    assetPath,
                                    fit: BoxFit.cover,
                                    cacheWidth: 200,
                                    gaplessPlayback: true,
                                    errorBuilder: (_, _, _) => Center(
                                      child: Icon(
                                        Icons.broken_image_outlined,
                                        color: c.outline,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 4,
                                  bottom: 4,
                                  child: Container(
                                    padding: const EdgeInsets.all(3),
                                    decoration: BoxDecoration(
                                      color: c.surfaceContainerLowest
                                          .withAlpha(215),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Icon(
                                      Icons.lock_outline_rounded,
                                      size: 11,
                                      color: c.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),

            // Fixed Bottom Manual Download Dock with Full-Fill Percentage Button
            Container(
              padding: const EdgeInsets.fromLTRB(
                StickoTheme.pageHorizontalMargin,
                12,
                StickoTheme.pageHorizontalMargin,
                16,
              ),
              decoration: BoxDecoration(
                color: c.surface.withAlpha(235),
                border: Border(
                  top: BorderSide(color: c.outlineVariant.withAlpha(65)),
                ),
              ),
              child: SafeArea(
                top: false,
                child: DeveloperPackDownloadButton(
                  key: const Key('pack_detail_download_dev_btn'),
                  progress: downloadProgress,
                  idleLabel: 'Unduh Paket Stiker',
                  height: 48,
                  borderRadius: 12,
                  onPressed: isDownloading
                      ? null
                      : () => _downloadLockedDeveloperPack(template),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPackSummaryCard({
    required StickerPack pack,
    required bool isInstalled,
    required bool isDeveloperPack,
    required StickoColors c,
  }) {
    final total = pack.stickers.length;
    final progress = (total / 30.0).clamp(0.0, 1.0);
    final trayPath = _manager.getTrayFilePath(pack.identifier, pack.trayImageFile);
    final trayFile = trayPath != null ? File(trayPath) : null;
    final hasTray = trayFile != null && trayFile.existsSync();

    String statusText;
    if (total < 3) {
      statusText = 'Kurang ${pack.remainingStickersNeeded} stiker lagi';
    } else if (isInstalled) {
      statusText = 'Terpasang di WhatsApp';
    } else {
      statusText = 'Syarat min. 3 terpenuhi';
    }

    return StickoCard(
      key: const Key('pack_detail_summary_card'),
      padding: const EdgeInsets.all(16),
      borderRadius: 7,
      showShadow: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Cover Thumbnail 64x64 with Type Pill cleanly below cover
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    key: const Key('pack_detail_cover_box'),
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: c.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: hasTray
                        ? Image.file(
                            trayFile,
                            key: ValueKey(
                              '${trayFile.path}_${trayFile.lastModifiedSync().millisecondsSinceEpoch}',
                            ),
                            fit: BoxFit.cover,
                          )
                        : Icon(
                            Icons.collections_outlined,
                            color: c.outline,
                            size: 26,
                          ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    key: const Key('pack_detail_type_badge'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: c.primary,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      pack.typeLabel.toUpperCase(),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w700,
                        color: c.onPrimary,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 14),

              // Meta Details
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            pack.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: c.onSurface,
                            ),
                          ),
                        ),
                        if (!isDeveloperPack)
                          InkWell(
                            key: const Key('pack_detail_edit_info_btn'),
                            onTap: () => _openEditPackDialog(pack),
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 30,
                              height: 30,
                              child: Icon(
                                Icons.edit_note_rounded,
                                size: 20,
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    ),
                    Text(
                      'oleh ${pack.publisher}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '$total / 30 Stiker',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c.onSurface,
                          ),
                        ),
                        Flexible(
                          child: Text(
                            statusText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: total < 3 ? c.error : c.secondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 6,
                        backgroundColor: c.surfaceContainer,
                        valueColor: AlwaysStoppedAnimation<Color>(c.primary),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (isDeveloperPack) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: c.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.lock_outline_rounded,
                    size: 15,
                    color: c.secondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Paket resmi bawaan developer dilindungi dari penghapusan. Ketuk stiker untuk pratinjau, atur tagar, atau salin ke paket pribadi.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        height: 1.35,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAddStickerSlot(int currentTotal, StickoColors c) {
    final isFull = currentTotal >= 30;
    return Material(
      color: c.surfaceContainerLow,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        key: const Key('pack_detail_add_sticker_slot'),
        onTap: isFull ? null : _openAddStickerSheet,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: c.outlineVariant.withAlpha(75)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: c.surfaceContainerLowest,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withAlpha(14),
                      blurRadius: 4,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.add_rounded,
                  size: 20,
                  color: isFull ? c.outline : c.primary,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                isFull ? 'Penuh' : 'Tambah',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isFull ? c.outline : c.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPlaceholderSlot(StickoColors c) {
    return Material(
      color: c.surfaceContainerLow.withAlpha(155),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: _openAddStickerSheet,
        borderRadius: BorderRadius.circular(12),
        child: Center(
          child: Icon(
            Icons.add_photo_alternate_outlined,
            size: 20,
            color: c.onSurfaceVariant.withAlpha(135),
          ),
        ),
      ),
    );
  }

  Widget _buildReorderableStickerTile({
    required StickerPack pack,
    required StickerItem sticker,
    required int stickerIndex,
    required String? filePath,
  }) {
    final audioPath = _manager.getAudioFilePath(
      pack.identifier,
      sticker.audioFileName,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileSize = constraints.biggest;
        return DragTarget<int>(
          key: ValueKey('sticker_drag_target_${sticker.imageFileName}'),
          onWillAcceptWithDetails: (details) => details.data != stickerIndex,
          onAcceptWithDetails: (details) async {
            await _manager.reorderStickerInPack(
              packIdentifier: pack.identifier,
              oldIndex: details.data,
              newIndex: stickerIndex,
            );
          },
          builder: (context, candidateData, rejectedData) {
            final isTargetHovered = candidateData.isNotEmpty;
            return LongPressDraggable<int>(
              key: ValueKey('sticker_draggable_${sticker.imageFileName}'),
              data: stickerIndex,
              delay: PackDetailScreen.stickerDragHoldDuration,
              hapticFeedbackOnStart: true,
              onDragStarted: () => HapticFeedback.mediumImpact(),
              onDragUpdate: _handleDragAutoScroll,
              feedback: Material(
                color: Colors.transparent,
                elevation: 10,
                borderRadius: BorderRadius.circular(12),
                child: Transform.scale(
                  scale: 1.06,
                  child: SizedBox(
                    width: tileSize.width,
                    height: tileSize.height,
                    child: StickerGridTile(
                      sticker: sticker,
                      filePath: filePath,
                      audioFilePath: audioPath,
                      isDragTargetHighlighted: true,
                      showDeleteButton: false,
                      onDelete: () {},
                    ),
                  ),
                ),
              ),
              childWhenDragging: Opacity(
                opacity: 0.35,
                child: StickerGridTile(
                  sticker: sticker,
                  filePath: filePath,
                  audioFilePath: audioPath,
                  showDeleteButton: false,
                  onDelete: () {},
                ),
              ),
              child: AnimatedScale(
                scale: isTargetHovered ? 0.94 : 1.0,
                duration: const Duration(milliseconds: 160),
                child: StickerGridTile(
                  sticker: sticker,
                  filePath: filePath,
                  audioFilePath: audioPath,
                  isDragTargetHighlighted: isTargetHovered,
                  showDeleteButton: !DeveloperStickerPacks.isProtectedPack(pack),
                  onTap: () => _openEditStickerSheet(pack, sticker, filePath),
                  onDelete: () => _manager.removeStickerFromPack(
                    packIdentifier: pack.identifier,
                    fileName: sticker.imageFileName,
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildBottomActionBar(
    StickerPack pack,
    bool canAdd,
    bool isInstalled,
    StickoColors c,
  ) {
    String buttonText;
    IconData buttonIcon;
    if (!canAdd) {
      buttonText =
          'Butuh ${pack.remainingStickersNeeded} Stiker Lagi untuk Pasang ke WA';
      buttonIcon = Icons.lock_clock_outlined;
    } else if (isInstalled) {
      buttonText = 'Perbarui di WhatsApp';
      buttonIcon = Icons.sync_rounded;
    } else {
      buttonText = 'Pasang ke WhatsApp';
      buttonIcon = Icons.send_rounded;
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(
        StickoTheme.pageHorizontalMargin,
        12,
        StickoTheme.pageHorizontalMargin,
        16,
      ),
      decoration: BoxDecoration(
        color: c.surface.withAlpha(235),
        border: Border(
          top: BorderSide(color: c.outlineVariant.withAlpha(65)),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pack.videoAudioStickerPack) ...[
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: OutlinedButton.icon(
                        key: const Key('send_pack_via_audio_bot_button'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.onSurface,
                          side: BorderSide(color: c.outlineVariant),
                          backgroundColor: c.surfaceContainerLowest,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: (_isSendingViaBot || _isExporting)
                            ? null
                            : () => _sendPackViaAudioBot(pack),
                        icon: _isSendingViaBot
                            ? SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: c.onSurface,
                                ),
                              )
                            : WhatsAppLogo(
                                variant: WhatsAppLogoVariant.bot,
                                size: 19,
                                color: c.onSurface,
                              ),
                        label: Text(
                          _isSendingViaBot
                              ? 'Mengirim ke Bot WA...'
                              : 'Kirim Stiker Bersuara via Bot WA',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: OutlinedButton(
                      key: const Key('configure_audio_bot_button'),
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        foregroundColor: c.onSurface,
                        side: BorderSide(color: c.outlineVariant),
                        backgroundColor: c.surfaceContainerLowest,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: (_isSendingViaBot || _isExporting)
                          ? null
                          : () => _sendPackViaAudioBot(
                                pack,
                                forceConfigSheet: true,
                              ),
                      child: const Icon(Icons.tune_rounded, size: 18),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                key: const Key('add_to_whatsapp_button'),
                style: FilledButton.styleFrom(
                  backgroundColor:
                      canAdd ? c.primary : c.surfaceContainerHighest,
                  foregroundColor:
                      canAdd ? c.onPrimary : c.onSurfaceVariant,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: (canAdd && !_isExporting)
                    ? () => _handleExportToWhatsAppTap(pack)
                    : null,
                icon: _isExporting
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: c.onPrimary,
                        ),
                      )
                    : !canAdd
                        ? Icon(buttonIcon, size: 19)
                        : WhatsAppLogo(
                            variant: WhatsAppLogoVariant.official,
                            size: 19,
                            color: c.onPrimary,
                          ),
                label: Text(
                  _isExporting ? 'Menyiapkan Stiker...' : buttonText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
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
