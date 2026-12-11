import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:open_filex/open_filex.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/backup_restore_service.dart';
import 'package:sticker_flutter/services/sticker_pack_manager.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';

/// Backup & Local Archive screen matching `backup_cloud_polos_stickers/code.html`
/// with honest local-first ZIP backup, auto-snapshot, revision pruning (max 5), and restore.
class CloudBackupScreen extends StatefulWidget {
  final String? customBackupDir;
  final String? customStickersDir;

  const CloudBackupScreen({
    super.key,
    this.customBackupDir,
    this.customStickersDir,
  });

  static Route<void> route({
    String? customBackupDir,
    String? customStickersDir,
  }) {
    return MaterialPageRoute<void>(
      builder: (_) => CloudBackupScreen(
        customBackupDir: customBackupDir,
        customStickersDir: customStickersDir,
      ),
    );
  }

  @override
  State<CloudBackupScreen> createState() => _CloudBackupScreenState();
}

class _CloudBackupScreenState extends State<CloudBackupScreen>
    with WidgetsBindingObserver {
  final _backupService = BackupRestoreService();
  final _packManager = StickerPackManager();
  final _prefs = AppPreferencesService();
  late final Listenable _listenable = Listenable.merge([_prefs, _packManager]);
  DateTime? _lastSeenBackupAt;

  bool _isLoading = false;
  bool _isExporting = false;
  bool _isRestoring = false;
  List<BackupMetadata> _localBackups = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastSeenBackupAt = _prefs.lastBackupAt;
    _prefs.addListener(_onPrefsChanged);
    _loadBackups();
  }

  @override
  void dispose() {
    _prefs.removeListener(_onPrefsChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onPrefsChanged() {
    if (_prefs.lastBackupAt != _lastSeenBackupAt) {
      _lastSeenBackupAt = _prefs.lastBackupAt;
      _loadBackups();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _packManager
          .flushDeferredAutoBackupIfReady(
            customBackupDir: widget.customBackupDir,
            customStickersDir: widget.customStickersDir,
          )
          .then((_) {
        if (mounted) _loadBackups();
      });
    }
  }

  String _formatDateTime(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
      'Jul', 'Agt', 'Sep', 'Okt', 'Nov', 'Des',
    ];
    final day = dt.day.toString().padLeft(2, '0');
    final month = months[dt.month - 1];
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return '$day $month ${dt.year}, $hour:$minute';
  }

  Future<void> _loadBackups() async {
    setState(() => _isLoading = true);
    try {
      final backups = await _backupService.getLocalBackups(
        customBackupDir: widget.customBackupDir,
      );
      if (mounted) {
        setState(() {
          _localBackups = backups;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleExportAll() async {
    if (_packManager.packs.isEmpty) {
      AppNotification.show(
        context,
        message: 'Belum ada paket stiker yang dibuat untuk diekspor.',
        isSuccess: false,
      );
      return;
    }

    setState(() => _isExporting = true);
    try {
      final metadata = await _backupService.exportBackupZip(
        customBackupDir: widget.customBackupDir,
        customStickersDir: widget.customStickersDir,
        isAutoBackup: false,
      );
      await _prefs.setBackupPreference(lastBackupAt: DateTime.now());
      await _loadBackups();
      if (mounted) {
        setState(() => _isExporting = false);
        AppNotification.show(
          context,
          message: metadata.publicDownloadPath != null
              ? '${metadata.packCount} paket disimpan ke Download/Sticko_Backups (${metadata.formattedFileSize}).'
              : '${metadata.packCount} paket (${metadata.stickerCount} stiker) diekspor (${metadata.formattedFileSize}).',
          isSuccess: true,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isExporting = false);
        AppNotification.show(
          context,
          message: 'Gagal mengekspor cadangan: $e',
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _handlePickAndImportFile() async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['zip', 'sticko'],
      );
      if (file == null || file.path == null) return;
      await _inspectAndConfirmRestore(file.path!);
    } catch (e) {
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Gagal memilih berkas cadangan: $e',
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _inspectAndConfirmRestore(String zipFilePath) async {
    final c = StickoColors.of(context);
    final inspection = await _backupService.inspectBackupZip(zipFilePath);
    if (!mounted) return;

    if (!inspection.isValid) {
      AppNotification.show(
        context,
        message: inspection.error ?? 'File cadangan tidak valid.',
        isSuccess: false,
      );
      return;
    }

    bool overwriteConflicts = true;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: c.surfaceContainerLowest,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: c.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Konfirmasi Pemulihan Stiker',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: c.onSurface,
                      ),
                    ),
                    Text(
                      '${inspection.packs.length} Paket • ${inspection.totalStickers} Stiker (${inspection.formattedFileSize})',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 12,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 160),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: inspection.packs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 6),
                        itemBuilder: (_, idx) {
                          final pack = inspection.packs[idx];
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.folder_zip_outlined,
                                  size: 18,
                                  color: c.onSurface,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    pack.name,
                                    style: GoogleFonts.plusJakartaSans(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: c.onSurface,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${pack.stickers.length} stiker',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 11.5,
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    if (inspection.existingConflicts.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              overwriteConflicts
                                  ? 'Timpa paket bernama sama'
                                  : 'Simpan sebagai salinan baru',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 12.5,
                                color: c.onSurface,
                              ),
                            ),
                          ),
                          StickoPillSwitch(
                            value: overwriteConflicts,
                            onChanged: (v) =>
                                setModalState(() => overwriteConflicts = v),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.of(modalCtx).pop(),
                            child: const Text('Batal'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: FilledButton(
                            onPressed: () {
                              Navigator.of(modalCtx).pop();
                              _performRestore(zipFilePath, overwriteConflicts);
                            },
                            child: const Text('Pulihkan Stiker'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _performRestore(
    String zipFilePath,
    bool overwriteConflicts,
  ) async {
    setState(() => _isRestoring = true);
    try {
      final result = await _backupService.restoreFromZip(
        zipFilePath: zipFilePath,
        overwriteConflicts: overwriteConflicts,
        customStickersDir: widget.customStickersDir,
      );
      if (mounted) setState(() => _isRestoring = false);
      if (result.success) {
        if (mounted) {
          AppNotification.show(
            context,
            message:
                'Berhasil memulihkan ${result.restoredPacksCount} paket (${result.restoredStickersCount} stiker)!',
            isSuccess: true,
          );
        }
        await _loadBackups();
      } else if (mounted) {
        AppNotification.show(
          context,
          message: result.error ?? 'Gagal memulihkan arsip.',
          isSuccess: false,
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isRestoring = false);
        AppNotification.show(
          context,
          message: 'Gagal memulihkan: $e',
          isSuccess: false,
        );
      }
    }
  }

  Future<void> _confirmDeleteBackup(BackupMetadata metadata) async {
    final c = StickoColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus File Cadangan?'),
        content: Text(
          'Hapus arsip "${metadata.fileName}"? Koleksi stiker aktif Anda tidak akan terhapus.',
        ),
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
    if (confirmed == true) {
      await _backupService.deleteBackup(metadata.filePath);
      if (mounted) {
        AppNotification.show(
          context,
          message: 'Arsip cadangan dihapus.',
          isSuccess: true,
        );
        await _loadBackups();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = StickoColors.of(context);

    return ListenableBuilder(
      listenable: _listenable,
      builder: (context, _) {
        final hasDeferredWifi = _packManager.hasDeferredWifiBackup;
        final lastBackupAt = _prefs.lastBackupAt;
        final autoBackups =
            _localBackups.where((b) => b.isAutoBackup).toList();
        final manualBackups =
            _localBackups.where((b) => !b.isAutoBackup).toList();
        return Scaffold(
          backgroundColor: c.surface,
          body: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    const StickoSubPageHeader(
                      title: 'Backup & Cloud',
                      subtitle: 'Cadangan & arsip ZIP lokal',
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
                          // 0. Status Cadangan Banner
                          Container(
                            key: const Key('backup_status_banner'),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: c.surfaceContainerLowest,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: c.outlineVariant.withAlpha(80),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: hasDeferredWifi
                                        ? c.tertiaryFixed
                                        : _prefs.autoBackupEnabled
                                            ? c.secondaryFixed
                                            : c.surfaceContainerHigh,
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Icon(
                                    hasDeferredWifi
                                        ? Icons.wifi_off_rounded
                                        : _prefs.autoBackupEnabled
                                            ? Icons.cloud_done_outlined
                                            : Icons.inventory_2_outlined,
                                    size: 18,
                                    color: hasDeferredWifi
                                        ? c.onTertiaryFixed
                                        : _prefs.autoBackupEnabled
                                            ? c.onSecondaryFixed
                                            : c.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        hasDeferredWifi
                                            ? 'Menunggu Koneksi Wi-Fi'
                                            : _prefs.autoBackupEnabled
                                                ? 'Cadangan Lokal Otomatis Aktif'
                                                : 'Mode Cadangan Manual',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: c.onSurface,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        lastBackupAt != null
                                            ? 'Terakhir dicadangkan: ${_formatDateTime(lastBackupAt)}'
                                            : 'Belum ada cadangan otomatis tersimpan',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 11.5,
                                          color: c.onSurfaceVariant,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Arsip ZIP tersimpan di perangkat (Download/Sticko_Backups) dan siap diunggah ke Google Drive atau cloud pilihanmu.',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 11,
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
                          const SizedBox(height: 18),

                          // 1. Pengaturan Sinkronisasi / Cadangan Otomatis
                          Text(
                            'Pengaturan Sinkronisasi',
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
                                  switchKey: const Key('backup_auto_switch'),
                                  icon: Icons.cloud_upload_outlined,
                                  title: 'Cadangkan Otomatis',
                                  subtitle:
                                      'Buat salinan ZIP lokal otomatis tiap kali paket diubah',
                                  value: _prefs.autoBackupEnabled,
                                  onChanged: (val) async {
                                    await _prefs.setBackupPreference(
                                      autoBackup: val,
                                    );
                                    if (!val) {
                                      if (context.mounted) {
                                        AppNotification.show(
                                          context,
                                          message: 'Cadangan otomatis dimatikan',
                                          isSuccess: true,
                                        );
                                      }
                                      return;
                                    }

                                    final result = await _packManager
                                        .runAutoBackupNow(
                                      customBackupDir: widget.customBackupDir,
                                      customStickersDir:
                                          widget.customStickersDir,
                                    );
                                    await _loadBackups();
                                    if (!context.mounted) return;

                                    switch (result.status) {
                                      case AutoBackupRunStatus.completed:
                                        AppNotification.show(
                                          context,
                                          message:
                                              'Cadangan otomatis aktif & arsip terbaru berhasil dibuat.',
                                          isSuccess: true,
                                        );
                                        break;
                                      case AutoBackupRunStatus
                                            .skippedWifiRequired:
                                        AppNotification.show(
                                          context,
                                          message:
                                              'Cadangan otomatis aktif — menunggu koneksi Wi-Fi.',
                                          isSuccess: true,
                                        );
                                        break;
                                      case AutoBackupRunStatus.skippedEmpty:
                                      case AutoBackupRunStatus.skippedDisabled:
                                        AppNotification.show(
                                          context,
                                          message:
                                              'Cadangan lokal otomatis diaktifkan.',
                                          isSuccess: true,
                                        );
                                        break;
                                      case AutoBackupRunStatus.failed:
                                        AppNotification.show(
                                          context,
                                          message:
                                              'Cadangan otomatis aktif, tetapi salinan awal gagal dibuat.',
                                          isSuccess: false,
                                        );
                                        break;
                                    }
                                  },
                                ),
                                const StickoDivider(),
                                StickoSwitchRow(
                                  switchKey: const Key('backup_wifi_switch'),
                                  icon: Icons.wifi_rounded,
                                  title: 'Hanya via Wi-Fi',
                                  subtitle:
                                      'Tunda cadangan otomatis saat tidak terhubung Wi-Fi',
                                  value: _prefs.backupWifiOnly,
                                  onChanged: (val) async {
                                    await _prefs.setBackupPreference(
                                      wifiOnly: val,
                                    );
                                    AutoBackupRunResult? flushed;
                                    if (!val && _prefs.autoBackupEnabled) {
                                      flushed = await _packManager
                                          .flushDeferredAutoBackupIfReady(
                                        customBackupDir: widget.customBackupDir,
                                        customStickersDir:
                                            widget.customStickersDir,
                                      );
                                      if (flushed?.didSave == true) {
                                        await _loadBackups();
                                      }
                                    }
                                    if (context.mounted) {
                                      AppNotification.show(
                                        context,
                                        message: flushed?.didSave == true
                                            ? 'Cadangan tertunda berhasil disimpan.'
                                            : val
                                                ? 'Cadangan otomatis hanya berjalan saat terhubung Wi-Fi'
                                                : 'Cadangan otomatis berjalan tanpa syarat Wi-Fi',
                                        isSuccess: true,
                                      );
                                    }
                                  },
                                ),
                                const StickoDivider(),
                                StickoSwitchRow(
                                  switchKey: const Key('backup_history_switch'),
                                  icon: Icons.history_rounded,
                                  title: 'Riwayat Versi Paket',
                                  subtitle:
                                      'Batasi maks. 5 revisi pada arsip lokal',
                                  value: _prefs.backupVersionHistory,
                                  onChanged: (val) async {
                                    await _prefs.setBackupPreference(
                                      versionHistory: val,
                                    );
                                    if (val) {
                                      await _backupService.pruneLocalBackups(
                                        keepCount: 5,
                                        customBackupDir: widget.customBackupDir,
                                        manualOnly: true,
                                      );
                                      await _loadBackups();
                                    }
                                    if (context.mounted) {
                                      AppNotification.show(
                                        context,
                                        message: val
                                            ? 'Riwayat maks. 5 arsip lokal aktif'
                                            : 'Riwayat versi dimatikan',
                                        isSuccess: true,
                                      );
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 22),

                          // 2. Pemulihan & Arsip
                          Text(
                            'Pemulihan & Arsip',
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
                                StickoMenuRow(
                                  key: const Key('backup_restore_zip_row'),
                                  icon: Icons.cloud_download_outlined,
                                  title: 'Pulihkan dari Arsip',
                                  subtitle:
                                      'Impor berkas cadangan .zip / .sticko',
                                  onTap: _handlePickAndImportFile,
                                ),
                                const StickoDivider(),
                                StickoMenuRow(
                                  key: const Key('backup_export_zip_row'),
                                  icon: Icons.folder_zip_outlined,
                                  title: 'Ekspor Arsip Cadangan',
                                  subtitle:
                                      'Simpan seluruh paket stiker ke ZIP lokal',
                                  onTap: _handleExportAll,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 22),

                          // 3. Riwayat Arsip (Otomatis & Lokal)
                          Row(
                            key: const Key('backup_history_header'),
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Riwayat Arsip (${_localBackups.length})',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: c.onSurface,
                                ),
                              ),
                              if (_isLoading)
                                const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // Sub-bagian: Otomatis (hanya 1 arsip terbaru, tanpa jumlah)
                          Text(
                            'Otomatis',
                            key: const Key('backup_auto_list_section'),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Divider(
                            height: 1,
                            thickness: 1,
                            color: c.outlineVariant.withAlpha(90),
                          ),
                          if (autoBackups.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            StickoCard(
                              showShadow: false,
                              child: _buildBackupRow(autoBackups.first, c),
                            ),
                          ],
                          const SizedBox(height: 18),

                          // Sub-bagian: Lokal (Ekspor Manual & Lainnya)
                          Text(
                            'Lokal (${manualBackups.length})',
                            key: const Key('backup_manual_list_section'),
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Divider(
                            height: 1,
                            thickness: 1,
                            color: c.outlineVariant.withAlpha(90),
                          ),
                          const SizedBox(height: 10),
                          if (manualBackups.isEmpty)
                            StickoCard(
                              showShadow: false,
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                'Belum ada file arsip lokal. Ketuk "Ekspor Arsip Cadangan" di atas untuk membuat salinan ZIP manual.',
                                style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12.5,
                                  color: c.onSurfaceVariant,
                                  height: 1.45,
                                ),
                              ),
                            )
                          else
                            StickoCard(
                              showShadow: false,
                              child: Column(
                                children: [
                                  for (int i = 0;
                                      i < manualBackups.length;
                                      i++) ...[
                                    _buildBackupRow(manualBackups[i], c),
                                    if (i < manualBackups.length - 1)
                                      const StickoDivider(),
                                  ],
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_isExporting || _isRestoring)
                  Container(
                    color: Colors.black.withAlpha(110),
                    child: Center(
                      child: StickoCard(
                        showShadow: false,
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: c.primary),
                            const SizedBox(height: 14),
                            Text(
                              _isExporting
                                  ? 'Mengekspor Arsip ZIP...'
                                  : 'Memulihkan Stiker...',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: c.onSurface,
                              ),
                            ),
                          ],
                        ),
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

  Widget _buildBackupRow(BackupMetadata item, StickoColors c) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: c.surfaceContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.archive_outlined, size: 19, color: c.onSurface),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.fileName,
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: c.onSurface,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.packCount} paket • ${item.stickerCount} stiker • ${item.formattedFileSize} • ${item.formattedDate}',
                  style: GoogleFonts.plusJakartaSans(
                    fontSize: 11,
                    color: c.onSurfaceVariant,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Pulihkan',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: Icon(Icons.restore_rounded, size: 19, color: c.onSurface),
            onPressed: () => _inspectAndConfirmRestore(item.filePath),
          ),
          IconButton(
            tooltip: 'Buka',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: Icon(
              Icons.open_in_new_rounded,
              size: 18,
              color: c.onSurfaceVariant,
            ),
            onPressed: () => OpenFilex.open(item.filePath),
          ),
          IconButton(
            tooltip: 'Hapus',
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.all(6),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            icon: Icon(Icons.delete_outline_rounded, size: 18, color: c.error),
            onPressed: () => _confirmDeleteBackup(item),
          ),
        ],
      ),
    );
  }
}
