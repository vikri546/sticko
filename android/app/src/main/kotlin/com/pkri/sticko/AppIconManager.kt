package com.pkri.sticko

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log

/**
 * Reliable Android dynamic launcher icon manager using `<activity-alias>`.
 *
 * Production strategy (matching Android 12–16 / MIUI / HyperOS / OneUI / Pixel requirements):
 * 1. Persists the desired variant (`classic` | `modern`) in SharedPreferences.
 * 2. Defers the actual component disable (`flags = 0`) until `MainActivity.onStop()`
 *    so the app stays alive smoothly in the foreground while avoiding Android's 10-second
 *    `BROADCAST_DELAY_DONT_KILL` debounce when the user returns to the home screen.
 * 3. Uses Android 13+ (API 33+) atomic `PackageManager.setComponentEnabledSettings(...)`
 *    to emit one clean `ACTION_PACKAGE_CHANGED` broadcast to the system launcher.
 */
object AppIconManager {
    private const val TAG = "AppIconManager"
    private const val PREFS_NAME = "sticko_launcher_icon_prefs"
    private const val KEY_DESIRED_VARIANT = "desired_variant"
    private const val KEY_PENDING_FLUSH = "pending_flush"

    private const val ALIAS_CLASSIC = ".MainActivityClassic"
    private const val ALIAS_MODERN = ".MainActivityModern"

    fun getCurrentVariant(context: Context): String {
        val appCtx = context.applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val saved = prefs.getString(KEY_DESIRED_VARIANT, null)
        if (saved == "classic" || saved == "modern") {
            return saved
        }
        val pm = appCtx.packageManager
        val pkg = appCtx.packageName
        val modernState = pm.getComponentEnabledSetting(
            ComponentName(pkg, "$pkg$ALIAS_MODERN")
        )
        return if (modernState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
            "modern"
        } else {
            "classic"
        }
    }

    /**
     * Record the user's chosen launcher icon variant and queue an atomic swap on `onStop()`.
     * If the target alias is already active and the other is already disabled, marks synced.
     */
    fun scheduleIconChange(context: Context, rawVariant: String): Boolean {
        val appCtx = context.applicationContext
        val variant = if (rawVariant.trim().lowercase() == "modern") "modern" else "classic"
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        val alreadySynced = isAliasStateSynced(appCtx, variant)
        prefs.edit()
            .putString(KEY_DESIRED_VARIANT, variant)
            .putBoolean(KEY_PENDING_FLUSH, !alreadySynced)
            .apply()

        Log.i(TAG, "Scheduled launcher icon variant=$variant (alreadySynced=$alreadySynced)")
        return true
    }

    /**
     * Commit any pending icon change when `MainActivity` moves to the background (`onStop`).
     * Passing `flags = 0` skips AOSP's 10-second `BROADCAST_DELAY_DONT_KILL` debounce so
     * launchers (Pixel / Samsung OneUI / Xiaomi HyperOS / ColorOS) redraw immediately.
     */
    fun flushPendingOnBackground(context: Context) {
        val appCtx = context.applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_PENDING_FLUSH, false)) return

        val variant = prefs.getString(KEY_DESIRED_VARIANT, "classic") ?: "classic"
        prefs.edit().putBoolean(KEY_PENDING_FLUSH, false).apply()

        applyAliasNow(appCtx, variant, dontKillApp = false)
    }

    /**
     * Re-apply saved icon after APK update (`MY_PACKAGE_REPLACED`) without killing foreground tasks.
     */
    fun syncAfterPackageUpdate(context: Context) {
        val appCtx = context.applicationContext
        val prefs = appCtx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val saved = prefs.getString(KEY_DESIRED_VARIANT, null) ?: return
        if (!isAliasStateSynced(appCtx, saved)) {
            applyAliasNow(appCtx, saved, dontKillApp = true)
        }
    }

    private fun isAliasStateSynced(appCtx: Context, variant: String): Boolean {
        val pm = appCtx.packageManager
        val pkg = appCtx.packageName
        val useModern = variant == "modern"

        val classicState = pm.getComponentEnabledSetting(ComponentName(pkg, "$pkg$ALIAS_CLASSIC"))
        val modernState = pm.getComponentEnabledSetting(ComponentName(pkg, "$pkg$ALIAS_MODERN"))

        val classicEnabled = classicState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
            classicState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
        val modernEnabled = modernState == PackageManager.COMPONENT_ENABLED_STATE_ENABLED

        return if (useModern) {
            modernEnabled && classicState == PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        } else {
            classicEnabled && !modernEnabled
        }
    }

    private fun applyAliasNow(appCtx: Context, variant: String, dontKillApp: Boolean): Boolean {
        val pm = appCtx.packageManager
        val pkg = appCtx.packageName
        val useModern = variant == "modern"

        val enableComp = ComponentName(pkg, "$pkg${if (useModern) ALIAS_MODERN else ALIAS_CLASSIC}")
        val disableComp = ComponentName(pkg, "$pkg${if (useModern) ALIAS_CLASSIC else ALIAS_MODERN}")
        val disableFlag = if (dontKillApp) PackageManager.DONT_KILL_APP else 0

        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                // Atomic batch transaction on Android 13+: enables new alias and disables old
                // alias together in a single PackageManager commit & single launcher broadcast.
                val settings = listOf(
                    PackageManager.ComponentEnabledSetting(
                        enableComp,
                        PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                        disableFlag
                    ),
                    PackageManager.ComponentEnabledSetting(
                        disableComp,
                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                        disableFlag
                    )
                )
                pm.setComponentEnabledSettings(settings)
            } else {
                pm.setComponentEnabledSetting(
                    enableComp,
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                    PackageManager.DONT_KILL_APP
                )
                pm.setComponentEnabledSetting(
                    disableComp,
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    disableFlag
                )
            }
            Log.i(TAG, "Applied launcher icon variant=$variant (disableFlag=$disableFlag)")
            true
        } catch (e: Exception) {
            Log.w(TAG, "Failed to apply launcher icon variant=$variant", e)
            false
        }
    }
}

/**
 * Restores the user's selected launcher icon alias if an APK update resets manifest defaults.
 */
class AppIconSyncReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            AppIconManager.syncAfterPackageUpdate(context)
        }
    }
}
