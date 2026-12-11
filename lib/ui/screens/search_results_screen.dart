import 'dart:io';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/screens/pack_detail_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:sticker_flutter/ui/widgets/sticker_preview_sheet.dart';

/// Search Results screen matching `hasil_pencarian_polos_stickers/code.html`.
/// Searches across pack names, authors, preset & custom hashtags, and emojis.
class SearchResultsScreen extends StatefulWidget {
  final String initialQuery;

  const SearchResultsScreen({
    super.key,
    this.initialQuery = '',
  });

  @override
  State<SearchResultsScreen> createState() => _SearchResultsScreenState();
}

class _SearchResultsScreenState extends State<SearchResultsScreen> {
  final _manager = StickerPackManager();
  late final TextEditingController _queryController;
  final FocusNode _searchFocusNode = FocusNode();
  String _submittedQuery = '';
  String? _activeTagFilter;
  String? _addingPackId;
  bool _hideSearchIcon = false;

  @override
  void initState() {
    super.initState();
    _submittedQuery = widget.initialQuery.trim();
    _queryController = TextEditingController(text: _submittedQuery);
    _searchFocusNode.addListener(_onFocusChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        setState(() => _hideSearchIcon = true);
      }
    });
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _searchFocusNode.removeListener(_onFocusChanged);
    _searchFocusNode.dispose();
    _queryController.dispose();
    super.dispose();
  }

  void _clearAndExitSearch() {
    _queryController.clear();
    _searchFocusNode.unfocus();
    setState(() {
      _submittedQuery = '';
      _activeTagFilter = null;
    });
    Navigator.of(context).maybePop(true);
  }

  void _executeSearch([String? raw]) {
    final q = (raw ?? _queryController.text).trim();
    setState(() {
      _submittedQuery = q;
      _activeTagFilter = null;
    });
  }

  Future<void> _addPackToWhatsApp(StickerPack pack) async {
    if (_addingPackId != null) return;
    setState(() => _addingPackId = pack.identifier);
    try {
      final result = await _manager.sendPackToWhatsApp(pack.identifier);
      if (!mounted) return;
      final ok = result['status'] == 'success';
      AppNotification.show(
        context,
        message: ok
            ? 'Paket ${pack.name} ditambahkan ke WhatsApp!'
            : (result['message']?.toString() ?? 'Gagal menambahkan paket.'),
        isSuccess: ok,
      );
    } finally {
      if (mounted) setState(() => _addingPackId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: _manager,
      builder: (context, _) {
        final searchResult = _submittedQuery.isEmpty
            ? const StickerSearchResult(packs: [], stickers: [])
            : _manager.search(_submittedQuery);

        // Gather distinct tags from matched stickers for sub-filtering
        final resultTags = StickerCategories.deduplicateTags(
          searchResult.stickers.expand((item) => item.sticker.tags),
        );

        final filteredStickers = _activeTagFilter == null
            ? searchResult.stickers
            : searchResult.stickers.where((item) {
                return item.sticker.tags.any(
                  (t) => t.toLowerCase() == _activeTagFilter!.toLowerCase(),
                );
              }).toList();

        final hasResults =
            searchResult.packs.isNotEmpty || filteredStickers.isNotEmpty;

        return Scaffold(
          backgroundColor: c.surface,
          body: SafeArea(
            child: Column(
              children: [
                // Search Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    StickoTheme.pageHorizontalMargin,
                    12,
                    StickoTheme.pageHorizontalMargin,
                    8,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () => Navigator.of(context).pop(),
                          child: Icon(
                            Icons.arrow_back_rounded,
                            size: 22,
                            color: c.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Container(
                          key: const Key('search_results_bar_container'),
                          height: 42,
                          padding: const EdgeInsets.only(left: 12, right: 6),
                          decoration: BoxDecoration(
                            color: c.surfaceContainerLowest,
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(
                              color: _searchFocusNode.hasFocus
                                  ? c.primary
                                  : c.outlineVariant.withAlpha(110),
                              width: _searchFocusNode.hasFocus ? 1.4 : 1.0,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              ClipRect(
                                child: AnimatedContainer(
                                  key: const Key('search_results_leading_icon'),
                                  duration: const Duration(milliseconds: 260),
                                  curve: Curves.easeOutCubic,
                                  width: _hideSearchIcon ? 0 : 27,
                                  height: 24,
                                  alignment: Alignment.centerLeft,
                                  child: OverflowBox(
                                    maxWidth: 27,
                                    alignment: Alignment.centerLeft,
                                    child: AnimatedOpacity(
                                      duration:
                                          const Duration(milliseconds: 200),
                                      curve: Curves.easeOutCubic,
                                      opacity: _hideSearchIcon ? 0.0 : 1.0,
                                      child: Padding(
                                        padding:
                                            const EdgeInsets.only(right: 8),
                                        child: Icon(
                                          Icons.search_rounded,
                                          size: 19,
                                          color: c.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: TextField(
                                  key: const Key('search_results_input'),
                                  controller: _queryController,
                                  focusNode: _searchFocusNode,
                                  autofocus: _submittedQuery.isEmpty,
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: _executeSearch,
                                  onChanged: (v) {
                                    setState(() {
                                      _submittedQuery = v.trim();
                                      _activeTagFilter = null;
                                    });
                                  },
                                  textAlignVertical: TextAlignVertical.center,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: c.onSurface,
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText:
                                        'Cari stiker, paket, atau #tagar...',
                                    hintStyle: GoogleFonts.plusJakartaSans(
                                      fontSize: 12.5,
                                      color: c.outline,
                                    ),
                                    border: InputBorder.none,
                                    contentPadding: EdgeInsets.zero,
                                  ),
                                ),
                              ),
                              if (_queryController.text.isNotEmpty ||
                                  _searchFocusNode.hasFocus)
                                InkWell(
                                  key: const Key(
                                    'search_results_clear_exit_btn',
                                  ),
                                  borderRadius: BorderRadius.circular(14),
                                  onTap: _clearAndExitSearch,
                                  child: Padding(
                                    padding: const EdgeInsets.all(6),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 17,
                                      color: c.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                // Sub-tag filter chips
                if (resultTags.length > 1)
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: StickoTheme.pageHorizontalMargin,
                        vertical: 2,
                      ),
                      children: [
                        _buildTagChip(
                          label: 'Semua',
                          isSelected: _activeTagFilter == null,
                          onTap: () => setState(() => _activeTagFilter = null),
                        ),
                        const SizedBox(width: 6),
                        for (final tag in resultTags) ...[
                          _buildTagChip(
                            label: StickerCategories.formatHashtag(tag),
                            isSelected: _activeTagFilter?.toLowerCase() ==
                                tag.toLowerCase(),
                            onTap: () => setState(() => _activeTagFilter = tag),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),

                // Main Content
                Expanded(
                  child: _submittedQuery.isEmpty
                      ? _buildSuggestionsState(c)
                      : !hasResults
                          ? _buildEmptyState(c)
                          : ListView(
                              padding: const EdgeInsets.fromLTRB(
                                StickoTheme.pageHorizontalMargin,
                                12,
                                StickoTheme.pageHorizontalMargin,
                                28,
                              ),
                              children: [
                                if (searchResult.packs.isNotEmpty) ...[
                                  Text(
                                    'Paket Terkait',
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: c.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                  StickoCard(
                                    key: const Key('search_related_packs_card'),
                                    borderRadius: 7,
                                    showShadow: false,
                                    child: Column(
                                      children: [
                                        for (int i = 0;
                                            i < searchResult.packs.length;
                                            i++) ...[
                                          _buildPackRow(
                                            searchResult.packs[i],
                                            c,
                                          ),
                                          if (i < searchResult.packs.length - 1)
                                            const StickoDivider(),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 24),
                                ],
                                if (filteredStickers.isNotEmpty) ...[
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'Stiker Terkait',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600,
                                          color: c.onSurface,
                                        ),
                                      ),
                                      Text(
                                        '${filteredStickers.length} stiker',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 12,
                                          color: c.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  GridView.builder(
                                    shrinkWrap: true,
                                    padding: EdgeInsets.zero,
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 3,
                                      crossAxisSpacing: 10,
                                      mainAxisSpacing: 10,
                                    ),
                                    itemCount: filteredStickers.length,
                                    itemBuilder: (_, idx) => _buildStickerTile(
                                      filteredStickers[idx],
                                      c,
                                    ),
                                  ),
                                ],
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

  Widget _buildTagChip({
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
          color: isSelected ? c.primary : c.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isSelected ? c.primary : c.outlineVariant.withAlpha(100),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: isSelected ? c.onPrimary : c.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _buildPackRow(StickerPack pack, StickoColors c) {
    final isInstalled = _manager.isPackInstalled(pack.identifier);
    final isAdding = _addingPackId == pack.identifier;
    final trayPath = _manager.getTrayFilePath(pack.identifier, pack.trayImageFile);
    final trayFile = trayPath != null ? File(trayPath) : null;
    final hasTray = trayFile != null && trayFile.existsSync();

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PackDetailScreen(packIdentifier: pack.identifier),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: c.tertiaryFixed.withAlpha(180),
                  borderRadius: BorderRadius.circular(7),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasTray
                    ? Image.file(trayFile, fit: BoxFit.cover)
                    : Icon(
                        Icons.collections_outlined,
                        size: 22,
                        color: c.onTertiaryFixed,
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            pack.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: c.onSurface,
                            ),
                          ),
                        ),
                        if (DeveloperStickerPacks.isProtectedPack(pack)) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: c.secondaryFixed,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Bawaan',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: c.onSecondaryFixed,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '${pack.stickers.length} stiker • oleh ${pack.publisher}',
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
              const SizedBox(width: 8),
              SizedBox(
                height: 32,
                child: FilledButton(
                  onPressed: isAdding || !pack.canAddToWhatsApp
                      ? null
                      : () => _addPackToWhatsApp(pack),
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        isInstalled ? c.secondaryFixed : c.primary,
                    foregroundColor:
                        isInstalled ? c.onSecondaryFixed : c.onPrimary,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: isAdding
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.onPrimary,
                          ),
                        )
                      : Text(
                          isInstalled ? 'Terpasang' : 'Tambah',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStickerTile(StickerWithPack item, StickoColors c) {
    final path = _manager.getStickerFilePath(
      item.pack.identifier,
      item.sticker.imageFileName,
    );
    final file = path != null ? File(path) : null;
    final exists = file != null && file.existsSync();

    return GestureDetector(
      key: ValueKey('search_sticker_tile_${item.sticker.imageFileName}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => StickerPreviewSheet.show(
        context,
        packIdentifier: item.pack.identifier,
        stickerFileName: item.sticker.imageFileName,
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
              child: Icon(Icons.image_outlined, color: c.outline, size: 28),
            ),
    );
  }

  Widget _buildSuggestionsState(StickoColors c) {
    final quickTags = _manager.allAvailableTags.take(12).toList();
    return ListView(
      padding: const EdgeInsets.all(StickoTheme.pageHorizontalMargin),
      children: [
        Text(
          'Tagar Populer & Tersimpan',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: c.onSurface,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: quickTags.map((tag) {
            final matchedCat = StickerCategories.findByIdOrLabel(tag);
            return ActionChip(
              avatar: matchedCat != null
                  ? StickoCategoryIcon(
                      categoryId: matchedCat.id,
                      size: 16,
                      color: c.onSurface,
                    )
                  : null,
              label: Text(
                StickerCategories.formatHashtag(tag),
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: c.onSurface,
                ),
              ),
              backgroundColor: c.surfaceContainerLowest,
              side: BorderSide(color: c.outlineVariant.withAlpha(100)),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
              onPressed: () {
                _queryController.text = tag;
                _executeSearch(tag);
              },
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildEmptyState(StickoColors c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: c.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.search_off_rounded,
                size: 26,
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Stiker tidak ditemukan',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: c.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Coba kata kunci atau tagar lain seperti "kucing" atau "anime".',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                color: c.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () {
                _queryController.text = 'kucing';
                _executeSearch('kucing');
              },
              child: const Text('Cari "kucing"'),
            ),
          ],
        ),
      ),
    );
  }
}
