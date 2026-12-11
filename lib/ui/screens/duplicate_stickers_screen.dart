import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sticker_flutter/services/duplicate_stickers_service.dart';
import 'package:sticker_flutter/services/sticker_image_processor.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';

enum _DuplicateViewMode {
  byFormat, // Grouped by identical image format
  oneByOne, // Individual duplicate sticker items
}

/// Studio-styled screen for scanning, reviewing, and cleaning duplicate stickers across packs.
class DuplicateStickersScreen extends StatefulWidget {
  const DuplicateStickersScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(
      builder: (_) => const DuplicateStickersScreen(),
    );
  }

  @override
  State<DuplicateStickersScreen> createState() =>
      _DuplicateStickersScreenState();
}

class _DuplicateStickersScreenState extends State<DuplicateStickersScreen> {
  static const double _outerRadius = 7.0;
  static const double _innerRadius = 5.0;
  static const double _dialogRadius = 12.0;
  static const List<ui.FontFeature> _tabularNums = [
    ui.FontFeature.tabularFigures(),
  ];

  final DuplicateStickersService _duplicateService = DuplicateStickersService();
  final StickerPackManager _packManager = StickerPackManager();

  _DuplicateViewMode _viewMode = _DuplicateViewMode.byFormat;
  bool _isActionInProgress = false;

  @override
  void initState() {
    super.initState();
    _packManager.addListener(_onPacksChanged);
    _scan();
  }

  @override
  void dispose() {
    _packManager.removeListener(_onPacksChanged);
    super.dispose();
  }

  Color _hairline(StickoColors c, bool isDark) {
    return c.outlineVariant.withAlpha(isDark ? 95 : 85);
  }

  void _onPacksChanged() {
    if (mounted && !_isActionInProgress) {
      _scan();
    }
  }

  Future<void> _scan({DuplicateScanSensitivity? sensitivity}) async {
    await _duplicateService.scanDuplicates(
      packManager: _packManager,
      sensitivity: sensitivity,
    );
    if (mounted) setState(() {});
  }

  Future<void> _handleDelete(DuplicateStickerOccurrence occurrence) async {
    if (_packManager.isDeveloperPack(occurrence.packIdentifier)) {
      AppNotification.show(
        context,
        message: 'Stiker pada paket bawaan developer tidak dapat dihapus.',
        isSuccess: false,
      );
      return;
    }

    final pack = _packManager.getPack(occurrence.packIdentifier);
    final isAtRiskOfMinLimit = pack != null && pack.stickers.length <= 3;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = StickoColors.of(ctx);
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final line = _hairline(c, isDark);
        return AlertDialog(
          backgroundColor: c.surfaceContainerLowest,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_dialogRadius),
            side: BorderSide(color: line),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          title: Text(
            'Hapus Stiker Duplikat?',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              letterSpacing: -0.2,
              color: c.onSurface,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Stiker ini akan dihapus dari paket "${occurrence.packName}". Stiker asli di paket lain akan tetap tersimpan.',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  color: c.onSurfaceVariant,
                  height: 1.45,
                ),
              ),
              if (isAtRiskOfMinLimit) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.tertiaryFixed,
                    borderRadius: BorderRadius.circular(_outerRadius),
                    border: Border.all(
                      color: c.onTertiaryFixed.withAlpha(40),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        color: c.onTertiaryFixed,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Paket ini memiliki ${pack.stickers.length} stiker. Menghapus stiker ini akan membuatnya kurang dari syarat minimal 3 stiker WhatsApp. Disarankan memilih opsi "Ganti Stiker".',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            color: c.onTertiaryFixed,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          actions: [
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.onSurface,
                        side: BorderSide(color: line),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: Text(
                        'Batal',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: c.error,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: Text(
                        'Hapus',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );

    if (shouldDelete != true || !mounted) return;

    setState(() => _isActionInProgress = true);
    final success = await _duplicateService.deleteDuplicate(
      occurrence,
      packManager: _packManager,
    );
    if (mounted) {
      setState(() => _isActionInProgress = false);
      AppNotification.show(
        context,
        message: success
            ? 'Stiker duplikat berhasil dihapus dari paket ${occurrence.packName}.'
            : 'Gagal menghapus stiker duplikat.',
        isSuccess: success,
      );
    }
  }

  Future<void> _handleReplace(DuplicateStickerOccurrence occurrence) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final c = StickoColors.of(ctx);
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final line = _hairline(c, isDark);
        return Container(
          decoration: BoxDecoration(
            color: c.surfaceContainerLowest,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
            border: Border(top: BorderSide(color: line)),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: c.outlineVariant.withAlpha(isDark ? 120 : 140),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Ganti Stiker Duplikat',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.25,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Pilih gambar pengganti untuk paket "${occurrence.packName}":',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5,
                      color: c.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  StickoCard(
                    showShadow: false,
                    borderRadius: _outerRadius,
                    child: Column(
                      children: [
                        StickoMenuRow(
                          icon: Icons.photo_library_outlined,
                          title: 'Pilih dari Galeri Foto',
                          subtitle: 'Pilih gambar foto atau grafis baru',
                          onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
                        ),
                        const StickoDivider(indent: 70),
                        StickoMenuRow(
                          icon: Icons.camera_alt_outlined,
                          title: 'Ambil Foto dari Kamera',
                          subtitle: 'Ambil foto langsung untuk stiker baru',
                          onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (source == null || !mounted) return;

    final picked = await StickerImageProcessor.pickImage(source: source);
    if (picked == null || !mounted) return;

    setState(() => _isActionInProgress = true);
    final bytes = await picked.readAsBytes();

    final updated = await _duplicateService.replaceDuplicate(
      occurrence,
      bytes,
      packManager: _packManager,
    );

    if (mounted) {
      setState(() => _isActionInProgress = false);
      AppNotification.show(
        context,
        message: updated != null
            ? 'Stiker berhasil diganti dengan gambar baru!'
            : 'Gagal mengganti stiker.',
        isSuccess: updated != null,
      );
    }
  }

  Future<void> _handleAutoClean() async {
    final duplicateCount = _duplicateService.totalDuplicateCount;
    if (duplicateCount == 0) return;

    final shouldClean = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = StickoColors.of(ctx);
        final isDark = Theme.of(ctx).brightness == Brightness.dark;
        final line = _hairline(c, isDark);
        return AlertDialog(
          backgroundColor: c.surfaceContainerLowest,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(_dialogRadius),
            side: BorderSide(color: line),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          title: Text(
            'Bersihkan Semua Duplikat?',
            style: GoogleFonts.plusJakartaSans(
              fontWeight: FontWeight.w700,
              fontSize: 16,
              letterSpacing: -0.2,
              color: c.onSurface,
            ),
          ),
          content: Text(
            'Sistem akan menyisakan 1 stiker asli di setiap grup dan menghapus stiker kembar di paket lain secara otomatis. Paket yang memiliki 3 stiker dan paket bawaan developer akan tetap dipertahankan.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              color: c.onSurfaceVariant,
              height: 1.45,
            ),
          ),
          actions: [
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.onSurface,
                        side: BorderSide(color: line),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: Text(
                        'Batal',
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 40,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: c.primary,
                        foregroundColor: c.onPrimary,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: Text(
                        'Bersihkan Sekarang',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600,
                          fontSize: 12.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );

    if (shouldClean != true || !mounted) return;

    setState(() => _isActionInProgress = true);
    final count = await _duplicateService.autoCleanDuplicates(
      preserveThreeStickersRule: true,
      packManager: _packManager,
    );

    if (mounted) {
      setState(() => _isActionInProgress = false);
      AppNotification.show(
        context,
        message: '$count stiker duplikat berhasil dibersihkan!',
        isSuccess: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final groups = _duplicateService.duplicateGroups;
    final isScanning = _duplicateService.isScanning || _isActionInProgress;
    final totalDuplicates = _duplicateService.totalDuplicateCount;
    final totalSavings = _duplicateService.totalPotentialSavedBytes;

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        child: Column(
          children: [
            const StickoSubPageHeader(
              title: 'Pindai Stiker "Duplikat"',
              subtitle: 'Kelola stiker kembar',
            ),
            Expanded(
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(
                  StickoTheme.pageHorizontalMargin,
                  8,
                  StickoTheme.pageHorizontalMargin,
                  40,
                ),
                children: [
                  if (groups.isNotEmpty) ...[
                    _buildSectionHeaderRow(
                      c,
                      title: 'RINGKASAN & PEMINDAIAN',
                      trailing: _duplicateService.sensitivity.label,
                    ),
                    const SizedBox(height: 8),
                    _buildHeroScanCard(
                      c: c,
                      isDark: isDark,
                      isScanning: isScanning,
                      groupsCount: groups.length,
                      totalDuplicates: totalDuplicates,
                      totalSavings: totalSavings,
                    ),
                    const SizedBox(height: 22),
                    _buildSectionHeaderRow(
                      c,
                      title: 'DAFTAR STIKER TERDETEKSI',
                      trailing: '${groups.length} grup',
                    ),
                    const SizedBox(height: 8),
                    _buildViewModeSelector(c, isDark),
                    const SizedBox(height: 12),
                    if (_viewMode == _DuplicateViewMode.byFormat)
                      ...groups.map((group) => _buildGroupCard(c, isDark, group))
                    else
                      ..._buildIndividualDuplicateCards(c, isDark, groups),
                  ] else
                    _buildEmptyState(
                      c: c,
                      isDark: isDark,
                      isScanning: isScanning,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeaderRow(
    StickoColors c, {
    required String title,
    String? trailing,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.9,
              color: c.onSurfaceVariant,
            ),
          ),
        ),
        if (trailing != null)
          Text(
            trailing,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: c.outline,
              fontFeatures: _tabularNums,
            ),
          ),
      ],
    );
  }

  Widget _buildHeroScanCard({
    required StickoColors c,
    required bool isDark,
    required bool isScanning,
    required int groupsCount,
    required int totalDuplicates,
    required int totalSavings,
  }) {
    final line = _hairline(c, isDark);

    return StickoCard(
      showShadow: false,
      borderRadius: _outerRadius,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.tertiaryFixed,
                    borderRadius: BorderRadius.circular(_innerRadius),
                    border: Border.all(
                      color: c.onTertiaryFixed.withAlpha(35),
                    ),
                  ),
                  child: Icon(
                    Icons.copy_all_rounded,
                    color: c.onTertiaryFixed,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '$totalDuplicates Stiker Duplikat Ditemukan',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.25,
                          color: c.onSurface,
                          fontFeatures: _tabularNums,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Stiker identik & mirip visual terdeteksi secara offline di koleksi Anda.',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: c.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: line),
          Container(
            color: c.surfaceContainerLow.withAlpha(isDark ? 90 : 140),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
            child: Row(
              children: [
                Expanded(
                  child: _buildStatItem(
                    c: c,
                    label: 'Grup Mirip',
                    value: '$groupsCount',
                  ),
                ),
                Container(width: 1, height: 24, color: line),
                Expanded(
                  child: _buildStatItem(
                    c: c,
                    label: 'File Kembar',
                    value: '$totalDuplicates',
                  ),
                ),
                Container(width: 1, height: 24, color: line),
                Expanded(
                  child: _buildStatItem(
                    c: c,
                    label: 'Dapat Dihemat',
                    value: DuplicateStickersService.formatBytes(totalSavings),
                    highlight: true,
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: line),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSensitivityStrip(c, isDark, isScanning: isScanning),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: c.onSurface,
                            backgroundColor: c.surfaceContainerLowest,
                            side: BorderSide(color: line),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(_outerRadius),
                            ),
                          ),
                          onPressed: isScanning ? null : _scan,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isScanning)
                                SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.onSurface,
                                  ),
                                )
                              else
                                const Icon(Icons.refresh_rounded, size: 16),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  isScanning ? 'Memeriksa...' : 'Pindai Lagi',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 42,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: c.primary,
                            foregroundColor: c.onPrimary,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(_outerRadius),
                            ),
                          ),
                          onPressed: isScanning ? null : _handleAutoClean,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.cleaning_services_outlined,
                                size: 15,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  'Bersihkan Semua',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSensitivityStrip(
    StickoColors c,
    bool isDark, {
    required bool isScanning,
  }) {
    final line = _hairline(c, isDark);
    final current = _duplicateService.sensitivity;

    return Row(
      children: [
        Text(
          'Ketelitian',
          style: GoogleFonts.plusJakartaSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: c.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              color: c.surfaceContainerLow,
              borderRadius: BorderRadius.circular(_outerRadius),
              border: Border.all(color: line),
            ),
            child: Row(
              children: DuplicateScanSensitivity.values.map((preset) {
                final isSelected = preset == current;
                return Expanded(
                  child: GestureDetector(
                    onTap: isScanning || isSelected
                        ? null
                        : () => _scan(sensitivity: preset),
                    behavior: HitTestBehavior.opaque,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? c.surfaceContainerLowest
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(_innerRadius),
                        border: isSelected ? Border.all(color: line) : null,
                      ),
                      child: Text(
                        preset.label,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight:
                              isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected ? c.onSurface : c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatItem({
    required StickoColors c,
    required String label,
    required String value,
    bool highlight = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: highlight ? c.success : c.onSurface,
              fontFeatures: _tabularNums,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: c.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViewModeSelector(StickoColors c, bool isDark) {
    final line = _hairline(c, isDark);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(_outerRadius),
        border: Border.all(color: line),
      ),
      child: Row(
        children: [
          Expanded(
            child: _buildSelectorTab(
              c: c,
              line: line,
              title: 'Per Format Gambar',
              icon: Icons.grid_view_rounded,
              isSelected: _viewMode == _DuplicateViewMode.byFormat,
              onTap: () =>
                  setState(() => _viewMode = _DuplicateViewMode.byFormat),
            ),
          ),
          Expanded(
            child: _buildSelectorTab(
              c: c,
              line: line,
              title: 'Satu per Satu',
              icon: Icons.view_agenda_outlined,
              isSelected: _viewMode == _DuplicateViewMode.oneByOne,
              onTap: () =>
                  setState(() => _viewMode = _DuplicateViewMode.oneByOne),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectorTab({
    required StickoColors c,
    required Color line,
    required String title,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        decoration: BoxDecoration(
          color: isSelected ? c.surfaceContainerLowest : Colors.transparent,
          borderRadius: BorderRadius.circular(_innerRadius),
          border: isSelected ? Border.all(color: line) : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? c.primary : c.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? c.onSurface : c.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupCard(StickoColors c, bool isDark, DuplicateGroup group) {
    final line = _hairline(c, isDark);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: StickoCard(
        showShadow: false,
        borderRadius: _outerRadius,
        padding: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  _buildStickerThumbnail(c, group.previewBytes, isDark: isDark),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                group.isExactGroup
                                    ? 'Format Gambar Sama'
                                    : 'Kemiripan Visual ${group.similarityPercent}%',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                  color: c.onSurface,
                                  fontFeatures: _tabularNums,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                color: group.isExactGroup
                                    ? c.success.withAlpha(22)
                                    : c.primary.withAlpha(18),
                                borderRadius:
                                    BorderRadius.circular(_innerRadius),
                              ),
                              child: Text(
                                group.isExactGroup
                                    ? '100% Identik'
                                    : '${group.similarityPercent}% Mirip',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: group.isExactGroup
                                      ? c.success
                                      : c.primary,
                                  fontFeatures: _tabularNums,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '${group.occurrences.length} salinan · ${group.formattedSize} · Hemat ${group.formattedPotentialSavings}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: c.onSurfaceVariant,
                            fontFeatures: _tabularNums,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: line),
            for (int i = 0; i < group.occurrences.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 14,
                  endIndent: 14,
                  color: line,
                ),
              _buildOccurrenceRow(c, isDark, group.occurrences[i]),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOccurrenceRow(
    StickoColors c,
    bool isDark,
    DuplicateStickerOccurrence item,
  ) {
    final isDev = _packManager.isDeveloperPack(item.packIdentifier);
    final line = _hairline(c, isDark);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: item.isOriginal ? c.success : c.onTertiaryFixed,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        item.packName,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: c.onSurface,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: item.isOriginal
                            ? c.success.withAlpha(22)
                            : c.tertiaryFixed,
                        borderRadius: BorderRadius.circular(_innerRadius),
                      ),
                      child: Text(
                        item.isOriginal ? 'Asli' : 'Duplikat',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: item.isOriginal
                              ? c.success
                              : c.onTertiaryFixed,
                        ),
                      ),
                    ),
                    if (!item.isOriginal && !item.isExactMatch) ...[
                      const SizedBox(width: 5),
                      Text(
                        '${item.similarityPercent}%',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: c.primary,
                          fontFeatures: _tabularNums,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.sticker.imageFileName} · ${DuplicateStickersService.formatBytes(item.fileSizeBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10.5,
                    color: c.outline,
                    fontFeatures: _tabularNums,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (!isDev) ...[
            _buildCompactIconAction(
              c: c,
              line: line,
              icon: Icons.find_replace_rounded,
              color: c.onSurface,
              tooltip: 'Ganti dengan stiker lain',
              onTap: () => _handleReplace(item),
            ),
            const SizedBox(width: 6),
            _buildCompactIconAction(
              c: c,
              line: line,
              icon: Icons.delete_outline_rounded,
              color: c.error,
              tooltip: 'Hapus duplikat dari paket ini',
              onTap: () => _handleDelete(item),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(
                Icons.lock_outline_rounded,
                size: 16,
                color: c.outline,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCompactIconAction({
    required StickoColors c,
    required Color line,
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(_innerRadius),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(_innerRadius),
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(_innerRadius),
              border: Border.all(color: line),
            ),
            child: Icon(icon, size: 16, color: color),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildIndividualDuplicateCards(
    StickoColors c,
    bool isDark,
    List<DuplicateGroup> groups,
  ) {
    final line = _hairline(c, isDark);
    final widgets = <Widget>[];

    for (final group in groups) {
      for (final item in group.occurrences) {
        final isDev = _packManager.isDeveloperPack(item.packIdentifier);
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: StickoCard(
              showShadow: false,
              borderRadius: _outerRadius,
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  _buildStickerThumbnail(
                    c,
                    group.previewBytes,
                    filePath: item.filePath,
                    isDark: isDark,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: item.isOriginal
                                    ? c.success.withAlpha(24)
                                    : c.tertiaryFixed,
                                borderRadius:
                                    BorderRadius.circular(_innerRadius),
                              ),
                              child: Text(
                                item.isOriginal
                                    ? 'Stiker Asli'
                                    : 'Stiker Duplikat',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: item.isOriginal
                                      ? c.success
                                      : c.onTertiaryFixed,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                item.isOriginal
                                    ? DuplicateStickersService.formatBytes(
                                        item.fileSizeBytes,
                                      )
                                    : item.isExactMatch
                                        ? '100% • ${DuplicateStickersService.formatBytes(item.fileSizeBytes)}'
                                        : '${item.similarityPercent}% mirip • ${DuplicateStickersService.formatBytes(item.fileSizeBytes)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.outline,
                                  fontFeatures: _tabularNums,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.packName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: c.onSurface,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          item.sticker.imageFileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10.5,
                            color: c.outline,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (!isDev) ...[
                    _buildCompactIconAction(
                      c: c,
                      line: line,
                      icon: Icons.find_replace_rounded,
                      color: c.onSurface,
                      tooltip: 'Ganti dengan stiker lain',
                      onTap: () => _handleReplace(item),
                    ),
                    const SizedBox(width: 6),
                    _buildCompactIconAction(
                      c: c,
                      line: line,
                      icon: Icons.delete_outline_rounded,
                      color: c.error,
                      tooltip: 'Hapus duplikat dari paket ini',
                      onTap: () => _handleDelete(item),
                    ),
                  ] else
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Icon(
                        Icons.lock_outline_rounded,
                        size: 16,
                        color: c.outline,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      }
    }

    return widgets;
  }

  Widget _buildStickerThumbnail(
    StickoColors c,
    Uint8List? bytes, {
    String? filePath,
    required bool isDark,
  }) {
    const size = 56.0;
    final hasFile =
        filePath != null && filePath.isNotEmpty && File(filePath).existsSync();
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(_innerRadius),
        border: Border.all(color: _hairline(c, isDark)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            painter: _CheckerboardPainter(
              color1: isDark
                  ? const Color(0xFF262B30)
                  : const Color(0xFFEDEEEF),
              color2: isDark
                  ? const Color(0xFF1A1D20)
                  : const Color(0xFFF8F9FA),
            ),
          ),
          if (hasFile)
            Padding(
              padding: const EdgeInsets.all(4),
              child: Image.file(
                File(filePath),
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    size: 20,
                    color: c.outline,
                  ),
                ),
              ),
            )
          else if (bytes != null && bytes.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(4),
              child: Image.memory(
                bytes,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    size: 20,
                    color: c.outline,
                  ),
                ),
              ),
            )
          else
            Center(
              child: Icon(Icons.image_outlined, size: 20, color: c.outline),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required StickoColors c,
    required bool isDark,
    required bool isScanning,
  }) {
    final line = _hairline(c, isDark);
    final totalPacks = _packManager.packs.length;
    final totalStickers = _packManager.packs.fold<int>(
      0,
      (sum, p) => sum + p.stickers.length,
    );
    final sensitivity = _duplicateService.sensitivity;

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StickoCard(
            showShadow: false,
            borderRadius: _outerRadius,
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: c.success.withAlpha(isDark ? 30 : 20),
                              borderRadius: BorderRadius.circular(_innerRadius),
                              border: Border.all(
                                color: c.success.withAlpha(isDark ? 70 : 55),
                              ),
                            ),
                            child: Icon(
                              Icons.verified_rounded,
                              size: 22,
                              color: c.success,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Tidak Ada Stiker Duplikat!',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.25,
                                    color: c.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Koleksi bersih dari salinan identik maupun mirip visual.',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: c.onSurfaceVariant,
                                    height: 1.35,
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
                Divider(height: 1, thickness: 1, color: line),
                Container(
                  color: c.surfaceContainerLow.withAlpha(isDark ? 90 : 140),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildStatItem(
                          c: c,
                          label: 'Paket Diperiksa',
                          value: '$totalPacks',
                        ),
                      ),
                      Container(width: 1, height: 24, color: line),
                      Expanded(
                        child: _buildStatItem(
                          c: c,
                          label: 'Total Stiker',
                          value: '$totalStickers',
                        ),
                      ),
                      Container(width: 1, height: 24, color: line),
                      Expanded(
                        child: _buildStatItem(
                          c: c,
                          label: 'Ambang Mirip',
                          value:
                              '≥${(sensitivity.similarityThreshold * 100).round()}%',
                          highlight: true,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 1, color: line),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildSensitivityStrip(c, isDark, isScanning: isScanning),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 44,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: c.primary,
                            foregroundColor: c.onPrimary,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(_outerRadius),
                            ),
                          ),
                          onPressed: isScanning ? null : _scan,
                          icon: isScanning
                              ? SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: c.onPrimary,
                                  ),
                                )
                              : const Icon(Icons.refresh_rounded, size: 17),
                          label: Text(
                            isScanning ? 'Memeriksa...' : 'Pindai Ulang',
                            style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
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
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Pemindaian berjalan 100% offline dengan analisis struktur, tepi, dan warna stiker. Pilih mode Longgar jika ingin menangkap kemiripan yang lebih halus.',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: c.outline,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CheckerboardPainter extends CustomPainter {
  final Color color1;
  final Color color2;
  static const double cellSize = 8.0;

  _CheckerboardPainter({
    required this.color1,
    required this.color2,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint1 = Paint()..color = color1;
    final paint2 = Paint()..color = color2;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), paint2);

    for (double y = 0; y < size.height; y += cellSize) {
      for (double x = 0; x < size.width; x += cellSize) {
        if (((x / cellSize).floor() + (y / cellSize).floor()) % 2 == 0) {
          canvas.drawRect(Rect.fromLTWH(x, y, cellSize, cellSize), paint1);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
