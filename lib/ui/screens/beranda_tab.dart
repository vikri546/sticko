import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/developer_sticker_packs.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/screens/all_categories_screen.dart';
import 'package:sticker_flutter/ui/screens/category_stickers_screen.dart';
import 'package:sticker_flutter/ui/screens/pack_detail_screen.dart';
import 'package:sticker_flutter/ui/screens/search_results_screen.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/developer_pack_download_button.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:sticker_flutter/ui/widgets/sticko_pull_to_refresh.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

/// Main Tab 0 (`Beranda`) faithfully following `beranda_polos_stickers/code.html`:
/// - Full-width search input
/// - Auto-sliding Hero Highlight Carousel (developer & user packs)
/// - 4x2 Jelajahi Kategori grid + Lihat Semua
/// - Paket Pilihan Developer cards with 2x2 real sticker preview grid
/// - Creator Teaser Banner ("Mulai Bikin")
class BerandaTab extends StatefulWidget {
  final VoidCallback onCreatePackTap;
  final bool isActive;

  const BerandaTab({
    super.key,
    required this.onCreatePackTap,
    this.isActive = true,
  });

  @override
  State<BerandaTab> createState() => _BerandaTabState();
}

class _BerandaTabState extends State<BerandaTab> {
  final _manager = StickerPackManager();
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  String? _addingPackId;

  @override
  void initState() {
    super.initState();
    _searchFocusNode.addListener(_onSearchFocusChanged);
  }

  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _clearAndExitSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    setState(() {});
  }

  Future<void> _openSearch([String? rawQuery]) async {
    final q = (rawQuery ?? _searchController.text).trim();
    _searchFocusNode.unfocus();
    final exited = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => SearchResultsScreen(initialQuery: q),
      ),
    );
    if (exited == true && mounted) {
      _searchController.clear();
      setState(() {});
    }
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
            ? '${pack.name} ditambahkan ke WhatsApp!'
            : (result['message']?.toString() ?? 'Gagal menambahkan ke WA.'),
        isSuccess: ok,
      );
    } finally {
      if (mounted) setState(() => _addingPackId = null);
    }
  }

  Future<void> _downloadDeveloperPack(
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

  static const int _maxHeroDeveloperSlides = 3;

  List<_HeroSlideData> _buildHeroSlides() {
    final templates = _manager.developerTemplates;
    if (templates.isEmpty) return const [];

    // Max 3 slides strictly for developer packs (newest first), so every new
    // developer pack automatically replaces the oldest one in the banner slider.
    final latestTemplates = templates.reversed.take(_maxHeroDeveloperSlides);
    final slides = <_HeroSlideData>[];
    for (final template in latestTemplates) {
      final downloadedPack =
          _manager.isDeveloperPackDownloaded(template.identifier)
              ? _manager.getPack(template.identifier)
              : null;
      slides.add(
        _HeroSlideData(
          title: downloadedPack?.name ?? template.name,
          subtitle: template.description,
          ctaLabel: downloadedPack != null ? 'Lihat Paket' : 'Lihat & Unduh',
          pack: downloadedPack,
          lockedTemplate: downloadedPack == null ? template : null,
        ),
      );
    }
    return slides;
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: _manager,
      builder: (context, _) {
        final packs = _manager.packs;
        final heroSlides = _buildHeroSlides();
        final developerTemplates = _manager.developerTemplates;

        return StickoWinterSurface(
          key: const Key('beranda_winter_surface'),
          isActive: widget.isActive,
          seed: 2026,
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                // 1. Pinned Full-width Search Bar (safely below notch, never overlaps pull-to-refresh)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    StickoTheme.pageHorizontalMargin,
                    12,
                    StickoTheme.pageHorizontalMargin,
                    10,
                  ),
                  child: StickoSnowCap(
                    borderRadius: 7,
                    thickness: 6.5,
                    overlap: 1.5,
                    chunkSize: 16,
                    seed: 101,
                    isActive: widget.isActive,
                    child: Container(
                      key: const Key('beranda_search_bar_container'),
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: c.outlineVariant.withAlpha(75),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.search_rounded,
                            size: 20,
                            color: c.outline,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextField(
                              key: const Key('beranda_search_input'),
                              controller: _searchController,
                              focusNode: _searchFocusNode,
                              textInputAction: TextInputAction.search,
                              textAlignVertical: TextAlignVertical.center,
                              onSubmitted: _openSearch,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                height: 1.2,
                                color: c.onSurface,
                              ),
                              decoration: InputDecoration(
                                isDense: true,
                                hintText: 'Cari stiker, ekspresi, #tagar...',
                                hintStyle: GoogleFonts.plusJakartaSans(
                                  fontSize: 12.5,
                                  height: 1.2,
                                  color: c.outline,
                                ),
                                border: InputBorder.none,
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                          ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _searchController,
                            builder: (context, value, _) {
                              final showClose = value.text.isNotEmpty ||
                                  _searchFocusNode.hasFocus;
                              if (!showClose) return const SizedBox.shrink();
                              return InkWell(
                                key: const Key('beranda_search_clear_btn'),
                                borderRadius: BorderRadius.circular(14),
                                onTap: _clearAndExitSearch,
                                child: Padding(
                                  padding: const EdgeInsets.all(4),
                                  child: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // 2. Scrollable Beranda Content with Pull-to-Refresh cleanly below Search Bar
                Expanded(
                  child: StickoPullToRefresh(
                    onRefresh: () => _manager.refreshInstalledStatuses(),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(
                        StickoTheme.pageHorizontalMargin,
                        12,
                        StickoTheme.pageHorizontalMargin,
                        116,
                      ),
                      children: [
                      // 2. Hero Highlight Auto-Slide Pack Carousel (keeps page & dot indicator synced across vertical scrolls)
                      if (heroSlides.isNotEmpty)
                        _HeroCarouselSection(
                          slides: heroSlides,
                          isActive: widget.isActive,
                          slideBuilder: (slide) => _buildHeroSlide(slide, c),
                        ),
                const SizedBox(height: 22),

                // 3. Jelajahi Kategori (4x2 grid)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Jelajahi Kategori',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: c.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      key: const Key('beranda_see_all_categories'),
                      onTap: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const AllCategoriesScreen(),
                          ),
                        );
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        child: Text(
                          'Lihat Semua',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: c.secondary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                GridView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                    childAspectRatio: 0.90,
                  ),
                  itemCount: StickerCategories.featured.length,
                  itemBuilder: (_, idx) {
                    final cat = StickerCategories.featured[idx];
                    return Material(
                      color: c.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        key: ValueKey('beranda_cat_${cat.id}'),
                        borderRadius: BorderRadius.circular(18),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  CategoryStickersScreen(category: cat),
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
                              StickoCategoryIcon(
                                categoryId: cat.id,
                                size: 24,
                                color: c.onSurface,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                cat.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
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
                const SizedBox(height: 20),

                // 4. Paket Pilihan Developer
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Paket Pilihan Developer',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: c.onSurface,
                            ),
                          ),
                          Text(
                            'Kurasi beragam gaya stiker pilihan',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: c.hotBadgeBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Terpopuler',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: c.hotBadgeText,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                if (_manager.isLoading && developerTemplates.isEmpty && packs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (developerTemplates.isEmpty && packs.isEmpty)
                  StickoCard(
                    padding: const EdgeInsets.all(20),
                    child: Center(
                      child: Text(
                        'Belum ada paket stiker tersedia.',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                else if (developerTemplates.isNotEmpty)
                  Column(
                    children: [
                      for (int i = 0; i < developerTemplates.length; i++) ...[
                        Builder(
                          builder: (_) {
                            final template = developerTemplates[i];
                            final downloadedPack =
                                _manager.isDeveloperPackDownloaded(template.identifier)
                                    ? _manager.getPack(template.identifier)
                                    : null;
                            return downloadedPack != null
                                ? _buildDeveloperPackCard(downloadedPack, c)
                                : _buildLockedDeveloperPackCard(template, c);
                          },
                        ),
                        if (i < developerTemplates.length - 1)
                          const SizedBox(height: 14),
                      ],
                    ],
                  )
                else
                  Column(
                    children: [
                      for (int i = 0; i < packs.length; i++) ...[
                        _buildDeveloperPackCard(packs[i], c),
                        if (i < packs.length - 1) const SizedBox(height: 14),
                      ],
                    ],
                  ),

                const SizedBox(height: 22),

                      // 5. Creator Teaser Banner (Studio Kreator Spotlight Card)
                      _buildCreatorTeaserCard(c),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        );
      },
    );
  }

  Widget _buildCreatorTeaserCard(StickoColors c) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const inkPrimary = Color(0xFFFFFFFF);
    const inkMuted = Color(0xFFB8BEC9);

    return StickoSnowCap(
      borderRadius: 7,
      thickness: 10.0,
      overlap: 2.2,
      onDarkSurface: true,
      seed: 303,
      isActive: widget.isActive,
      child: Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(7),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF1F242B), Color(0xFF14171B)]
              : const [Color(0xFF16181D), Color(0xFF262A32)],
        ),
        border: Border.all(
          color: isDark
              ? c.outlineVariant.withAlpha(110)
              : const Color(0xFF2E323B),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Large faded Lucide-style peeling sticker watermark at the very back
          Positioned(
            right: -14,
            top: -10,
            child: IgnorePointer(
              child: Transform.rotate(
                angle: 0.16,
                child: StickoFriendlyStickerIcon(
                  size: 124,
                  color: Colors.white.withAlpha(26),
                ),
              ),
            ),
          ),
          // Edge-to-edge architectural dot matrix fading smoothly from top-right across the entire card
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _StudioDotPatternPainter(
                    color: Colors.white.withAlpha(32),
                  ),
                ),
              ),
            ),
          ),
          // Soft ambient spotlight ring
          Positioned(
            right: -44,
            top: -44,
            child: IgnorePointer(
              child: Container(
                width: 140,
                height: 140,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Colors.white.withAlpha(22),
                      Colors.white.withAlpha(0),
                    ],
                  ),
                ),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Punya ide stiker sendiri?',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: inkPrimary,
                    letterSpacing: -0.3,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Ubah foto, GIF, video bersuara, atau teks Brat jadi paket stiker WhatsApp dalam 1 menit.',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    color: inkMuted,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 14),

                // 4 Compact Capability Pills
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _buildStudioCapabilityChip(
                      icon: Icons.image_outlined,
                      label: 'Foto & Teks',
                    ),
                    _buildStudioCapabilityChip(
                      icon: Icons.gif_box_outlined,
                      label: 'GIF Animasi',
                    ),
                    _buildStudioCapabilityChip(
                      icon: Icons.graphic_eq_rounded,
                      label: 'Video Bersuara',
                    ),
                    _buildStudioCapabilityChip(
                      icon: Icons.text_fields_rounded,
                      label: 'Stiker Brat',
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // High-contrast Primary CTA Button
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: FilledButton(
                    key: const Key('beranda_creator_cta'),
                    onPressed: widget.onCreatePackTap,
                    style: FilledButton.styleFrom(
                      backgroundColor: inkPrimary,
                      foregroundColor: const Color(0xFF121316),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(7),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Mulai Bikin Sekarang',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.arrow_forward_rounded, size: 17),
                      ],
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
  }

  Widget _buildStudioCapabilityChip({
    required IconData icon,
    required String label,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white.withAlpha(26)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white.withAlpha(220)),
          const SizedBox(width: 5),
          Text(
            label,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Colors.white.withAlpha(235),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeroSlide(_HeroSlideData slide, StickoColors c) {
    final pack = slide.pack;
    final lockedTemplate = slide.lockedTemplate;
    final previewFiles = <File>[];
    final previewAssetPaths = <String>[];
    if (pack != null) {
      for (final s in pack.stickers.take(3)) {
        final p = _manager.getStickerFilePath(pack.identifier, s.imageFileName);
        if (p != null) {
          final f = File(p);
          if (f.existsSync()) previewFiles.add(f);
        }
      }
    } else if (lockedTemplate != null) {
      previewAssetPaths.addAll(
        _manager.getDeveloperPreviewAssets(lockedTemplate.identifier).take(3),
      );
    }

    return Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  slide.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: c.onSurface,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  slide.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    color: c.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 32,
                  child: FilledButton(
                    onPressed: () {
                      final targetId = pack?.identifier ?? lockedTemplate?.identifier;
                      if (targetId != null) {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) =>
                                PackDetailScreen(packIdentifier: targetId),
                          ),
                        );
                      } else {
                        widget.onCreatePackTap();
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: c.onSurface,
                      foregroundColor: c.surface,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          slide.ctaLabel,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 5),
                        const Icon(Icons.arrow_forward_rounded, size: 14),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 124,
            height: 116,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Transform.translate(
                  offset: const Offset(-24, -8),
                  child: Transform.rotate(
                    angle: -0.09,
                    child: _HeroStickerChip(
                      size: 68,
                      file: previewFiles.isNotEmpty ? previewFiles[0] : null,
                      assetPath: previewAssetPaths.isNotEmpty
                          ? previewAssetPaths[0]
                          : null,
                      blurred: lockedTemplate != null,
                      fallbackIcon: Icons.sentiment_satisfied_alt_outlined,
                    ),
                  ),
                ),
                Transform.translate(
                  offset: const Offset(24, -14),
                  child: Transform.rotate(
                    angle: 0.13,
                    child: _HeroStickerChip(
                      size: 60,
                      file: previewFiles.length > 1 ? previewFiles[1] : null,
                      assetPath: previewAssetPaths.length > 1
                          ? previewAssetPaths[1]
                          : null,
                      blurred: lockedTemplate != null,
                      fallbackIcon: Icons.auto_awesome_outlined,
                    ),
                  ),
                ),
                Transform.translate(
                  offset: const Offset(2, 22),
                  child: Transform.rotate(
                    angle: -0.05,
                    child: _HeroStickerChip(
                      size: 58,
                      file: previewFiles.length > 2 ? previewFiles[2] : null,
                      assetPath: previewAssetPaths.length > 2
                          ? previewAssetPaths[2]
                          : null,
                      blurred: lockedTemplate != null,
                      fallbackIcon: Icons.star_outline_rounded,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLockedDeveloperPackCard(
    DeveloperStickerPackTemplate template,
    StickoColors c,
  ) {
    final previewAssets = _manager.getDeveloperPreviewAssets(template.identifier);
    final downloadProgress =
        _manager.getDeveloperDownloadProgress(template.identifier);
    final isDownloading = downloadProgress != null;
    final stickerCount = previewAssets.isNotEmpty ? previewAssets.length : 30;

    return StickoSnowCap(
      borderRadius: 7,
      thickness: 8.5,
      overlap: 2.0,
      seed: 200 + (template.identifier.hashCode.abs() % 500),
      isActive: widget.isActive,
      child: StickoCard(
        borderRadius: 7,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('beranda_pack_card_${template.identifier}'),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    PackDetailScreen(packIdentifier: template.identifier),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Blurred & faded 2x2 preview with centered lock indicator
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Opacity(
                      opacity: 0.56,
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(
                          sigmaX: 2.4,
                          sigmaY: 2.4,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: c.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: GridView.builder(
                            shrinkWrap: true,
                            padding: EdgeInsets.zero,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              crossAxisSpacing: 8,
                              mainAxisSpacing: 8,
                              mainAxisExtent: 82,
                            ),
                            itemCount: 4,
                            itemBuilder: (_, idx) {
                              final assetPath = idx < previewAssets.length
                                  ? previewAssets[idx]
                                  : null;
                              return Container(
                                decoration: BoxDecoration(
                                  color: c.surfaceContainerLowest,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: assetPath != null
                                    ? Image.asset(
                                        assetPath,
                                        width: double.infinity,
                                        height: double.infinity,
                                        fit: BoxFit.cover,
                                        cacheWidth: 360,
                                        gaplessPlayback: true,
                                        errorBuilder: (_, _, _) => Center(
                                          child: Icon(
                                            Icons.collections_outlined,
                                            size: 22,
                                            color: c.outlineVariant,
                                          ),
                                        ),
                                      )
                                    : Center(
                                        child: Icon(
                                          Icons.collections_outlined,
                                          size: 22,
                                          color: c.outlineVariant,
                                        ),
                                      ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),
                    // Clean lock badge pill over blurred preview
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Container(
                        key: ValueKey('beranda_pack_lock_${template.identifier}'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: c.surfaceContainerLowest.withAlpha(235),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: c.outlineVariant.withAlpha(110),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isDownloading
                                  ? Icons.downloading_rounded
                                  : Icons.lock_outline_rounded,
                              size: 14,
                              color: c.onSurface,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                isDownloading
                                    ? 'Menyiapkan...'
                                    : 'Terkunci • Lihat isi',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: c.onSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Centered Vertical Stack: Badges -> Name -> Creator & Count -> Manual Download Button
                Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: c.secondaryFixed,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Bawaan',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: c.onSecondaryFixed,
                            ),
                          ),
                        ),
                        if (template.animatedStickerPack)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: c.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'GIF Animasi',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: c.onSurface,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Opacity(
                      opacity: 0.78,
                      child: Text(
                        template.name,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          color: c.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'oleh ${template.publisher} • $stickerCount stiker',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    DeveloperPackDownloadButton(
                      key: ValueKey('beranda_download_dev_${template.identifier}'),
                      progress: downloadProgress,
                      idleLabel: 'Unduh Paket',
                      height: 40,
                      borderRadius: 7,
                      onPressed: isDownloading
                          ? null
                          : () => _downloadDeveloperPack(template),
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

  Widget _buildDeveloperPackCard(StickerPack pack, StickoColors c) {
    final isInstalled = _manager.isPackInstalled(pack.identifier);
    final isAdding = _addingPackId == pack.identifier;
    final isDev = DeveloperStickerPacks.isProtectedPack(pack);

    return StickoSnowCap(
      borderRadius: 7,
      thickness: 8.5,
      overlap: 2.0,
      seed: 250 + (pack.identifier.hashCode.abs() % 500),
      isActive: widget.isActive,
      child: StickoCard(
        borderRadius: 7,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('beranda_pack_card_${pack.identifier}'),
          onTap: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) =>
                    PackDetailScreen(packIdentifier: pack.identifier),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 2x2 Sticker Preview Grid matching Stitch Beranda
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: GridView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      mainAxisExtent: 82,
                    ),
                    itemCount: 4,
                    itemBuilder: (_, idx) {
                      final hasSticker = idx < pack.stickers.length;
                      File? file;
                      if (hasSticker) {
                        final path = _manager.getStickerFilePath(
                          pack.identifier,
                          pack.stickers[idx].imageFileName,
                        );
                        if (path != null) {
                          final candidate = File(path);
                          if (candidate.existsSync()) file = candidate;
                        }
                      }
                      return Container(
                        decoration: BoxDecoration(
                          color: c.surfaceContainerLowest,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: file != null
                            ? RepaintBoundary(
                                child: Image.file(
                                  file,
                                  width: double.infinity,
                                  height: double.infinity,
                                  fit: BoxFit.cover,
                                  cacheWidth: 360,
                                  gaplessPlayback: true,
                                ),
                              )
                            : Center(
                                child: Icon(
                                  Icons.collections_outlined,
                                  size: 22,
                                  color: c.outlineVariant,
                                ),
                              ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),

                // Centered Vertical Stack: Badge -> Nama Paket -> Kreator & Jumlah Stiker -> Button WA
                Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (isDev ||
                        pack.videoAudioStickerPack ||
                        pack.animatedStickerPack) ...[
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          if (isDev)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: c.secondaryFixed,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Bawaan',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: c.onSecondaryFixed,
                                ),
                              ),
                            ),
                          if (pack.videoAudioStickerPack ||
                              pack.animatedStickerPack)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: c.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                pack.typeLabel,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: c.onSurface,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                    ],
                    Text(
                      pack.name,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'oleh ${pack.publisher} • ${pack.stickers.length} stiker',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 40,
                      child: FilledButton.icon(
                        key: ValueKey('beranda_add_wa_${pack.identifier}'),
                        onPressed: isAdding || !pack.canAddToWhatsApp
                            ? null
                            : () => _addPackToWhatsApp(pack),
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              isInstalled ? c.secondaryFixed : c.onSurface,
                          foregroundColor:
                              isInstalled ? c.onSecondaryFixed : c.surface,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(7),
                          ),
                        ),
                        icon: isAdding
                            ? SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: c.surface,
                                ),
                              )
                            : isInstalled
                                ? const Icon(Icons.check_circle_rounded, size: 17)
                                : WhatsAppLogo(
                                    variant: WhatsAppLogoVariant.official,
                                    size: 16,
                                    color: c.surface,
                                  ),
                        label: Text(
                          isInstalled
                              ? 'Terpasang di WhatsApp'
                              : 'Tambahkan ke WhatsApp',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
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
    ),
    );
  }
}

class _HeroCarouselSection extends StatefulWidget {
  final List<_HeroSlideData> slides;
  final bool isActive;
  final Widget Function(_HeroSlideData slide) slideBuilder;

  const _HeroCarouselSection({
    required this.slides,
    this.isActive = true,
    required this.slideBuilder,
  });

  @override
  State<_HeroCarouselSection> createState() => _HeroCarouselSectionState();
}

class _HeroCarouselSectionState extends State<_HeroCarouselSection>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  late final PageController _pageController;
  Timer? _autoSlideTimer;
  int _currentIndex = 0;
  bool _isAppResumed = true;
  bool _isTickerEnabled = true;
  bool _isCurrentRoute = true;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController = PageController(
      initialPage: _currentIndex,
      keepPage: true,
      onAttach: (_) => _syncPageAfterAttach(),
    );
    _syncAutoSlideTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isTickerEnabled = TickerMode.valuesOf(context).enabled;
    _isCurrentRoute = ModalRoute.of(context)?.isCurrent ?? true;
    _syncAutoSlideTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _isAppResumed) return;
    _isAppResumed = resumed;
    _syncAutoSlideTimer();
  }

  @override
  void didUpdateWidget(covariant _HeroCarouselSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.slides.isEmpty) {
      _currentIndex = 0;
    } else if (_currentIndex >= widget.slides.length) {
      _currentIndex = widget.slides.length - 1;
      _syncPageAfterAttach();
    }
    if (oldWidget.isActive != widget.isActive ||
        oldWidget.slides.length != widget.slides.length) {
      _syncAutoSlideTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autoSlideTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  bool get _canAutoSlide =>
      _isAppResumed &&
      widget.isActive &&
      _isTickerEnabled &&
      _isCurrentRoute &&
      widget.slides.length > 1;

  void _syncAutoSlideTimer() {
    if (!_canAutoSlide) {
      _autoSlideTimer?.cancel();
      _autoSlideTimer = null;
      return;
    }
    if (_autoSlideTimer == null || !_autoSlideTimer!.isActive) {
      _startAutoSlideTimer();
    }
  }

  void _syncPageAfterAttach() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients || widget.slides.isEmpty) {
        return;
      }
      final clamped = _currentIndex.clamp(0, widget.slides.length - 1);
      final actualPage = _pageController.page?.round();
      if (actualPage != null && actualPage != clamped) {
        _pageController.jumpToPage(clamped);
      }
    });
  }

  void _startAutoSlideTimer() {
    _autoSlideTimer?.cancel();
    if (!_canAutoSlide) {
      _autoSlideTimer = null;
      return;
    }
    _autoSlideTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted || !_canAutoSlide || !_pageController.hasClients) {
        return;
      }
      final current =
          (_pageController.page?.round() ?? _currentIndex).clamp(
        0,
        widget.slides.length - 1,
      );
      final next = (current + 1) % widget.slides.length;
      _pageController.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _goToPage(int idx) {
    if (!_pageController.hasClients ||
        idx < 0 ||
        idx >= widget.slides.length) {
      return;
    }
    _startAutoSlideTimer();
    _pageController.animateToPage(
      idx,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final c = StickoColors.of(context);
    final safeIndex = widget.slides.isEmpty
        ? 0
        : _currentIndex.clamp(0, widget.slides.length - 1);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        StickoSnowCap(
          borderRadius: 7,
          thickness: 9.0,
          overlap: 2.0,
          seed: 102,
          isActive: widget.isActive,
          child: Container(
            key: const Key('beranda_hero_banner_container'),
            height: 152,
            decoration: BoxDecoration(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: c.outlineVariant.withAlpha(110),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: PageView.builder(
              key: const PageStorageKey<String>('beranda_hero_pageview'),
              controller: _pageController,
              itemCount: widget.slides.length,
              onPageChanged: (idx) {
                if (idx != _currentIndex) {
                  setState(() => _currentIndex = idx);
                }
              },
              itemBuilder: (_, idx) => widget.slideBuilder(widget.slides[idx]),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: List.generate(widget.slides.length, (idx) {
            final active = idx == safeIndex;
            return GestureDetector(
              key: ValueKey('beranda_hero_dot_$idx'),
              onTap: () => _goToPage(idx),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 240),
                margin: const EdgeInsets.symmetric(horizontal: 3),
                height: 6,
                width: active ? 18 : 6,
                decoration: BoxDecoration(
                  color: active ? c.onSurface : c.outlineVariant,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            );
          }),
        ),
      ],
    );
  }
}

class _HeroSlideData {
  final String title;
  final String subtitle;
  final String ctaLabel;
  final StickerPack? pack;
  final DeveloperStickerPackTemplate? lockedTemplate;

  const _HeroSlideData({
    required this.title,
    required this.subtitle,
    required this.ctaLabel,
    required this.pack,
    this.lockedTemplate,
  });
}

class _StudioDotPatternPainter extends CustomPainter {
  final Color color;
  const _StudioDotPatternPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final paint = Paint()..style = PaintingStyle.fill;
    const spacing = 12.0;
    final maxDist = math.sqrt(size.width * size.width + size.height * size.height);
    final baseAlpha = (color.a * 255.0).round();

    for (double y = 8; y < size.height; y += spacing) {
      for (double x = 8; x < size.width; x += spacing) {
        final dx = size.width - x;
        final dy = y;
        final progress = (math.sqrt(dx * dx + dy * dy) / maxDist).clamp(0.0, 1.0);
        final fade = math.pow(1.0 - progress, 1.6).toDouble();
        final alpha = (baseAlpha * (0.10 + 0.90 * fade)).round().clamp(0, 255);
        if (alpha <= 0) continue;
        paint.color = color.withAlpha(alpha);
        canvas.drawCircle(Offset(x, y), 1.05, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _StudioDotPatternPainter old) =>
      old.color != color;
}

class _HeroStickerChip extends StatelessWidget {
  final double size;
  final File? file;
  final String? assetPath;
  final bool blurred;
  final IconData fallbackIcon;

  const _HeroStickerChip({
    required this.size,
    required this.file,
    this.assetPath,
    this.blurred = false,
    required this.fallbackIcon,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    Widget content;
    if (file != null) {
      content = Image.file(
        file!,
        fit: BoxFit.contain,
        cacheWidth: 256,
        gaplessPlayback: true,
      );
    } else if (assetPath != null) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.asset(
          assetPath!,
          fit: BoxFit.cover,
          cacheWidth: 160,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) =>
              Icon(fallbackIcon, size: size * 0.52, color: c.onSurfaceVariant),
        ),
      );
    } else {
      content = Icon(fallbackIcon, size: size * 0.52, color: c.onSurfaceVariant);
    }

    if (blurred && (file != null || assetPath != null)) {
      content = Opacity(
        opacity: 0.62,
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: 1.8, sigmaY: 1.8),
          child: content,
        ),
      );
    }

    return SizedBox(
      width: size,
      height: size,
      child: content,
    );
  }
}
