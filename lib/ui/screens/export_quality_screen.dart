import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';

/// Export Quality settings screen matching `kualitas_ekspor_polos_stickers/code.html`.
class ExportQualityScreen extends StatelessWidget {
  const ExportQualityScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(
      builder: (_) => const ExportQualityScreen(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = AppPreferencesService();
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: c.surface,
          body: SafeArea(
            child: Column(
              children: [
                const StickoSubPageHeader(
                  title: 'Kualitas Ekspor',
                  subtitle: 'Resolusi & format stiker',
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(
                      StickoTheme.pageHorizontalMargin,
                      4,
                      StickoTheme.pageHorizontalMargin,
                      32,
                    ),
                    children: [
                      Text(
                        'Pilihan Preset Kualitas',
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
                            _buildPresetRow(
                              context: context,
                              preset: ExportQualityPreset.hdMatte,
                              icon: Icons.hd_outlined,
                              activePreset: prefs.exportQualityPreset,
                              onTap: () async {
                                await prefs.setExportQualityPreset(
                                  ExportQualityPreset.hdMatte,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: 'Preset: HD Matte Vektor aktif',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            _buildPresetRow(
                              context: context,
                              preset: ExportQualityPreset.standardWebp,
                              icon: Icons.bolt_rounded,
                              activePreset: prefs.exportQualityPreset,
                              onTap: () async {
                                await prefs.setExportQualityPreset(
                                  ExportQualityPreset.standardWebp,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: 'Preset: Standar (WebP ≤ 75 KB) aktif',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            _buildPresetRow(
                              context: context,
                              preset: ExportQualityPreset.ultraPrintPng,
                              icon: Icons.print_outlined,
                              activePreset: prefs.exportQualityPreset,
                              onTap: () async {
                                await prefs.setExportQualityPreset(
                                  ExportQualityPreset.ultraPrintPng,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message:
                                        'Preset: Ultra Cetak (PNG 1024 lokal; WA tetap WebP 512)',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      Text(
                        'Opsi Lanjutan',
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
                            StickoSwitchRow(
                              switchKey: const Key('export_keep_transparency_switch'),
                              icon: Icons.layers_outlined,
                              leadingIcon: StickoCheckerboardIcon(
                                size: 20,
                                color: c.onSurface,
                              ),
                              title: 'Pertahankan Transparansi',
                              subtitle: 'Latar bening tanpa kotak putih',
                              value: prefs.keepTransparency,
                              onChanged: (val) async {
                                await prefs.setKeepTransparency(val);
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Transparansi dipertahankan'
                                        : 'Latar belakang putih solid diaktifkan',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            StickoSwitchRow(
                              switchKey: const Key('export_smart_compression_switch'),
                              icon: Icons.compress_rounded,
                              title: 'Kompresi Cerdas (< 100 KB)',
                              subtitle: 'Otomatis sesuai batas WhatsApp',
                              value: prefs.smartCompression,
                              onChanged: (val) async {
                                await prefs.setSmartCompression(val);
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Kompresi cerdas aktif'
                                        : 'Kompresi cerdas nonaktif',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            StickoSwitchRow(
                              switchKey: const Key('export_die_cut_switch'),
                              icon: Icons.content_cut_rounded,
                              title: 'Tepi Potong (Die-cut)',
                              subtitle: 'Garis tepi putih 4 px saat ekspor stiker statis',
                              value: prefs.dieCutOutline,
                              onChanged: (val) async {
                                await prefs.setDieCutOutline(val);
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Tepi potong die-cut 4 px diaktifkan'
                                        : 'Tepi potong die-cut dimatikan',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: c.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 16,
                              color: c.secondary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'WhatsApp mewajibkan format WebP 512×512 px (≤ 100 KB statis / ≤ 500 KB animasi). Saat preset Ultra Cetak PNG aktif, tombol ekspor PNG 1024×1024 tersedia di pratinjau stiker untuk simpan resolusi penuh.',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 11.5,
                                  height: 1.4,
                                  color: c.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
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

  Widget _buildPresetRow({
    required BuildContext context,
    required ExportQualityPreset preset,
    required IconData icon,
    required ExportQualityPreset activePreset,
    required VoidCallback onTap,
  }) {
    final c = StickoColors.of(context);
    final isActive = preset == activePreset;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('export_preset_${preset.key}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isActive ? c.primary : c.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  icon,
                  size: 20,
                  color: isActive ? c.onPrimary : c.onSurface,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preset.title,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: c.onSurface,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      preset.subtitle,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: c.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: isActive ? c.primary : c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(999),
                  border: isActive
                      ? null
                      : Border.all(color: c.outlineVariant.withAlpha(110)),
                ),
                child: Text(
                  isActive ? 'Aktif' : 'Pilih',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isActive ? c.onPrimary : c.onSurface,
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
