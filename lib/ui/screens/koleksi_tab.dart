import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/backup_restore_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/screens/pack_detail_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/edit_pack_dialog.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

enum KoleksiFilter {
  saved, // Semua paket tersimpan
  createdByMe, // Buatan Saya (non-developer)
  favorites, // Favorit
  inWhatsApp, // Terpasang di WA (from Profil stat shortcut)
}

enum _KoleksiSort {
  newest,
  nameAsc,
  mostStickers,
}

/// Main Tab 1 (`Koleksi`) crafted with one strict studio system:
/// sharp 7px/5px concentric radii, 1px hairlines, zero resting blur shadows,
/// plain live-fact hierarchy, unobstructed sticker artwork, and quiet micro-motion.
class KoleksiTab extends StatefulWidget {
  final VoidCallback onCreatePackTap;
  final bool isActive;
  final KoleksiFilter? externalFilter;
  final int externalFilterNonce;

  const KoleksiTab({
    super.key,
    required this.onCreatePackTap,
    this.isActive = true,
    this.externalFilter,
    this.externalFilterNonce = 0,
  });

  @override
  State<KoleksiTab> createState() => _KoleksiTabState();
}

class _KoleksiTabState extends State<KoleksiTab> {
  static const double _outerRadius = 7.0;
  static const double _innerRadius = 5.0;
  static const Curve _uiEase = Cubic(0.2, 0.8, 0.2, 1.0);
  static const List<ui.FontFeature> _tabularNums = [
    ui.FontFeature.tabularFigures(),
  ];

  final _manager = StickerPackManager();
  final _prefs = AppPreferencesService();
  late final Listenable _listenable = Listenable.merge([_manager, _prefs]);
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  KoleksiFilter _activeFilter = KoleksiFilter.saved;
  _KoleksiSort _sort = _KoleksiSort.newest;
  String _searchQuery = '';
  bool _multiSelectMode = false;
  final Set<String> _selectedIds = {};
  String? _busyPackId;

  @override
  void initState() {
    super.initState();
    if (widget.externalFilter != null) {
      _activeFilter = widget.externalFilter!;
    }
    _searchFocusNode.addListener(_onSearchFocusChanged);
  }

  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant KoleksiTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.externalFilter != null &&
        widget.externalFilterNonce != oldWidget.externalFilterNonce) {
      setState(() => _activeFilter = widget.externalFilter!);
    }
  }

  @override
  void dispose() {
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  String _formatStorage(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Color _hairline(StickoColors c, bool isDark, {bool active = false}) {
    if (active) return c.onSurface.withAlpha(isDark ? 160 : 140);
    return c.outlineVariant.withAlpha(isDark ? 95 : 85);
  }

  void _toggleSelection(String packId) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_selectedIds.contains(packId)) {
        _selectedIds.remove(packId);
      } else {
        _selectedIds.add(packId);
      }
    });
  }

  void _enterMultiSelectWith(String packId) {
    HapticFeedback.mediumImpact();
    setState(() {
      _multiSelectMode = true;
      _selectedIds.add(packId);
    });
  }

  void _toggleSelectAll(List<StickerPack> visiblePacks) {
    HapticFeedback.selectionClick();
    final visibleIds = visiblePacks.map((p) => p.identifier).toSet();
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(visibleIds);
      } else {
        _selectedIds.addAll(visibleIds);
      }
    });
  }

  Future<void> _syncPackToWa(StickerPack pack) async {
    if (_busyPackId != null) return;
    setState(() => _busyPackId = pack.identifier);
    try {
      final result = await _manager.sendPackToWhatsApp(pack.identifier);
      if (!mounted) return;
      final ok = result['status'] == 'success';
      AppNotification.show(
        context,
        message: ok
            ? '${pack.name} disinkronkan ke WhatsApp.'
            : (result['message']?.toString() ?? 'Gagal sinkronisasi ke WA.'),
        isSuccess: ok,
      );
    } finally {
      if (mounted) setState(() => _busyPackId = null);
    }
  }

  Future<void> _toggleFavorite(StickerPack pack) async {
    HapticFeedback.selectionClick();
    final nowFav = await _manager.toggleFavoritePack(pack.identifier);
    if (!mounted) return;
    AppNotification.show(
      context,
      message: nowFav
          ? '"${pack.name}" ditandai favorit.'
          : '"${pack.name}" dihapus dari favorit.',
      isSuccess: true,
    );
  }

  Future<void> _exportSinglePackZip(StickerPack pack) async {
    try {
      final meta = await BackupRestoreService().exportBackupZip(
        selectedPackIdentifiers: [pack.identifier],
      );
      if (!mounted) return;
      AppNotification.show(
        context,
        message:
            'Arsip "${pack.name}" (${meta.formattedFileSize}) siap dibagikan.',
        isSuccess: true,
      );
      await OpenFilex.open(meta.filePath);
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal mengekspor paket: $e',
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _exportSelectedPacks() async {
    if (_selectedIds.isEmpty) return;
    try {
      final meta = await BackupRestoreService().exportBackupZip(
        selectedPackIdentifiers: _selectedIds.toList(),
      );
      if (!mounted) return;
      setState(() {
        _multiSelectMode = false;
        _selectedIds.clear();
      });
      AppNotification.show(
        context,
        message:
            '${meta.packCount} paket (${meta.formattedFileSize}) diekspor ke ZIP.',
        isSuccess: true,
      );
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal mengekspor paket terpilih: $e',
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _deleteSelectedPacks() async {
    final deletableIds = _selectedIds
        .where((id) => !_manager.isDeveloperPack(id))
        .toList();
    if (deletableIds.isEmpty) {
      AppNotification.show(
        context,
        message: 'Paket bawaan developer tidak dapat dihapus.',
        isSuccess: false,
      );
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus paket terpilih'),
        content: Text(
          '${deletableIds.length} paket buatan Anda akan dihapus permanen. Paket bawaan tetap tersimpan.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: StickoColors.of(ctx).error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    for (final id in deletableIds) {
      await _manager.deletePack(id);
    }
    if (mounted) {
      setState(() {
        _multiSelectMode = false;
        _selectedIds.clear();
      });
      AppNotification.show(
        context,
        message: '${deletableIds.length} paket dihapus.',
        isSuccess: true,
      );
    }
  }

  void _showPackMenu(StickerPack pack) {
    final c = StickoColors.of(context);
    final isDev = DeveloperStickerPacks.isProtectedPack(pack);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: c.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: c.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(
                    pack.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                      color: c.onSurface,
                    ),
                  ),
                ),
                const StickoDivider(),
                const SizedBox(height: 4),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_outerRadius),
                  ),
                  leading: Icon(
                    pack.isFavorite
                        ? Icons.star_rounded
                        : Icons.star_outline_rounded,
                    color: c.onSurface,
                  ),
                  title: Text(
                    pack.isFavorite
                        ? 'Hapus dari Favorit'
                        : 'Tambahkan ke Favorit',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await _toggleFavorite(pack);
                  },
                ),
                if (!isDev)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_outerRadius),
                    ),
                    leading: Icon(Icons.edit_note_rounded, color: c.onSurface),
                    title: Text(
                      'Edit Info Paket',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      EditPackDialog.show(context, pack: pack);
                    },
                  ),
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_outerRadius),
                  ),
                  leading: Icon(Icons.folder_zip_outlined, color: c.onSurface),
                  title: Text(
                    'Ekspor Arsip ZIP',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _exportSinglePackZip(pack);
                  },
                ),
                if (!isDev)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_outerRadius),
                    ),
                    leading: Icon(Icons.delete_outline_rounded, color: c.error),
                    title: Text(
                      'Hapus Paket',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: c.error,
                      ),
                    ),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await _confirmDeleteSinglePack(pack);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _confirmDeleteSinglePack(StickerPack pack) async {
    final c = StickoColors.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus paket stiker'),
        content: Text(
          'Paket "${pack.name}" dan ${pack.stickers.length} stiker di dalamnya akan dihapus permanen.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      await _manager.deletePack(pack.identifier);
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Paket "${pack.name}" dihapus.',
          isSuccess: true,
        );
      }
    }
  }

  List<StickerPack> _filteredPacks(List<StickerPack> allPacks) {
    Iterable<StickerPack> list = allPacks;

    switch (_activeFilter) {
      case KoleksiFilter.saved:
        break;
      case KoleksiFilter.createdByMe:
        list = list.where((p) => !DeveloperStickerPacks.isProtectedPack(p));
        break;
      case KoleksiFilter.favorites:
        list = list.where((p) => p.isFavorite);
        break;
      case KoleksiFilter.inWhatsApp:
        list = list.where((p) => _manager.isPackInstalled(p.identifier));
        break;
    }

    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      list = list.where((p) {
        return p.name.toLowerCase().contains(q) ||
            p.publisher.toLowerCase().contains(q) ||
            p.allTags.any((t) => t.toLowerCase().contains(q));
      });
    }

    final result = list.toList();
    switch (_sort) {
      case _KoleksiSort.newest:
        result.sort((a, b) {
          final da = a.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final db = b.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return db.compareTo(da);
        });
        break;
      case _KoleksiSort.nameAsc:
        result.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
        break;
      case _KoleksiSort.mostStickers:
        result.sort((a, b) => b.stickers.length.compareTo(a.stickers.length));
        break;
    }
    return result;
  }

  String _sortLabel(_KoleksiSort sort) {
    switch (sort) {
      case _KoleksiSort.newest:
        return 'Terbaru';
      case _KoleksiSort.nameAsc:
        return 'Nama A–Z';
      case _KoleksiSort.mostStickers:
        return 'Terbanyak';
    }
  }

  IconData _packTypeIcon(StickerPack pack) {
    if (pack.videoAudioStickerPack) return Icons.graphic_eq_rounded;
    if (pack.animatedStickerPack) return Icons.gif_box_outlined;
    if (pack.bratStickerPack) return Icons.text_fields_rounded;
    return Icons.image_outlined;
  }

  void _openPack(StickerPack pack) {
    if (_multiSelectMode) {
      _toggleSelection(pack.identifier);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PackDetailScreen(packIdentifier: pack.identifier),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final animDuration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 160);

    return ListenableBuilder(
      listenable: _listenable,
      builder: (context, _) {
        final isGridView = _prefs.koleksiGridView;
        final allPacks = _manager.packs;
        final totalStickers = allPacks.fold<int>(
          0,
          (sum, pack) => sum + pack.stickers.length,
        );
        final userPacksCount = allPacks
            .where((p) => !DeveloperStickerPacks.isProtectedPack(p))
            .length;
        final favoriteCount = allPacks.where((p) => p.isFavorite).length;
        final installedPacks =
            allPacks.where((p) => _manager.isPackInstalled(p.identifier)).length;
        final visiblePacks = _filteredPacks(allPacks);
        final storageText = _formatStorage(_manager.calculateStorageBytes());
        final isFiltered =
            _searchQuery.isNotEmpty || _activeFilter != KoleksiFilter.saved;
        final countLabel = isFiltered
            ? '${visiblePacks.length} dari ${allPacks.length} paket'
            : '${visiblePacks.length} paket';

        return StickoWinterSurface(
          key: const Key('koleksi_winter_surface'),
          isActive: widget.isActive,
          seed: 2028,
          child: SafeArea(
            bottom: false,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                StickoTheme.pageHorizontalMargin,
                14,
                StickoTheme.pageHorizontalMargin,
                116,
              ),
              children: [
              // 1. Editorial Header: page identity + single live fact line + top-right Pilih toggle
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Koleksi',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.75,
                            height: 1.1,
                            color: c.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          key: const Key('koleksi_header_stats'),
                          '${allPacks.length} paket · $totalStickers stiker · $storageText',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: c.onSurfaceVariant,
                            fontFeatures: _tabularNums,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Material(
                    color: _multiSelectMode
                        ? c.primary
                        : c.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(_outerRadius),
                    child: InkWell(
                      key: const Key('koleksi_multi_select_toggle'),
                      borderRadius: BorderRadius.circular(_outerRadius),
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _multiSelectMode = !_multiSelectMode;
                          if (!_multiSelectMode) _selectedIds.clear();
                        });
                      },
                      child: AnimatedContainer(
                        duration: animDuration,
                        curve: _uiEase,
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(_outerRadius),
                          border: Border.all(
                            color: _multiSelectMode
                                ? c.primary
                                : _hairline(c, isDark),
                          ),
                        ),
                        child: Text(
                          _multiSelectMode ? 'Selesai' : 'Pilih',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: _multiSelectMode ? c.onPrimary : c.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 2. Search Bar (crisp 7px surface with clean focus hairline + subtle snow cap)
              StickoSnowCap(
                borderRadius: _outerRadius,
                thickness: 6.5,
                overlap: 1.5,
                chunkSize: 16,
                seed: 501,
                isActive: widget.isActive,
                child: AnimatedContainer(
                  key: const Key('koleksi_search_bar'),
                  duration: animDuration,
                  curve: _uiEase,
                  height: 44,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(_outerRadius),
                    border: Border.all(
                      color: _hairline(
                        c,
                        isDark,
                        active: _searchFocusNode.hasFocus,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.search_rounded,
                        size: 19,
                        color: _searchFocusNode.hasFocus
                            ? c.onSurface
                            : c.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: const Key('koleksi_search_input'),
                          controller: _searchController,
                          focusNode: _searchFocusNode,
                          onChanged: (v) =>
                              setState(() => _searchQuery = v.trim()),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: c.onSurface,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Cari paket, kreator, atau tagar...',
                            hintStyle: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              color: c.onSurfaceVariant,
                            ),
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                      if (_searchQuery.isNotEmpty)
                        InkWell(
                          key: const Key('koleksi_search_clear'),
                          borderRadius: BorderRadius.circular(_innerRadius),
                          onTap: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // 3. Architectural Filter Tabs (same 7px radius, inline tabular count — no nested pill)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildFilterTab(
                      chipKey: const Key('koleksi_chip_saved'),
                      label: 'Tersimpan',
                      count: allPacks.length,
                      isSelected: _activeFilter == KoleksiFilter.saved,
                      isDark: isDark,
                      duration: animDuration,
                      onTap: () => _selectFilter(KoleksiFilter.saved),
                    ),
                    const SizedBox(width: 8),
                    _buildFilterTab(
                      chipKey: const Key('koleksi_chip_mine'),
                      label: 'Buatan Saya',
                      count: userPacksCount,
                      isSelected: _activeFilter == KoleksiFilter.createdByMe,
                      isDark: isDark,
                      duration: animDuration,
                      onTap: () => _selectFilter(KoleksiFilter.createdByMe),
                    ),
                    const SizedBox(width: 8),
                    _buildFilterTab(
                      chipKey: const Key('koleksi_chip_fav'),
                      label: 'Favorit',
                      count: favoriteCount > 0 ? favoriteCount : null,
                      leadingIcon: Icons.star_rounded,
                      isSelected: _activeFilter == KoleksiFilter.favorites,
                      isDark: isDark,
                      duration: animDuration,
                      onTap: () => _selectFilter(KoleksiFilter.favorites),
                    ),
                    if (installedPacks > 0 ||
                        _activeFilter == KoleksiFilter.inWhatsApp) ...[
                      const SizedBox(width: 8),
                      _buildFilterTab(
                        chipKey: const Key('koleksi_chip_wa'),
                        label: 'Di WA',
                        count: installedPacks,
                        isSelected: _activeFilter == KoleksiFilter.inWhatsApp,
                        isDark: isDark,
                        duration: animDuration,
                        onTap: () => _selectFilter(KoleksiFilter.inWhatsApp),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // 4. Control Strip: Live count + Sort selector + 2-icon Segmented Grid/List Switcher
              Row(
                children: [
                  Expanded(
                    child: Text(
                      countLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: c.onSurfaceVariant,
                        fontFeatures: _tabularNums,
                      ),
                    ),
                  ),
                  PopupMenuButton<_KoleksiSort>(
                    initialValue: _sort,
                    onSelected: (v) {
                      HapticFeedback.selectionClick();
                      setState(() => _sort = v);
                    },
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(_outerRadius),
                    ),
                    itemBuilder: (_) => _KoleksiSort.values
                        .map(
                          (s) => PopupMenuItem(
                            value: s,
                            child: Text(
                              _sortLabel(s),
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                fontWeight: s == _sort
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        )
                        .toList(),
                    child: Container(
                      height: 34,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(_outerRadius),
                        border: Border.all(color: _hairline(c, isDark)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _sortLabel(_sort),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: c.onSurface,
                            ),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.keyboard_arrow_down_rounded,
                            size: 16,
                            color: c.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message:
                        isGridView ? 'Ubah ke tampilan daftar' : 'Ubah ke tampilan grid',
                    child: Material(
                      color: c.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(_outerRadius),
                      child: InkWell(
                        key: const Key('koleksi_view_toggle'),
                        borderRadius: BorderRadius.circular(_outerRadius),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _prefs.setKoleksiGridView(!isGridView);
                        },
                        child: Container(
                          height: 34,
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(_outerRadius),
                            border: Border.all(color: _hairline(c, isDark)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildViewSegmentIcon(
                                icon: Icons.grid_view_rounded,
                                active: isGridView,
                                c: c,
                                duration: animDuration,
                              ),
                              _buildViewSegmentIcon(
                                icon: Icons.view_agenda_outlined,
                                active: !isGridView,
                                c: c,
                                duration: animDuration,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 5. Contextual Multi-Select Action Bar
              if (_multiSelectMode) ...[
                _buildMultiSelectBar(visiblePacks, c, isDark),
                const SizedBox(height: 12),
              ],

              // 6. Pack Collection (Grid 2-column OR Horizontal 1-column)
              if (visiblePacks.isEmpty)
                _buildEmptyState(c, isDark)
              else if (isGridView)
                GridView.builder(
                  key: const Key('koleksi_packs_grid'),
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  clipBehavior: Clip.none,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 16,
                    mainAxisExtent: 234,
                  ),
                  itemCount: visiblePacks.length,
                  itemBuilder: (_, i) =>
                      _buildGridPackCard(visiblePacks[i], c, isDark),
                )
              else
                Column(
                  key: const Key('koleksi_packs_list'),
                  children: [
                    for (int i = 0; i < visiblePacks.length; i++) ...[
                      _buildHorizontalPackCard(visiblePacks[i], c, isDark),
                      if (i < visiblePacks.length - 1)
                        const SizedBox(height: 16),
                    ],
                  ],
                ),

              // 7. Restrained Editorial Create-Pack Strip (shown only when packs exist so empty state never repeats the CTA)
              if (visiblePacks.isNotEmpty) ...[
                const SizedBox(height: 20),
                StickoSnowCap(
                  borderRadius: _outerRadius,
                  thickness: 8.5,
                  overlap: 2.0,
                  seed: 503,
                  isActive: widget.isActive,
                  child: StickoCard(
                    borderRadius: _outerRadius,
                    showShadow: false,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Buat paket stiker',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: c.onSurface,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Susun stiker dari foto, GIF, video audio, atau teks Brat.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            color: c.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 14),
                        SizedBox(
                          height: 44,
                          child: FilledButton.icon(
                            key: const Key('koleksi_create_pack_cta'),
                            onPressed: widget.onCreatePackTap,
                            style: FilledButton.styleFrom(
                              backgroundColor: c.primary,
                              foregroundColor: c.onPrimary,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(_outerRadius),
                              ),
                            ),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Buat Paket'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        );
      },
    );
  }

  void _selectFilter(KoleksiFilter filter) {
    if (_activeFilter == filter) return;
    HapticFeedback.selectionClick();
    setState(() => _activeFilter = filter);
  }

  Widget _buildViewSegmentIcon({
    required IconData icon,
    required bool active,
    required StickoColors c,
    required Duration duration,
  }) {
    return AnimatedContainer(
      duration: duration,
      curve: _uiEase,
      width: 30,
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? c.primary : Colors.transparent,
        borderRadius: BorderRadius.circular(_innerRadius),
      ),
      child: Icon(
        icon,
        size: 16,
        color: active ? c.onPrimary : c.onSurfaceVariant,
      ),
    );
  }

  Widget _buildFilterTab({
    required Key chipKey,
    required String label,
    int? count,
    IconData? leadingIcon,
    required bool isSelected,
    required bool isDark,
    required Duration duration,
    required VoidCallback onTap,
  }) {
    final c = StickoColors.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: chipKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(_outerRadius),
        child: AnimatedContainer(
          duration: duration,
          curve: _uiEase,
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? c.primary : c.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(_outerRadius),
            border: Border.all(
              color: isSelected ? c.primary : _hairline(c, isDark),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leadingIcon != null) ...[
                Icon(
                  leadingIcon,
                  size: 14,
                  color: isSelected ? c.onPrimary : c.onSurfaceVariant,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: isSelected ? c.onPrimary : c.onSurface,
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: _tabularNums,
                    color: isSelected
                        ? c.onPrimary.withAlpha(190)
                        : c.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMultiSelectBar(
    List<StickerPack> visiblePacks,
    StickoColors c,
    bool isDark,
  ) {
    final visibleIds = visiblePacks.map((p) => p.identifier).toSet();
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);

    return Container(
      key: const Key('koleksi_multi_select_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(_outerRadius),
        border: Border.all(color: _hairline(c, isDark, active: true)),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Text(
            '${_selectedIds.length} dipilih',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: c.onSurface,
              fontFeatures: _tabularNums,
            ),
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            runSpacing: 2,
            children: [
              TextButton(
                onPressed: visiblePacks.isEmpty
                    ? null
                    : () => _toggleSelectAll(visiblePacks),
                style: TextButton.styleFrom(
                  foregroundColor: c.onSurface,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  allSelected ? 'Kosongkan' : 'Semua',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _selectedIds.isEmpty ? null : _exportSelectedPacks,
                style: TextButton.styleFrom(
                  foregroundColor: c.onSurface,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.folder_zip_outlined, size: 15),
                label: Text(
                  'Ekspor',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _selectedIds.isEmpty ? null : _deleteSelectedPacks,
                style: TextButton.styleFrom(
                  foregroundColor: c.error,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 34),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 15),
                label: Text(
                  'Hapus',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(StickoColors c, bool isDark) {
    final bool isSearching = _searchQuery.isNotEmpty;
    final String title;
    final String body;
    final String actionLabel;
    final VoidCallback onAction;

    if (isSearching) {
      title = 'Tidak ada hasil untuk "$_searchQuery"';
      body = 'Periksa ejaan nama paket, kreator, atau tagar lalu coba lagi.';
      actionLabel = 'Hapus pencarian';
      onAction = () {
        _searchController.clear();
        setState(() => _searchQuery = '');
      };
    } else if (_activeFilter == KoleksiFilter.favorites) {
      title = 'Belum ada paket favorit';
      body = 'Tandai bintang dari menu paket untuk menyimpannya di sini.';
      actionLabel = 'Lihat semua paket';
      onAction = () => _selectFilter(KoleksiFilter.saved);
    } else if (_activeFilter == KoleksiFilter.inWhatsApp) {
      title = 'Belum ada paket di WhatsApp';
      body = 'Tambahkan paket ke WhatsApp untuk melihat daftarnya di sini.';
      actionLabel = 'Lihat semua paket';
      onAction = () => _selectFilter(KoleksiFilter.saved);
    } else if (_activeFilter == KoleksiFilter.createdByMe) {
      title = 'Belum ada paket buatan Anda';
      body = 'Buat paket pertama Anda dari foto, GIF, video audio, atau teks Brat.';
      actionLabel = 'Buat Paket';
      onAction = widget.onCreatePackTap;
    } else {
      title = 'Koleksi masih kosong';
      body = 'Buat paket stiker baru untuk mulai menyimpan koleksi lokal.';
      actionLabel = 'Buat Paket';
      onAction = widget.onCreatePackTap;
    }

    return StickoSnowCap(
      borderRadius: _outerRadius,
      thickness: 8.0,
      overlap: 1.8,
      seed: 502,
      isActive: widget.isActive,
      child: Container(
        key: const Key('koleksi_empty_state'),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: c.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(_outerRadius),
          border: Border.all(color: _hairline(c, isDark)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: c.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              body,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12.5,
                color: c.onSurfaceVariant,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 38,
              child: OutlinedButton(
                onPressed: onAction,
                style: OutlinedButton.styleFrom(
                  foregroundColor: c.onSurface,
                  side: BorderSide(color: _hairline(c, isDark, active: true)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(_outerRadius),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                child: Text(
                  actionLabel,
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
    );
  }

  Widget _buildStatusTag({
    required bool isInstalled,
    required bool isDev,
    required StickoColors c,
    required bool isDark,
  }) {
    if (isInstalled) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: c.surfaceContainerLowest.withAlpha(isDark ? 235 : 242),
          borderRadius: BorderRadius.circular(_innerRadius),
          border: Border.all(color: _hairline(c, isDark)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: WhatsAppLogo.waGreen,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              'Di WA',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: c.onSurface,
                height: 1.1,
              ),
            ),
          ],
        ),
      );
    }

    if (isDev) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: c.surfaceContainerLowest.withAlpha(isDark ? 225 : 238),
          borderRadius: BorderRadius.circular(_innerRadius),
          border: Border.all(color: _hairline(c, isDark)),
        ),
        child: Text(
          'Bawaan',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: c.onSurfaceVariant,
            height: 1.1,
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  Widget _buildSelectionBox(bool isSelected, StickoColors c) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: isSelected ? c.primary : c.surfaceContainerLowest.withAlpha(235),
        borderRadius: BorderRadius.circular(_innerRadius),
        border: Border.all(
          color: isSelected ? c.primary : c.outline,
          width: 1.2,
        ),
      ),
      child: isSelected
          ? Icon(Icons.check_rounded, size: 14, color: c.onPrimary)
          : null,
    );
  }

  File? _resolvePackCover(StickerPack pack) {
    final trayPath =
        _manager.getTrayFilePath(pack.identifier, pack.trayImageFile);
    if (trayPath != null) {
      final f = File(trayPath);
      if (f.existsSync()) return f;
    }
    if (pack.stickers.isNotEmpty) {
      final firstPath = _manager.getStickerFilePath(
        pack.identifier,
        pack.stickers.first.imageFileName,
      );
      if (firstPath != null) {
        final f = File(firstPath);
        if (f.existsSync()) return f;
      }
    }
    return null;
  }

  /// 2-column Grid Pack Card: big unobstructed cover stage + aligned 2-line footer + 1 crisp WA action.
  Widget _buildGridPackCard(StickerPack pack, StickoColors c, bool isDark) {
    final isInstalled = _manager.isPackInstalled(pack.identifier);
    final isDev = DeveloperStickerPacks.isProtectedPack(pack);
    final isSelected = _selectedIds.contains(pack.identifier);
    final isBusy = _busyPackId == pack.identifier;
    final packBytes =
        _manager.calculateStorageBytes(packIdentifier: pack.identifier);
    final coverFile = _resolvePackCover(pack);

    return StickoSnowCap(
      borderRadius: _outerRadius,
      thickness: 7.5,
      overlap: 1.5,
      chunkSize: 14,
      seed: 600 + (pack.identifier.hashCode.abs() % 500),
      isActive: widget.isActive,
      child: Container(
        decoration: BoxDecoration(
          color: c.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(_outerRadius),
          border: Border.all(
            color: isSelected ? c.primary : _hairline(c, isDark),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('koleksi_pack_card_${pack.identifier}'),
          borderRadius: BorderRadius.circular(_outerRadius),
          onTap: () => _openPack(pack),
          onLongPress:
              _multiSelectMode ? null : () => _enterMultiSelectWith(pack.identifier),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Visual stage (nested radius 5 = outer 7 - inset, unobstructed cover art)
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: c.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(_innerRadius),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: coverFile != null
                                ? RepaintBoundary(
                                    child: Image.file(
                                      coverFile,
                                      fit: BoxFit.contain,
                                      cacheWidth: 256,
                                      gaplessPlayback: true,
                                    ),
                                  )
                                : Center(
                                    child: Icon(
                                      Icons.collections_outlined,
                                      size: 32,
                                      color: c.outlineVariant,
                                    ),
                                  ),
                          ),
                        ),
                        if (_multiSelectMode)
                          Positioned(
                            top: 6,
                            left: 6,
                            child: _buildSelectionBox(isSelected, c),
                          )
                        else if (isInstalled || isDev)
                          Positioned(
                            top: 6,
                            left: 6,
                            child: _buildStatusTag(
                              isInstalled: isInstalled,
                              isDev: isDev,
                              c: c,
                              isDark: isDark,
                            ),
                          ),
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Material(
                            color: c.surfaceContainerLowest
                                .withAlpha(isDark ? 215 : 228),
                            borderRadius: BorderRadius.circular(_innerRadius),
                            child: InkWell(
                              onTap: () => _showPackMenu(pack),
                              borderRadius: BorderRadius.circular(_innerRadius),
                              child: SizedBox(
                                width: 30,
                                height: 30,
                                child: Icon(
                                  Icons.more_horiz_rounded,
                                  size: 17,
                                  color: c.onSurface,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Aligned footer: title + tabular fact on left, single crisp WA control on right
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 0, 2, 2),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              pack.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                                color: c.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${pack.stickers.length} stiker · ${_formatStorage(packBytes)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11.5,
                                color: c.onSurfaceVariant,
                                fontFeatures: _tabularNums,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Tooltip(
                        message: isInstalled
                            ? 'Sinkronkan ke WhatsApp'
                            : 'Tambah ke WhatsApp',
                        child: Material(
                          color: isInstalled ? c.surfaceContainer : c.primary,
                          borderRadius: BorderRadius.circular(_innerRadius),
                          child: InkWell(
                            onTap: isBusy || !pack.canAddToWhatsApp
                                ? null
                                : () => _syncPackToWa(pack),
                            borderRadius: BorderRadius.circular(_innerRadius),
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Center(
                                child: isBusy
                                    ? SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: isInstalled
                                              ? c.onSurface
                                              : c.onPrimary,
                                        ),
                                      )
                                    : isInstalled
                                        ? Icon(
                                            Icons.sync_rounded,
                                            size: 16,
                                            color: c.onSurface,
                                          )
                                        : WhatsAppLogo(
                                            variant:
                                                WhatsAppLogoVariant.official,
                                            size: 16,
                                            color: c.onPrimary,
                                            innerColor: c.primary,
                                          ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  /// 1-column Horizontal Pack Card: crisp header + 4-sticker specimen strip + labeled WA & ZIP actions.
  Widget _buildHorizontalPackCard(
    StickerPack pack,
    StickoColors c,
    bool isDark,
  ) {
    final isInstalled = _manager.isPackInstalled(pack.identifier);
    final isDev = DeveloperStickerPacks.isProtectedPack(pack);
    final isSelected = _selectedIds.contains(pack.identifier);
    final isBusy = _busyPackId == pack.identifier;
    final packBytes =
        _manager.calculateStorageBytes(packIdentifier: pack.identifier);

    return StickoSnowCap(
      borderRadius: _outerRadius,
      thickness: 8.5,
      overlap: 2.0,
      chunkSize: 18,
      seed: 650 + (pack.identifier.hashCode.abs() % 500),
      isActive: widget.isActive,
      child: Container(
        decoration: BoxDecoration(
          color: c.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(_outerRadius),
          border: Border.all(
            color: isSelected ? c.primary : _hairline(c, isDark),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('koleksi_pack_card_${pack.identifier}'),
          borderRadius: BorderRadius.circular(_outerRadius),
          onTap: () => _openPack(pack),
          onLongPress:
              _multiSelectMode ? null : () => _enterMultiSelectWith(pack.identifier),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header row: title + signal-only tags + concise tabular metadata + overflow trigger
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_multiSelectMode) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 2, right: 10),
                        child: _buildSelectionBox(isSelected, c),
                      ),
                    ],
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
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.25,
                                    color: c.onSurface,
                                  ),
                                ),
                              ),
                              if (isInstalled || isDev) ...[
                                const SizedBox(width: 8),
                                _buildStatusTag(
                                  isInstalled: isInstalled,
                                  isDev: isDev,
                                  c: c,
                                  isDark: isDark,
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${pack.stickers.length} stiker · ${pack.typeLabel} · ${_formatStorage(packBytes)} · ${pack.publisher}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: c.onSurfaceVariant,
                              fontFeatures: _tabularNums,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => _showPackMenu(pack),
                      borderRadius: BorderRadius.circular(_innerRadius),
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: Icon(
                          Icons.more_horiz_rounded,
                          size: 19,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // 4-column Sticker Preview Strip (flat tray, zero white inner box per sticker)
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(_innerRadius),
                  ),
                  child: GridView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 4,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 1,
                    ),
                    itemCount: 4,
                    itemBuilder: (_, idx) {
                      File? file;
                      if (idx < pack.stickers.length) {
                        final path = _manager.getStickerFilePath(
                          pack.identifier,
                          pack.stickers[idx].imageFileName,
                        );
                        if (path != null) {
                          final f = File(path);
                          if (f.existsSync()) file = f;
                        }
                      }
                      return Padding(
                        padding: const EdgeInsets.all(4),
                        child: file != null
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
                                  _packTypeIcon(pack),
                                  size: 20,
                                  color: c.outlineVariant,
                                ),
                              ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 10),

                // Action Row: quick favorite star on left + ZIP export & labeled WA action on right
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Tooltip(
                      message: pack.isFavorite
                          ? 'Hapus dari favorit'
                          : 'Tandai favorit',
                      child: InkWell(
                        onTap: () => _toggleFavorite(pack),
                        borderRadius: BorderRadius.circular(_innerRadius),
                        child: Container(
                          width: 36,
                          height: 36,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: c.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(_innerRadius),
                          ),
                          child: Icon(
                            pack.isFavorite
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            size: 18,
                            color: pack.isFavorite
                                ? c.onSurface
                                : c.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Tooltip(
                            message: 'Ekspor arsip ZIP',
                            child: Material(
                              color: c.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(_outerRadius),
                              child: InkWell(
                                onTap: () => _exportSinglePackZip(pack),
                                borderRadius:
                                    BorderRadius.circular(_outerRadius),
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    borderRadius:
                                        BorderRadius.circular(_outerRadius),
                                    border: Border.all(
                                      color: _hairline(c, isDark),
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.share_outlined,
                                    size: 17,
                                    color: c.onSurface,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Material(
                              color:
                                  isInstalled ? c.surfaceContainer : c.primary,
                              borderRadius: BorderRadius.circular(_outerRadius),
                              child: InkWell(
                                onTap: isBusy || !pack.canAddToWhatsApp
                                    ? null
                                    : () => _syncPackToWa(pack),
                                borderRadius:
                                    BorderRadius.circular(_outerRadius),
                                child: Container(
                                  height: 36,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: isBusy
                                      ? Center(
                                          widthFactor: 1.0,
                                          child: SizedBox(
                                            width: 15,
                                            height: 15,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: isInstalled
                                                  ? c.onSurface
                                                  : c.onPrimary,
                                            ),
                                          ),
                                        )
                                      : Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (isInstalled)
                                              Icon(
                                                Icons.sync_rounded,
                                                size: 15,
                                                color: c.onSurface,
                                              )
                                            else
                                              WhatsAppLogo(
                                                variant: WhatsAppLogoVariant
                                                    .official,
                                                size: 15,
                                                color: c.onPrimary,
                                                innerColor: c.primary,
                                              ),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                isInstalled
                                                    ? 'Sinkronkan'
                                                    : 'Tambah WA',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style:
                                                    GoogleFonts.plusJakartaSans(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: isInstalled
                                                      ? c.onSurface
                                                      : c.onPrimary,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                ),
                              ),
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
        ),
      ),
    ),
    );
  }
}
