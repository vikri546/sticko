import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/sticker_categories.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';

/// Compact optional hashtag selector & custom tag creator for sticker packs.
/// Leaves tags empty unless explicitly selected by the user; any newly created
/// custom tag is saved immediately via [AppPreferencesService.rememberCustomTags]
/// so it also appears in Semua Kategori.
class PackHashtagPicker extends StatefulWidget {
  final List<String> selectedTags;
  final ValueChanged<List<String>> onChanged;
  final String keyPrefix;
  final double inputBorderRadius;
  final double chipBorderRadius;

  const PackHashtagPicker({
    super.key,
    required this.selectedTags,
    required this.onChanged,
    this.keyPrefix = 'pack',
    this.inputBorderRadius = 12,
    this.chipBorderRadius = 999,
  });

  @override
  State<PackHashtagPicker> createState() => _PackHashtagPickerState();
}

class _PackHashtagPickerState extends State<PackHashtagPicker> {
  final _prefs = AppPreferencesService();
  final _customTagController = TextEditingController();
  bool _showCustomInput = false;

  @override
  void dispose() {
    _customTagController.dispose();
    super.dispose();
  }

  bool _isSelected(String tag) {
    final lower = tag.toLowerCase();
    return widget.selectedTags.any((t) => t.toLowerCase() == lower);
  }

  void _toggleTag(String tag) {
    final clean = StickerCategories.normalizeTag(tag);
    if (clean.isEmpty) return;
    final lower = clean.toLowerCase();
    final updated = List<String>.from(widget.selectedTags);
    if (updated.any((t) => t.toLowerCase() == lower)) {
      updated.removeWhere((t) => t.toLowerCase() == lower);
      widget.onChanged(updated);
      return;
    }
    if (updated.length >= StickerCategories.maxSelectedTags) {
      AppNotification.show(
        context,
        message:
            'Maksimal ${StickerCategories.maxSelectedTags} tagar yang dapat dipilih.',
        isSuccess: false,
      );
      return;
    }
    updated.add(clean);
    widget.onChanged(updated);
  }

  void _addCustomTag() {
    final clean = StickerCategories.sanitizeCustomTag(_customTagController.text);
    if (clean.isEmpty) return;
    _prefs.rememberCustomTags([clean]);
    final updated = List<String>.from(widget.selectedTags);
    final alreadySelected =
        updated.any((t) => t.toLowerCase() == clean.toLowerCase());
    if (!alreadySelected &&
        updated.length >= StickerCategories.maxSelectedTags) {
      _customTagController.clear();
      setState(() => _showCustomInput = false);
      AppNotification.show(
        context,
        message:
            'Maksimal ${StickerCategories.maxSelectedTags} tagar yang dapat dipilih.',
        isSuccess: false,
      );
      return;
    }
    if (!alreadySelected) {
      updated.insert(0, clean);
    }
    _customTagController.clear();
    setState(() => _showCustomInput = false);
    widget.onChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: _prefs,
      builder: (context, _) {
        final options = StickerCategories.deduplicateTags([
          ...widget.selectedTags,
          ..._prefs.customTags,
          ...StickerCategories.editorPresetTags,
        ]);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          'Tagar Paket',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: c.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: c.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'Opsional',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: c.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  key: Key('${widget.keyPrefix}_add_custom_tag_btn'),
                  onTap: () =>
                      setState(() => _showCustomInput = !_showCustomInput),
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
                            fontSize: 11.5,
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
            const SizedBox(height: 6),
            SizedBox(
              height: 32,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: options.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) {
                  final tag = options[idx];
                  final active = _isSelected(tag);
                  return GestureDetector(
                    key: ValueKey(
                      '${widget.keyPrefix}_tag_chip_${tag.toLowerCase()}',
                    ),
                    onTap: () => _toggleTag(tag),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: active ? c.onSurface : c.surfaceContainerLow,
                        borderRadius:
                            BorderRadius.circular(widget.chipBorderRadius),
                        border: Border.all(
                          color: active
                              ? c.onSurface
                              : c.outlineVariant.withAlpha(90),
                        ),
                      ),
                      child: Text(
                        StickerCategories.formatHashtag(tag),
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: active ? c.surface : c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (_showCustomInput) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 36,
                      child: CustomTagTextField(
                        fieldKey: Key('${widget.keyPrefix}_custom_tag_input'),
                        controller: _customTagController,
                        hintText: 'Tambah tagar custom...',
                        fontSize: 12,
                        hintFontSize: 11.5,
                        borderRadius: widget.inputBorderRadius,
                        contentPadding:
                            const EdgeInsets.symmetric(horizontal: 12),
                        onSubmitted: (_) => _addCustomTag(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  SizedBox(
                    height: 36,
                    child: FilledButton(
                      key: Key('${widget.keyPrefix}_custom_tag_submit_btn'),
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
          ],
        );
      },
    );
  }
}

/// Shared custom-tag input field enforcing letters & spaces only, max 10 chars,
/// with no explanatory helper/counter text, turning red when reaching max length.
class CustomTagTextField extends StatelessWidget {
  final Key? fieldKey;
  final TextEditingController controller;
  final String hintText;
  final String? prefixText;
  final double fontSize;
  final double? hintFontSize;
  final double borderRadius;
  final EdgeInsetsGeometry contentPadding;
  final ValueChanged<String>? onSubmitted;

  const CustomTagTextField({
    super.key,
    this.fieldKey,
    required this.controller,
    this.hintText = 'Tambah tagar custom...',
    this.prefixText,
    this.fontSize = 12,
    this.hintFontSize,
    this.borderRadius = 12,
    this.contentPadding = const EdgeInsets.symmetric(horizontal: 12),
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final isAtMax = value.text.length >= StickerCategories.maxCustomTagLength;
        final textColor = isAtMax ? c.error : c.onSurface;
        final fillColor = isAtMax
            ? c.error.withAlpha(24)
            : c.surfaceContainerLow;
        final borderSide = BorderSide(
          color: isAtMax ? c.error : c.outlineVariant.withAlpha(110),
          width: isAtMax ? 1.4 : 1.0,
        );
        final focusedBorderSide = BorderSide(
          color: isAtMax ? c.error : c.onSurface,
          width: 1.4,
        );

        return TextField(
          key: fieldKey,
          controller: controller,
          autofocus: true,
          inputFormatters: StickerCategories.customTagInputFormatters,
          textInputAction: TextInputAction.done,
          onSubmitted: onSubmitted,
          cursorColor: textColor,
          style: GoogleFonts.plusJakartaSans(
            fontSize: fontSize,
            color: textColor,
          ),
          decoration: InputDecoration(
            prefixText: prefixText,
            prefixStyle: prefixText != null
                ? GoogleFonts.plusJakartaSans(
                    fontSize: fontSize,
                    fontWeight: FontWeight.w700,
                    color: textColor,
                  )
                : null,
            hintText: hintText,
            hintStyle: GoogleFonts.plusJakartaSans(
              fontSize: hintFontSize ?? fontSize,
              color: c.outline,
            ),
            counterText: '',
            filled: true,
            fillColor: fillColor,
            contentPadding: contentPadding,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(borderRadius),
              borderSide: borderSide,
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(borderRadius),
              borderSide: borderSide,
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(borderRadius),
              borderSide: focusedBorderSide,
            ),
          ),
        );
      },
    );
  }
}
