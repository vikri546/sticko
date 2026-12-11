import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/config/social_links.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:url_launcher/url_launcher.dart';

/// FAQ & Creator Guide screen matching `faq_panduan_kreator_polos_stickers/code.html`.
class FaqGuideScreen extends StatefulWidget {
  const FaqGuideScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(
      builder: (_) => const FaqGuideScreen(),
    );
  }

  @override
  State<FaqGuideScreen> createState() => _FaqGuideScreenState();
}

class _FaqGuideScreenState extends State<FaqGuideScreen> {
  final Set<int> _expandedIndices = {0};

  static const List<({String q, String a})> _faqs = [
    (
      q: 'Berapa ukuran dan durasi maksimal stiker WhatsApp?',
      a: 'Stiker statis (WebP) maksimal 100 KB, sedangkan stiker animasi/GIF maksimal 500 KB dengan durasi hingga 10 detik dan dimensi 512×512 piksel. Aktifkan Kompresi Cerdas di menu Kualitas Ekspor agar otomatis sesuai syarat WhatsApp.',
    ),
    (
      q: 'Berapa jumlah minimal dan maksimal stiker dalam satu paket?',
      a: 'Setiap paket wajib berisi minimal 3 stiker dan maksimal 30 stiker sesuai aturan resmi WhatsApp agar tombol Tambah ke WhatsApp dapat digunakan.',
    ),
    (
      q: 'Bisakah tipe paket Statis diubah ke Animasi?',
      a: 'Tidak. Tipe paket (Statis, GIF Animasi, Video Audio, atau Brat) dipilih sekali saat pembuatan dan terkunci permanen agar kompatibel dengan format ekspor WhatsApp.',
    ),
    (
      q: 'Bagaimana cara kerja Stiker Audio & Chatbot WhatsApp Sticko?',
      a: 'WhatsApp belum mendukung impor langsung paket stiker bersuara, sehingga pengirimannya dibantu Chatbot WhatsApp Sticko (aktif 19:00–21:00 WIB). Buka Profil → Layanan WhatsApp → Chatbot WhatsApp Sticko lalu kirim !menu untuk daftar perintah.',
    ),
    (
      q: 'Kenapa paket stiker bawaan tidak bisa dihapus?',
      a: 'Paket bawaan Sticko dilindungi agar koleksi kurasi tetap utuh, namun tetap dapat langsung ditambahkan ke WhatsApp atau disimpan per stiker ke paket pribadi Anda.',
    ),
    (
      q: 'Bagaimana cara membersihkan stiker duplikat?',
      a: 'Buka Profil → Pindai Stiker Duplikat. Sticko memindai kemiripan visual secara lokal tanpa internet, lalu Anda bisa meninjau dan menghapus salinan duplikat di paket pribadi.',
    ),
    (
      q: 'Bagaimana cara ekspor ke WhatsApp Business?',
      a: 'Buka Profil → Integrasi WhatsApp, lalu pilih WhatsApp Business atau WhatsApp Clone / Dual yang terdeteksi di perangkat Anda.',
    ),
    (
      q: 'Apakah paket stiker tersimpan jika ganti HP?',
      a: 'Ya. Ekspor arsip cadangan ZIP dari menu Backup & Cloud lalu pindahkan berkas ZIP tersebut ke perangkat baru untuk dipulihkan kapan saja.',
    ),
  ];

  Future<void> _contactSupport() async {
    await SocialLinks.load();
    if (SocialLinks.supportEmail.trim().isEmpty) {
      await SocialLinks.load(force: true);
    }
    final email = SocialLinks.supportEmail.trim();
    if (email.isEmpty) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Email bantuan kreator belum dikonfigurasi.',
          isSuccess: false,
        );
      }
      return;
    }

    final uri = Uri(
      scheme: 'mailto',
      path: email,
      queryParameters: const {
        'subject': 'Bantuan Kreator Sticko',
      },
    );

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
      debugPrint('Error launching support email: $e');
    }

    if (mounted) {
      AppNotification.show(
        context,
        message: 'Tidak dapat membuka aplikasi email di perangkat Anda.',
        isSuccess: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const StickoSubPageHeader(
              title: 'FAQ & Panduan Kreator',
              subtitle: 'Panduan & tips kreator',
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  StickoTheme.pageHorizontalMargin,
                  4,
                  StickoTheme.pageHorizontalMargin,
                  24,
                ),
                children: [
                  // 1. Panduan Cepat Kreator
                  Text(
                    'Panduan Cepat Kreator',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 10),
                  StickoCard(
                    showShadow: false,
                    child: Column(
                      children: [
                        _buildStepRow(
                          c: c,
                          step: '1',
                          highlight: true,
                          title: 'Siapkan Gambar & Rasio 1:1',
                          desc:
                              'Gunakan gambar berlatar polos atau transparan dengan ukuran ideal 512×512 piksel agar hasil tetap tajam.',
                        ),
                        const StickoDivider(),
                        _buildStepRow(
                          c: c,
                          step: '2',
                          highlight: false,
                          title: 'Potong & Atur Tepi Die-cut',
                          desc:
                              'Pilih mode Fit, Penuh, Bulat, atau Zoom di editor stiker, lalu aktifkan tepi putih 4 px agar stiker tampak rapi.',
                        ),
                        const StickoDivider(),
                        _buildStepRow(
                          c: c,
                          step: '3',
                          highlight: false,
                          title: 'Pasang Tagar & Ekspor ke WA',
                          desc:
                              'Tambahkan tagar kategori atau tagar custom supaya mudah dicari, lalu ekspor langsung ke WhatsApp Utama, Business, atau Clone.',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),

                  // 2. Pertanyaan Umum (FAQ)
                  Text(
                    'Pertanyaan Umum (FAQ)',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                  const SizedBox(height: 10),
                  StickoCard(
                    showShadow: false,
                    child: Column(
                      children: [
                        for (int i = 0; i < _faqs.length; i++) ...[
                          _buildFaqItem(i, _faqs[i], c),
                          if (i < _faqs.length - 1) const StickoDivider(),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Fixed Bottom Support CTA
            Container(
              padding: const EdgeInsets.fromLTRB(
                StickoTheme.pageHorizontalMargin,
                12,
                StickoTheme.pageHorizontalMargin,
                18,
              ),
              decoration: BoxDecoration(
                color: c.surface.withAlpha(235),
                border: Border(
                  top: BorderSide(color: c.outlineVariant.withAlpha(60)),
                ),
              ),
              child: SafeArea(
                top: false,
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: _contactSupport,
                    icon: const Icon(Icons.support_agent_rounded, size: 19),
                    label: const Text('Hubungi Bantuan Kreator'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStepRow({
    required StickoColors c,
    required String step,
    required bool highlight,
    required String title,
    required String desc,
  }) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: highlight ? c.primary : c.surfaceContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Text(
              step,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: highlight ? c.onPrimary : c.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.onSurface,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  desc,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 12,
                    height: 1.45,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFaqItem(int index, ({String q, String a}) item, StickoColors c) {
    final expanded = _expandedIndices.contains(index);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () {
            setState(() {
              if (expanded) {
                _expandedIndices.remove(index);
              } else {
                _expandedIndices.add(index);
              }
            });
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.q,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: c.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 20,
                    color: c.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Text(
              item.a,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                height: 1.5,
                color: c.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}
