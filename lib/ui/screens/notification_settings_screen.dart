import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:sticker_flutter/services/app_preferences_service.dart';
import 'package:sticker_flutter/services/app_update_notification_service.dart';
import 'package:sticker_flutter/ui/theme/sticko_theme.dart';
import 'package:sticker_flutter/ui/widgets/app_notification.dart';

/// Notification preferences screen matching `notifikasi_polos_stickers/code.html`.
class NotificationSettingsScreen extends StatelessWidget {
  const NotificationSettingsScreen({super.key});

  static Route<void> route() {
    return MaterialPageRoute<void>(
      builder: (_) => const NotificationSettingsScreen(),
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
                  title: 'Notifikasi',
                  subtitle: 'Atur notifikasi aplikasi',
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
                      // 1. Konten & Kreator
                      Text(
                        'Konten & Kreator',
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
                              switchKey:
                                  const Key('notif_creator_packs_switch'),
                              icon: Icons.palette_outlined,
                              title: 'Paket Baru Kreator',
                              subtitle: 'Notifikasi bilah status saat paket kreator dibuat',
                              value: prefs.notifCreatorPacks,
                              onChanged: (val) async {
                                if (val) {
                                  await AppUpdateNotificationService()
                                      .ensurePermissionGranted();
                                }
                                await prefs.setNotificationPreference(
                                  creatorPacks: val,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Notifikasi paket kreator aktif'
                                        : 'Notifikasi paket kreator dimatikan',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            StickoSwitchRow(
                              switchKey:
                                  const Key('notif_developer_picks_switch'),
                              icon: Icons.verified_outlined,
                              title: 'Pilihan Developer',
                              subtitle: 'Notifikasi bilah status kurasi paket tim Sticko',
                              value: prefs.notifDeveloperPicks,
                              onChanged: (val) async {
                                if (val) {
                                  await AppUpdateNotificationService()
                                      .ensurePermissionGranted();
                                }
                                await prefs.setNotificationPreference(
                                  developerPicks: val,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Pilihan developer aktif'
                                        : 'Pilihan developer dimatikan',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            StickoSwitchRow(
                              switchKey: const Key('notif_weekly_packs_switch'),
                              icon: Icons.auto_awesome_outlined,
                              title: 'Paket Baru Mingguan',
                              subtitle: 'Pengingat bilah status stiker populer tiap minggu',
                              value: prefs.notifWeeklyPacks,
                              onChanged: (val) async {
                                if (val) {
                                  await AppUpdateNotificationService()
                                      .ensurePermissionGranted();
                                }
                                await prefs.setNotificationPreference(
                                  weeklyPacks: val,
                                );
                                await AppUpdateNotificationService()
                                    .syncWeeklyNotificationSchedule(
                                  enabled: val,
                                  quietHoursEnabled: prefs.quietHoursEnabled,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Pengingat paket mingguan aktif'
                                        : 'Paket mingguan dimatikan',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      // 2. Aplikasi & Sistem
                      Text(
                        'Aplikasi & Sistem',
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
                              switchKey: const Key('notif_apk_updates_switch'),
                              icon: Icons.system_update_outlined,
                              title: 'Pembaruan Versi APK',
                              subtitle: 'Info rilis versi baru & perbaikan bug',
                              value: prefs.notifApkUpdates,
                              onChanged: (val) async {
                                if (val) {
                                  await AppUpdateNotificationService()
                                      .ensurePermissionGranted();
                                }
                                await prefs.setNotificationPreference(
                                  apkUpdates: val,
                                );
                                await AppUpdateNotificationService()
                                    .syncBackgroundMonitors(
                                  apkUpdatesEnabled: val,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Info versi APK aktif'
                                        : 'Info versi APK dimatikan',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            StickoSwitchRow(
                              switchKey:
                                  const Key('notif_backup_export_switch'),
                              icon: Icons.cloud_done_outlined,
                              title: 'Status Backup & Ekspor',
                              subtitle: 'Notifikasi bilah status arsip lokal & ekspor WA',
                              value: prefs.notifBackupExport,
                              onChanged: (val) async {
                                if (val) {
                                  await AppUpdateNotificationService()
                                      .ensurePermissionGranted();
                                }
                                await prefs.setNotificationPreference(
                                  backupExport: val,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Status backup & ekspor aktif'
                                        : 'Status backup & ekspor dimatikan',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            StickoSwitchRow(
                              switchKey:
                                  const Key('notif_termux_chatbot_switch'),
                              icon: Icons.smart_toy_outlined,
                              title: 'Status Termux Chatbot WA',
                              subtitle:
                                  'Notifikasi otomatis koneksi & aksi chatbot WA Termux',
                              value: prefs.notifTermuxChatbot,
                              onChanged: (val) async {
                                if (val) {
                                  await AppUpdateNotificationService()
                                      .ensurePermissionGranted();
                                }
                                await prefs.setNotificationPreference(
                                  termuxChatbot: val,
                                );
                                await AppUpdateNotificationService()
                                    .syncBackgroundMonitors(
                                  termuxChatbotEnabled: val,
                                );
                                if (context.mounted) {
                                  AppNotification.show(
                                    context,
                                    message: val
                                        ? 'Notifikasi Termux Chatbot WA aktif'
                                        : 'Notifikasi Termux Chatbot WA dimatikan',
                                    isSuccess: true,
                                  );
                                }
                              },
                            ),
                            const StickoDivider(),
                            Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: () {
                                  AppNotification.show(
                                    context,
                                    message:
                                        'Acara & Komunitas sedang dalam pengembangan',
                                    isSuccess: false,
                                  );
                                },
                                child: Opacity(
                                  opacity: 0.6,
                                  child: StickoSwitchRow(
                                    switchKey: const Key(
                                      'notif_community_events_switch',
                                    ),
                                    icon: Icons.campaign_outlined,
                                    title: 'Acara & Komunitas',
                                    subtitle:
                                        'Sedang dalam pengembangan • Belum tersedia',
                                    value: false,
                                    onChanged: (_) {
                                      AppNotification.show(
                                        context,
                                        message:
                                            'Acara & Komunitas sedang dalam pengembangan',
                                        isSuccess: false,
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 22),

                      // 3. Preferensi Waktu
                      Text(
                        'Preferensi Waktu',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: c.onSurface,
                        ),
                      ),
                      const SizedBox(height: 10),
                      StickoCard(
                        showShadow: false,
                        child: StickoSwitchRow(
                          switchKey: const Key('notif_quiet_hours_switch'),
                          icon: Icons.bedtime_outlined,
                          title: 'Mode Hening Malam',
                          subtitle: 'Jangan ganggu pukul 22.00 – 07.00',
                          value: prefs.quietHoursEnabled,
                          onChanged: (val) async {
                            await prefs.setNotificationPreference(
                              quietHours: val,
                            );
                            await AppUpdateNotificationService()
                                .syncWeeklyNotificationSchedule(
                              enabled: prefs.notifWeeklyPacks,
                              quietHoursEnabled: val,
                            );
                            await AppUpdateNotificationService()
                                .syncBackgroundMonitors(
                              quietHoursEnabled: val,
                            );
                            if (context.mounted) {
                              AppNotification.show(
                                context,
                                message: val
                                    ? 'Mode hening malam aktif'
                                    : 'Mode hening malam dimatikan',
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
}
