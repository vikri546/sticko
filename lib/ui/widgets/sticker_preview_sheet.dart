import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/screens/pack_detail_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/create_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/pack_hashtag_picker.dart';

/// Stitch-styled sticker preview & lightweight tag-editing modal.
/// Used when tapping a sticker from Search Results, Category view, or a Developer Pack.
class StickerPreviewSheet extends StatefulWidget {
  final String packIdentifier;
  final String stickerFileName;
  final bool showOpenPackButton;

  const StickerPreviewSheet({
    super.key,
    required this.packIdentifier,
    required this.stickerFileName,
    this.showOpenPackButton = true,
  });

  static Future<void> show(
    BuildContext context, {
    required String packIdentifier,
    required String stickerFileName,
    bool showOpenPackButton = true,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withAlpha(110),
      builder: (_) => StickerPreviewSheet(
        packIdentifier: packIdentifier,
        stickerFileName: stickerFileName,
        showOpenPackButton: showOpenPackButton,
      ),
    );
  }

  @override
  State<StickerPreviewSheet> createState() => _StickerPreviewSheetState();
}

class _StickerPreviewSheetState extends State<StickerPreviewSheet> {
  final _manager = StickerPackManager();
  final _prefs = AppPreferencesService();
  final _customTagController = TextEditingController();

  late List<String> _selectedTags;
  late final List<String> _lockedTags;
  bool _showCustomTagInput = false;
  bool _showInfoNote = false;
  bool _isSavingTags = false;
  bool _isExportingPng = false;
  bool _tagsDirty = false;

  @override
  void initState() {
    super.initState();
    final pack = _manager.getPack(widget.packIdentifier);
    final sticker = pack?.stickers
        .where((s) => s.imageFileName == widget.stickerFileName)
        .firstOrNull;
    _lockedTags = pack != null && DeveloperStickerPacks.isProtectedPack(pack)
        ? DeveloperStickerPacks.lockedDefaultTagsForPack(pack.identifier)
        : const [];
    _selectedTags = StickerCategories.enforceTagLimit(
      sticker?.tags ?? const [],
      lockedTags: _lockedTags,
    );
  }

  @override
  void dispose() {
    WhatsAppStickersService.stopStickerAudio();
    _customTagController.dispose();
    super.dispose();
  }

  List<String> get _allTagOptions {
    return StickerCategories.deduplicateTags([
      ..._selectedTags,
      ..._prefs.customTags,
      ...StickerCategories.editorPresetTags,
    ]);
  }

  bool _isTagSelected(String tag) {
    final lower = tag.toLowerCase();
    return _selectedTags.any((t) => t.toLowerCase() == lower);
  }

  bool _isTagLocked(String tag) {
    final lower = tag.toLowerCase();
    return _lockedTags.any((t) => t.toLowerCase() == lower);
  }

  void _toggleTag(String tag) {
    final clean = StickerCategories.normalizeTag(tag);
    if (clean.isEmpty) return;
    final lower = clean.toLowerCase();
    final alreadySelected = _selectedTags.any((t) => t.toLowerCase() == lower);
    if (alreadySelected) {
      if (_isTagLocked(clean)) {
        AppNotification.show(
          context,
          message: 'Tagar #$clean bawaan paket ini tidak dapat dihapus.',
          isSuccess: false,
        );
        return;
      }
      setState(() {
        _selectedTags.removeWhere((t) => t.toLowerCase() == lower);
        _tagsDirty = true;
      });
      return;
    }

    if (_selectedTags.length >= StickerCategories.maxSelectedTags) {
      AppNotification.show(
        context,
        message:
            'Maksimal ${StickerCategories.maxSelectedTags} tagar yang dapat dipilih.',
        isSuccess: false,
      );
      return;
    }

    setState(() {
      _selectedTags.add(clean);
      _tagsDirty = true;
    });
  }

  void _addCustomTag() {
    final clean = StickerCategories.sanitizeCustomTag(_customTagController.text);
    if (clean.isEmpty) return;
    _prefs.rememberCustomTags([clean]);
    if (!_isTagSelected(clean) &&
        _selectedTags.length >= StickerCategories.maxSelectedTags) {
      setState(() {
        _customTagController.clear();
        _showCustomTagInput = false;
      });
      AppNotification.show(
        context,
        message:
            'Maksimal ${StickerCategories.maxSelectedTags} tagar yang dapat dipilih.',
        isSuccess: false,
      );
      return;
    }
    setState(() {
      if (!_isTagSelected(clean)) {
        _selectedTags.add(clean);
      }
      _tagsDirty = true;
      _customTagController.clear();
      _showCustomTagInput = false;
    });
  }

  Future<void> _saveTags() async {
    setState(() => _isSavingTags = true);
    try {
      await _manager.updateStickerTags(
        packIdentifier: widget.packIdentifier,
        fileName: widget.stickerFileName,
        tags: _selectedTags,
      );
      if (mounted) {
        setState(() {
          _isSavingTags = false;
          _tagsDirty = false;
        });
        AppNotification.show(
          context,
          message: 'Tagar stiker berhasil disimpan.',
          isSuccess: true,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingTags = false);
        AppNotification.show(
          context,
          message: 'Gagal menyimpan tagar: $e',
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _copyToUserPack(StickerPack sourcePack) async {
    final userPacks = _manager.packs
        .where(
          (p) =>
              !DeveloperStickerPacks.isProtectedPack(p) &&
              p.identifier != sourcePack.identifier &&
              p.stickers.length < 30 &&
              StickerPackManager.isCompatiblePackType(sourcePack, p),
        )
        .toList();

    final c = StickoColors.of(context);
    final targetId = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: c.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Simpan ke Paket Saya',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: c.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Pilih paket pribadi (${sourcePack.typeLabel}) tujuan atau buat paket baru.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: c.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 14),
                if (userPacks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Belum ada paket pribadi ${sourcePack.typeLabel} yang tersedia.',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12.5,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  )
                else
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 240),
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: userPacks.length,
                      separatorBuilder: (_, _) => const StickoDivider(),
                      itemBuilder: (_, idx) {
                        final p = userPacks[idx];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              Icons.folder_outlined,
                              color: c.onSurface,
                              size: 20,
                            ),
                          ),
                          title: Text(
                            p.name,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: c.onSurface,
                            ),
                          ),
                          subtitle: Text(
                            '${p.stickers.length}/30 stiker',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                          trailing: Icon(
                            Icons.add_circle_outline_rounded,
                            color: c.primary,
                            size: 20,
                          ),
                          onTap: () => Navigator.of(ctx).pop(p.identifier),
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop('__create_new__');
                    },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Buat Paket Baru & Simpan'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (targetId == null || !mounted) return;

    String? resolvedTargetId = targetId;
    if (targetId == '__create_new__') {
      final created = await CreatePackDialog.show(context);
      if (created == null || !mounted) return;
      resolvedTargetId = created.identifier;
    }

    try {
      await _manager.copyStickerToPack(
        sourcePackIdentifier: sourcePack.identifier,
        sourceFileName: widget.stickerFileName,
        targetPackIdentifier: resolvedTargetId,
      );
      final targetPack = _manager.getPack(resolvedTargetId);
      if (mounted) {
        AppNotification.show(
          context,
          message:
              'Stiker disimpan ke paket "${targetPack?.name ?? 'Paket Saya'}"!',
          isSuccess: true,
        );
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: e.toString().replaceFirst('Exception: ', ''),
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _exportPng1024(File file) async {
    setState(() => _isExportingPng = true);
    try {
      final bytes = await file.readAsBytes();
      final pngBytes = await StickerImageProcessor.exportHighResPng1024(
        bytes,
        keepTransparency: _prefs.keepTransparency,
        dieCutOutline: _prefs.dieCutOutline,
      );
      final docDir = await getApplicationDocumentsDirectory();
      final exportDir = Directory('${docDir.path}/sticko_exports');
      if (!exportDir.existsSync()) {
        exportDir.createSync(recursive: true);
      }
      final outPath =
          '${exportDir.path}/sticko_hd_${DateTime.now().millisecondsSinceEpoch}.png';
      await File(outPath).writeAsBytes(pngBytes, flush: true);
      if (mounted) {
        AppNotification.show(
          context,
          message: 'PNG HD 1024×1024 disimpan ke arsip perangkat.',
          isSuccess: true,
        );
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal mengekspor PNG HD: $e',
          isSuccess: false,
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingPng = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final pack = _manager.getPack(widget.packIdentifier);
    final sticker = pack?.stickers
        .where((s) => s.imageFileName == widget.stickerFileName)
        .firstOrNull;

    if (pack == null || sticker == null) {
      return const SizedBox.shrink();
    }

    final filePath =
        _manager.getStickerFilePath(pack.identifier, sticker.imageFileName);
    final file = filePath != null ? File(filePath) : null;
    final fileExists = file != null && file.existsSync();
    final fileKb = fileExists
        ? (file.lengthSync() / 1024).toStringAsFixed(0)
        : '0';
    final isDeveloperPack = DeveloperStickerPacks.isProtectedPack(pack);
    final audioPath = sticker.hasAudio
        ? _manager.getAudioFilePath(pack.identifier, sticker.audioFileName)
        : null;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Container(
          key: const Key('sticker_preview_modal_container'),
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: c.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: c.outlineVariant.withAlpha(65)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(45),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            pack.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: c.onSurface,
                            ),
                          ),
                          Text.rich(
                            TextSpan(
                              text: 'oleh ${pack.publisher} • ${pack.typeLabel}',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12,
                                color: c.onSurfaceVariant,
                              ),
                              children: [
                                if (isDeveloperPack) ...[
                                  const TextSpan(text: ' • '),
                                  TextSpan(
                                    text: 'Bawaan',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: c.secondary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            key: const Key('sticker_preview_subtitle'),
                          ),
                        ],
                      ),
                    ),
                    InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: c.surfaceContainerLow,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close_rounded,
                          size: 18,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Preview Box (gray background, radius 7, no inner white card)
                Container(
                  key: const Key('sticker_preview_gray_box'),
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: c.outlineVariant.withAlpha(80)),
                  ),
                  child: Center(
                    child: SizedBox(
                      width: 132,
                      height: 132,
                      child: fileExists
                          ? RepaintBoundary(
                              child: Image.file(
                                file,
                                fit: BoxFit.contain,
                                gaplessPlayback: true,
                              ),
                            )
                          : Icon(
                              Icons.image_outlined,
                              size: 40,
                              color: c.outline,
                            ),
                    ),
                  ),
                ),

                if (audioPath != null) ...[
                  const SizedBox(height: 10),
                  ValueListenableBuilder<String?>(
                    valueListenable:
                        WhatsAppStickersService.activePlayingAudioPath,
                    builder: (context, playingPath, _) {
                      final isPlaying = playingPath == audioPath;
                      return OutlinedButton.icon(
                        onPressed: () =>
                            WhatsAppStickersService.toggleStickerAudio(
                          audioPath,
                          maxDurationMs: sticker.durationMs ?? 15000,
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: c.onSurface,
                          side: BorderSide(color: c.outlineVariant),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: Icon(
                          isPlaying
                              ? Icons.stop_rounded
                              : Icons.volume_up_rounded,
                          size: 18,
                        ),
                        label: Text(
                          isPlaying ? 'Hentikan Suara' : 'Putar Suara Stiker',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      );
                    },
                  ),
                ],
                const SizedBox(height: 16),

                // Hashtags editor (Preset + Custom)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Tagar Kategori',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: c.onSurface,
                      ),
                    ),
                    InkWell(
                      key: const Key('preview_add_custom_tag_btn'),
                      onTap: () => setState(
                        () => _showCustomTagInput = !_showCustomTagInput,
                      ),
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.add_rounded,
                              size: 15,
                              color: c.onSurfaceVariant,
                            ),
                            const SizedBox(width: 2),
                            Text(
                              'Custom',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ListenableBuilder(
                  listenable: _prefs,
                  builder: (context, _) {
                    final options = _allTagOptions;
                    return SizedBox(
                      height: 32,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: options.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 6),
                        itemBuilder: (_, idx) {
                          final tag = options[idx];
                          final active = _isTagSelected(tag);
                          final locked = _isTagLocked(tag);
                          return GestureDetector(
                            key: ValueKey(
                              'preview_tag_chip_${tag.toLowerCase()}',
                            ),
                            onTap: () => _toggleTag(tag),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 140),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: active
                                    ? c.onSurface
                                    : c.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: active
                                      ? c.onSurface
                                      : c.outlineVariant.withAlpha(90),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (locked) ...[
                                    Icon(
                                      Icons.lock_outline_rounded,
                                      size: 11,
                                      color: active
                                          ? c.surface
                                          : c.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 4),
                                  ],
                                  Text(
                                    StickerCategories.formatHashtag(tag),
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: active
                                          ? c.surface
                                          : c.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                ),

                if (_showCustomTagInput) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 38,
                          child: CustomTagTextField(
                            fieldKey: const Key('preview_custom_tag_input'),
                            controller: _customTagController,
                            hintText: 'Tambah tagar custom...',
                            fontSize: 12,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 0,
                            ),
                            onSubmitted: (_) => _addCustomTag(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        height: 38,
                        child: FilledButton(
                          onPressed: _addCustomTag,
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: const Text('Tambah'),
                        ),
                      ),
                    ],
                  ),
                ],

                if (_tagsDirty) ...[
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 38,
                    child: FilledButton.icon(
                      key: const Key('preview_save_tags_btn'),
                      onPressed: _isSavingTags ? null : _saveTags,
                      icon: _isSavingTags
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: c.onPrimary,
                              ),
                            )
                          : const Icon(Icons.check_rounded, size: 16),
                      label: const Text('Simpan Tagar'),
                    ),
                  ),
                ],

                if (_showInfoNote) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: c.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: c.outlineVariant.withAlpha(80)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.info_outline_rounded,
                          size: 16,
                          color: c.secondary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Format WebP 512×512 px • Ukuran $fileKb KB • Siap untuk WhatsApp.',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                const SizedBox(height: 16),

                // Action Row
                Row(
                  children: [
                    // Info toggle
                    InkWell(
                      onTap: () =>
                          setState(() => _showInfoNote = !_showInfoNote),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: _showInfoNote
                              ? c.surfaceContainerHigh
                              : c.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: c.outlineVariant.withAlpha(110),
                          ),
                        ),
                        child: Icon(
                          Icons.info_outline_rounded,
                          size: 20,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (_prefs.exportQualityPreset ==
                            ExportQualityPreset.ultraPrintPng &&
                        fileExists &&
                        !pack.animatedStickerPack) ...[
                      const SizedBox(width: 8),
                      Tooltip(
                        message: 'Ekspor PNG 1024×1024',
                        child: InkWell(
                          onTap: _isExportingPng
                              ? null
                              : () => _exportPng1024(file),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLowest,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: c.outlineVariant.withAlpha(110),
                              ),
                            ),
                            child: _isExportingPng
                                ? const Center(
                                    child: SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  )
                                : Icon(
                                    Icons.print_outlined,
                                    size: 20,
                                    color: c.onSurface,
                                  ),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: FilledButton.icon(
                          key: const Key('preview_copy_to_pack_btn'),
                          onPressed: () => _copyToUserPack(pack),
                          icon: const Icon(Icons.library_add_outlined, size: 17),
                          label: const Text(
                            'Simpan ke Paket',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                if (widget.showOpenPackButton) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 40,
                    child: TextButton(
                      key: const Key('preview_open_pack_btn'),
                      onPressed: () {
                        Navigator.of(context).pop();
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => PackDetailScreen(
                              packIdentifier: pack.identifier,
                            ),
                          ),
                        );
                      },
                      style: TextButton.styleFrom(
                        backgroundColor: c.surfaceContainerLow,
                        foregroundColor: c.onSurface,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        'Lihat Paket Asal',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
