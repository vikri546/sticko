package com.pkri.sticko

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import android.view.WindowManager
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.URL
import java.nio.ByteBuffer
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {

    companion object {
        private const val TAG = "MainActivity"
        private const val CHANNEL = "com.pkri.sticko/stickers"
        private const val NOTIFICATION_CHANNEL = "com.pkri.sticko/update_notifications"
        private const val UPDATE_CHANNEL_ID = "sticko_apk_updates"
        private const val UPDATE_NOTIFICATION_ID = 2026
        private const val ADD_PACK_REQUEST_CODE = 200

        private const val EXTRA_STICKER_PACK_ID = "sticker_pack_id"
        private const val EXTRA_STICKER_PACK_AUTHORITY = "sticker_pack_authority"
        private const val EXTRA_STICKER_PACK_NAME = "sticker_pack_name"
        private const val ACTION_ENABLE_STICKER_PACK = "com.whatsapp.intent.action.ENABLE_STICKER_PACK"

        private const val WHATSAPP_PACKAGE = "com.whatsapp"
        private const val WHATSAPP_BUSINESS_PACKAGE = "com.whatsapp.w4b"
        private const val WHITELIST_PROVIDER_SUFFIX = ".provider.sticker_whitelist_check"

        private val ALL_WHATSAPP_PACKAGES = listOf(
            WHATSAPP_PACKAGE,
            WHATSAPP_BUSINESS_PACKAGE,
            "com.gbwhatsapp",
            "com.whatsapp.plus",
            "com.fmwhatsapp",
            "com.yowhatsapp",
            "com.aero",
            "com.ogwhatsapp",
            "com.mbwhatsapp",
            "com.fouadmods.whatsapp"
        )
    }

    private var pendingAddResult: MethodChannel.Result? = null
    private var pendingPackIdentifier: String? = null
    private var previouslyWhitelistedPackages: Set<String> = emptySet()
    private var stickersMethodChannel: MethodChannel? = null
    private var updateNotificationChannel: MethodChannel? = null
    private var pendingNotificationPayload: Map<String, String>? = null
    private var exitToast: Toast? = null
    private var stickerAudioPlayer: MediaPlayer? = null
    private var currentAudioPath: String? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var audioStopRunnable: Runnable? = null

    // Use TextureView instead of SurfaceView to avoid Android 12–15 BLASTBufferQueue
    // max-acquired-frame exhaustion on FlutterSurfaceView while keeping smooth resizes.
    override fun getRenderMode(): RenderMode = RenderMode.texture

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Initialize status bar notification channel & background network-aware update job
        createNotificationChannel()
        BackgroundUpdateCheckJobService.schedulePeriodicCheck(applicationContext)

        // Capture cold-start notification tap payload if launched from status bar
        extractUpdatePayloadFromIntent(intent)?.let {
            pendingNotificationPayload = it
        }

        // Handle APK update & developer pack status bar notifications
        val notifChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATION_CHANNEL)
        updateNotificationChannel = notifChannel
        WeeklyPackNotificationReceiver.onCancelPackDownloadListener = { cancelledPackId ->
            mainHandler.post {
                updateNotificationChannel?.invokeMethod(
                    "onDeveloperPackDownloadCancelled",
                    mapOf("packId" to cancelledPackId)
                )
            }
        }
        notifChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "initNotificationChannel" -> {
                    createNotificationChannel()
                    result.success(true)
                }

                "getAppVersion" -> {
                    result.success(getCurrentInstalledVersion())
                }

                "consumePendingNotificationAction" -> {
                    val payload = pendingNotificationPayload
                    pendingNotificationPayload = null
                    result.success(payload)
                }

                "showUpdateNotification" -> {
                    val title = call.argument<String>("title") ?: "Pembaruan Sticko Tersedia"
                    val body = call.argument<String>("body") ?: "Versi baru tersedia untuk diunduh."
                    val version = call.argument<String>("version") ?: ""
                    val downloadUrl = call.argument<String>("downloadUrl") ?: ""
                    showUpdateNotification(title, body, version, downloadUrl)
                    result.success(true)
                }

                "updateDownloadProgress" -> {
                    val progress = call.argument<Int>("progress") ?: 0
                    val max = call.argument<Int>("max") ?: 100
                    val title = call.argument<String>("title") ?: "Mengunduh Pembaruan Sticko"
                    val body = call.argument<String>("body") ?: "$progress% selesai"
                    updateDownloadProgress(progress, max, title, body)
                    result.success(true)
                }

                "showDownloadComplete" -> {
                    val apkPath = call.argument<String>("apkPath")
                    val title = call.argument<String>("title") ?: "Pembaruan Siap Dipasang"
                    val body = call.argument<String>("body") ?: "Unduhan selesai. Ketuk untuk memasang versi terbaru."
                    val version = call.argument<String>("version") ?: ""
                    showDownloadComplete(apkPath, title, body, version)
                    result.success(true)
                }

                "clearNotification" -> {
                    clearNotification()
                    result.success(true)
                }

                "areNotificationsEnabled" -> {
                    val enabled = areNotificationsEnabled()
                    result.success(enabled)
                }

                "showStatusNotification" -> {
                    val channelId = call.argument<String>("channelId")
                        ?: WeeklyPackNotificationReceiver.CONTENT_CHANNEL_ID
                    val notificationId = call.argument<Int>("notificationId") ?: 2031
                    val title = call.argument<String>("title") ?: "Sticko"
                    val body = call.argument<String>("body") ?: ""
                    val action = call.argument<String>("action") ?: "OPEN_BERANDA"
                    val packId = call.argument<String>("packId")
                    WeeklyPackNotificationReceiver.showCategoryNotification(
                        context = applicationContext,
                        channelId = channelId,
                        notificationId = notificationId,
                        title = title,
                        body = body,
                        action = action,
                        packId = packId
                    )
                    result.success(true)
                }

                "syncWeeklyNotificationSchedule" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    val quietHours = call.argument<Boolean>("quietHoursEnabled") ?: false
                    WeeklyPackNotificationReceiver.syncWeeklySchedule(
                        context = applicationContext,
                        enabled = enabled,
                        quietHoursEnabled = quietHours
                    )
                    result.success(true)
                }

                "syncBackgroundMonitors" -> {
                    val apkUpdatesEnabled = call.argument<Boolean>("apkUpdatesEnabled")
                    val termuxChatbotEnabled = call.argument<Boolean>("termuxChatbotEnabled")
                    val quietHoursEnabled = call.argument<Boolean>("quietHoursEnabled")
                    val manualBridgeUrl = call.argument<String>("manualBridgeUrl")
                    BackgroundUpdateCheckJobService.syncConfig(
                        context = applicationContext,
                        apkUpdatesEnabled = apkUpdatesEnabled,
                        termuxChatbotEnabled = termuxChatbotEnabled,
                        quietHoursEnabled = quietHoursEnabled,
                        manualBridgeUrl = manualBridgeUrl
                    )
                    result.success(true)
                }

                "syncTermuxBotBaseline" -> {
                    val state = call.argument<String>("state")?.trim().orEmpty()
                    val actionId = call.argument<Int>("actionId")
                    val withinActiveHours = call.argument<Boolean>("withinActiveHours")
                    if (state.isNotEmpty()) {
                        BackgroundUpdateCheckJobService.syncTermuxBaseline(
                            context = applicationContext,
                            state = state,
                            actionId = actionId,
                            withinActiveHours = withinActiveHours
                        )
                    }
                    result.success(true)
                }

                "updatePackDownloadProgress" -> {
                    val packId = call.argument<String>("packId")?.trim().orEmpty()
                    val packName = call.argument<String>("packName")?.trim().orEmpty()
                        .ifEmpty { "Paket Stiker" }
                    val progress = call.argument<Int>("progress") ?: 0
                    val max = call.argument<Int>("max") ?: 100
                    if (packId.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    WeeklyPackNotificationReceiver.showPackDownloadProgress(
                        context = applicationContext,
                        packId = packId,
                        packName = packName,
                        progress = progress,
                        max = max
                    )
                    result.success(true)
                }

                "showPackDownloadComplete" -> {
                    val packId = call.argument<String>("packId")?.trim().orEmpty()
                    val packName = call.argument<String>("packName")?.trim().orEmpty()
                        .ifEmpty { "Paket Stiker" }
                    val stickerCount = call.argument<Int>("stickerCount") ?: 30
                    if (packId.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    WeeklyPackNotificationReceiver.showPackDownloadComplete(
                        context = applicationContext,
                        packId = packId,
                        packName = packName,
                        stickerCount = stickerCount
                    )
                    result.success(true)
                }

                "cancelPackDownloadNotification" -> {
                    val packId = call.argument<String>("packId")?.trim().orEmpty()
                    if (packId.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    WeeklyPackNotificationReceiver.cancelPackDownloadNotification(
                        context = applicationContext,
                        packId = packId
                    )
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }

        val stickersCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        stickersMethodChannel = stickersCh
        stickersCh.setMethodCallHandler { call, result ->
            when (call.method) {
                "getStickersDirectory" -> {
                    try {
                        val dir = File(context.filesDir, "stickers")
                        if (!dir.exists()) {
                            dir.mkdirs()
                        }
                        result.success(dir.absolutePath)
                    } catch (e: Exception) {
                        result.error("STORAGE_ERROR", e.localizedMessage, null)
                    }
                }

                "getAndroidSdkInt" -> {
                    result.success(Build.VERSION.SDK_INT)
                }

                "setAppLauncherIcon" -> {
                    val variant = call.argument<String>("variant")?.trim()?.lowercase() ?: "classic"
                    result.success(AppIconManager.scheduleIconChange(applicationContext, variant))
                }

                "getAppLauncherIcon" -> {
                    result.success(AppIconManager.getCurrentVariant(applicationContext))
                }

                "saveBackupToDownloads" -> {
                    val sourcePath = call.argument<String>("sourcePath")?.trim() ?: ""
                    val fileName = call.argument<String>("fileName")?.trim() ?: ""
                    if (sourcePath.isEmpty() || fileName.isEmpty()) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    result.success(saveBackupToPublicDownloads(sourcePath, fileName))
                }

                "checkInternetConnection" -> {
                    if (!hasActiveNetworkSignal()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    Thread {
                        val hasQuota = verifyInternetQuota()
                        runOnUiThread {
                            result.success(hasQuota)
                        }
                    }.start()
                }

                "isWifiConnected" -> {
                    result.success(isWifiConnected())
                }

                "showExitToast" -> {
                    val message = call.argument<String>("message") ?: "Tekan sekali lagi untuk keluar"
                    exitToast?.cancel()
                    exitToast = Toast.makeText(applicationContext, message, Toast.LENGTH_SHORT)
                    exitToast?.show()
                    result.success(true)
                }

                "cancelExitToast" -> {
                    exitToast?.cancel()
                    exitToast = null
                    result.success(true)
                }

                "checkWhatsAppInstalled" -> {
                    val isWaInstalled = isPackageInstalled(WHATSAPP_PACKAGE)
                    val isW4bInstalled = isPackageInstalled(WHATSAPP_BUSINESS_PACKAGE)
                    result.success(
                        mapOf(
                            "whatsapp" to isWaInstalled,
                            "whatsapp_business" to isW4bInstalled
                        )
                    )
                }

                "checkDetailedWhatsAppStatus" -> {
                    val isWaInstalled = isPackageInstalled(WHATSAPP_PACKAGE)
                    val waVersion = getPackageVersion(WHATSAPP_PACKAGE)
                    val isW4bInstalled = isPackageInstalled(WHATSAPP_BUSINESS_PACKAGE)
                    val w4bVersion = getPackageVersion(WHATSAPP_BUSINESS_PACKAGE)

                    val knownClones = listOf(
                        Pair("com.gbwhatsapp", "GBWhatsApp"),
                        Pair("com.whatsapp.plus", "WhatsApp Plus"),
                        Pair("com.fmwhatsapp", "FMWhatsApp"),
                        Pair("com.yowhatsapp", "YoWhatsApp"),
                        Pair("com.aero", "Aero WhatsApp"),
                        Pair("com.ogwhatsapp", "OGWhatsApp")
                    )

                    val detectedClones = mutableListOf<Map<String, String>>()
                    for ((pkg, name) in knownClones) {
                        if (isPackageInstalled(pkg)) {
                            detectedClones.add(
                                mapOf(
                                    "packageName" to pkg,
                                    "name" to name,
                                    "version" to (getPackageVersion(pkg) ?: "")
                                )
                            )
                        }
                    }

                    result.success(
                        mapOf(
                            "whatsapp" to isWaInstalled,
                            "whatsappVersion" to (waVersion ?: ""),
                            "whatsappBusiness" to isW4bInstalled,
                            "whatsappBusinessVersion" to (w4bVersion ?: ""),
                            "clones" to detectedClones
                        )
                    )
                }

                "openWhatsAppApp" -> {
                    val pkg = call.argument<String>("packageName") ?: WHATSAPP_PACKAGE
                    val launchIntent = packageManager.getLaunchIntentForPackage(pkg)
                    if (launchIntent != null) {
                        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(launchIntent)
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }

                "openWhatsAppChatChooser" -> {
                    val phone = call.argument<String>("phone")?.trim() ?: ""
                    val text = call.argument<String>("text")?.trim() ?: "!menu"
                    val title = call.argument<String>("title")?.trim().takeUnless { it.isNullOrEmpty() }
                        ?: "Pilih WhatsApp"
                    if (phone.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(openWhatsAppChatChooser(phone, text, title))
                }

                "openWhatsAppUrlChooser" -> {
                    val url = call.argument<String>("url")?.trim() ?: ""
                    val title = call.argument<String>("title")?.trim().takeUnless { it.isNullOrEmpty() }
                        ?: "Pilih WhatsApp"
                    if (url.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    result.success(openWhatsAppUrlChooser(url, title))
                }

                "openPlayStore" -> {
                    val pkg = call.argument<String>("packageName") ?: WHATSAPP_PACKAGE
                    try {
                        val marketIntent = Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=$pkg")).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(marketIntent)
                        result.success(true)
                    } catch (e: Exception) {
                        try {
                            val webIntent = Intent(Intent.ACTION_VIEW, Uri.parse("https://play.google.com/store/apps/details?id=$pkg")).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(webIntent)
                            result.success(true)
                        } catch (e2: Exception) {
                            result.error("PLAYSTORE_ERROR", e2.localizedMessage, null)
                        }
                    }
                }

                "isStickerPackAdded" -> {
                    val identifier = call.argument<String>("identifier")
                    val explicitTargetPkg = call.argument<String>("targetPackage")
                    val isBusiness = call.argument<Boolean>("isBusiness")
                    if (identifier == null) {
                        result.error("INVALID_ARGUMENT", "Identifier cannot be null", null)
                        return@setMethodCallHandler
                    }
                    val isAdded = when {
                        !explicitTargetPkg.isNullOrBlank() -> isWhitelisted(identifier, explicitTargetPkg)
                        isBusiness == true -> isWhitelisted(identifier, WHATSAPP_BUSINESS_PACKAGE)
                        else -> isWhitelistedInAnyWhatsApp(identifier)
                    }
                    result.success(isAdded)
                }

                "addStickerPack" -> {
                    val identifier = call.argument<String>("identifier")
                    val name = call.argument<String>("name")
                    val explicitTargetPkg = call.argument<String>("targetPackage")
                    val isBusiness = call.argument<Boolean>("isBusiness")

                    if (identifier == null || name == null) {
                        result.error("INVALID_ARGUMENT", "Identifier and name are required", null)
                        return@setMethodCallHandler
                    }

                    // Only restrict to a single package if explicitly requested;
                    // by default (targetPkg == null), open the phone's default bottom chooser modal
                    // so the user can choose WhatsApp Original, WhatsApp Business, or Duplicate/Clones.
                    val targetPkg: String? = when {
                        !explicitTargetPkg.isNullOrBlank() -> explicitTargetPkg
                        isBusiness == true -> WHATSAPP_BUSINESS_PACKAGE
                        else -> null
                    }

                    if (targetPkg != null) {
                        if (!isPackageInstalled(targetPkg)) {
                            result.success(
                                mapOf(
                                    "status" to "error",
                                    "message" to if (targetPkg == WHATSAPP_BUSINESS_PACKAGE) {
                                        "WhatsApp Business belum terpasang di HP ini"
                                    } else {
                                        "Aplikasi WhatsApp tujuan ($targetPkg) belum terpasang di HP ini"
                                    }
                                )
                            )
                            return@setMethodCallHandler
                        }
                    } else if (!hasAnyWhatsAppOrStickerHandler(identifier, name)) {
                        result.success(
                            mapOf(
                                "status" to "error",
                                "message" to "Tidak ada aplikasi WhatsApp (Original, Business, atau Duplikat) yang terpasang di HP ini"
                            )
                        )
                        return@setMethodCallHandler
                    }

                    pendingAddResult = result
                    pendingPackIdentifier = identifier
                    previouslyWhitelistedPackages = getWhitelistedPackages(identifier)
                    launchAddPackIntent(identifier, name, targetPkg)
                }

                "extractVideoStickerWithAudio" -> {
                    val videoPath = call.argument<String>("videoPath")
                    val outputDirPath = call.argument<String>("outputDirPath")
                    val maxDurationMs = call.argument<Int>("maxDurationMs") ?: 15000

                    if (videoPath.isNullOrBlank()) {
                        result.success(
                            mapOf(
                                "ok" to false,
                                "errorCode" to "INVALID_ARGUMENT",
                                "errorMessage" to "Lokasi berkas video tidak valid."
                            )
                        )
                        return@setMethodCallHandler
                    }

                    val videoFile = File(videoPath)
                    if (!videoFile.exists() || videoFile.length() <= 0L) {
                        result.success(
                            mapOf(
                                "ok" to false,
                                "errorCode" to "FILE_NOT_FOUND",
                                "errorMessage" to "Berkas video tidak ditemukan atau kosong."
                            )
                        )
                        return@setMethodCallHandler
                    }

                    val targetOutDir = if (!outputDirPath.isNullOrBlank()) {
                        File(outputDirPath)
                    } else {
                        File(cacheDir, "video_sticker_audio")
                    }
                    if (!targetOutDir.exists()) {
                        targetOutDir.mkdirs()
                    }

                    Thread {
                        val payload = processVideoWithAudioFile(
                            videoFile = videoFile,
                            outputDir = targetOutDir,
                            maxDurationMs = maxDurationMs
                        )
                        runOnUiThread {
                            result.success(payload)
                        }
                    }.start()
                }

                "playStickerAudio" -> {
                    val audioPath = call.argument<String>("audioPath")
                    val maxDurationMs = call.argument<Int>("maxDurationMs") ?: 15000
                    if (audioPath.isNullOrBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val started = startStickerAudioPlayback(audioPath, maxDurationMs)
                    result.success(started)
                }

                "stopStickerAudio" -> {
                    stopStickerAudioPlayback(notifyDart = false)
                    result.success(true)
                }

                "setKeepScreenOn" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(true)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun isPackageInstalled(packageName: String): Boolean {
        return try {
            packageManager.getPackageInfo(packageName, 0)
            true
        } catch (e: PackageManager.NameNotFoundException) {
            false
        }
    }

    private fun getPackageVersion(packageName: String): String? {
        return try {
            val pInfo = packageManager.getPackageInfo(packageName, 0)
            pInfo.versionName
        } catch (e: PackageManager.NameNotFoundException) {
            null
        }
    }

    private fun isWhitelisted(identifier: String, targetPackage: String): Boolean {
        return try {
            val authority = "${context.packageName}.stickercontentprovider"
            val uri = Uri.parse("content://$targetPackage$WHITELIST_PROVIDER_SUFFIX/is_whitelisted")
                .buildUpon()
                .appendQueryParameter("authority", authority)
                .appendQueryParameter("identifier", identifier)
                .build()

            val cursor = contentResolver.query(uri, arrayOf("result"), null, null, null)
            cursor?.use {
                if (it.moveToFirst()) {
                    val resultIndex = it.getColumnIndex("result")
                    if (resultIndex != -1) {
                        return it.getInt(resultIndex) == 1
                    }
                }
            }
            false
        } catch (e: Exception) {
            Log.w(TAG, "Failed to check sticker whitelist status for $targetPackage", e)
            false
        }
    }

    private fun isWhitelistedInAnyWhatsApp(identifier: String): Boolean {
        for (pkg in ALL_WHATSAPP_PACKAGES) {
            if (isPackageInstalled(pkg) && isWhitelisted(identifier, pkg)) {
                return true
            }
        }
        return false
    }

    private fun getWhitelistedPackages(identifier: String): Set<String> {
        val whitelisted = mutableSetOf<String>()
        for (pkg in ALL_WHATSAPP_PACKAGES) {
            if (isPackageInstalled(pkg) && isWhitelisted(identifier, pkg)) {
                whitelisted.add(pkg)
            }
        }
        return whitelisted
    }

    private fun createStickerPackIntent(
        identifier: String,
        name: String,
        authority: String,
        targetPackage: String? = null
    ): Intent {
        return Intent(ACTION_ENABLE_STICKER_PACK).apply {
            if (!targetPackage.isNullOrBlank()) {
                setPackage(targetPackage)
            }
            putExtra(EXTRA_STICKER_PACK_ID, identifier)
            putExtra(EXTRA_STICKER_PACK_AUTHORITY, authority)
            putExtra(EXTRA_STICKER_PACK_NAME, name)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
        }
    }

    private fun hasAnyWhatsAppOrStickerHandler(identifier: String, name: String): Boolean {
        val authority = "${context.packageName}.stickercontentprovider"
        val baseIntent = createStickerPackIntent(identifier, name, authority, null)
        val resolved = try {
            packageManager.queryIntentActivities(baseIntent, 0)
        } catch (_: Exception) {
            emptyList()
        }
        if (resolved.isNotEmpty()) return true
        return ALL_WHATSAPP_PACKAGES.any { isPackageInstalled(it) }
    }

    private fun grantStickerUriPermissionsToWhatsAppApps(authority: String, baseIntent: Intent) {
        val candidatePackages = mutableSetOf<String>()
        candidatePackages.addAll(ALL_WHATSAPP_PACKAGES.filter { isPackageInstalled(it) })
        try {
            val resolvedActivities = packageManager.queryIntentActivities(baseIntent, 0)
            for (info in resolvedActivities) {
                info.activityInfo?.packageName?.let { candidatePackages.add(it) }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to query sticker intent activities for URI grant", e)
        }

        val providerUri = Uri.parse("content://$authority")
        val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
        for (pkg in candidatePackages) {
            try {
                grantUriPermission(pkg, providerUri, flags)
            } catch (_: Exception) {
                // Ignore if package does not exist in current user profile
            }
        }
    }

    private fun saveBackupToPublicDownloads(sourcePath: String, fileName: String): String? {
        val sourceFile = File(sourcePath)
        if (!sourceFile.exists() || !sourceFile.isFile) return null

        val subFolder = "Sticko_Backups"
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                    put(MediaStore.MediaColumns.MIME_TYPE, "application/zip")
                    put(
                        MediaStore.MediaColumns.RELATIVE_PATH,
                        "${Environment.DIRECTORY_DOWNLOADS}/$subFolder"
                    )
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }

                val resolver = applicationContext.contentResolver
                val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                    ?: return null

                try {
                    resolver.openOutputStream(uri)?.use { out ->
                        sourceFile.inputStream().use { input ->
                            input.copyTo(out)
                        }
                    } ?: return null

                    val done = ContentValues().apply {
                        put(MediaStore.MediaColumns.IS_PENDING, 0)
                    }
                    resolver.update(uri, done, null, null)
                    "/storage/emulated/0/${Environment.DIRECTORY_DOWNLOADS}/$subFolder/$fileName"
                } catch (e: Exception) {
                    resolver.delete(uri, null, null)
                    Log.w(TAG, "Failed writing backup to MediaStore Downloads", e)
                    null
                }
            } else {
                @Suppress("DEPRECATION")
                val downloadsDir = Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_DOWNLOADS
                )
                val targetDir = File(downloadsDir, subFolder)
                if (!targetDir.exists()) targetDir.mkdirs()
                val destFile = File(targetDir, fileName)
                sourceFile.copyTo(destFile, overwrite = true)
                destFile.absolutePath
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to save backup to Download/$subFolder", e)
            null
        }
    }

    private fun openWhatsAppChatChooser(
        phone: String,
        text: String,
        title: String
    ): Boolean {
        val deepUri = Uri.Builder()
            .scheme("whatsapp")
            .authority("send")
            .appendQueryParameter("phone", phone)
            .apply {
                if (text.isNotEmpty()) {
                    appendQueryParameter("text", text)
                }
            }
            .build()

        val baseIntent = Intent(Intent.ACTION_VIEW, deepUri)
        val resolvedActivities = try {
            packageManager.queryIntentActivities(baseIntent, 0)
        } catch (_: Exception) {
            emptyList()
        }
        val resolvedPackages = resolvedActivities
            .mapNotNull { it.activityInfo?.packageName }
            .toSet()

        val extraIntents = mutableListOf<Intent>()
        for (pkg in ALL_WHATSAPP_PACKAGES) {
            if (pkg !in resolvedPackages && isPackageInstalled(pkg)) {
                val pkgIntent = Intent(Intent.ACTION_VIEW, deepUri).apply {
                    setPackage(pkg)
                }
                val pkgResolved = try {
                    packageManager.queryIntentActivities(pkgIntent, 0)
                } catch (_: Exception) {
                    emptyList()
                }
                if (pkgResolved.isNotEmpty()) {
                    extraIntents.add(pkgIntent)
                }
            }
        }

        if (resolvedActivities.isNotEmpty() || extraIntents.isNotEmpty()) {
            return try {
                val chooserIntent = Intent.createChooser(baseIntent, title).apply {
                    if (extraIntents.isNotEmpty()) {
                        putExtra(
                            Intent.EXTRA_INITIAL_INTENTS,
                            extraIntents.toTypedArray()
                        )
                    }
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(chooserIntent)
                true
            } catch (e: Exception) {
                Log.w(TAG, "Failed to launch WhatsApp chat chooser", e)
                false
            }
        }

        // Fallback to wa.me web chooser if no WhatsApp app resolves the whatsapp:// scheme
        val webUri = Uri.Builder()
            .scheme("https")
            .authority("wa.me")
            .appendPath(phone)
            .apply {
                if (text.isNotEmpty()) {
                    appendQueryParameter("text", text)
                }
            }
            .build()
        return try {
            val webIntent = Intent(Intent.ACTION_VIEW, webUri)
            val chooserIntent = Intent.createChooser(webIntent, title).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(chooserIntent)
            true
        } catch (e: Exception) {
            Log.w(TAG, "Failed to launch wa.me fallback chooser", e)
            false
        }
    }

    private fun openWhatsAppUrlChooser(
        url: String,
        title: String
    ): Boolean {
        val targetUri = try {
            Uri.parse(url)
        } catch (_: Exception) {
            return false
        }

        val waIntents = mutableListOf<Intent>()
        for (pkg in ALL_WHATSAPP_PACKAGES) {
            if (!isPackageInstalled(pkg)) continue
            val pkgIntent = Intent(Intent.ACTION_VIEW, targetUri).apply {
                setPackage(pkg)
            }
            val pkgResolved = try {
                packageManager.queryIntentActivities(pkgIntent, 0)
            } catch (_: Exception) {
                emptyList()
            }
            if (pkgResolved.isNotEmpty()) {
                waIntents.add(pkgIntent)
            }
        }

        if (waIntents.isNotEmpty()) {
            return try {
                val primaryIntent = waIntents.removeAt(0)
                val chooserIntent = Intent.createChooser(primaryIntent, title).apply {
                    if (waIntents.isNotEmpty()) {
                        putExtra(
                            Intent.EXTRA_INITIAL_INTENTS,
                            waIntents.toTypedArray()
                        )
                    }
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(chooserIntent)
                true
            } catch (e: Exception) {
                Log.w(TAG, "Failed to launch WhatsApp URL chooser", e)
                false
            }
        }

        // Fallback to system web chooser if no WhatsApp app resolves the channel URL
        return try {
            val webIntent = Intent(Intent.ACTION_VIEW, targetUri)
            val chooserIntent = Intent.createChooser(webIntent, title).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(chooserIntent)
            true
        } catch (e: Exception) {
            Log.w(TAG, "Failed to launch fallback URL chooser", e)
            false
        }
    }

    private fun buildWhatsAppChooserIntent(
        identifier: String,
        name: String,
        authority: String,
        baseIntent: Intent
    ): Intent {
        val chooserIntent = Intent.createChooser(
            baseIntent,
            "Tambahkan paket stiker ke WhatsApp"
        )

        try {
            val resolvedPackages = packageManager.queryIntentActivities(baseIntent, 0)
                .mapNotNull { it.activityInfo?.packageName }
                .toSet()

            val extraIntents = mutableListOf<Intent>()
            for (pkg in ALL_WHATSAPP_PACKAGES) {
                if (pkg !in resolvedPackages && isPackageInstalled(pkg)) {
                    val pkgIntent = createStickerPackIntent(identifier, name, authority, pkg)
                    val pkgResolved = packageManager.queryIntentActivities(pkgIntent, 0)
                    if (pkgResolved.isNotEmpty()) {
                        extraIntents.add(pkgIntent)
                    }
                }
            }

            if (extraIntents.isNotEmpty()) {
                chooserIntent.putExtra(
                    Intent.EXTRA_INITIAL_INTENTS,
                    extraIntents.toTypedArray()
                )
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not attach extra clone intents to chooser", e)
        }

        return chooserIntent
    }

    private fun launchAddPackIntent(
        identifier: String,
        name: String,
        targetPackage: String? = null
    ) {
        val authority = "${context.packageName}.stickercontentprovider"
        val baseIntent = createStickerPackIntent(identifier, name, authority, targetPackage)

        // Grant read access on StickerContentProvider to all installed WhatsApp variants & clones
        grantStickerUriPermissionsToWhatsAppApps(authority, baseIntent)

        try {
            if (targetPackage.isNullOrBlank()) {
                // Show the phone's default bottom chooser modal so the user can choose
                // between WhatsApp Original, WhatsApp Business, Dual Apps, or Clones
                val chooserIntent = buildWhatsAppChooserIntent(
                    identifier,
                    name,
                    authority,
                    baseIntent
                )
                startActivityForResult(chooserIntent, ADD_PACK_REQUEST_CODE)
            } else {
                startActivityForResult(baseIntent, ADD_PACK_REQUEST_CODE)
            }
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start WhatsApp sticker chooser/intent, retrying direct intent", e)
            try {
                startActivityForResult(baseIntent, ADD_PACK_REQUEST_CODE)
            } catch (e2: Exception) {
                Log.e(TAG, "Failed to start fallback WhatsApp sticker intent", e2)
                pendingPackIdentifier = null
                previouslyWhitelistedPackages = emptySet()
                pendingAddResult?.success(
                    mapOf(
                        "status" to "error",
                        "message" to "Gagal membuka WhatsApp: ${e2.localizedMessage}"
                    )
                )
                pendingAddResult = null
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == ADD_PACK_REQUEST_CODE) {
            val result = pendingAddResult ?: return
            val packId = pendingPackIdentifier
            val beforePackages = previouslyWhitelistedPackages
            pendingAddResult = null
            pendingPackIdentifier = null
            previouslyWhitelistedPackages = emptySet()

            when (resultCode) {
                Activity.RESULT_OK -> {
                    result.success(
                        mapOf(
                            "status" to "success",
                            "message" to "Paket stiker berhasil ditambahkan ke WhatsApp!"
                        )
                    )
                }

                Activity.RESULT_CANCELED -> {
                    val validationError = data?.getStringExtra("validation_error")
                    if (validationError != null) {
                        Log.e(TAG, "WhatsApp validation error: $validationError")
                        result.success(
                            mapOf(
                                "status" to "error",
                                "message" to "Validasi WhatsApp gagal: $validationError"
                            )
                        )
                    } else {
                        // Some OEM system choosers / Dual App bridges return RESULT_CANCELED
                        // even when the pack was successfully added inside the chosen WhatsApp app.
                        val afterPackages = if (packId != null) {
                            getWhitelistedPackages(packId)
                        } else {
                            emptySet()
                        }
                        if ((afterPackages - beforePackages).isNotEmpty()) {
                            result.success(
                                mapOf(
                                    "status" to "success",
                                    "message" to "Paket stiker berhasil ditambahkan ke WhatsApp!"
                                )
                            )
                        } else {
                            result.success(
                                mapOf(
                                    "status" to "cancelled",
                                    "message" to "Penambahan stiker dibatalkan oleh pengguna."
                                )
                            )
                        }
                    }
                }

                else -> {
                    result.success(
                        mapOf(
                            "status" to "error",
                            "message" to "Hasil tidak diketahui dari WhatsApp (kode: $resultCode)"
                        )
                    )
                }
            }
        }
    }

    private fun createNotificationChannel() {
        WeeklyPackNotificationReceiver.ensureChannels(applicationContext)
    }

    private fun getUpdateIconRes(): Int {
        return WeeklyPackNotificationReceiver.getStatusBarIconRes(applicationContext)
    }

    private fun getDownloadIconRes(): Int {
        return WeeklyPackNotificationReceiver.getStatusBarIconRes(applicationContext)
    }

    private fun areNotificationsEnabled(): Boolean {
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            notificationManager.areNotificationsEnabled()
        } else {
            true
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = extractUpdatePayloadFromIntent(intent)
        if (payload != null) {
            val ch = updateNotificationChannel
            if (ch != null) {
                ch.invokeMethod("onNotificationTapped", payload)
            } else {
                pendingNotificationPayload = payload
            }
        }
    }

    private fun extractUpdatePayloadFromIntent(intent: Intent?): Map<String, String>? {
        val action = intent?.getStringExtra("action") ?: return null
        val allowed = setOf(
            "SHOW_APP_UPDATE",
            "INSTALL_APP_UPDATE",
            "OPEN_BERANDA",
            "OPEN_BACKUP",
            "OPEN_PACK",
            "OPEN_CHATBOT_STATUS"
        )
        if (action !in allowed) return null
        val map = mutableMapOf("action" to action)
        intent.getStringExtra("latest_version")?.let { map["version"] = it }
        intent.getStringExtra("version")?.let { map["version"] = it }
        intent.getStringExtra("download_url")?.let { map["downloadUrl"] = it }
        intent.getStringExtra("apk_path")?.let { map["apkPath"] = it }
        intent.getStringExtra("update_title")?.let { map["title"] = it }
        intent.getStringExtra("update_body")?.let { map["body"] = it }
        intent.getStringExtra("pack_id")?.let { map["packId"] = it }
        intent.removeExtra("action")
        return map
    }

    private fun getCurrentInstalledVersion(): String {
        return try {
            val pInfo = packageManager.getPackageInfo(packageName, 0)
            val vName = pInfo.versionName ?: "1.0.6"
            val vCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pInfo.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                pInfo.versionCode.toLong()
            }
            "$vName+$vCode"
        } catch (e: Exception) {
            "1.0.6+7"
        }
    }

    private fun showUpdateNotification(title: String, body: String, version: String, downloadUrl: String) {
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        createNotificationChannel()

        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("action", "SHOW_APP_UPDATE")
            putExtra("latest_version", version)
            putExtra("download_url", downloadUrl)
            putExtra("update_title", title)
            putExtra("update_body", body)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            UPDATE_NOTIFICATION_ID,
            intent,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, WeeklyPackNotificationReceiver.resolveChannelId(UPDATE_CHANNEL_ID))
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val largeIcon = WeeklyPackNotificationReceiver.getSelectedAppLargeIcon(applicationContext)
        builder.setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setSmallIcon(getUpdateIconRes())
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
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            builder.setVisibility(Notification.VISIBILITY_PUBLIC)
            builder.setCategory(Notification.CATEGORY_RECOMMENDATION)
        }

        @Suppress("DEPRECATION")
        builder.setPriority(Notification.PRIORITY_HIGH)

        notificationManager.notify(UPDATE_NOTIFICATION_ID, builder.build())
        BackgroundUpdateCheckJobService.markVersionNotified(applicationContext, version)
    }

    private fun updateDownloadProgress(progress: Int, max: Int, title: String, body: String) {
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        createNotificationChannel()

        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            UPDATE_NOTIFICATION_ID,
            intent,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, WeeklyPackNotificationReceiver.resolveChannelId(UPDATE_CHANNEL_ID))
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val largeIcon = WeeklyPackNotificationReceiver.getSelectedAppLargeIcon(applicationContext)
        builder.setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(getDownloadIconRes())
            .setContentIntent(pendingIntent)
            .setProgress(max, progress, false)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (largeIcon != null) {
            builder.setLargeIcon(largeIcon)
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            builder.setSubText("$progress%")
        }

        notificationManager.notify(UPDATE_NOTIFICATION_ID, builder.build())
    }

    private fun showDownloadComplete(apkPath: String?, title: String, body: String, version: String) {
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        createNotificationChannel()

        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("action", "INSTALL_APP_UPDATE")
            if (apkPath != null) putExtra("apk_path", apkPath)
            putExtra("version", version)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            UPDATE_NOTIFICATION_ID,
            intent,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, WeeklyPackNotificationReceiver.resolveChannelId(UPDATE_CHANNEL_ID))
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val largeIcon = WeeklyPackNotificationReceiver.getSelectedAppLargeIcon(applicationContext)
        builder.setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(getUpdateIconRes())
            .setContentIntent(pendingIntent)
            .setProgress(0, 0, false)
            .setOngoing(false)
            .setAutoCancel(true)
            .setOnlyAlertOnce(false)
        if (largeIcon != null) {
            builder.setLargeIcon(largeIcon)
        }

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            builder.setSound(WeeklyPackNotificationReceiver.getDefaultNotificationSoundUri())
            @Suppress("DEPRECATION")
            builder.setDefaults(Notification.DEFAULT_SOUND or Notification.DEFAULT_VIBRATE)
        }

        @Suppress("DEPRECATION")
        builder.setPriority(Notification.PRIORITY_HIGH)

        notificationManager.notify(UPDATE_NOTIFICATION_ID, builder.build())
        BackgroundUpdateCheckJobService.markVersionNotified(applicationContext, version)
    }

    private fun clearNotification() {
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        notificationManager.cancel(UPDATE_NOTIFICATION_ID)
    }

    private fun isWifiConnected(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val activeNetwork = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(activeNetwork) ?: return false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            } else {
                @Suppress("DEPRECATION")
                val netInfo = cm.activeNetworkInfo
                @Suppress("DEPRECATION")
                netInfo != null && netInfo.isConnected &&
                    netInfo.type == ConnectivityManager.TYPE_WIFI
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun hasActiveNetworkSignal(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val activeNetwork = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(activeNetwork) ?: return false
                val hasTransport = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
                hasTransport && caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            } else {
                @Suppress("DEPRECATION")
                val netInfo = cm.activeNetworkInfo
                @Suppress("DEPRECATION")
                netInfo != null && netInfo.isConnected
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error checking network signal", e)
            false
        }
    }

    private fun verifyInternetQuota(): Boolean {
        try {
            val url = URL("https://connectivitycheck.gstatic.com/generate_204")
            val conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 2500
                readTimeout = 2500
                instanceFollowRedirects = false
                useCaches = false
            }
            try {
                val responseCode = conn.responseCode
                if (responseCode == 204) {
                    return true
                }
            } finally {
                conn.disconnect()
            }
        } catch (_: Exception) {
            // Fall through to DNS + OS network validation fallback
        }

        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            val osValidated = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && cm != null) {
                val activeNetwork = cm.activeNetwork
                val caps = if (activeNetwork != null) cm.getNetworkCapabilities(activeNetwork) else null
                caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) == true
            } else {
                true
            }
            if (!osValidated) return false
            val address = InetAddress.getByName("whatsapp.com")
            !address.hostAddress.isNullOrEmpty()
        } catch (_: Exception) {
            false
        }
    }

    override fun onPause() {
        super.onPause()
        stopStickerAudioPlayback(notifyDart = true)
    }

    override fun onStop() {
        super.onStop()
        AppIconManager.flushPendingOnBackground(applicationContext)
    }

    override fun onDestroy() {
        stopStickerAudioPlayback(notifyDart = false)
        AppIconManager.flushPendingOnBackground(applicationContext)
        super.onDestroy()
    }

    private fun startStickerAudioPlayback(audioPath: String, maxDurationMs: Int): Boolean {
        stopStickerAudioPlayback(notifyDart = false)
        val file = File(audioPath)
        if (!file.exists() || file.length() <= 0L) {
            return false
        }

        return try {
            val player = MediaPlayer()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                player.setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
            }
            player.setDataSource(file.absolutePath)
            player.isLooping = false
            player.setOnCompletionListener {
                stopStickerAudioPlayback(notifyDart = true)
            }
            player.setOnErrorListener { _, _, _ ->
                stopStickerAudioPlayback(notifyDart = true)
                true
            }
            player.prepare()
            player.start()

            stickerAudioPlayer = player
            currentAudioPath = audioPath

            val cappedMs = maxDurationMs.coerceIn(500, 15000).toLong()
            val stopTask = Runnable {
                if (currentAudioPath == audioPath) {
                    stopStickerAudioPlayback(notifyDart = true)
                }
            }
            audioStopRunnable = stopTask
            // Add a 350ms safety tail so MediaPlayer's onCompletionListener finishes naturally
            // without clipping the last syllable due to AAC/Opus packet rounding.
            mainHandler.postDelayed(stopTask, cappedMs + 350L)
            true
        } catch (e: Exception) {
            Log.e(TAG, "Failed to play sticker audio: $audioPath", e)
            stopStickerAudioPlayback(notifyDart = false)
            false
        }
    }

    private fun stopStickerAudioPlayback(notifyDart: Boolean) {
        audioStopRunnable?.let { mainHandler.removeCallbacks(it) }
        audioStopRunnable = null
        val finishedPath = currentAudioPath
        currentAudioPath = null

        val player = stickerAudioPlayer
        stickerAudioPlayer = null
        if (player != null) {
            try {
                if (player.isPlaying) {
                    player.stop()
                }
            } catch (_: Exception) {
            }
            try {
                player.release()
            } catch (_: Exception) {
            }
        }

        if (notifyDart && finishedPath != null) {
            runOnUiThread {
                try {
                    stickersMethodChannel?.invokeMethod(
                        "onStickerAudioStopped",
                        mapOf("audioPath" to finishedPath)
                    )
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun findAudioTrackIndex(videoPath: String): Pair<Int, String?> {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(videoPath)
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME)
                if (mime != null && mime.startsWith("audio/")) {
                    return Pair(i, mime)
                }
            }
            Pair(-1, null)
        } catch (_: Exception) {
            Pair(-1, null)
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun extractAudioSegmentFile(
        videoFile: File,
        outputDir: File,
        maxDurationUs: Long
    ): File? {
        val (audioTrackIndex, audioMime) = findAudioTrackIndex(videoFile.absolutePath)
        if (audioTrackIndex < 0) return null

        val ts = System.nanoTime()
        val useWebm = audioMime == "audio/opus" || audioMime == "audio/vorbis"
        val ext = if (useWebm && Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) "webm" else "m4a"
        val outFile = File(outputDir, "extracted_audio_$ts.$ext")

        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        var muxerStarted = false

        try {
            extractor.setDataSource(videoFile.absolutePath)
            val trackFormat = extractor.getTrackFormat(audioTrackIndex)
            extractor.selectTrack(audioTrackIndex)

            val muxerFormat = if (useWebm && Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM
            } else {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            }

            muxer = MediaMuxer(outFile.absolutePath, muxerFormat)
            val dstTrack = muxer.addTrack(trackFormat)
            muxer.start()
            muxerStarted = true

            val buffer = ByteBuffer.allocate(256 * 1024)
            val bufferInfo = MediaCodec.BufferInfo()
            var wroteSamples = 0

            while (true) {
                val sampleSize = extractor.readSampleData(buffer, 0)
                if (sampleSize < 0) break

                val sampleTimeUs = extractor.sampleTime
                // Keep a 250ms AAC/Opus packet-boundary cushion so trailing audio is never clipped.
                if (sampleTimeUs > maxDurationUs + 250_000L && wroteSamples > 0) {
                    break
                }

                var codecFlags = 0
                val sampleFlags = extractor.sampleFlags
                if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
                    codecFlags = codecFlags or MediaCodec.BUFFER_FLAG_KEY_FRAME
                }

                bufferInfo.offset = 0
                bufferInfo.size = sampleSize
                bufferInfo.presentationTimeUs = sampleTimeUs.coerceAtLeast(0L)
                bufferInfo.flags = codecFlags

                muxer.writeSampleData(dstTrack, buffer, bufferInfo)
                wroteSamples++
                extractor.advance()
            }

            muxer.stop()
            muxerStarted = false

            if (wroteSamples > 0 && outFile.exists() && outFile.length() > 0L) {
                return outFile
            }
        } catch (e: Exception) {
            Log.w(TAG, "Direct audio remux failed ($audioMime), trying container fallback", e)
        } finally {
            if (muxer != null) {
                if (muxerStarted) {
                    try {
                        muxer.stop()
                    } catch (_: Exception) {
                    }
                }
                try {
                    muxer.release()
                } catch (_: Exception) {
                }
            }
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }

        if (outFile.exists()) {
            outFile.delete()
        }

        // Fallback for non-AAC/Opus codecs (e.g. MP3/PCM in <=15s clip): copy media for MediaPlayer
        if (videoFile.length() <= 25L * 1024L * 1024L) {
            val fallbackExt = videoFile.extension.ifBlank { "mp4" }
            val fallbackFile = File(outputDir, "extracted_audio_$ts.$fallbackExt")
            return try {
                videoFile.copyTo(fallbackFile, overwrite = true)
                fallbackFile
            } catch (_: Exception) {
                null
            }
        }
        return null
    }

    private fun probeVideoFrameRate(videoPath: String): Double {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(videoPath)
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME)
                if (mime != null && mime.startsWith("video/") && format.containsKey(MediaFormat.KEY_FRAME_RATE)) {
                    val fps = try {
                        format.getInteger(MediaFormat.KEY_FRAME_RATE).toDouble()
                    } catch (_: Exception) {
                        try {
                            format.getFloat(MediaFormat.KEY_FRAME_RATE).toDouble()
                        } catch (_: Exception) {
                            0.0
                        }
                    }
                    if (fps in 5.0..240.0) return fps
                }
            }
            0.0
        } catch (_: Exception) {
            0.0
        } finally {
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun encodeFrameToWebpBytes(bitmap: Bitmap, maxDim: Int): ByteArray {
        val finalBmp = if (bitmap.width > maxDim || bitmap.height > maxDim) {
            val s = minOf(maxDim.toFloat() / bitmap.width, maxDim.toFloat() / bitmap.height)
            Bitmap.createScaledBitmap(
                bitmap,
                (bitmap.width * s).roundToInt().coerceAtLeast(1),
                (bitmap.height * s).roundToInt().coerceAtLeast(1),
                true
            )
        } else {
            bitmap
        }

        val baos = ByteArrayOutputStream()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            finalBmp.compress(Bitmap.CompressFormat.WEBP_LOSSY, 92, baos)
        } else {
            @Suppress("DEPRECATION")
            finalBmp.compress(Bitmap.CompressFormat.WEBP, 92, baos)
        }
        if (finalBmp !== bitmap) {
            finalBmp.recycle()
        }
        return baos.toByteArray()
    }

    private fun processVideoWithAudioFile(
        videoFile: File,
        outputDir: File,
        maxDurationMs: Int
    ): Map<String, Any?> {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(videoFile.absolutePath)
            val durationStr = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            val videoDurationMs = durationStr?.toLongOrNull() ?: 0L
            if (videoDurationMs <= 0L) {
                return mapOf(
                    "ok" to false,
                    "errorCode" to "INVALID_VIDEO",
                    "errorMessage" to "Durasi berkas video tidak dapat dibaca atau berkas rusak."
                )
            }

            // Allow up to +500ms tolerance for AAC packet rounding on 15.0s gallery videos
            if (videoDurationMs > maxDurationMs.toLong() + 500L) {
                val maxSecs = (maxDurationMs / 1000).coerceAtLeast(1)
                return mapOf(
                    "ok" to false,
                    "errorCode" to "DURATION_EXCEEDED",
                    "errorMessage" to "Durasi video melebihi batas maksimal $maxSecs detik.",
                    "originalDurationMs" to videoDurationMs.toInt()
                )
            }

            val hasAudioMeta = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO)
                ?.equals("yes", ignoreCase = true) == true
            val (audioTrackIndex, _) = findAudioTrackIndex(videoFile.absolutePath)
            if (!hasAudioMeta && audioTrackIndex < 0) {
                return mapOf(
                    "ok" to false,
                    "errorCode" to "NO_AUDIO",
                    "errorMessage" to "Video tidak memiliki suara (audio). Pilih video dengan suara.",
                    "originalDurationMs" to videoDurationMs.toInt()
                )
            }

            val effectiveDurationMs = minOf(videoDurationMs, maxDurationMs.toLong()).toInt()
            val audioFile = extractAudioSegmentFile(
                videoFile = videoFile,
                outputDir = outputDir,
                maxDurationUs = effectiveDurationMs * 1000L
            )
            if (audioFile == null || !audioFile.exists() || audioFile.length() <= 0L) {
                return mapOf(
                    "ok" to false,
                    "errorCode" to "NO_AUDIO",
                    "errorMessage" to "Trek audio pada video tidak dapat diekstrak atau kosong.",
                    "originalDurationMs" to videoDurationMs.toInt()
                )
            }

            val rawWidth = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
                ?.toIntOrNull() ?: 480
            val rawHeight = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
                ?.toIntOrNull() ?: 480
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)
                ?.toIntOrNull() ?: 0
            val orientedW = if (rotation == 90 || rotation == 270) rawHeight else rawWidth
            val orientedH = if (rotation == 90 || rotation == 270) rawWidth else rawHeight
            // Match 512px sticker canvas so frames stay crisp without upscaling blur
            val maxDim = 512
            val scale = minOf(
                maxDim.toFloat() / orientedW.coerceAtLeast(1),
                maxDim.toFloat() / orientedH.coerceAtLeast(1),
                1.0f
            )
            val targetW = (orientedW * scale).roundToInt().coerceAtLeast(1)
            val targetH = (orientedH * scale).roundToInt().coerceAtLeast(1)

            val totalVideoFrames = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)
                    ?.toIntOrNull() ?: 0
            } else {
                0
            }
            val metaFps = probeVideoFrameRate(videoFile.absolutePath)
            val inferredFps = when {
                metaFps > 0.0 -> metaFps
                totalVideoFrames > 1 && videoDurationMs > 0L ->
                    (totalVideoFrames * 1000.0) / videoDurationMs.toDouble()
                else -> 24.0
            }
            // Preserve exact native FPS up to 30fps (clean 2:1 cadence for 60fps videos)
            val targetFps = if (inferredFps > 36.0) 30.0 else inferredFps.coerceIn(10.0, 30.0)
            // 300 frames = 20 FPS for full 15s, 30 FPS for <=10s without excessive memory pressure
            val maxExtractFrames = 300
            val targetFrames = ((effectiveDurationMs * targetFps) / 1000.0)
                .roundToInt()
                .coerceIn(2, maxExtractFrames)

            val frameByteArrays = ArrayList<ByteArray>(targetFrames)

            // Fast sequential hardware frame extraction on Android 9+ (API 28+): avoids keyframe seek jitter
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && totalVideoFrames > 1) {
                try {
                    val framesInWindow = ((totalVideoFrames.toDouble() * effectiveDurationMs) /
                        videoDurationMs.coerceAtLeast(1L))
                        .roundToInt()
                        .coerceIn(2, totalVideoFrames)
                    val desiredCount = minOf(targetFrames, framesInWindow)
                    val wantedIndices = LinkedHashSet<Int>(desiredCount)
                    for (k in 0 until desiredCount) {
                        val idx = if (desiredCount <= 1) 0 else
                            ((k.toLong() * (framesInWindow - 1)) / (desiredCount - 1)).toInt()
                                .coerceIn(0, framesInWindow - 1)
                        wantedIndices.add(idx)
                    }

                    val batchSize = 6
                    var cursor = 0
                    while (cursor < framesInWindow) {
                        val count = minOf(batchSize, framesInWindow - cursor)
                        val batchEnd = cursor + count
                        var batchHasWanted = false
                        for (j in cursor until batchEnd) {
                            if (wantedIndices.contains(j)) {
                                batchHasWanted = true
                                break
                            }
                        }
                        if (batchHasWanted) {
                            val batch = retriever.getFramesAtIndex(cursor, count)
                            for (offset in batch.indices) {
                                val bmp = batch[offset]
                                try {
                                    if (wantedIndices.contains(cursor + offset)) {
                                        frameByteArrays.add(encodeFrameToWebpBytes(bmp, maxDim))
                                    }
                                } finally {
                                    bmp.recycle()
                                }
                            }
                        }
                        cursor = batchEnd
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "Sequential getFramesAtIndex failed, falling back to timestamp seek", e)
                    frameByteArrays.clear()
                }
            }

            // Fallback for Android < 9 or variable/unindexed containers
            if (frameByteArrays.isEmpty()) {
                val intervalUs = (effectiveDurationMs * 1000L) / targetFrames.coerceAtLeast(1)
                for (i in 0 until targetFrames) {
                    val timeUs = i * intervalUs
                    val bitmap: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                        retriever.getScaledFrameAtTime(
                            timeUs,
                            MediaMetadataRetriever.OPTION_CLOSEST,
                            targetW,
                            targetH
                        ) ?: retriever.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST)
                    } else {
                        retriever.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST)
                    }
                    if (bitmap != null) {
                        try {
                            frameByteArrays.add(encodeFrameToWebpBytes(bitmap, maxDim))
                        } finally {
                            bitmap.recycle()
                        }
                    }
                }
            }

            if (frameByteArrays.isEmpty()) {
                audioFile.delete()
                return mapOf(
                    "ok" to false,
                    "errorCode" to "FRAME_EXTRACTION_FAILED",
                    "errorMessage" to "Gagal membaca frame visual dari berkas video."
                )
            }

            // Ensure at least 2 frames for animated WebP compliance
            if (frameByteArrays.size == 1) {
                frameByteArrays.add(frameByteArrays[0])
            }

            // Distribute exact millisecond durations so total animation time matches audio without drift
            val actualCount = frameByteArrays.size
            val frameDurations = ArrayList<Int>(actualCount)
            var prevMs = 0
            for (k in 0 until actualCount) {
                val nextMs = (((k + 1).toLong() * effectiveDurationMs) / actualCount).toInt()
                frameDurations.add((nextMs - prevMs).coerceAtLeast(16))
                prevMs = nextMs
            }
            val avgFrameDurationMs = (effectiveDurationMs.toDouble() / actualCount)
                .roundToInt()
                .coerceAtLeast(16)

            return mapOf(
                "ok" to true,
                "hasAudio" to true,
                "frames" to frameByteArrays,
                "frameDurationMs" to avgFrameDurationMs,
                "frameDurations" to frameDurations,
                "totalDurationMs" to effectiveDurationMs,
                "originalDurationMs" to videoDurationMs.toInt(),
                "audioFilePath" to audioFile.absolutePath,
                "audioExtension" to audioFile.extension.ifBlank { "m4a" }
            )
        } catch (e: Exception) {
            Log.e(TAG, "Failed to process video with audio", e)
            return mapOf(
                "ok" to false,
                "errorCode" to "EXTRACTION_ERROR",
                "errorMessage" to "Gagal memproses video: ${e.localizedMessage ?: "Format tidak didukung"}"
            )
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }
}
