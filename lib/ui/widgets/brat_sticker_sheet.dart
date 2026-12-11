import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/pack_hashtag_picker.dart';

/// Immutable visual configuration for a 1:1 monochrome Brat-style text sticker.
class BratStickerConfig {
  final String text;
  final bool isWhiteBackground;
  final bool isBlackText;
  final bool lowercase;
  final bool justifyText;
  final bool enableBlur;

  const BratStickerConfig({
    required this.text,
    this.isWhiteBackground = true,
    this.isBlackText = true,
    this.lowercase = true,
    this.justifyText = true,
    this.enableBlur = true,
  });

  Color get backgroundColor => isWhiteBackground ? Colors.white : Colors.black;
  Color get textColor => isBlackText ? Colors.black : Colors.white;
}

/// Pure WYSIWYG 1:1 Brat sticker painter & 512x512 PNG rasterizer.
///
/// Authentic Brat styling references:
/// - 1:1 square canvas (512x512 export for WhatsApp static WebP)
/// - Condensed sans-serif (`sans-serif-condensed`) with 86% horizontal squish
/// - Auto-fit font sizing filling the square canvas cleanly
/// - Optional lowercase, edge-to-edge justify alignment, and subtle lo-fi Gaussian blur
/// - Strict monochrome Black/White choices for both background and text
class BratStickerPainter extends CustomPainter {
  static const double baseCanvasSize = 512.0;
  static const double _padding = 38.0;
  static const double _horizontalSquish = 0.86;
  static const double _blurSigma = 1.8;

  final BratStickerConfig config;
  final bool showPlaceholderIfEmpty;

  const BratStickerPainter({
    required this.config,
    this.showPlaceholderIfEmpty = false,
  });

  static void paintBrat(
    Canvas canvas,
    Size size,
    BratStickerConfig config, {
    bool showPlaceholderIfEmpty = false,
  }) {
    if (size.isEmpty) return;
    final scale = size.width / baseCanvasSize;
    canvas.save();
    canvas.scale(scale, scale);

    // 1. Solid 1:1 background (strictly White or Black)
    final bgPaint = Paint()..color = config.backgroundColor;
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, baseCanvasSize, baseCanvasSize),
      bgPaint,
    );

    final trimmed = config.text.trim();
    final isPlaceholder = trimmed.isEmpty && showPlaceholderIfEmpty;
    if (trimmed.isEmpty && !showPlaceholderIfEmpty) {
      canvas.restore();
      return;
    }

    final displayText = isPlaceholder
        ? 'ketik teks brat...'
        : (config.lowercase ? trimmed.toLowerCase() : trimmed);

    const innerBox = baseCanvasSize - (_padding * 2); // 436px
    const layoutMaxWidth = innerBox / _horizontalSquish;

    final hasSpaces = displayText.contains(' ');
    final align = (!isPlaceholder && config.justifyText && hasSpaces)
        ? TextAlign.justify
        : TextAlign.center;

    // 2. Binary search largest crisp font size that fits cleanly inside the 1:1 inner box
    double low = 24.0;
    double high = isPlaceholder ? 56.0 : 112.0;
    TextPainter buildPainter(double fontSize) {
      final tp = TextPainter(
        text: TextSpan(
          text: displayText,
          style: TextStyle(
            fontFamily: 'sans-serif-condensed',
            fontSize: fontSize,
            fontWeight: FontWeight.w500,
            height: 0.98,
            letterSpacing: -0.6,
            color: isPlaceholder
                ? config.textColor.withAlpha(80)
                : config.textColor,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: align,
      );
      tp.layout(
        minWidth: align == TextAlign.justify ? layoutMaxWidth : 0,
        maxWidth: layoutMaxWidth,
      );
      return tp;
    }

    TextPainter bestPainter = buildPainter(low);
    for (int i = 0; i < 10; i++) {
      final mid = (low + high) / 2.0;
      final candidate = buildPainter(mid);
      final fits =
          candidate.height <= innerBox && candidate.width <= layoutMaxWidth;
      if (fits) {
        bestPainter = candidate;
        low = mid;
      } else {
        high = mid;
      }
    }

    // 3. Apply iconic lo-fi Brat Gaussian blur when enabled
    final applyBlur = config.enableBlur && !isPlaceholder;
    if (applyBlur) {
      canvas.saveLayer(
        const Rect.fromLTWH(0, 0, baseCanvasSize, baseCanvasSize),
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: _blurSigma,
            sigmaY: _blurSigma,
            tileMode: TileMode.decal,
          ),
      );
    }

    // 4. Center text block & apply 86% condensed horizontal squish around center
    canvas.save();
    canvas.translate(baseCanvasSize / 2, baseCanvasSize / 2);
    canvas.scale(_horizontalSquish, 1.0);
    final dx = -bestPainter.width / 2;
    final dy = -bestPainter.height / 2;
    bestPainter.paint(canvas, Offset(dx, dy));
    canvas.restore();

    if (applyBlur) {
      canvas.restore();
    }
    canvas.restore();
  }

  /// Rasterize a [BratStickerConfig] directly to exact 512x512 PNG bytes.
  static Future<Uint8List> renderToPngBytes(BratStickerConfig config) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      const Rect.fromLTWH(0, 0, baseCanvasSize, baseCanvasSize),
    );
    paintBrat(
      canvas,
      const Size(baseCanvasSize, baseCanvasSize),
      config,
      showPlaceholderIfEmpty: false,
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      baseCanvasSize.toInt(),
      baseCanvasSize.toInt(),
    );
    try {
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) {
        throw Exception('Gagal merender gambar stiker Brat.');
      }
      return byteData.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    paintBrat(
      canvas,
      size,
      config,
      showPlaceholderIfEmpty: showPlaceholderIfEmpty,
    );
  }

  @override
  bool shouldRepaint(covariant BratStickerPainter oldDelegate) {
    return oldDelegate.config.text != config.text ||
        oldDelegate.config.isWhiteBackground != config.isWhiteBackground ||
        oldDelegate.config.isBlackText != config.isBlackText ||
        oldDelegate.config.lowercase != config.lowercase ||
        oldDelegate.config.justifyText != config.justifyText ||
        oldDelegate.config.enableBlur != config.enableBlur ||
        oldDelegate.showPlaceholderIfEmpty != showPlaceholderIfEmpty;
  }
}

/// Modal bottom sheet to author and save 1:1 monochrome Brat text stickers.
class BratStickerSheet extends StatefulWidget {
  final String packIdentifier;
  final StickerItem? editingSticker;
  final String? editingStickerFilePath;

  const BratStickerSheet({
    super.key,
    required this.packIdentifier,
    this.editingSticker,
    this.editingStickerFilePath,
  });

  @override
  State<BratStickerSheet> createState() => _BratStickerSheetState();
}

class _BratStickerSheetState extends State<BratStickerSheet> {
  final TextEditingController _textController = TextEditingController();
  bool _isWhiteBackground = true;
  bool _isBlackText = true;
  bool _lowercase = true;
  bool _justifyText = true;
  bool _enableBlur = true;
  bool _isSaving = false;

  late List<String> _selectedTags;

  bool get _isEditing => widget.editingSticker != null;

  List<String> get _resolvedEmojis =>
      (widget.editingSticker?.emojis.isNotEmpty ?? false)
          ? List<String>.from(widget.editingSticker!.emojis.take(3))
          : const ['😀'];

  BratStickerConfig get _config => BratStickerConfig(
        text: _textController.text,
        isWhiteBackground: _isWhiteBackground,
        isBlackText: _isBlackText,
        lowercase: _lowercase,
        justifyText: _justifyText,
        enableBlur: _enableBlur,
      );

  @override
  void initState() {
    super.initState();
    final editing = widget.editingSticker;
    _selectedTags = List<String>.from(editing?.tags ?? const []);
    if (editing != null) {
      if (editing.bratText != null) {
        _textController.text = editing.bratText!;
      }
      if (editing.bratWhiteBackground != null) {
        _isWhiteBackground = editing.bratWhiteBackground!;
        _isBlackText = _isWhiteBackground;
      }
      if (editing.bratLowercase != null) {
        _lowercase = editing.bratLowercase!;
      }
      if (editing.bratJustify != null) {
        _justifyText = editing.bratJustify!;
      }
      if (editing.bratBlur != null) {
        _enableBlur = editing.bratBlur!;
      }
    }
  }

  File? get _existingStickerFile {
    final path = widget.editingStickerFilePath;
    if (path == null || path.isEmpty) return null;
    final file = File(path);
    return file.existsSync() ? file : null;
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _swapColors() {
    setState(() {
      _isWhiteBackground = !_isWhiteBackground;
      _isBlackText = !_isBlackText;
    });
  }

  Future<void> _saveSticker() async {
    if (_isEditing) {
      setState(() => _isSaving = true);
      try {
        await StickerPackManager().updateStickerTags(
          packIdentifier: widget.packIdentifier,
          fileName: widget.editingSticker!.imageFileName,
          tags: List<String>.from(_selectedTags),
        );
        if (!mounted) return;
        Navigator.of(context).pop(true);
        AppNotification.show(
          context,
          message: 'Tagar stiker berhasil disimpan.',
          isSuccess: true,
        );
      } catch (e) {
        if (mounted) {
          AppNotification.show(
            context,
            message: 'Gagal menyimpan tagar stiker: $e',
            isSuccess: false,
          );
        }
      } finally {
        if (mounted) setState(() => _isSaving = false);
      }
      return;
    }

    final text = _textController.text.trim();
    if (text.isEmpty) {
      AppNotification.show(
        context,
        message: 'Tulis teks stiker terlebih dahulu.',
        isSuccess: false,
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      final pngBytes = await BratStickerPainter.renderToPngBytes(_config);
      await StickerPackManager().addStickerToPack(
        packIdentifier: widget.packIdentifier,
        imageBytes: pngBytes,
        emojis: _resolvedEmojis,
        tags: List<String>.from(_selectedTags),
        bratText: text,
        bratWhiteBackground: _isWhiteBackground,
        bratLowercase: _lowercase,
        bratJustify: _justifyText,
        bratBlur: _enableBlur,
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
      AppNotification.show(
        context,
        message: 'Stiker Brat berhasil ditambahkan!',
        isSuccess: true,
      );
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal menyimpan stiker Brat: $e',
          isSuccess: false,
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _confirmDelete() async {
    if (!_isEditing) return;
    final c = StickoColors.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Stiker Ini?'),
        content: const Text('Stiker ini akan dihapus dari paket lokal.'),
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
      await StickerPackManager().removeStickerFromPack(
        packIdentifier: widget.packIdentifier,
        fileName: widget.editingSticker!.imageFileName,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
        AppNotification.show(
          context,
          message: 'Stiker berhasil dihapus.',
          isSuccess: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Container(
      decoration: BoxDecoration(
        color: c.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: EdgeInsets.fromLTRB(20, 10, 20, bottomInset + 20),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Subtle Drag Handle
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(
                    color: c.outlineVariant.withAlpha(140),
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),

              // Editorial Header
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isEditing ? 'Pratinjau Stiker Brat' : 'Buat Stiker Brat',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                            color: c.onSurface,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          'Kanvas 1:1 • Hitam & Putih',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 11.5,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_isEditing) ...[
                    InkWell(
                      onTap: _isSaving ? null : _confirmDelete,
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: c.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: c.error,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  InkWell(
                    onTap: () => Navigator.of(context).pop(),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: c.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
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
              const SizedBox(height: 14),

              // Studio Stage (gray bg radius 7, no 1:1 badge, no border & no shadow on sticker)
              Container(
                key: const Key('brat_preview_stage'),
                padding: const EdgeInsets.symmetric(
                  vertical: 18,
                  horizontal: 14,
                ),
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: c.outlineVariant.withAlpha(70)),
                ),
                child: Center(
                  child: Container(
                    key: const Key('brat_preview_canvas'),
                    width: 196,
                    height: 196,
                    decoration: const BoxDecoration(),
                    child: ClipRect(
                      child: SizedBox.expand(
                        child: _isEditing
                            ? (_existingStickerFile != null
                                ? Image.file(
                                    _existingStickerFile!,
                                    key: const Key(
                                      'brat_existing_sticker_preview',
                                    ),
                                    fit: BoxFit.contain,
                                    gaplessPlayback: true,
                                  )
                                : CustomPaint(
                                    size: const Size(196, 196),
                                    painter: BratStickerPainter(
                                      config: _config,
                                      showPlaceholderIfEmpty: false,
                                    ),
                                  ))
                            : ValueListenableBuilder<TextEditingValue>(
                                valueListenable: _textController,
                                builder: (context, _, _) {
                                  return CustomPaint(
                                    size: const Size(196, 196),
                                    painter: BratStickerPainter(
                                      config: _config,
                                      showPlaceholderIfEmpty: true,
                                    ),
                                  );
                                },
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),

              if (!_isEditing) ...[
                // Text Composer Header + Live Character Count
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _textController,
                  builder: (context, value, _) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Teks Stiker',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: c.onSurface,
                              ),
                            ),
                            Text(
                              '${value.text.length}/120',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: c.outline,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          key: const Key('brat_text_input'),
                          controller: _textController,
                          minLines: 2,
                          maxLines: 3,
                          maxLength: 120,
                          textInputAction: TextInputAction.newline,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13.5,
                            color: c.onSurface,
                            height: 1.35,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Tulis teks gaya brat kamu...',
                            hintStyle: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              color: c.outline,
                            ),
                            counterText: '',
                            filled: true,
                            fillColor: c.surfaceContainerLow,
                            contentPadding: const EdgeInsets.fromLTRB(
                              14,
                              11,
                              10,
                              11,
                            ),
                            suffixIcon: value.text.isNotEmpty
                                ? IconButton(
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 17,
                                      color: c.onSurfaceVariant,
                                    ),
                                    onPressed: _textController.clear,
                                  )
                                : null,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(7),
                              borderSide: BorderSide(
                                color: c.outlineVariant.withAlpha(90),
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(7),
                              borderSide: BorderSide(
                                color: c.outlineVariant.withAlpha(90),
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(7),
                              borderSide: BorderSide(
                                color: c.onSurface,
                                width: 1.3,
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),

                // Unified Monochrome Controls Panel (Single Swap Button + Style Toggles)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: c.outlineVariant.withAlpha(70)),
                  ),
                  child: Column(
                    children: [
                      Material(
                        color: c.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(7),
                        child: InkWell(
                          key: const Key('brat_swap_colors_btn'),
                          onTap: _swapColors,
                          borderRadius: BorderRadius.circular(7),
                          child: Container(
                            height: 38,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: c.outlineVariant.withAlpha(90),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                _buildSwatchDot(_config.backgroundColor),
                                const SizedBox(width: 6),
                                Icon(
                                  Icons.swap_horiz_rounded,
                                  size: 18,
                                  color: c.onSurface,
                                ),
                                const SizedBox(width: 6),
                                _buildSwatchDot(_config.textColor),
                                const SizedBox(width: 10),
                                Text(
                                  'Tukar Warna',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: c.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Divider(
                          height: 1,
                          thickness: 1,
                          color: c.outlineVariant.withAlpha(65),
                        ),
                      ),
                      Row(
                        children: [
                          _buildStyleToggle(
                            key: const Key('brat_toggle_blur'),
                            icon: Icons.blur_on_rounded,
                            label: 'Blur',
                            active: _enableBlur,
                            onTap: () =>
                                setState(() => _enableBlur = !_enableBlur),
                            c: c,
                          ),
                          const SizedBox(width: 6),
                          _buildStyleToggle(
                            key: const Key('brat_toggle_lowercase'),
                            icon: Icons.text_format_rounded,
                            label: 'huruf kecil',
                            active: _lowercase,
                            onTap: () =>
                                setState(() => _lowercase = !_lowercase),
                            c: c,
                          ),
                          const SizedBox(width: 6),
                          _buildStyleToggle(
                            key: const Key('brat_toggle_justify'),
                            icon: _justifyText
                                ? Icons.format_align_justify_rounded
                                : Icons.format_align_center_rounded,
                            label: _justifyText ? 'Rata Penuh' : 'Tengah',
                            active: _justifyText,
                            onTap: () =>
                                setState(() => _justifyText = !_justifyText),
                            c: c,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // Optional Hashtags (max 5, radius 7 text field)
              PackHashtagPicker(
                keyPrefix: 'brat_sticker',
                inputBorderRadius: 7,
                selectedTags: _selectedTags,
                onChanged: (tags) => setState(() => _selectedTags = tags),
              ),
              const SizedBox(height: 18),

              // Primary CTA
              SizedBox(
                height: 48,
                child: FilledButton.icon(
                  key: const Key('brat_save_sticker_btn'),
                  onPressed: _isSaving ? null : _saveSticker,
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: _isSaving
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.onPrimary,
                          ),
                        )
                      : const Icon(Icons.check_rounded, size: 19),
                  label: Text(
                    _isEditing ? 'Simpan Tagar' : 'Simpan Stiker Brat',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSwatchDot(Color color) {
    return Container(
      width: 13,
      height: 13,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(
          color: color == Colors.white
              ? Colors.black.withAlpha(80)
              : Colors.white.withAlpha(110),
          width: 1,
        ),
      ),
    );
  }

  Widget _buildStyleToggle({
    required Key key,
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
    required StickoColors c,
  }) {
    return Expanded(
      child: GestureDetector(
        key: key,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
          decoration: BoxDecoration(
            color: active ? c.onSurface : c.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: active ? c.onSurface : c.outlineVariant.withAlpha(90),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 13.5,
                color: active ? c.surface : c.onSurfaceVariant,
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: active ? c.surface : c.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
