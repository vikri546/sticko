import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Canonical sticker category / preset hashtag matching `sticko_stitch_design`.
@immutable
class StickerCategory {
  final String id;
  final String label;
  final IconData icon;
  final List<String> keywords;

  const StickerCategory({
    required this.id,
    required this.label,
    required this.icon,
    required this.keywords,
  });

  String get hashtag => '#$label';
}

/// Registry for the 16 Stitch categories and hashtag normalization utilities.
class StickerCategories {
  StickerCategories._();

  /// Complete 16 categories in the exact order shown in `semua_kategori_polos_stickers`.
  /// First 8 are featured on `Beranda`.
  static const List<StickerCategory> all = [
    StickerCategory(
      id: 'populer',
      label: 'Populer',
      icon: Icons.local_fire_department_outlined,
      keywords: ['populer', 'api', 'tren', 'viral', 'trending'],
    ),
    StickerCategory(
      id: 'anime',
      label: 'Anime',
      icon: Icons.auto_awesome_outlined,
      keywords: ['anime', 'wibu', 'manga', 'jepang'],
    ),
    StickerCategory(
      id: 'kucing',
      label: 'Kucing',
      icon: Icons.cruelty_free_outlined,
      keywords: ['kucing', 'cat', 'meow', 'meong', 'kocheng'],
    ),
    StickerCategory(
      id: 'hitam',
      label: 'Hitam',
      icon: Icons.contrast_outlined,
      keywords: ['hitam', 'monokrom', 'gelap', 'black', 'polos'],
    ),
    StickerCategory(
      id: 'kartun',
      label: 'Kartun',
      icon: Icons.animation_outlined,
      keywords: ['kartun', 'cartoon', 'komik', 'ilustrasi'],
    ),
    StickerCategory(
      id: 'absurd',
      label: 'Absurd',
      icon: Icons.cyclone_outlined,
      keywords: ['absurd', 'random', 'lucu', 'ngakak', 'kocak'],
    ),
    StickerCategory(
      id: 'timpa',
      label: 'Timpa',
      icon: Icons.layers_outlined,
      keywords: ['timpa', 'meme', 'edit', 'reaksi'],
    ),
    StickerCategory(
      id: 'global',
      label: 'Global',
      icon: Icons.public_outlined,
      keywords: ['global', 'dunia', 'umum', 'internasional'],
    ),
    StickerCategory(
      id: 'ekspresi',
      label: 'Ekspresi',
      icon: Icons.sentiment_satisfied_outlined,
      keywords: ['ekspresi', 'emoji', 'mood', 'wajah', 'senyum'],
    ),
    StickerCategory(
      id: 'tipografi',
      label: 'Tipografi',
      icon: Icons.format_quote_outlined,
      keywords: ['tipografi', 'teks', 'kata', 'tulisan', 'text'],
    ),
    StickerCategory(
      id: 'sketsa',
      label: 'Sketsa',
      icon: Icons.gesture_outlined,
      keywords: ['sketsa', 'garis', 'doodle', 'coretan'],
    ),
    StickerCategory(
      id: 'hewan',
      label: 'Hewan',
      icon: Icons.pets_outlined,
      keywords: ['hewan', 'lucu', 'binatang', 'pets'],
    ),
    StickerCategory(
      id: 'santai',
      label: 'Santai',
      icon: Icons.local_cafe_outlined,
      keywords: ['santai', 'kafe', 'ngopi', 'santuy', 'mager'],
    ),
    StickerCategory(
      id: 'kerja',
      label: 'Kerja',
      icon: Icons.work_outline_rounded,
      keywords: ['kerja', 'kantor', 'kuliah', 'tugas', 'deadline'],
    ),
    StickerCategory(
      id: 'tanaman',
      label: 'Tanaman',
      icon: Icons.yard_outlined,
      keywords: ['tanaman', 'alam', 'bunga', 'daun'],
    ),
    StickerCategory(
      id: 'romantis',
      label: 'Romantis',
      icon: Icons.favorite_border_rounded,
      keywords: ['romantis', 'cinta', 'hati', 'love', 'bucin'],
    ),
  ];

  /// First 8 featured categories shown on the Beranda 4x2 grid.
  static List<StickerCategory> get featured => all.take(8).toList();

  /// Preset hashtag labels ordered for the sticker editor (`#Ekspresi` first as in Stitch).
  static List<String> get editorPresetTags => [
        'Ekspresi',
        ...all.where((c) => c.id != 'ekspresi').map((c) => c.label),
      ];

  /// Maximum number of tags that can be selected on a sticker or sticker pack.
  static const int maxSelectedTags = 5;

  /// Maximum character length (letters & spaces) allowed for user-created custom tags.
  static const int maxCustomTagLength = 10;

  static final RegExp _customTagAllowedPattern = RegExp(r'[a-zA-Z ]');
  static final RegExp _customTagDisallowedPattern = RegExp(r'[^a-zA-Z ]');

  /// Input formatters enforcing letters & spaces only, capped at [maxCustomTagLength] characters.
  static List<TextInputFormatter> get customTagInputFormatters => [
        FilteringTextInputFormatter.allow(_customTagAllowedPattern),
        LengthLimitingTextInputFormatter(maxCustomTagLength),
      ];

  /// Sanitize a user-created custom tag: letters & spaces only, collapsed whitespace,
  /// trimmed, and capped at [maxCustomTagLength] characters.
  static String sanitizeCustomTag(String raw) {
    final cleaned = raw
        .replaceAll(_customTagDisallowedPattern, '')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    if (cleaned.isEmpty) return '';
    if (cleaned.length > maxCustomTagLength) {
      return cleaned.substring(0, maxCustomTagLength).trimRight();
    }
    return cleaned;
  }

  /// Normalize any user/preset tag string (strips leading `#`, trims whitespace,
  /// collapses internal spaces). Returns empty string if invalid.
  static String normalizeTag(String raw) {
    final stripped = raw.trim().replaceFirst(RegExp(r'^#+'), '').trim();
    if (stripped.isEmpty) return '';
    return stripped.replaceAll(RegExp(r'\s+'), ' ');
  }

  /// Display tag with leading `#`.
  static String formatHashtag(String tag) {
    final clean = normalizeTag(tag);
    return clean.isEmpty ? '' : '#$clean';
  }

  /// Deduplicate a list of tags case-insensitively while preserving display casing.
  static List<String> deduplicateTags(Iterable<String> rawTags) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in rawTags) {
      final clean = normalizeTag(raw);
      if (clean.isEmpty) continue;
      final lower = clean.toLowerCase();
      if (seen.add(lower)) {
        result.add(clean);
      }
    }
    return result;
  }

  /// Deduplicate tags while keeping [lockedTags] guaranteed at the front and
  /// capping the total count to [maxSelectedTags] (5).
  static List<String> enforceTagLimit(
    Iterable<String> rawTags, {
    Iterable<String> lockedTags = const [],
  }) {
    final merged = deduplicateTags([...lockedTags, ...rawTags]);
    if (merged.length <= maxSelectedTags) return merged;
    return merged.take(maxSelectedTags).toList();
  }

  /// Prefix used for user-created custom hashtag category IDs.
  static const String customIdPrefix = 'custom_';

  /// Whether [category] represents a user-created custom hashtag category.
  static bool isCustomCategory(StickerCategory category) =>
      category.id.startsWith(customIdPrefix);

  /// Build a [StickerCategory] representation for a user-created custom tag.
  static StickerCategory customCategory(String rawTag) {
    final clean = normalizeTag(rawTag);
    final lower = clean.toLowerCase();
    return StickerCategory(
      id: '$customIdPrefix$lower',
      label: clean,
      icon: Icons.tag_rounded,
      keywords: [lower],
    );
  }

  /// Combine all 16 built-in categories with user-created custom tags
  /// (deduplicated, excluding any tag that already matches a built-in preset).
  static List<StickerCategory> allWithCustom(Iterable<String> customTags) {
    final presetLower = <String>{
      for (final c in all) ...[c.id.toLowerCase(), c.label.toLowerCase()],
    };
    final seenCustom = <String>{};
    final customCategories = <StickerCategory>[];
    for (final raw in customTags) {
      final clean = normalizeTag(raw);
      if (clean.isEmpty) continue;
      final lower = clean.toLowerCase();
      if (presetLower.contains(lower)) continue;
      if (seenCustom.add(lower)) {
        customCategories.add(customCategory(clean));
      }
    }
    return [...all, ...customCategories];
  }

  /// Find a category by id or label (case-insensitive).
  static StickerCategory? findByIdOrLabel(String query) {
    final q = normalizeTag(query).toLowerCase();
    if (q.isEmpty) return null;
    for (final cat in all) {
      if (cat.id == q || cat.label.toLowerCase() == q) {
        return cat;
      }
    }
    return null;
  }

  /// Check whether [tag] matches [category] (exact label/id or keyword match for built-in presets).
  static bool tagMatchesCategory(String tag, StickerCategory category) {
    final lower = normalizeTag(tag).toLowerCase();
    if (lower.isEmpty) return false;
    if (lower == category.id || lower == category.label.toLowerCase()) {
      return true;
    }
    if (isCustomCategory(category)) {
      return false;
    }
    return category.keywords.any((k) => lower == k || lower.contains(k));
  }
}
