package com.pkri.sticko

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Native Android [JobService] that periodically checks Sticko's remote `version.json`
 * in the background whenever Mobile Data or Wi-Fi is active (`NETWORK_TYPE_ANY`),
 * posting a status bar update notification automatically even when the app is closed.
 */
class BackgroundUpdateCheckJobService : JobService() {

    companion object {
        private const val TAG = "StickoBgUpdate"
        private const val VERSION_CHECK_URL =
            "https://raw.githubusercontent.com/vikri546/sticko/main/version.json"
        private const val PREFS_NAME = "sticko_bg_update_prefs"
        private const val KEY_LAST_NOTIFIED_VERSION = "last_notified_version"

        private const val JOB_ID_PERIODIC = 4091
        private const val JOB_ID_ON_NETWORK = 4092
        private const val UPDATE_NOTIFICATION_ID = 1001
        private const val CHECK_INTERVAL_MS = 3L * 60L * 60L * 1000L // 3 hours
        private const val CHECK_FLEX_MS = 30L * 60L * 1000L // 30 minutes flex
        private const val BOOT_DELAY_MS = 2L * 60L * 1000L // 2 minutes after boot/connect

        /**
         * Ensures the periodic background update check is scheduled with Android's
         * [JobScheduler] (requires any active network, survives device reboots).
         */
        fun schedulePeriodicCheck(context: Context, triggerSoonOnNetwork: Boolean = false) {
            val appCtx = context.applicationContext
            val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
                ?: return
            val serviceComponent = ComponentName(appCtx, BackgroundUpdateCheckJobService::class.java)

            val alreadyScheduled = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                scheduler.getPendingJob(JOB_ID_PERIODIC) != null
            } else {
                scheduler.allPendingJobs.any { it.id == JOB_ID_PERIODIC }
            }

            if (!alreadyScheduled) {
                val periodicBuilder = JobInfo.Builder(JOB_ID_PERIODIC, serviceComponent)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPersisted(true)

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    periodicBuilder.setPeriodic(CHECK_INTERVAL_MS, CHECK_FLEX_MS)
                } else {
                    periodicBuilder.setPeriodic(CHECK_INTERVAL_MS)
                }

                try {
                    val res = scheduler.schedule(periodicBuilder.build())
                    Log.i(TAG, "Scheduled periodic background update job (result=$res)")
                } catch (e: Exception) {
                    Log.w(TAG, "Failed to schedule periodic background update job", e)
                }
            }

            if (triggerSoonOnNetwork) {
                val oneShotBuilder = JobInfo.Builder(JOB_ID_ON_NETWORK, serviceComponent)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setMinimumLatency(BOOT_DELAY_MS)
                    .setOverrideDeadline(CHECK_INTERVAL_MS)
                try {
                    scheduler.schedule(oneShotBuilder.build())
                } catch (e: Exception) {
                    Log.w(TAG, "Failed to schedule network-ready update check job", e)
                }
            }
        }

        /**
         * Compare semantic versions with optional `+buildCode` (e.g. `1.0.9+10` vs `2.0.1+11`).
         * Returns `true` strictly when [current] is older than [latest].
         */
        internal fun isVersionOlder(current: String, latest: String): Boolean {
            fun parse(raw: String): Pair<List<Int>, Int> {
                val cleaned = raw.trim().removePrefix("v").removePrefix("V")
                val plusIdx = cleaned.indexOf('+')
                val semverPart = if (plusIdx >= 0) cleaned.substring(0, plusIdx) else cleaned
                val buildPart = if (plusIdx >= 0) {
                    cleaned.substring(plusIdx + 1).trim().toIntOrNull() ?: 0
                } else {
                    0
                }
                val nums = semverPart.split('.').map { it.trim().toIntOrNull() ?: 0 }
                return Pair(nums, buildPart)
            }

            val (curNums, curBuild) = parse(current)
            val (latNums, latBuild) = parse(latest)
            val maxLen = maxOf(curNums.size, latNums.size)
            for (i in 0 until maxLen) {
                val c = curNums.getOrElse(i) { 0 }
                val l = latNums.getOrElse(i) { 0 }
                if (c < l) return true
                if (c > l) return false
            }
            return curBuild < latBuild
        }
    }

    private val isCancelled = AtomicBoolean(false)
    private var workerThread: Thread? = null

    override fun onStartJob(params: JobParameters?): Boolean {
        isCancelled.set(false)
        workerThread = Thread {
            try {
                if (!isCancelled.get()) {
                    performUpdateCheck()
                }
            } catch (e: Exception) {
                Log.w(TAG, "Background update check failed", e)
            } finally {
                jobFinished(params, false)
            }
        }.apply {
            name = "StickoBgUpdateCheck"
            start()
        }
        return true // Work continues asynchronously on workerThread
    }

    override fun onStopJob(params: JobParameters?): Boolean {
        isCancelled.set(true)
        workerThread?.interrupt()
        return true // Reschedule when conditions (e.g. network) return
    }

    private fun performUpdateCheck() {
        val appCtx = applicationContext
        val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !nm.areNotificationsEnabled()) {
            return
        }

        val installedVersion = getInstalledVersion(appCtx) ?: return
        val remoteJson = fetchRemoteVersionJson() ?: return

        val latestVersion = remoteJson.optString("latest_version", "").trim()
        if (latestVersion.isEmpty() || !isVersionOlder(installedVersion, latestVersion)) {
            return
        }

        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val lastNotified = prefs.getString(KEY_LAST_NOTIFIED_VERSION, null)
        if (lastNotified == latestVersion) {
            return
        }

        val cleanVer = latestVersion.substringBefore('+')
        val title = remoteJson.optString("title", "").trim()
            .ifEmpty { "Pembaruan Sticko v$cleanVer Tersedia" }
        val body = remoteJson.optString("message", "").trim()
            .ifEmpty { "Versi terbaru Sticko v$cleanVer siap diunduh. Ketuk untuk memperbarui." }
        val downloadUrl = remoteJson.optString("apk_url", "").trim()

        postUpdateStatusBarNotification(
            appCtx = appCtx,
            nm = nm,
            title = title,
            body = body,
            version = latestVersion,
            downloadUrl = downloadUrl
        )

        prefs.edit().putString(KEY_LAST_NOTIFIED_VERSION, latestVersion).apply()
        Log.i(TAG, "Posted background update notification for Sticko $latestVersion")
    }

    private fun getInstalledVersion(context: Context): String? {
        return try {
            val pInfo = context.packageManager.getPackageInfo(context.packageName, 0)
            val vName = pInfo.versionName ?: return null
            val vCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pInfo.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                pInfo.versionCode.toLong()
            }
            "$vName+$vCode"
        } catch (_: Exception) {
            null
        }
    }

    private fun fetchRemoteVersionJson(): JSONObject? {
        var conn: HttpURLConnection? = null
        return try {
            val url = URL("$VERSION_CHECK_URL?t=${System.currentTimeMillis() / 60000L}")
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 6000
                readTimeout = 6000
                useCaches = false
                setRequestProperty("User-Agent", "Sticko-Android-UpdateCheck")
            }
            if (conn.responseCode != HttpURLConnection.HTTP_OK) return null
            val responseText = BufferedReader(InputStreamReader(conn.inputStream)).use { reader ->
                reader.readText()
            }
            JSONObject(responseText)
        } catch (e: Exception) {
            Log.d(TAG, "Unable to fetch version.json in background: ${e.message}")
            null
        } finally {
            conn?.disconnect()
        }
    }

    private fun postUpdateStatusBarNotification(
        appCtx: Context,
        nm: NotificationManager,
        title: String,
        body: String,
        version: String,
        downloadUrl: String
    ) {
        WeeklyPackNotificationReceiver.ensureChannels(appCtx)

        val launchIntent = Intent(appCtx, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("action", "SHOW_APP_UPDATE")
            putExtra("latest_version", version)
            putExtra("download_url", downloadUrl)
            putExtra("update_title", title)
            putExtra("update_body", body)
        }
        val pendingIntent = PendingIntent.getActivity(
            appCtx,
            UPDATE_NOTIFICATION_ID,
            launchIntent,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
        )

        val channelId = WeeklyPackNotificationReceiver.resolveChannelId(
            WeeklyPackNotificationReceiver.UPDATE_CHANNEL_ID
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(appCtx, channelId)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(appCtx)
        }

        val largeIcon = WeeklyPackNotificationReceiver.getSelectedAppLargeIcon(appCtx)
        builder.setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setSmallIcon(WeeklyPackNotificationReceiver.getStatusBarIconRes(appCtx))
            .setContentIntent(pendingIntent)
            .setAutoCancel(true)
            .setOngoing(false)
            .setOnlyAlertOnce(false)

        if (largeIcon != null) {
            builder.setLargeIcon(largeIcon)
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            builder.setSound(WeeklyPackNotificationReceiver.getDefaultNotificationSoundUri())
            @Suppress("DEPRECATION")
            builder.setDefaults(Notification.DEFAULT_SOUND or Notification.DEFAULT_VIBRATE)
            @Suppress("DEPRECATION")
            builder.setPriority(Notification.PRIORITY_HIGH)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            builder.setVisibility(Notification.VISIBILITY_PUBLIC)
            builder.setCategory(Notification.CATEGORY_RECOMMENDATION)
        }

        nm.notify(UPDATE_NOTIFICATION_ID, builder.build())
    }
}
