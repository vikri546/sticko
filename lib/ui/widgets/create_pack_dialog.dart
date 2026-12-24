import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sticker_flutter/services/creator_profile_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/pack_hashtag_picker.dart';
import 'package:sticker_flutter/ui/widgets/sticko_winter_snow.dart';

enum _PackMediaType {
  staticImage,
  animatedGif,
  videoAudio,
  bratText,
}

/// Studio-styled bottom sheet modal for creating a new sticker pack.
///
/// Built with one strict system: 16px sheet top radius, concentric 7px/5px inner
/// controls, 1px neutral hairlines, balanced 2×2 format selector, inline
/// submit-only field validation, and pinned header/action footer above keyboard.
class CreatePackDialog extends StatefulWidget {
  const CreatePackDialog({super.key});

  static Future<StickerPack?> show(BuildContext context) {
    return showModalBottomSheet<StickerPack>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withAlpha(115),
      builder: (context) => const CreatePackDialog(),
    );
  }

  @override
  State<CreatePackDialog> createState() => _CreatePackDialogState();
}

class _CreatePackDialogState extends State<CreatePackDialog> {
  static const double _sheetRadius = 16.0;
  static const double _outerRadius = 7.0;
  static const double _innerRadius = 5.0;
  static const int _maxNameLength = 30;
  static const Curve _uiEase = Cubic(0.2, 0.8, 0.2, 1.0);
  static const List<ui.FontFeature> _tabularNums = [
    ui.FontFeature.tabularFigures(),
  ];

  final _picker = ImagePicker();
  late final TextEditingController _nameController;
  late final TextEditingController _publisherController;

  Uint8List? _coverBytes;
  bool _isCreating = false;
  String? _nameError;
  _PackMediaType _selectedType = _PackMediaType.staticImage;
  List<String> _selectedTags = [];

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController()..addListener(_onNameChanged);
    _publisherController = TextEditingController(
      text: CreatorProfileService.fixedCreatorLabel,
    );
  }

  void _onNameChanged() {
    if (!mounted) return;
    if (_nameError != null) {
      setState(() => _nameError = null);
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _nameController.removeListener(_onNameChanged);
    _nameController.dispose();
    _publisherController.dispose();
    super.dispose();
  }

  Color _hairline(StickoColors c, bool isDark) {
    return c.outlineVariant.withAlpha(isDark ? 95 : 85);
  }

  Future<void> _pickCoverImage() async {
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
        HapticFeedback.selectionClick();
        setState(() => _coverBytes = bytes);
      }
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal memilih ikon paket: $e',
          isSuccess: false,
        );
      }
    }
  }

  void _selectType(_PackMediaType type) {
    if (_selectedType == type) return;
    HapticFeedback.selectionClick();
    setState(() => _selectedType = type);
  }

  static String formatPackName(String raw) {
    return raw.trim().replaceAll(RegExp(r'\s+'), '-');
  }

  Future<void> _submit() async {
    final name = formatPackName(_nameController.text);
    if (name.isEmpty) {
      setState(() => _nameError = 'Tulis nama paket stiker terlebih dahulu.');
      AppNotification.show(
        context,
        message: 'Nama paket stiker tidak boleh kosong',
        isSuccess: false,
      );
      return;
    }

    if (StickerPackManager().hasDuplicatePackName(name)) {
      final msg = 'Nama paket "$name" sudah digunakan. Gunakan nama lain.';
      setState(() => _nameError = msg);
      AppNotification.show(
        context,
        message: msg,
        isSuccess: false,
      );
      return;
    }

    setState(() {
      _nameError = null;
      _isCreating = true;
    });
    try {
      final newPack = await StickerPackManager().createPack(
        name: name,
        publisher: CreatorProfileService.fixedCreatorLabel,
        animatedStickerPack: _selectedType == _PackMediaType.animatedGif ||
            _selectedType == _PackMediaType.videoAudio,
        videoAudioStickerPack: _selectedType == _PackMediaType.videoAudio,
        bratStickerPack: _selectedType == _PackMediaType.bratText,
        trayImageBytes: _coverBytes,
        tags: List<String>.from(_selectedTags),
      );
      if (mounted) {
        Navigator.of(context).pop<StickerPack>(newPack);
      }
    } catch (e) {
      if (mounted) {
        final msg = e.toString().replaceFirst('Exception: ', '');
        setState(() => _nameError = msg);
        AppNotification.show(
          context,
          message: msg,
          isSuccess: false,
        );
      }
    } finally {
      if (mounted) setState(() => _isCreating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mq = MediaQuery.of(context);
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final animDuration =
        reducedMotion ? Duration.zero : const Duration(milliseconds: 150);
    final maxSheetHeight = (mq.size.height - mq.viewInsets.bottom) * 0.92;

    return Padding(
      padding: EdgeInsets.only(top: 12, bottom: mq.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: maxSheetHeight > 280 ? maxSheetHeight : mq.size.height,
        ),
        child: StickoSnowCap(
          key: const Key('create_pack_sheet_snowcap'),
          borderRadius: _sheetRadius,
          thickness: 10.0,
          overlap: 2.2,
          chunkSize: 18,
          settleTime: const Duration(seconds: 6),
          seed: 701,
          child: Container(
            key: const Key('create_pack_sheet_container'),
            decoration: BoxDecoration(
              color: c.surfaceContainerLowest,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(_sheetRadius),
              ),
              border: Border(
                top: BorderSide(
                  color: isDark
                      ? Colors.white.withAlpha(20)
                      : _hairline(c, isDark),
                ),
              ),
            ),
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(_sheetRadius),
              ),
              child: StickoWinterSurface(
                key: const Key('create_pack_winter_surface'),
                numberOfSnowflakes: 32,
                bottomInset: 0,
                seed: 2029,
                child: SafeArea(
                  top: false,
                  child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Drag handle
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10, bottom: 10),
                    decoration: BoxDecoration(
                      color: c.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),

                // Pinned Editorial Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Buat Paket Baru',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: c.onSurface,
                          letterSpacing: -0.45,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Atur nama, format media, dan ikon untuk paket WhatsApp.',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5,
                          color: c.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, thickness: 1, color: _hairline(c, isDark)),

                // Scrollable Form Body
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 1. Cover / Ikon Paket
                        _buildCoverRow(c, isDark),
                        const SizedBox(height: 16),

                        // 2. Nama Paket Stiker (first TextField, visible label + live tabular count)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Nama Paket Stiker',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: c.onSurface,
                              ),
                            ),
                            Text(
                              '${_nameController.text.length}/$_maxNameLength',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: c.onSurfaceVariant,
                                fontFeatures: _tabularNums,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          key: const Key('create_pack_name_input'),
                          controller: _nameController,
                          autofocus: true,
                          maxLength: _maxNameLength,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _isCreating ? null : _submit(),
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: c.onSurface,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Contoh: Kucing Kantor, Meme Harian',
                            hintStyle: GoogleFonts.plusJakartaSans(
                              fontSize: 13.5,
                              color: c.onSurfaceVariant.withAlpha(155),
                            ),
                            counterText: '',
                            filled: true,
                            fillColor: c.surfaceContainerLow,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(_outerRadius),
                              borderSide: BorderSide(
                                color: _nameError != null
                                    ? c.error
                                    : _hairline(c, isDark),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(_outerRadius),
                              borderSide: BorderSide(
                                color: _nameError != null
                                    ? c.error
                                    : _hairline(c, isDark),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(_outerRadius),
                              borderSide: BorderSide(
                                color: _nameError != null
                                    ? c.error
                                    : c.onSurface,
                                width: 1.4,
                              ),
                            ),
                          ),
                        ),
                        if (_nameError != null) ...[
                          const SizedBox(height: 5),
                          Text(
                            key: const Key('create_pack_name_error'),
                            _nameError!,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: c.error,
                            ),
                          ),
                        ] else if (_nameController.text
                            .trim()
                            .contains(RegExp(r'\s'))) ...[
                          const SizedBox(height: 5),
                          Text(
                            key: const Key('create_pack_name_slug_preview'),
                            'Spasi akan diubah menjadi "-": ${formatPackName(_nameController.text)}',
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),

                        // 3. Author / Kreator (locked fixed label: pkri • Sticko)
                        Text(
                          'Kreator',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: c.onSurface,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          key: const Key('create_pack_author_input'),
                          controller: _publisherController,
                          enabled: false,
                          readOnly: true,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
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
                            fillColor: c.surfaceContainer.withAlpha(155),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(_outerRadius),
                              borderSide:
                                  BorderSide(color: _hairline(c, isDark)),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(_outerRadius),
                              borderSide:
                                  BorderSide(color: _hairline(c, isDark)),
                            ),
                            disabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(_outerRadius),
                              borderSide:
                                  BorderSide(color: _hairline(c, isDark)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(_outerRadius),
                              borderSide:
                                  BorderSide(color: c.onSurface, width: 1.4),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),

                        // 4. Tipe Paket Stiker (Balanced 2×2 studio grid — every row full)
                        Text(
                          'Tipe Paket Stiker',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: c.onSurface,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: _buildTypeCard(
                                key: const Key('pack_type_static'),
                                icon: Icons.image_outlined,
                                label: 'Stiker Statis',
                                formatHint: 'PNG · JPG · WebP',
                                isSelected:
                                    _selectedType == _PackMediaType.staticImage,
                                isDark: isDark,
                                duration: animDuration,
                                snowSeed: 711,
                                onTap: () =>
                                    _selectType(_PackMediaType.staticImage),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildTypeCard(
                                key: const Key('pack_type_gif'),
                                icon: Icons.gif_box_outlined,
                                label: 'Stiker Animasi',
                                formatHint: 'GIF bergerak',
                                isSelected:
                                    _selectedType == _PackMediaType.animatedGif,
                                isDark: isDark,
                                duration: animDuration,
                                snowSeed: 712,
                                onTap: () =>
                                    _selectType(_PackMediaType.animatedGif),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: _buildTypeCard(
                                key: const Key('pack_type_video_audio'),
                                icon: Icons.graphic_eq_rounded,
                                label: 'Stiker Audio',
                                formatHint: 'MP4 bersuara',
                                isSelected:
                                    _selectedType == _PackMediaType.videoAudio,
                                isDark: isDark,
                                duration: animDuration,
                                snowSeed: 713,
                                onTap: () =>
                                    _selectType(_PackMediaType.videoAudio),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  SizedBox(
                                    width: double.infinity,
                                    child: _buildTypeCard(
                                      key: const Key('pack_type_brat'),
                                      icon: Icons.text_fields_rounded,
                                      label: 'Stiker Brat',
                                      formatHint: 'Teks 1:1',
                                      isSelected: _selectedType ==
                                          _PackMediaType.bratText,
                                      isDark: isDark,
                                      duration: animDuration,
                                      snowSeed: 714,
                                      onTap: () =>
                                          _selectType(_PackMediaType.bratText),
                                    ),
                                  ),
                                  Positioned(
                                    top: 6,
                                    right: 6,
                                    child: IgnorePointer(
                                      child: Container(
                                        key: const Key(
                                          'pack_type_brat_new_badge',
                                        ),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF60A5FA),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          'NEW',
                                          style: GoogleFonts.plusJakartaSans(
                                            fontSize: 9,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.black,
                                            letterSpacing: 0.4,
                                            height: 1.1,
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
                        const SizedBox(height: 8),
                        _buildSelectedTypeInfo(c, isDark),
                        const SizedBox(height: 16),

                        // 5. Tagar Paket (Opsional, empty by default, matching 7px chip system)
                        PackHashtagPicker(
                          keyPrefix: 'create_pack',
                          inputBorderRadius: _outerRadius,
                          chipBorderRadius: _outerRadius,
                          selectedTags: _selectedTags,
                          onChanged: (tags) =>
                              setState(() => _selectedTags = tags),
                        ),
                      ],
                    ),
                  ),
                ),

                // Pinned Bottom Action Row (1px hairline + secondary Batal & primary Buat Paket)
                Divider(height: 1, thickness: 1, color: _hairline(c, isDark)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: OutlinedButton(
                            onPressed: _isCreating
                                ? null
                                : () => Navigator.of(context).pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: c.onSurface,
                              side: BorderSide(color: _hairline(c, isDark)),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(_outerRadius),
                              ),
                            ),
                            child: Text(
                              'Batal',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 44,
                          child: FilledButton.icon(
                            key: const Key('create_pack_submit_btn'),
                            onPressed: _isCreating ? null : _submit,
                            style: FilledButton.styleFrom(
                              backgroundColor: c.primary,
                              foregroundColor: c.onPrimary,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(_outerRadius),
                              ),
                            ),
                            icon: _isCreating
                                ? SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: c.onPrimary,
                                    ),
                                  )
                                : const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Buat Paket'),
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
    ),
    ),
    );
  }

  Widget _buildCoverRow(StickoColors c, bool isDark) {
    return StickoSnowCap(
      borderRadius: _outerRadius,
      thickness: 6.5,
      overlap: 1.5,
      chunkSize: 16,
      settleTime: const Duration(seconds: 7),
      seed: 702,
      child: Container(
        key: const Key('create_pack_cover_card'),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: c.surfaceContainerLow,
        borderRadius: BorderRadius.circular(_outerRadius),
        border: Border.all(color: _hairline(c, isDark)),
      ),
      child: Row(
        children: [
          Material(
            color: c.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(_innerRadius),
            child: InkWell(
              onTap: _pickCoverImage,
              borderRadius: BorderRadius.circular(_innerRadius),
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(_innerRadius),
                  border: Border.all(color: _hairline(c, isDark)),
                ),
                clipBehavior: Clip.antiAlias,
                child: _coverBytes != null
                    ? Image.memory(_coverBytes!, fit: BoxFit.cover)
                    : Center(
                        child: Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 22,
                          color: c.onSurfaceVariant,
                        ),
                      ),
              ),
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
                        'Ikon Paket',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: c.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Opsional',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '1:1 PNG/WebP · otomatis pakai stiker pertama jika kosong.',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11.5,
                    color: c.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (_coverBytes != null) ...[
            Tooltip(
              message: 'Hapus ikon',
              child: InkWell(
                key: const Key('create_pack_cover_clear_btn'),
                borderRadius: BorderRadius.circular(_innerRadius),
                onTap: () => setState(() => _coverBytes = null),
                child: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(_innerRadius),
                    border: Border.all(color: _hairline(c, isDark)),
                  ),
                  child: Icon(
                    Icons.close_rounded,
                    size: 15,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          Material(
            color: c.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(_innerRadius),
            child: InkWell(
              onTap: _pickCoverImage,
              borderRadius: BorderRadius.circular(_innerRadius),
              child: Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(_innerRadius),
                  border: Border.all(color: _hairline(c, isDark)),
                ),
                child: Text(
                  _coverBytes != null ? 'Ganti' : 'Pilih',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: c.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildSelectedTypeInfo(StickoColors c, bool isDark) {
    final (IconData icon, String message) = switch (_selectedType) {
      _PackMediaType.staticImage => (
        Icons.image_outlined,
        'Mendukung gambar PNG, JPG, atau WebP (512×512). Cocok untuk foto, meme, dan stiker gambar.',
      ),
      _PackMediaType.animatedGif => (
        Icons.gif_box_outlined,
        'Mendukung animasi .gif bergerak (maks 500 KB). Otomatis dikonversi ke WebP animasi WhatsApp.',
      ),
      _PackMediaType.videoAudio => (
        Icons.graphic_eq_rounded,
        'Mendukung video .mp4 maks 10 detik bersuara. Putar suara langsung atau kirim via Bot WA.',
      ),
      _PackMediaType.bratText => (
        Icons.text_fields_rounded,
        'Buat stiker teks gaya Brat 1:1 dengan pilihan warna hitam & putih untuk latar maupun teks.',
      ),
    };

    return Container(
      key: const Key('create_pack_type_info_box'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: c.secondaryFixed.withAlpha(isDark ? 95 : 120),
        borderRadius: BorderRadius.circular(_outerRadius),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: c.onSecondaryFixed),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 11.5,
                color: c.onSecondaryFixed,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeCard({
    required Key key,
    required IconData icon,
    required String label,
    required String formatHint,
    required bool isSelected,
    required bool isDark,
    required Duration duration,
    required int snowSeed,
    required VoidCallback onTap,
  }) {
    final c = StickoColors.of(context);
    return StickoSnowCap(
      borderRadius: _outerRadius,
      thickness: 5.5,
      overlap: 1.2,
      chunkSize: 14,
      settleTime: const Duration(seconds: 7),
      // Active card uses `c.primary` (black in Light Mode, white in Dark Mode)
      surfaceIsDark: isSelected ? !isDark : isDark,
      seed: snowSeed,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(_outerRadius),
          child: AnimatedContainer(
            duration: duration,
            curve: _uiEase,
            padding: const EdgeInsets.fromLTRB(11, 10, 11, 10),
            decoration: BoxDecoration(
              color: isSelected ? c.primary : c.surfaceContainerLow,
              borderRadius: BorderRadius.circular(_outerRadius),
              border: Border.all(
                color: isSelected ? c.primary : _hairline(c, isDark),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 19,
                  color: isSelected ? c.onPrimary : c.onSurface,
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.15,
                    color: isSelected ? c.onPrimary : c.onSurface,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  formatHint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: isSelected
                        ? c.onPrimary.withAlpha(185)
                        : c.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
