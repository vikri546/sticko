import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/social_links.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/social_media_buttons.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';
import 'package:url_launcher/url_launcher.dart';

/// Clean studio page for official Sticko social media links and creator support.
class SocialSupportScreen extends StatefulWidget {
  const SocialSupportScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(
      builder: (_) => const SocialSupportScreen(),
    );
  }

  @override
  State<SocialSupportScreen> createState() => _SocialSupportScreenState();
}

class _SocialSupportScreenState extends State<SocialSupportScreen> {
  static const double _outerRadius = 7.0;
  static const double _innerRadius = 5.0;
  static const List<ui.FontFeature> _tabularNums = [
    ui.FontFeature.tabularFigures(),
  ];

  @override
  void initState() {
    super.initState();
    SocialLinks.load().then((_) {
      if (mounted) setState(() {});
    });
  }

  Color _hairline(StickoColors c, bool isDark) {
    return c.outlineVariant.withAlpha(isDark ? 95 : 85);
  }

  Future<void> _openLink(String url, String label) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Tautan $label belum diisi.',
          isSuccess: false,
        );
      }
      return;
    }

    final uri = Uri.tryParse(trimmed);
    if (uri != null) {
      try {
        bool launched = false;
        if (await canLaunchUrl(uri)) {
          launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
        if (!launched) {
          launched = await launchUrl(uri, mode: LaunchMode.platformDefault);
        }
        if (launched) return;
      } catch (e) {
        debugPrint('Error launching $label link: $e');
      }
    }

    if (mounted) {
      AppNotification.show(
        context,
        message: 'Tidak dapat membuka tautan $label.',
        isSuccess: false,
      );
    }
  }

  Future<void> _copyLink(String url, String label) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Tautan $label belum diisi.',
          isSuccess: false,
        );
      }
      return;
    }

    await Clipboard.setData(ClipboardData(text: trimmed));
    if (mounted) {
      AppNotification.show(
        context,
        message: 'Tautan $label disalin ke clipboard.',
        isSuccess: true,
      );
    }
  }

  String _formatLinkSubtitle(String url, String fallback) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return fallback;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.host.isEmpty) return trimmed;

    final cleanSegments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (cleanSegments.isNotEmpty) {
      final first = cleanSegments.first;
      if (first.startsWith('@')) return first;
      if (uri.host.contains('instagram.com') ||
          uri.host.contains('x.com') ||
          uri.host.contains('twitter.com') ||
          uri.host.contains('tiktok.com')) {
        return '@$first';
      }
      return '${uri.host.replaceFirst('www.', '')}/${cleanSegments.join('/')}';
    }
    return uri.host.replaceFirst('www.', '');
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final line = _hairline(c, isDark);

    final socialItems = <_SocialChannelItem>[
      _SocialChannelItem(
        name: 'Instagram',
        url: SocialLinks.instagramUrl,
        fallbackSubtitle: 'Kabar rilis & preview stiker',
        icon: const InstagramBrandIcon(size: 19),
      ),
      _SocialChannelItem(
        name: 'TikTok',
        url: SocialLinks.tiktokUrl,
        fallbackSubtitle: 'Video singkat & tutorial Sticko',
        icon: TikTokBrandIcon(isDark: isDark, size: 18),
      ),
      _SocialChannelItem(
        name: 'Twitter / X',
        url: SocialLinks.twitterUrl,
        fallbackSubtitle: 'Info cepat & catatan update',
        icon: TwitterXBrandIcon(isDark: isDark, size: 16),
      ),
      _SocialChannelItem(
        name: 'Facebook',
        url: SocialLinks.facebookUrl,
        fallbackSubtitle: 'Halaman komunitas pengguna',
        icon: const FacebookBrandIcon(size: 21),
      ),
      _SocialChannelItem(
        name: 'LinkedIn',
        url: SocialLinks.linkedinUrl,
        fallbackSubtitle: 'Profil pengembang & proyek',
        icon: const LinkedInBrandIcon(size: 19),
      ),
    ];

    final supportUrl = SocialLinks.supportMeUrl.trim();

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        child: Column(
          children: [
            const StickoSubPageHeader(
              title: 'Sosmed & Support Me',
              subtitle: 'Terhubung & dukung kreator',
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
                  _buildSectionHeader(
                    c,
                    title: 'DUKUNGAN PENGEMBANG',
                    trailing: 'Gratis & bebas iklan',
                  ),
                  const SizedBox(height: 8),
                  _buildSupportCard(
                    c: c,
                    isDark: isDark,
                    line: line,
                    supportUrl: supportUrl,
                  ),
                  const SizedBox(height: 22),
                  _buildSectionHeader(
                    c,
                    title: 'MEDIA SOSIAL RESMI',
                    trailing: '${socialItems.length} platform',
                  ),
                  const SizedBox(height: 8),
                  StickoCard(
                    showShadow: false,
                    borderRadius: _outerRadius,
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (int i = 0; i < socialItems.length; i++) ...[
                          if (i > 0)
                            Divider(
                              height: 1,
                              thickness: 1,
                              indent: 66,
                              endIndent: 14,
                              color: line,
                            ),
                          _buildSocialRow(
                            c: c,
                            line: line,
                            item: socialItems[i],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Center(
                    child: Text(
                      '© ${DateTime.now().year} Sticko · Dikembangkan oleh pkri',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: c.outline,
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

  Widget _buildSectionHeader(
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

  Widget _buildSupportCard({
    required StickoColors c,
    required bool isDark,
    required Color line,
    required String supportUrl,
  }) {
    final hasSupportUrl = supportUrl.isNotEmpty;

    return StickoCard(
      showShadow: false,
      borderRadius: _outerRadius,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const StickoBrandLogo(
                  size: 44,
                  borderRadius: _outerRadius,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Dukung Pengembangan Sticko',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.25,
                          color: c.onSurface,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Sticko dibuat secara mandiri untuk memudahkan pembuatan stiker WhatsApp. Dukungan Anda membantu pembaruan fitur & pemeliharaan bot.',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: c.onSurfaceVariant,
                          height: 1.45,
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
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: FilledButton.icon(
                      key: const Key('support_me_primary_btn'),
                      style: FilledButton.styleFrom(
                        backgroundColor: c.primary,
                        foregroundColor: c.onPrimary,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(_outerRadius),
                        ),
                      ),
                      onPressed: () => _openLink(supportUrl, 'Support Me'),
                      icon: const Icon(
                        Icons.favorite_outline_rounded,
                        size: 17,
                      ),
                      label: Text(
                        'Buka Support Me',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
                if (hasSupportUrl) ...[
                  const SizedBox(width: 8),
                  Tooltip(
                    message: 'Salin tautan Support Me',
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: OutlinedButton(
                        key: const Key('support_me_copy_btn'),
                        style: OutlinedButton.styleFrom(
                          padding: EdgeInsets.zero,
                          foregroundColor: c.onSurface,
                          backgroundColor: c.surfaceContainerLowest,
                          side: BorderSide(color: line),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(_outerRadius),
                          ),
                        ),
                        onPressed: () => _copyLink(supportUrl, 'Support Me'),
                        child: const Icon(
                          Icons.content_copy_rounded,
                          size: 17,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSocialRow({
    required StickoColors c,
    required Color line,
    required _SocialChannelItem item,
  }) {
    final subtitle = _formatLinkSubtitle(item.url, item.fallbackSubtitle);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _openLink(item.url, item.name),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(_innerRadius),
                  border: Border.all(color: line),
                ),
                alignment: Alignment.center,
                child: item.icon,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: c.onSurface,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.north_east_rounded,
                size: 16,
                color: c.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SocialChannelItem {
  final String name;
  final String url;
  final String fallbackSubtitle;
  final Widget icon;

  const _SocialChannelItem({
    required this.name,
    required this.url,
    required this.fallbackSubtitle,
    required this.icon,
  });
}
