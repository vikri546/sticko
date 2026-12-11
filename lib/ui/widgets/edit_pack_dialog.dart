import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/pack_hashtag_picker.dart';

/// Centered Stitch modal for editing sticker pack metadata (`modal_edit_paket_polos_stickers`).
/// Returns `'deleted'` if the pack was deleted, `'saved'` if updated, or `null` if cancelled.
class EditPackDialog extends StatefulWidget {
  final StickerPack pack;

  const EditPackDialog({
    super.key,
    required this.pack,
  });

  static Future<String?> show(
    BuildContext context, {
    required StickerPack pack,
  }) {
    return showDialog<String>(
      context: context,
      barrierColor: Colors.black.withAlpha(110),
      builder: (_) => EditPackDialog(pack: pack),
    );
  }

  @override
  State<EditPackDialog> createState() => _EditPackDialogState();
}

class _EditPackDialogState extends State<EditPackDialog> {
  final _picker = ImagePicker();
  final _manager = StickerPackManager();
  late final TextEditingController _nameController;
  late final TextEditingController _authorController;

  Uint8List? _newCoverBytes;
  bool _isSaving = false;
  late List<String> _selectedTags;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.pack.name);
    _authorController = TextEditingController(
      text: CreatorProfileService.fixedCreatorLabel,
    );
    _selectedTags = List<String>.from(widget.pack.tags);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _authorController.dispose();
    super.dispose();
  }

  Future<void> _pickNewCover() async {
    try {
      final file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 90,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (mounted) {
        setState(() => _newCoverBytes = bytes);
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal memilih sampul: $e',
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      AppNotification.show(
        context,
        message: 'Nama paket tidak boleh kosong.',
        isSuccess: false,
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      await _manager.updatePackInfo(
        packIdentifier: widget.pack.identifier,
        name: name,
        publisher: CreatorProfileService.fixedCreatorLabel,
        trayImageBytes: _newCoverBytes,
        tags: List<String>.from(_selectedTags),
      );
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Info paket berhasil diperbarui.',
          isSuccess: true,
        );
        Navigator.of(context).pop('saved');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        AppNotification.show(
          context,
          message: e.toString().replaceFirst('Exception: ', ''),
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _confirmDelete() async {
    if (DeveloperStickerPacks.isProtectedPack(widget.pack)) return;
    final c = StickoColors.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Seluruh Paket?'),
        content: Text(
          'Paket "${widget.pack.name}" dan semua ${widget.pack.stickers.length} stiker di dalamnya akan dihapus permanen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hapus Paket'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      await _manager.deletePack(widget.pack.identifier);
      if (mounted) {
        Navigator.of(context).pop('deleted');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDev = DeveloperStickerPacks.isProtectedPack(widget.pack);
    final trayPath = _manager.getTrayFilePath(
      widget.pack.identifier,
      widget.pack.trayImageFile,
    );
    final trayFile = trayPath != null ? File(trayPath) : null;
    final hasTray = trayFile != null && trayFile.existsSync();

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 342),
        child: Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: c.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(24),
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
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Edit Info Paket',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: c.onSurface,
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

                // Editable Cover & Permanent Locked Type Badge
                Column(
                  children: [
                    GestureDetector(
                      onTap: _pickNewCover,
                      child: Stack(
                        children: [
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: c.outlineVariant.withAlpha(110),
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: _newCoverBytes != null
                                ? Image.memory(
                                    _newCoverBytes!,
                                    fit: BoxFit.cover,
                                  )
                                : hasTray
                                    ? Image.file(
                                        trayFile,
                                        key: ValueKey(
                                          '${trayFile.path}_${trayFile.lastModifiedSync().millisecondsSinceEpoch}',
                                        ),
                                        fit: BoxFit.cover,
                                      )
                                    : Icon(
                                        Icons.collections_outlined,
                                        size: 28,
                                        color: c.outline,
                                      ),
                          ),
                          Positioned(
                            bottom: 3,
                            right: 3,
                            child: Container(
                              width: 22,
                              height: 22,
                              decoration: BoxDecoration(
                                color: c.onSurface,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Icon(
                                Icons.edit_rounded,
                                size: 12,
                                color: c.surface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.lock_outline_rounded,
                            size: 11,
                            color: c.onSurfaceVariant,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            widget.pack.typeLabel,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Nama Paket
                Text(
                  'Nama Paket',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('edit_pack_name_input'),
                  controller: _nameController,
                  autofocus: true,
                  maxLength: 30,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: c.onSurface,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Masukkan nama paket stiker...',
                    counterText: '',
                    filled: true,
                    fillColor: c.surfaceContainerLow,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          BorderSide(color: c.outlineVariant.withAlpha(110)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          BorderSide(color: c.outlineVariant.withAlpha(110)),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Nama Author (tetap: pkri • Sticko, tidak dapat diubah)
                Text(
                  'Nama Author',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.onSurface,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('edit_pack_author_input'),
                  controller: _authorController,
                  enabled: false,
                  readOnly: true,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    color: c.onSurfaceVariant,
                  ),
                  decoration: InputDecoration(
                    suffixIcon: Icon(
                      Icons.lock_outline_rounded,
                      size: 16,
                      color: c.outline,
                    ),
                    counterText: '',
                    filled: true,
                    fillColor: c.surfaceContainer.withAlpha(170),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          BorderSide(color: c.outlineVariant.withAlpha(110)),
                    ),
                    disabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          BorderSide(color: c.outlineVariant.withAlpha(110)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          BorderSide(color: c.outlineVariant.withAlpha(110)),
                    ),
                  ),
                ),
                const SizedBox(height: 12),

                // Tagar Paket (Opsional)
                PackHashtagPicker(
                  keyPrefix: 'edit_pack',
                  selectedTags: _selectedTags,
                  onChanged: (tags) => setState(() => _selectedTags = tags),
                ),
                const SizedBox(height: 16),

                // Modal Actions
                Row(
                  children: [
                    if (!isDev) ...[
                      InkWell(
                        key: const Key('edit_pack_delete_btn'),
                        onTap: _isSaving ? null : _confirmDelete,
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
                          child: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: c.error,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: FilledButton(
                          key: const Key('edit_pack_save_btn'),
                          onPressed: _isSaving ? null : _save,
                          child: _isSaving
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.onPrimary,
                                  ),
                                )
                              : const Text('Simpan Perubahan'),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
