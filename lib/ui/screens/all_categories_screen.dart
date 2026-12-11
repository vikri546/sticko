import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/screens/category_stickers_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/pack_hashtag_picker.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';

/// All sticker categories directory (16 built-in presets + user-created custom hashtags).
class AllCategoriesScreen extends StatefulWidget {
  const AllCategoriesScreen({super.key});

  @override
  State<AllCategoriesScreen> createState() => _AllCategoriesScreenState();
}

class _AllCategoriesScreenState extends State<AllCategoriesScreen> {
  final _manager = StickerPackManager();
  final _prefs = AppPreferencesService();
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _showAddCustomTagDialog({String initialText = ''}) async {
    final raw = await showDialog<String>(
      context: context,
      barrierColor: Colors.black.withAlpha(110),
      builder: (_) => _AddCustomTagDialog(initialText: initialText),
    );
    if (raw == null || !mounted) return;

    final clean = StickerCategories.sanitizeCustomTag(raw);
    if (clean.isEmpty) {
      AppNotification.show(
        context,
        message: 'Nama tagar tidak boleh kosong.',
        isSuccess: false,
      );
      return;
    }

    final lower = clean.toLowerCase();
    final existingAll = StickerCategories.allWithCustom([
      ..._prefs.customTags,
      ..._manager.packs.expand((p) => p.allTags),
    ]);
    final alreadyExists = existingAll.any(
      (cat) => cat.id == lower || cat.label.toLowerCase() == lower,
    );
    if (alreadyExists) {
      AppNotification.show(
        context,
        message: 'Tagar #$clean sudah tersedia.',
        isSuccess: false,
      );
      return;
    }

    await _prefs.rememberCustomTags([clean]);
    if (mounted) {
      AppNotification.show(
        context,
        message: 'Tagar #$clean ditambahkan ke Semua Kategori.',
        isSuccess: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final normalizedQuery = StickerCategories.normalizeTag(_query);

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([_manager, _prefs]),
          builder: (context, _) {
            final allCategories = StickerCategories.allWithCustom([
              ..._prefs.customTags,
              ..._manager.packs.expand((p) => p.allTags),
            ]);

            final filtered = allCategories.where((cat) {
              if (normalizedQuery.isEmpty) return true;
              final q = normalizedQuery.toLowerCase();
              return cat.label.toLowerCase().contains(q) ||
                  cat.keywords.any((k) => k.contains(q));
            }).toList();

            return Column(
              children: [
                StickoSubPageHeader(
                  title: 'Semua Kategori',
                  subtitle: '${allCategories.length} kategori & tagar tersedia',
                ),

                // Search Input
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: StickoTheme.pageHorizontalMargin,
                  ),
                  child: SizedBox(
                    height: 44,
                    child: TextField(
                      key: const Key('all_categories_search_input'),
                      controller: _searchController,
                      textAlignVertical: TextAlignVertical.center,
                      onChanged: (v) => setState(() => _query = v.trim()),
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        color: c.onSurface,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Cari kategori atau tagar...',
                        hintStyle: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          color: c.outline,
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          size: 20,
                          color: c.outline,
                        ),
                        suffixIcon: _query.isNotEmpty
                            ? IconButton(
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: c.onSurfaceVariant,
                                ),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _query = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: c.surfaceContainerLowest,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 14),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: c.outlineVariant.withAlpha(80),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: c.outlineVariant.withAlpha(80),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // 4-Column Category Grid
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Kategori tidak ditemukan.',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13,
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                                if (StickerCategories.sanitizeCustomTag(_query)
                                    .isNotEmpty) ...[
                                  const SizedBox(height: 12),
                                  FilledButton.icon(
                                    key: const Key(
                                      'all_categories_empty_add_tag_btn',
                                    ),
                                    onPressed: () => _showAddCustomTagDialog(
                                      initialText:
                                          StickerCategories.sanitizeCustomTag(
                                        _query,
                                      ),
                                    ),
                                    icon: const Icon(Icons.add_rounded, size: 18),
                                    label: Text(
                                      'Tambah "#${StickerCategories.sanitizeCustomTag(_query)}"',
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.fromLTRB(
                            StickoTheme.pageHorizontalMargin,
                            0,
                            StickoTheme.pageHorizontalMargin,
                            28,
                          ),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            crossAxisSpacing: 10,
                            mainAxisSpacing: 10,
                            childAspectRatio: 0.86,
                          ),
                          itemCount: filtered.length + 1,
                          itemBuilder: (_, idx) {
                            if (idx == filtered.length) {
                              return Material(
                                color: Colors.black,
                                borderRadius: BorderRadius.circular(18),
                                child: InkWell(
                                  key: const Key('all_categories_add_tag_btn'),
                                  borderRadius: BorderRadius.circular(18),
                                  onTap: () => _showAddCustomTagDialog(),
                                  child: Container(
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(18),
                                      border: Border.all(
                                        color: Theme.of(context).brightness ==
                                                Brightness.dark
                                            ? Colors.white.withAlpha(45)
                                            : Colors.black,
                                      ),
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        const SizedBox(
                                          width: 32,
                                          height: 32,
                                          child: Center(
                                            child: Icon(
                                              Icons.add_rounded,
                                              size: 26,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(
                                          'Custom',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          textAlign: TextAlign.center,
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }

                            final cat = filtered[idx];
                            final count =
                                _manager.getStickersByCategory(cat).length;

                            return Material(
                              color: c.surfaceContainerLowest,
                              borderRadius: BorderRadius.circular(18),
                              child: InkWell(
                                key: ValueKey('category_card_${cat.id}'),
                                borderRadius: BorderRadius.circular(18),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => CategoryStickersScreen(
                                        category: cat,
                                      ),
                                    ),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(18),
                                    border: Border.all(
                                      color: c.outlineVariant.withAlpha(75),
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          SizedBox(
                                            width: 32,
                                            height: 32,
                                            child: Center(
                                              child: StickoCategoryIcon(
                                                categoryId: cat.id,
                                                size: 24,
                                                color: c.onSurface,
                                              ),
                                            ),
                                          ),
                                          if (count > 0)
                                            Positioned(
                                              top: -4,
                                              right: -8,
                                              child: Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 4.5,
                                                  vertical: 1,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: c.primary,
                                                  borderRadius:
                                                      BorderRadius.circular(99),
                                                ),
                                                child: Text(
                                                  '$count',
                                                  style: GoogleFonts
                                                      .plusJakartaSans(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w700,
                                                    color: c.onPrimary,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        cat.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.onSurface,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AddCustomTagDialog extends StatefulWidget {
  final String initialText;

  const _AddCustomTagDialog({this.initialText = ''});

  @override
  State<_AddCustomTagDialog> createState() => _AddCustomTagDialogState();
}

class _AddCustomTagDialogState extends State<_AddCustomTagDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: StickerCategories.sanitizeCustomTag(widget.initialText),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return AlertDialog(
      key: const Key('add_custom_tag_dialog'),
      backgroundColor: c.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
      ),
      title: Text(
        'Tambah Tagar Custom',
        style: GoogleFonts.plusJakartaSans(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: c.onSurface,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Tagar baru langsung tampil di Semua Kategori dan pilihan tagar saat membuat stiker.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12,
              color: c.onSurfaceVariant,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          CustomTagTextField(
            fieldKey: const Key('all_categories_custom_tag_input'),
            controller: _controller,
            prefixText: '#',
            hintText: 'Misal: Mager, Kopi Pagi',
            fontSize: 13.5,
            hintFontSize: 12.5,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('all_categories_custom_tag_save_btn'),
          onPressed: _submit,
          child: const Text('Tambah'),
        ),
      ],
    );
  }
}
