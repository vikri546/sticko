package com.pkri.sticko

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.util.Log
import java.util.Calendar

/**
 * Handles multi-channel Android status bar notifications (content/creator packs,
 * developer picks, weekly recommendations, backup/export status) and schedules
 * weekly recommendation reminders via AlarmManager while respecting quiet hours (22:00–07:00).
 */
class WeeklyPackNotificationReceiver : BroadcastReceiver() {

    companion object {
        private const val TAG = "StickoNotifications"
        private const val PREFS_NAME = "sticko_notification_prefs"
        private const val KEY_WEEKLY_ENABLED = "weekly_enabled"
        private const val KEY_QUIET_HOURS_ENABLED = "quiet_hours_enabled"

        const val ACTION_WEEKLY_PACK_REMINDER = "com.pkri.sticko.ACTION_WEEKLY_PACK_REMINDER"
        const val ACTION_CANCEL_PACK_DOWNLOAD = "com.pkri.sticko.ACTION_CANCEL_PACK_DOWNLOAD"
        const val EXTRA_PACK_ID = "pack_id"
        const val EXTRA_NOTIFICATION_ID = "notification_id"

        const val UPDATE_CHANNEL_ID = "sticko_apk_updates"
        const val CONTENT_CHANNEL_ID = "sticko_content_packs"
        const val BACKUP_CHANNEL_ID = "sticko_backup_export"
        const val CHATBOT_CHANNEL_ID = "sticko_termux_chatbot"
        // v2 channel upgrades importance from LOW (hidden from status bar on Android 11+)
        // to DEFAULT (always visible in status bar & shade, silent on progress ticks).
        const val PACK_DOWNLOAD_CHANNEL_ID = "sticko_pack_downloads_v2"
        private const val LEGACY_PACK_DOWNLOAD_CHANNEL_ID = "sticko_pack_downloads"

        @Volatile
        var onCancelPackDownloadListener: ((String) -> Unit)? = null

        fun notificationIdForPackDownload(packId: String): Int {
            return 2100 + (packId.hashCode() and 0x0FFF)
        }

        // Versioned channel IDs ensure Android 8+ applies the system notification sound
        // even on devices that previously registered older silent/default channels.
        private const val SOUND_SUFFIX = "_sound"

        fun resolveChannelId(logicalChannelId: String): String {
            val safeBase = when (logicalChannelId) {
                UPDATE_CHANNEL_ID, CONTENT_CHANNEL_ID, BACKUP_CHANNEL_ID, CHATBOT_CHANNEL_ID ->
                    logicalChannelId
                else -> CONTENT_CHANNEL_ID
            }
            return "$safeBase$SOUND_SUFFIX"
        }

        fun getDefaultNotificationSoundUri(): Uri {
            return RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
        }

        private const val WEEKLY_ALARM_REQUEST_CODE = 2033
        private const val WEEKLY_NOTIFICATION_ID = 2033
        private const val SEVEN_DAYS_MS = 7L * 24L * 60L * 60L * 1000L

        fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return

            // Remove legacy pre-sound & low-importance channel IDs so Android Settings stays clean
            for (legacyId in listOf(
                UPDATE_CHANNEL_ID,
                CONTENT_CHANNEL_ID,
                BACKUP_CHANNEL_ID,
                CHATBOT_CHANNEL_ID,
                LEGACY_PACK_DOWNLOAD_CHANNEL_ID
            )) {
                try {
                    nm.deleteNotificationChannel(legacyId)
                } catch (_: Exception) {
                }
            }

            val defaultSoundUri = getDefaultNotificationSoundUri()
            val audioAttrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()

            val updateChannel = NotificationChannel(
                resolveChannelId(UPDATE_CHANNEL_ID),
                "Pembaruan Aplikasi Sticko",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Notifikasi bilah status pembaruan APK Sticko"
                setShowBadge(true)
                enableLights(true)
                enableVibration(true)
                setSound(defaultSoundUri, audioAttrs)
            }

            val contentChannel = NotificationChannel(
                resolveChannelId(CONTENT_CHANNEL_ID),
                "Konten & Paket Stiker",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Paket baru kreator, pilihan developer, dan rekomendasi mingguan"
                setShowBadge(true)
                enableVibration(true)
                setSound(defaultSoundUri, audioAttrs)
            }

            val backupChannel = NotificationChannel(
                resolveChannelId(BACKUP_CHANNEL_ID),
                "Status Backup & Ekspor",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Kabar arsip cadangan ZIP lokal, pemulihan, dan ekspor ke WhatsApp"
                setShowBadge(false)
                enableVibration(true)
                setSound(defaultSoundUri, audioAttrs)
            }

            val chatbotChannel = NotificationChannel(
                resolveChannelId(CHATBOT_CHANNEL_ID),
                "Status Termux Chatbot WA",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Deteksi otomatis koneksi dan aksi sistem Termux Chatbot WhatsApp"
                setShowBadge(false)
                enableVibration(true)
                setSound(defaultSoundUri, audioAttrs)
            }

            // Silent DEFAULT-importance channel so the status bar icon & download progress
            // bar ALWAYS appear visibly on Android 11-16 (IMPORTANCE_LOW hides status bar icons),
            // while remaining silent on every percentage tick.
            val packDownloadChannel = NotificationChannel(
                PACK_DOWNLOAD_CHANNEL_ID,
                "Unduhan Paket Stiker",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Progres unduhan paket stiker developer Sticko"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }

            nm.createNotificationChannels(
                listOf(
                    updateChannel,
                    contentChannel,
                    backupChannel,
                    chatbotChannel,
                    packDownloadChannel
                )
            )
        }

        fun getStatusBarIconRes(context: Context): Int {
            // Static R.drawable reference guarantees R8 resource shrinking keeps the
            // monochrome Sticko status bar icon in release APKs.
            return R.drawable.ic_stat_sticko
        }

        fun getSelectedAppLargeIcon(context: Context): Bitmap? {
            val variant = AppIconManager.getCurrentVariant(context)
            val mipmapRes = if (variant == "modern") {
                R.mipmap.ic_launcher_v2
            } else {
                R.mipmap.ic_launcher
            }
            return try {
                BitmapFactory.decodeResource(context.resources, mipmapRes)
            } catch (_: Exception) {
                null
            }
        }

        fun showCategoryNotification(
            context: Context,
            channelId: String,
            notificationId: Int,
            title: String,
            body: String,
            action: String = "OPEN_BERANDA",
            packId: String? = null
        ) {
            val appCtx = context.applicationContext
            val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            ensureChannels(appCtx)

            val safeChannelId = resolveChannelId(channelId)

            val launchIntent = Intent(appCtx, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("action", action)
                if (!packId.isNullOrEmpty()) {
                    putExtra("pack_id", packId)
                }
            }

            val pendingIntent = PendingIntent.getActivity(
                appCtx,
                notificationId,
                launchIntent,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
            )

            val smallIcon = getStatusBarIconRes(appCtx)
            val largeIcon = getSelectedAppLargeIcon(appCtx)

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(appCtx, safeChannelId)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(appCtx)
            }

            builder.setContentTitle(title)
                .setContentText(body)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setSmallIcon(smallIcon)
                .setContentIntent(pendingIntent)
                .setAutoCancel(true)
                .setOngoing(false)
                .setOnlyAlertOnce(false)

            if (largeIcon != null) {
                builder.setLargeIcon(largeIcon)
            }

            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                @Suppress("DEPRECATION")
                builder.setSound(getDefaultNotificationSoundUri())
                @Suppress("DEPRECATION")
                builder.setDefaults(Notification.DEFAULT_SOUND or Notification.DEFAULT_VIBRATE)
                @Suppress("DEPRECATION")
                builder.setPriority(
                    if (channelId == CHATBOT_CHANNEL_ID || channelId == UPDATE_CHANNEL_ID) {
                        Notification.PRIORITY_HIGH
                    } else {
                        Notification.PRIORITY_DEFAULT
                    }
                )
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                builder.setVisibility(Notification.VISIBILITY_PUBLIC)
            }

            nm.notify(notificationId, builder.build())
        }

        fun showPackDownloadProgress(
            context: Context,
            packId: String,
            packName: String,
            progress: Int,
            max: Int = 100
        ) {
            val appCtx = context.applicationContext
            val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            ensureChannels(appCtx)

            val safeMax = if (max > 0) max else 100
            val clampedProgress = progress.coerceIn(0, safeMax)
            val notificationId = notificationIdForPackDownload(packId)

            val launchIntent = Intent(appCtx, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra("action", "OPEN_PACK")
                putExtra("pack_id", packId)
            }
            val contentPendingIntent = PendingIntent.getActivity(
                appCtx,
                notificationId,
                launchIntent,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
            )

            val cancelIntent = Intent(appCtx, WeeklyPackNotificationReceiver::class.java).apply {
                action = ACTION_CANCEL_PACK_DOWNLOAD
                putExtra(EXTRA_PACK_ID, packId)
                putExtra(EXTRA_NOTIFICATION_ID, notificationId)
            }
            val cancelPendingIntent = PendingIntent.getBroadcast(
                appCtx,
                notificationId + 10000,
                cancelIntent,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
            )

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(appCtx, PACK_DOWNLOAD_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(appCtx)
            }

            val largeIcon = getSelectedAppLargeIcon(appCtx)
            builder.setContentTitle("Mengunduh $packName")
                .setContentText("$clampedProgress% selesai")
                .setSmallIcon(getStatusBarIconRes(appCtx))
                .setContentIntent(contentPendingIntent)
                .setProgress(safeMax, clampedProgress, false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setAutoCancel(false)

            if (largeIcon != null) {
                builder.setLargeIcon(largeIcon)
            }

            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                @Suppress("DEPRECATION")
                builder.setPriority(Notification.PRIORITY_DEFAULT)
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                builder.setSubText("$clampedProgress%")
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                builder.setCategory(Notification.CATEGORY_PROGRESS)
                builder.setVisibility(Notification.VISIBILITY_PUBLIC)
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val cancelAction = Notification.Action.Builder(
                    Icon.createWithResource(appCtx, android.R.drawable.ic_menu_close_clear_cancel),
                    "Batal",
                    cancelPendingIntent
                ).build()
                builder.addAction(cancelAction)
            } else {
                @Suppress("DEPRECATION")
                builder.addAction(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "Batal",
                    cancelPendingIntent
                )
            }

            nm.notify(notificationId, builder.build())
        }

        fun showPackDownloadComplete(
            context: Context,
            packId: String,
            packName: String,
            stickerCount: Int
        ) {
            val appCtx = context.applicationContext
            val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            val progressNotificationId = notificationIdForPackDownload(packId)
            nm.cancel(progressNotificationId)

            val countLabel = if (stickerCount > 0) "$stickerCount stiker" else "Paket stiker"
            showCategoryNotification(
                context = appCtx,
                channelId = CONTENT_CHANNEL_ID,
                notificationId = progressNotificationId + 20000,
                title = "$packName Selesai Diunduh",
                body = "$countLabel siap digunakan dan dipasang ke WhatsApp.",
                action = "OPEN_PACK",
                packId = packId
            )
        }

        fun cancelPackDownloadNotification(context: Context, packId: String) {
            val appCtx = context.applicationContext
            val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return
            nm.cancel(notificationIdForPackDownload(packId))
        }

        fun syncWeeklySchedule(
            context: Context,
            enabled: Boolean,
            quietHoursEnabled: Boolean
        ) {
            val appCtx = context.applicationContext
            appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_WEEKLY_ENABLED, enabled)
                .putBoolean(KEY_QUIET_HOURS_ENABLED, quietHoursEnabled)
                .apply()

            val alarmManager = appCtx.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                ?: return
            val pi = buildWeeklyAlarmIntent(appCtx)
            alarmManager.cancel(pi)

            if (!enabled) {
                Log.d(TAG, "Weekly recommendation reminder cancelled")
                return
            }

            // Next weekly trigger 7 days from now at 10:00 local time (outside quiet hours)
            val triggerCal = Calendar.getInstance().apply {
                add(Calendar.DAY_OF_YEAR, 7)
                set(Calendar.HOUR_OF_DAY, 10)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }

            try {
                alarmManager.setInexactRepeating(
                    AlarmManager.RTC_WAKEUP,
                    triggerCal.timeInMillis,
                    SEVEN_DAYS_MS,
                    pi
                )
                Log.d(TAG, "Weekly recommendation reminder scheduled for ${triggerCal.time}")
            } catch (e: Exception) {
                Log.w(TAG, "Failed to schedule weekly reminder alarm", e)
            }
        }

        private fun buildWeeklyAlarmIntent(context: Context): PendingIntent {
            val intent = Intent(context, WeeklyPackNotificationReceiver::class.java).apply {
                action = ACTION_WEEKLY_PACK_REMINDER
            }
            return PendingIntent.getBroadcast(
                context,
                WEEKLY_ALARM_REQUEST_CODE,
                intent,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
            )
        }

        private fun isInQuietHoursNow(): Boolean {
            val hour = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
            return hour >= 22 || hour < 7
        }
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val weeklyEnabled = prefs.getBoolean(KEY_WEEKLY_ENABLED, true)
        val quietHours = prefs.getBoolean(KEY_QUIET_HOURS_ENABLED, false)

        when (action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED -> {
                BackgroundUpdateCheckJobService.schedulePeriodicCheck(
                    context = context,
                    triggerSoonOnNetwork = true
                )
                if (weeklyEnabled) {
                    syncWeeklySchedule(context, enabled = true, quietHoursEnabled = quietHours)
                }
            }

            ACTION_CANCEL_PACK_DOWNLOAD -> {
                val packId = intent.getStringExtra(EXTRA_PACK_ID)?.trim().orEmpty()
                val notifId = intent.getIntExtra(
                    EXTRA_NOTIFICATION_ID,
                    if (packId.isNotEmpty()) notificationIdForPackDownload(packId) else -1
                )
                if (notifId > 0) {
                    val nm = context.applicationContext
                        .getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                    nm?.cancel(notifId)
                }
                if (packId.isNotEmpty()) {
                    Log.i(TAG, "User cancelled developer pack download from status bar: $packId")
                    onCancelPackDownloadListener?.invoke(packId)
                }
            }

            ACTION_WEEKLY_PACK_REMINDER -> {
                if (!weeklyEnabled) return
                if (quietHours && isInQuietHoursNow()) {
                    Log.d(TAG, "Skipped weekly notification during quiet hours (22:00–07:00)")
                    return
                }
                showCategoryNotification(
                    context = context,
                    channelId = CONTENT_CHANNEL_ID,
                    notificationId = WEEKLY_NOTIFICATION_ID,
                    title = "Paket Stiker Mingguan di Sticko",
                    body = "Lihat rekomendasi stiker populer minggu ini atau buat paket baru untuk WhatsApp!",
                    action = "OPEN_BERANDA"
                )
            }
        }
    }
}
