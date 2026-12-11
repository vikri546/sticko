import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/whatsapp_stickers_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';
import 'package:sticker_flutter/ui/widgets/sticko_icons.dart';

/// WhatsApp Integration screen matching `integrasi_whatsapp_polos_stickers/code.html`.
/// Detects Official WhatsApp, Business, Clone/Dual, and Mod variants on Android,
/// and lets users select a default export target (or reset to auto chooser).
class WhatsAppConnectionScreen extends StatefulWidget {
  final Future<WhatsAppDetailedStatus> Function()? statusFetcher;
  final Future<bool> Function(String packageName)? playStoreLauncher;
  final Future<bool> Function(String packageName)? appLauncher;

  const WhatsAppConnectionScreen({
    super.key,
    this.statusFetcher,
    this.playStoreLauncher,
    this.appLauncher,
  });

  static Route<void> route({
    Future<WhatsAppDetailedStatus> Function()? statusFetcher,
    Future<bool> Function(String packageName)? playStoreLauncher,
    Future<bool> Function(String packageName)? appLauncher,
  }) {
    return MaterialPageRoute<void>(
      builder: (_) => WhatsAppConnectionScreen(
        statusFetcher: statusFetcher,
        playStoreLauncher: playStoreLauncher,
        appLauncher: appLauncher,
      ),
    );
  }

  @override
  State<WhatsAppConnectionScreen> createState() =>
      _WhatsAppConnectionScreenState();
}

class _WhatsAppConnectionScreenState extends State<WhatsAppConnectionScreen>
    with WidgetsBindingObserver {
  final _prefs = AppPreferencesService();
  WhatsAppDetailedStatus _status = const WhatsAppDetailedStatus();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshStatus();
    }
  }

  Future<void> _refreshStatus({bool showToast = false}) async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final fetcher = widget.statusFetcher ??
          WhatsAppStickersService.checkDetailedWhatsAppStatus;
      final status = await fetcher();
      if (mounted) {
        setState(() {
          _status = status;
          _isLoading = false;
        });
        if (showToast) {
          AppNotification.show(
            context,
            message: 'Pemindaian aplikasi WhatsApp selesai',
            isSuccess: true,
          );
        }
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _selectVariant({
    required String packageName,
    required String label,
    required bool isInstalled,
    bool canInstallFromPlayStore = false,
  }) async {
    if (!isInstalled) {
      if (canInstallFromPlayStore) {
        final launcher =
            widget.playStoreLauncher ?? WhatsAppStickersService.openPlayStore;
        await launcher(packageName);
      } else {
        AppNotification.show(
          context,
          message: '$label belum terpasang di perangkat',
          isSuccess: false,
        );
      }
      return;
    }

    await _prefs.setPreferredWhatsAppPackage(packageName);
    if (mounted) {
      AppNotification.show(
        context,
        message: 'Target ekspor: $label',
        isSuccess: true,
      );
    }
  }

  bool _isModPackage(WhatsAppCloneItem item) {
    final lower = '${item.name} ${item.packageName}'.toLowerCase();
    return lower.contains('gb') ||
        lower.contains('aero') ||
        lower.contains('yowa') ||
        lower.contains('fmwa') ||
        lower.contains('mod');
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: _prefs,
      builder: (context, _) {
        final dualClones =
            _status.clones.where((item) => !_isModPackage(item)).toList();
        final modClones =
            _status.clones.where((item) => _isModPackage(item)).toList();

        // Effective selected package: persisted preference, or first installed official WA
        final selectedPkg = _prefs.preferredWhatsAppPackage ??
            (_status.isWhatsAppInstalled
                ? 'com.whatsapp'
                : (_status.isBusinessInstalled ? 'com.whatsapp.w4b' : null));

        return Scaffold(
          backgroundColor: c.surface,
          body: SafeArea(
            child: Column(
              children: [
                StickoSubPageHeader(
                  title: 'Integrasi WhatsApp',
                  subtitle: 'Pilih target ekspor WA',
                  trailing: IconButton(
                    key: const Key('wa_rescan_btn'),
                    tooltip: 'Pindai ulang WhatsApp',
                    onPressed:
                        _isLoading ? null : () => _refreshStatus(showToast: true),
                    icon: _isLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(Icons.refresh_rounded, color: c.onSurface),
                  ),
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
                        'Deteksi WhatsApp',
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
                            // 1. WhatsApp Utama
                            _buildVariantRow(
                              c: c,
                              rowKey: const Key('wa_variant_main'),
                              logoVariant: WhatsAppLogoVariant.official,
                              title: 'WhatsApp Utama',
                              subtitle: _status.isWhatsAppInstalled
                                  ? (_status.whatsAppVersion.isNotEmpty
                                      ? 'Terdeteksi • v${_status.whatsAppVersion}'
                                      : 'Terdeteksi • Aplikasi resmi')
                                  : 'Belum terpasang • Ketuk untuk pasang',
                              isInstalled: _status.isWhatsAppInstalled,
                              isSelected: selectedPkg == 'com.whatsapp',
                              onTap: () => _selectVariant(
                                packageName: 'com.whatsapp',
                                label: 'WhatsApp Utama',
                                isInstalled: _status.isWhatsAppInstalled,
                                canInstallFromPlayStore: true,
                              ),
                            ),
                            const StickoDivider(),

                            // 2. WhatsApp Business
                            _buildVariantRow(
                              c: c,
                              rowKey: const Key('wa_variant_business'),
                              logoVariant: WhatsAppLogoVariant.business,
                              title: 'WhatsApp Business',
                              subtitle: _status.isBusinessInstalled
                                  ? (_status.businessVersion.isNotEmpty
                                      ? 'Terdeteksi • v${_status.businessVersion}'
                                      : 'Terdeteksi • Akun bisnis')
                                  : 'Belum terpasang • Ketuk untuk pasang',
                              isInstalled: _status.isBusinessInstalled,
                              isSelected: selectedPkg == 'com.whatsapp.w4b',
                              onTap: () => _selectVariant(
                                packageName: 'com.whatsapp.w4b',
                                label: 'WhatsApp Business',
                                isInstalled: _status.isBusinessInstalled,
                                canInstallFromPlayStore: true,
                              ),
                            ),
                            const StickoDivider(),

                            // 3. WhatsApp Clone / Dual
                            if (dualClones.isEmpty)
                              _buildVariantRow(
                                c: c,
                                rowKey: const Key('wa_variant_clone'),
                                logoVariant: WhatsAppLogoVariant.clone,
                                title: 'WhatsApp Clone / Dual',
                                subtitle:
                                    'Tidak terdeteksi • Ruang ganda perangkat',
                                isInstalled: false,
                                isSelected: false,
                                onTap: () => _selectVariant(
                                  packageName: '',
                                  label: 'WhatsApp Clone / Dual',
                                  isInstalled: false,
                                ),
                              )
                            else
                              for (int i = 0; i < dualClones.length; i++) ...[
                                _buildVariantRow(
                                  c: c,
                                  rowKey: ValueKey(
                                    'wa_clone_${dualClones[i].packageName}',
                                  ),
                                  logoVariant: WhatsAppLogoVariant.clone,
                                  title: dualClones[i].name,
                                  subtitle: dualClones[i].version.isNotEmpty
                                      ? 'Terdeteksi • v${dualClones[i].version}'
                                      : 'Terdeteksi • Ruang ganda perangkat',
                                  isInstalled: true,
                                  isSelected:
                                      selectedPkg == dualClones[i].packageName,
                                  onTap: () => _selectVariant(
                                    packageName: dualClones[i].packageName,
                                    label: dualClones[i].name,
                                    isInstalled: true,
                                  ),
                                ),
                                if (i < dualClones.length - 1)
                                  const StickoDivider(),
                              ],
                            const StickoDivider(),

                            // 4. WhatsApp Mod
                            if (modClones.isEmpty)
                              _buildVariantRow(
                                c: c,
                                rowKey: const Key('wa_variant_mod'),
                                logoVariant: WhatsAppLogoVariant.mod,
                                title: 'WhatsApp Mod',
                                subtitle: 'Tidak terdeteksi • GB / Aero / YoWA',
                                isInstalled: false,
                                isSelected: false,
                                onTap: () => _selectVariant(
                                  packageName: '',
                                  label: 'WhatsApp Mod',
                                  isInstalled: false,
                                ),
                              )
                            else
                              for (int i = 0; i < modClones.length; i++) ...[
                                _buildVariantRow(
                                  c: c,
                                  rowKey: ValueKey(
                                    'wa_mod_${modClones[i].packageName}',
                                  ),
                                  logoVariant: WhatsAppLogoVariant.mod,
                                  title: modClones[i].name,
                                  subtitle: modClones[i].version.isNotEmpty
                                      ? 'Terdeteksi • v${modClones[i].version}'
                                      : 'Terdeteksi • Varian Mod',
                                  isInstalled: true,
                                  isSelected:
                                      selectedPkg == modClones[i].packageName,
                                  onTap: () => _selectVariant(
                                    packageName: modClones[i].packageName,
                                    label: modClones[i].name,
                                    isInstalled: true,
                                  ),
                                ),
                                if (i < modClones.length - 1)
                                  const StickoDivider(),
                              ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Option to reset to Android system chooser
                      StickoCard(
                        showShadow: false,
                        child: StickoMenuRow(
                          icon: Icons.alt_route_rounded,
                          title: 'Tanya Setiap Ekspor (Chooser)',
                          subtitle: _prefs.preferredWhatsAppPackage == null
                              ? 'Aktif • Pilih aplikasi WA tiap kali pasang stiker'
                              : 'Ketuk untuk kembali memilih manual setiap ekspor',
                          trailing: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: _prefs.preferredWhatsAppPackage == null
                                  ? c.primary
                                  : c.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(999),
                              border: _prefs.preferredWhatsAppPackage == null
                                  ? null
                                  : Border.all(
                                      color: c.outlineVariant.withAlpha(110),
                                    ),
                            ),
                            child: Text(
                              _prefs.preferredWhatsAppPackage == null
                                  ? 'Aktif'
                                  : 'Pilih',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: _prefs.preferredWhatsAppPackage == null
                                    ? c.onPrimary
                                    : c.onSurface,
                              ),
                            ),
                          ),
                          onTap: () async {
                            await _prefs.setPreferredWhatsAppPackage(null);
                            if (context.mounted) {
                              AppNotification.show(
                                context,
                                message:
                                    'Mode pilih WhatsApp setiap ekspor diaktifkan',
                                isSuccess: true,
                              );
                            }
                          },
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

  Widget _buildVariantRow({
    required StickoColors c,
    required Key rowKey,
    required WhatsAppLogoVariant logoVariant,
    required String title,
    required String subtitle,
    required bool isInstalled,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final badgeText = !isInstalled
        ? 'Tidak ada'
        : (isSelected ? 'Dipilih' : 'Pilih');

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: rowKey,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isInstalled
                      ? WhatsAppLogo.waGreen.withAlpha(isSelected ? 40 : 24)
                      : c.surfaceContainer,
                  borderRadius: BorderRadius.circular(12),
                  border: isSelected && isInstalled
                      ? Border.all(
                          color: WhatsAppLogo.waGreen.withAlpha(140),
                          width: 1.2,
                        )
                      : null,
                ),
                alignment: Alignment.center,
                child: WhatsAppLogo(
                  variant: logoVariant,
                  brandColored: isInstalled,
                  size: 22,
                  color: isInstalled ? null : c.onSurfaceVariant,
                  innerColor: isInstalled ? Colors.white : c.surfaceContainer,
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
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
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
                  color: isSelected && isInstalled
                      ? c.primary
                      : c.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(999),
                  border: isSelected && isInstalled
                      ? null
                      : Border.all(color: c.outlineVariant.withAlpha(110)),
                ),
                child: Text(
                  badgeText,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: isSelected && isInstalled
                        ? c.onPrimary
                        : (isInstalled ? c.onSurface : c.onSurfaceVariant),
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
