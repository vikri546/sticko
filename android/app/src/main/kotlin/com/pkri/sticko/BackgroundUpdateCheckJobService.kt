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
import java.util.Calendar
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Native Android [JobService] that periodically runs in the background whenever Mobile Data
 * or Wi-Fi is active (`NETWORK_TYPE_ANY`), surviving reboots (`setPersisted(true)`), to deliver
 * status bar notifications even when the Sticko app is closed:
 *
 * 1. APK version update checks against remote `version.json` (every 3 hours).
 * 2. Termux WhatsApp Chatbot status & live action checks against `audio_bot_server.json`
 *    and `/api/status` (every 15 minutes — Android's minimum periodic JobScheduler interval).
 */
class BackgroundUpdateCheckJobService : JobService() {

    companion object {
        private const val TAG = "StickoBgMonitor"
        private const val VERSION_CHECK_URL =
            "https://raw.githubusercontent.com/vikri546/sticko/main/version.json"
        private const val BOT_SERVER_CONFIG_URL =
            "https://raw.githubusercontent.com/vikri546/sticko/main/audio_bot_server.json"
        private const val DEFAULT_LOCAL_TERMUX_URL = "http://127.0.0.1:3100"

        private const val PREFS_NAME = "sticko_bg_update_prefs"
        private const val KEY_LAST_NOTIFIED_VERSION = "last_notified_version"
        private const val KEY_APK_UPDATES_ENABLED = "apk_updates_enabled"
        private const val KEY_TERMUX_BOT_ENABLED = "termux_bot_enabled"
        private const val KEY_QUIET_HOURS_ENABLED = "quiet_hours_enabled"
        private const val KEY_MANUAL_BRIDGE_URL = "manual_bridge_url"

        private const val KEY_LAST_BOT_STATE = "last_bot_state"
        private const val KEY_LAST_BOT_ACTION_ID = "last_bot_action_id"
        private const val KEY_LAST_BOT_WITHIN_HOURS = "last_bot_within_hours"

        private const val JOB_ID_PERIODIC = 4091
        private const val JOB_ID_ON_NETWORK = 4092
        private const val JOB_ID_TERMUX_PERIODIC = 4093
        private const val JOB_ID_TERMUX_ON_NETWORK = 4094

        // Shared notification IDs with MainActivity & AppUpdateNotificationService to prevent duplicates
        const val UPDATE_NOTIFICATION_ID = 2026
        const val CHATBOT_NOTIFICATION_ID = 2035

        private const val UPDATE_CHECK_INTERVAL_MS = 3L * 60L * 60L * 1000L // 3 hours
        private const val UPDATE_CHECK_FLEX_MS = 30L * 60L * 1000L // 30 minutes
        private const val TERMUX_CHECK_INTERVAL_MS = 15L * 60L * 1000L // 15 min (Android JobScheduler min)
        private const val TERMUX_CHECK_FLEX_MS = 5L * 60L * 1000L // 5 minutes
        private const val UPDATE_BOOT_DELAY_MS = 2L * 60L * 1000L // 2 minutes
        private const val TERMUX_BOOT_DELAY_MS = 60L * 1000L // 1 minute

        /**
         * Ensures periodic background jobs (APK update check + Termux Chatbot monitor)
         * are scheduled according to saved user preferences.
         */
        fun schedulePeriodicCheck(context: Context, triggerSoonOnNetwork: Boolean = false) {
            val appCtx = context.applicationContext
            val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val updatesEnabled = prefs.getBoolean(KEY_APK_UPDATES_ENABLED, true)
            val termuxEnabled = prefs.getBoolean(KEY_TERMUX_BOT_ENABLED, true)

            scheduleUpdateJobs(appCtx, enabled = updatesEnabled, triggerSoon = triggerSoonOnNetwork)
            scheduleTermuxJobs(appCtx, enabled = termuxEnabled, triggerSoon = triggerSoonOnNetwork)
        }

        /**
         * Syncs user notification preferences and optional manual Termux bridge URL from Flutter,
         * immediately scheduling or cancelling the corresponding background jobs.
         */
        fun syncConfig(
            context: Context,
            apkUpdatesEnabled: Boolean? = null,
            termuxChatbotEnabled: Boolean? = null,
            quietHoursEnabled: Boolean? = null,
            manualBridgeUrl: String? = null
        ) {
            val appCtx = context.applicationContext
            val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().apply {
                if (apkUpdatesEnabled != null) putBoolean(KEY_APK_UPDATES_ENABLED, apkUpdatesEnabled)
                if (termuxChatbotEnabled != null) putBoolean(KEY_TERMUX_BOT_ENABLED, termuxChatbotEnabled)
                if (quietHoursEnabled != null) putBoolean(KEY_QUIET_HOURS_ENABLED, quietHoursEnabled)
                if (manualBridgeUrl != null) putString(KEY_MANUAL_BRIDGE_URL, manualBridgeUrl.trim())
            }.apply()

            schedulePeriodicCheck(appCtx, triggerSoonOnNetwork = false)
        }

        /**
         * Marks an APK version as already notified (called from MainActivity foreground notifications)
         * so the background job does not post a duplicate alert for the same version.
         */
        fun markVersionNotified(context: Context, version: String) {
            val clean = version.trim()
            if (clean.isEmpty()) return
            context.applicationContext
                .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(KEY_LAST_NOTIFIED_VERSION, clean)
                .apply()
        }

        /**
         * Syncs the latest foreground Termux Chatbot status baseline so the background job
         * only notifies when state actually changes or a new bot action occurs after closing the app.
         */
        fun syncTermuxBaseline(
            context: Context,
            state: String,
            actionId: Int? = null,
            withinActiveHours: Boolean? = null
        ) {
            val normalized = state.trim().lowercase()
            if (normalized.isEmpty()) return
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().apply {
                putString(KEY_LAST_BOT_STATE, normalized)
                if (actionId != null && actionId > 0) {
                    putInt(KEY_LAST_BOT_ACTION_ID, actionId)
                }
                if (withinActiveHours != null) {
                    putInt(KEY_LAST_BOT_WITHIN_HOURS, if (withinActiveHours) 1 else 0)
                }
            }.apply()
        }

        private fun isJobScheduled(scheduler: JobScheduler, jobId: Int): Boolean {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                scheduler.getPendingJob(jobId) != null
            } else {
                scheduler.allPendingJobs.any { it.id == jobId }
            }
        }

        private fun scheduleUpdateJobs(appCtx: Context, enabled: Boolean, triggerSoon: Boolean) {
            val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
                ?: return
            if (!enabled) {
                scheduler.cancel(JOB_ID_PERIODIC)
                scheduler.cancel(JOB_ID_ON_NETWORK)
                return
            }

            val serviceComponent = ComponentName(appCtx, BackgroundUpdateCheckJobService::class.java)
            if (!isJobScheduled(scheduler, JOB_ID_PERIODIC)) {
                val periodicBuilder = JobInfo.Builder(JOB_ID_PERIODIC, serviceComponent)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPersisted(true)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    periodicBuilder.setPeriodic(UPDATE_CHECK_INTERVAL_MS, UPDATE_CHECK_FLEX_MS)
                } else {
                    periodicBuilder.setPeriodic(UPDATE_CHECK_INTERVAL_MS)
                }
                try {
                    val res = scheduler.schedule(periodicBuilder.build())
                    Log.i(TAG, "Scheduled periodic background update job (result=$res)")
                } catch (e: Exception) {
                    Log.w(TAG, "Failed to schedule periodic background update job", e)
                }
            }

            if (triggerSoon) {
                val oneShotBuilder = JobInfo.Builder(JOB_ID_ON_NETWORK, serviceComponent)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setMinimumLatency(UPDATE_BOOT_DELAY_MS)
                    .setOverrideDeadline(UPDATE_CHECK_INTERVAL_MS)
                try {
                    scheduler.schedule(oneShotBuilder.build())
                } catch (e: Exception) {
                    Log.w(TAG, "Failed to schedule network-ready update check job", e)
                }
            }
        }

        private fun scheduleTermuxJobs(appCtx: Context, enabled: Boolean, triggerSoon: Boolean) {
            val scheduler = appCtx.getSystemService(Context.JOB_SCHEDULER_SERVICE) as? JobScheduler
                ?: return
            if (!enabled) {
                scheduler.cancel(JOB_ID_TERMUX_PERIODIC)
                scheduler.cancel(JOB_ID_TERMUX_ON_NETWORK)
                return
            }

            val serviceComponent = ComponentName(appCtx, BackgroundUpdateCheckJobService::class.java)
            if (!isJobScheduled(scheduler, JOB_ID_TERMUX_PERIODIC)) {
                val periodicBuilder = JobInfo.Builder(JOB_ID_TERMUX_PERIODIC, serviceComponent)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPersisted(true)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                    periodicBuilder.setPeriodic(TERMUX_CHECK_INTERVAL_MS, TERMUX_CHECK_FLEX_MS)
                } else {
                    periodicBuilder.setPeriodic(TERMUX_CHECK_INTERVAL_MS)
                }
                try {
                    val res = scheduler.schedule(periodicBuilder.build())
                    Log.i(TAG, "Scheduled periodic Termux chatbot monitor job (result=$res)")
                } catch (e: Exception) {
                    Log.w(TAG, "Failed to schedule periodic Termux chatbot monitor job", e)
                }
            }

            if (triggerSoon) {
                val oneShotBuilder = JobInfo.Builder(JOB_ID_TERMUX_ON_NETWORK, serviceComponent)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setMinimumLatency(TERMUX_BOOT_DELAY_MS)
                    .setOverrideDeadline(TERMUX_CHECK_INTERVAL_MS)
                try {
                    scheduler.schedule(oneShotBuilder.build())
                } catch (e: Exception) {
                    Log.w(TAG, "Failed to schedule network-ready Termux monitor job", e)
                }
            }
        }

        private fun isInQuietHoursNow(): Boolean {
            val hour = Calendar.getInstance().get(Calendar.HOUR_OF_DAY)
            return hour >= 22 || hour < 7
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

    private val activeWorkers = ConcurrentHashMap<Int, Pair<AtomicBoolean, Thread>>()

    override fun onStartJob(params: JobParameters?): Boolean {
        val jobId = params?.jobId ?: JOB_ID_PERIODIC
        val cancelled = AtomicBoolean(false)
        lateinit var entry: Pair<AtomicBoolean, Thread>
        val worker = Thread {
            try {
                if (!cancelled.get()) {
                    when (jobId) {
                        JOB_ID_TERMUX_PERIODIC,
                        JOB_ID_TERMUX_ON_NETWORK -> performTermuxBotCheck(cancelled)
                        else -> performUpdateCheck(cancelled)
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "Background monitor job (id=$jobId) failed", e)
            } finally {
                activeWorkers.remove(jobId, entry)
                jobFinished(params, false)
            }
        }.apply {
            name = "StickoBgMonitor-$jobId"
        }
        entry = cancelled to worker
        activeWorkers.put(jobId, entry)?.let { (oldCancel, oldThread) ->
            oldCancel.set(true)
            oldThread.interrupt()
        }
        worker.start()
        return true // Work continues asynchronously on per-job worker thread
    }

    override fun onStopJob(params: JobParameters?): Boolean {
        val jobId = params?.jobId ?: JOB_ID_PERIODIC
        activeWorkers.remove(jobId)?.let { (cancelled, thread) ->
            cancelled.set(true)
            thread.interrupt()
        }
        return true // Reschedule when conditions (e.g. network) return
    }

    private fun performUpdateCheck(cancelled: AtomicBoolean) {
        val appCtx = applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_APK_UPDATES_ENABLED, true)) return
        if (prefs.getBoolean(KEY_QUIET_HOURS_ENABLED, false) && isInQuietHoursNow()) return

        val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !nm.areNotificationsEnabled()) {
            return
        }

        val installedVersion = getInstalledVersion(appCtx) ?: return
        val remoteJson = fetchJson("$VERSION_CHECK_URL?t=${System.currentTimeMillis() / 60000L}", 6000)
            ?: return
        if (cancelled.get()) return

        val latestVersion = remoteJson.optString("latest_version", "").trim()
        if (latestVersion.isEmpty() || !isVersionOlder(installedVersion, latestVersion)) {
            return
        }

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

    private fun performTermuxBotCheck(cancelled: AtomicBoolean) {
        val appCtx = applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_TERMUX_BOT_ENABLED, true)) return
        if (prefs.getBoolean(KEY_QUIET_HOURS_ENABLED, false) && isInQuietHoursNow()) return

        val nm = appCtx.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !nm.areNotificationsEnabled()) {
            return
        }

        val (candidates, hadRemoteDiscoveryFailure) = resolveTermuxCandidateUrls(prefs)
        var statusJson: JSONObject? = null
        for (baseUrl in candidates) {
            if (cancelled.get()) return
            val json = fetchJson("${baseUrl.trimEnd('/')}/api/status", 4500)
            if (json != null && json.optBoolean("ok", false)) {
                statusJson = json
                break
            }
        }
        if (cancelled.get()) return

        // Avoid false "offline" alerts when the device has no working internet to fetch
        // `audio_bot_server.json` (e.g. captive portal or transient DNS blip) and no local Termux is active.
        if (statusJson == null && hadRemoteDiscoveryFailure) {
            return
        }

        val nextState = when {
            statusJson == null -> "offline"
            statusJson.optBoolean("connected", false) -> "connected"
            else -> "awaiting_pairing"
        }
        val botNumber = statusJson?.optString("botNumber", "")?.trim().orEmpty()
        val withinActiveHours: Boolean? = if (statusJson != null && statusJson.has("withinActiveHours")) {
            statusJson.optBoolean("withinActiveHours")
        } else {
            null
        }
        val activeHours = statusJson?.optString("activeHours", "")?.trim().orEmpty()
        val lastActionObj = statusJson?.optJSONObject("lastAction")
        val actionId = lastActionObj?.optInt("id", -1) ?: -1
        val actionSummary = lastActionObj?.optString("summary", "")?.trim().orEmpty()
        val disconnectReason = statusJson?.optJSONObject("lastDisconnect")
            ?.optString("reason", "")?.trim().orEmpty()

        val prevState = prefs.getString(KEY_LAST_BOT_STATE, null)
        val prevActionId = prefs.getInt(KEY_LAST_BOT_ACTION_ID, -1)
        val prevWithinHoursInt = prefs.getInt(KEY_LAST_BOT_WITHIN_HOURS, -1)
        val prevWithinHours: Boolean? = when (prevWithinHoursInt) {
            1 -> true
            0 -> false
            else -> null
        }

        // Persist updated baseline
        prefs.edit().apply {
            putString(KEY_LAST_BOT_STATE, nextState)
            if (actionId > 0) putInt(KEY_LAST_BOT_ACTION_ID, actionId)
            if (withinActiveHours != null) putInt(KEY_LAST_BOT_WITHIN_HOURS, if (withinActiveHours) 1 else 0)
        }.apply()

        val botSuffix = if (botNumber.isNotEmpty()) " ($botNumber)" else ""
        var notifTitle: String? = null
        var notifBody: String? = null

        when {
            // 1. First background baseline: only notify if Termux bot is actively connected
            prevState == null -> {
                if (nextState == "connected") {
                    notifTitle = "Termux Chatbot WA Aktif"
                    notifBody = "Termux Chatbot WA aktif & terhubung$botSuffix."
                }
            }
            // 2. Connection state changed (offline <-> awaiting_pairing <-> connected)
            nextState != prevState -> {
                when (nextState) {
                    "connected" -> {
                        notifTitle = "Termux Chatbot WA Terhubung"
                        notifBody = "Termux Chatbot WA kini aktif & terhubung$botSuffix."
                    }
                    "awaiting_pairing" -> {
                        if (prevState == "connected") {
                            notifTitle = "WhatsApp Termux Terputus"
                            notifBody = if (disconnectReason.isNotEmpty()) {
                                "Koneksi WhatsApp di Termux terputus ($disconnectReason)."
                            } else {
                                "Koneksi WhatsApp di Termux Chatbot terputus."
                            }
                        } else {
                            notifTitle = "Server Termux Aktif"
                            notifBody = "Server Termux aktif, WhatsApp Bot belum terhubung."
                        }
                    }
                    else -> {
                        notifTitle = "Termux Chatbot WA Terputus"
                        notifBody = "Termux Chatbot WA kini tidak aktif (offline)."
                    }
                }
            }
            // 3. New runtime action occurred on Termux Chatbot WA
            actionId > 0 && prevActionId > 0 && actionId != prevActionId -> {
                notifTitle = "Aksi Termux Chatbot WA"
                notifBody = actionSummary.ifEmpty {
                    "Aktivitas baru terdeteksi pada Termux Chatbot WA."
                }
            }
            // 4. Active schedule window flipped while server is reachable
            statusJson != null &&
                prevWithinHours != null &&
                withinActiveHours != null &&
                withinActiveHours != prevWithinHours -> {
                val hoursSuffix = if (activeHours.isNotEmpty()) " ($activeHours)" else ""
                if (withinActiveHours) {
                    notifTitle = "Jam Aktif Chatbot WA"
                    notifBody = "Termux Chatbot WA kini masuk jam aktif$hoursSuffix."
                } else {
                    notifTitle = "Chatbot WA Di Luar Jam Aktif"
                    notifBody = "Termux Chatbot WA di luar jam aktif$hoursSuffix."
                }
            }
        }

        if (notifTitle != null && notifBody != null) {
            WeeklyPackNotificationReceiver.showCategoryNotification(
                context = appCtx,
                channelId = WeeklyPackNotificationReceiver.CHATBOT_CHANNEL_ID,
                notificationId = CHATBOT_NOTIFICATION_ID,
                title = notifTitle,
                body = notifBody,
                action = "OPEN_CHATBOT_STATUS"
            )
            Log.i(TAG, "Posted background Termux chatbot notification: $notifTitle")
        }
    }

    private fun resolveTermuxCandidateUrls(
        prefs: android.content.SharedPreferences
    ): Pair<List<String>, Boolean> {
        val manual = normalizeBaseUrl(prefs.getString(KEY_MANUAL_BRIDGE_URL, null))
        if (manual != null) {
            return Pair(listOf(manual), false)
        }

        val candidates = ArrayList<String>(2)
        val serverConfig = fetchJson("$BOT_SERVER_CONFIG_URL?t=${System.currentTimeMillis() / 30000L}", 4000)
        val remoteUrl = normalizeBaseUrl(serverConfig?.optString("bridge_url", ""))
        if (remoteUrl != null) {
            candidates.add(remoteUrl)
        }
        if (!candidates.contains(DEFAULT_LOCAL_TERMUX_URL)) {
            candidates.add(DEFAULT_LOCAL_TERMUX_URL)
        }
        return Pair(candidates, serverConfig == null)
    }

    private fun normalizeBaseUrl(raw: String?): String? {
        val trimmed = raw?.trim().orEmpty()
        if (trimmed.isEmpty()) return null
        val withScheme = if (trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true)
        ) {
            trimmed
        } else {
            "http://$trimmed"
        }
        return try {
            val parsed = URL(withScheme)
            if (parsed.host.isNullOrBlank() || parsed.host == "0.0.0.0") null
            else withScheme.trimEnd('/')
        } catch (_: Exception) {
            null
        }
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

    private fun fetchJson(urlStr: String, timeoutMs: Int): JSONObject? {
        var conn: HttpURLConnection? = null
        return try {
            val url = URL(urlStr)
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = timeoutMs
                readTimeout = timeoutMs
                useCaches = false
                setRequestProperty("User-Agent", "Sticko-Android-BgMonitor")
            }
            if (conn.responseCode != HttpURLConnection.HTTP_OK) return null
            val responseText = BufferedReader(InputStreamReader(conn.inputStream)).use { reader ->
                reader.readText()
            }
            JSONObject(responseText)
        } catch (e: Exception) {
            Log.d(TAG, "Unable to fetch $urlStr in background: ${e.message}")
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
