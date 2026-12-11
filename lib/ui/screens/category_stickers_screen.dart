import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:sticker_flutter/ui/widgets/sticker_preview_sheet.dart';

/// Category Sticker Grid screen matching `kategori_kucing_polos_stickers/code.html`.
/// Displays all stickers matching the selected category/hashtag across local packs.
class CategoryStickersScreen extends StatefulWidget {
  final StickerCategory category;

  const CategoryStickersScreen({
    super.key,
    required this.category,
  });

  @override
  State<CategoryStickersScreen> createState() => _CategoryStickersScreenState();
}

class _CategoryStickersScreenState extends State<CategoryStickersScreen> {
  final _manager = StickerPackManager();
  String? _selectedSubTag;
  bool _isDeletingTag = false;

  Future<void> _deleteCustomTag() async {
    if (_isDeletingTag || !StickerCategories.isCustomCategory(widget.category)) {
      return;
    }
    setState(() => _isDeletingTag = true);
    await _manager.deleteCustomTag(widget.category.label);
    if (!mounted) return;
    AppNotification.show(
      context,
      message: 'Tagar ${widget.category.hashtag} berhasil dihapus.',
      isSuccess: true,
    );
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: _manager,
      builder: (context, _) {
        final allItems = _manager.getStickersByCategory(widget.category);

        final subTags = StickerCategories.deduplicateTags(
          allItems.expand((e) => e.sticker.tags),
        )
            .where(
              (t) =>
                  t.toLowerCase() != widget.category.id &&
                  t.toLowerCase() != widget.category.label.toLowerCase(),
            )
            .toList();

        final visibleItems = _selectedSubTag == null
            ? allItems
            : allItems.where((item) {
                return item.sticker.tags.any(
                  (t) => t.toLowerCase() == _selectedSubTag!.toLowerCase(),
                );
              }).toList();

        return Scaffold(
          backgroundColor: c.surface,
          body: SafeArea(
            child: Column(
              children: [
                StickoSubPageHeader(
                  title: widget.category.label,
                  subtitle:
                      'Semua stiker ${widget.category.label.toLowerCase()}',
                  trailing: StickerCategories.isCustomCategory(widget.category)
                      ? Tooltip(
                          message: 'Hapus Tagar',
                          child: Material(
                            color: c.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(12),
                            child: InkWell(
                              key: const Key('category_delete_custom_tag_btn'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: _isDeletingTag ? null : _deleteCustomTag,
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: c.outlineVariant.withAlpha(80),
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 20,
                                  color: c.error,
                                ),
                              ),
                            ),
                          ),
                        )
                      : Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: c.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: c.outlineVariant.withAlpha(80),
                            ),
                          ),
                          alignment: Alignment.center,
                          child: StickoCategoryIcon(
                            categoryId: widget.category.id,
                            size: 22,
                            color: c.onSurface,
                          ),
                        ),
                ),

                if (subTags.isNotEmpty)
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: StickoTheme.pageHorizontalMargin,
                        vertical: 2,
                      ),
                      children: [
                        _buildChip(
                          label: 'Semua',
                          isSelected: _selectedSubTag == null,
                          onTap: () => setState(() => _selectedSubTag = null),
                        ),
                        const SizedBox(width: 6),
                        for (final tag in subTags) ...[
                          _buildChip(
                            label: StickerCategories.formatHashtag(tag),
                            isSelected: _selectedSubTag?.toLowerCase() ==
                                tag.toLowerCase(),
                            onTap: () => setState(() => _selectedSubTag = tag),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),

                Expanded(
                  child: visibleItems.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 56,
                                  height: 56,
                                  decoration: BoxDecoration(
                                    color: c.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  alignment: Alignment.center,
                                  child: StickoCategoryIcon(
                                    categoryId: widget.category.id,
                                    size: 28,
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  'Belum ada stiker ${widget.category.hashtag}',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: c.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Tambahkan tagar ${widget.category.hashtag} pada stiker di editor agar muncul di kategori ini.',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12,
                                    color: c.onSurfaceVariant,
                                    height: 1.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(
                            StickoTheme.pageHorizontalMargin,
                            12,
                            StickoTheme.pageHorizontalMargin,
                            28,
                          ),
                          children: [
                            GridView.builder(
                              shrinkWrap: true,
                              padding: EdgeInsets.zero,
                              physics: const NeverScrollableScrollPhysics(),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                              ),
                              itemCount: visibleItems.length,
                              itemBuilder: (_, idx) {
                                final item = visibleItems[idx];
                                final path = _manager.getStickerFilePath(
                                  item.pack.identifier,
                                  item.sticker.imageFileName,
                                );
                                final file = path != null ? File(path) : null;
                                final exists = file != null && file.existsSync();

                                return GestureDetector(
                                  key: ValueKey(
                                    'category_sticker_tile_${item.sticker.imageFileName}',
                                  ),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => StickerPreviewSheet.show(
                                    context,
                                    packIdentifier: item.pack.identifier,
                                    stickerFileName:
                                        item.sticker.imageFileName,
                                    showOpenPackButton: true,
                                  ),
                                  child: exists
                                      ? RepaintBoundary(
                                          child: Image.file(
                                            file,
                                            fit: BoxFit.contain,
                                            cacheWidth: 256,
                                            gaplessPlayback: true,
                                          ),
                                        )
                                      : Center(
                                          child: Icon(
                                            Icons.image_outlined,
                                            color: c.outline,
                                            size: 28,
                                          ),
                                        ),
                                );
                              },
                            ),
                            const SizedBox(height: 18),
                            Center(
                              child: Text(
                                'Menampilkan ${visibleItems.length} stiker ${widget.category.hashtag.toLowerCase()}',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12,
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
        );
      },
    );
  }

  Widget _buildChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final c = StickoColors.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? c.onSurface : c.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isSelected ? c.onSurface : c.outlineVariant.withAlpha(90),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: isSelected ? c.surface : c.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
