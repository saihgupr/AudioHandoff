package com.saihgupr.audiohandoff

import android.content.Context
import android.content.SharedPreferences

object Prefs {
    private const val PREFS_NAME = "audio_handoff_prefs"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_SHOW_NOTIFICATIONS = "show_notifications"
    private const val KEY_MANAGED_HEADPHONES = "managed_headphones"
    private const val KEY_MIN_PLAYBACK_DURATION_SEC = "min_playback_duration_sec"
    const val DEFAULT_MIN_PLAYBACK_DURATION_SEC = 60

    private fun getPrefs(context: Context): SharedPreferences {
        return context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    fun isEnabled(context: Context): Boolean {
        return getPrefs(context).getBoolean(KEY_ENABLED, true)
    }

    fun setEnabled(context: Context, enabled: Boolean) {
        getPrefs(context).edit().putBoolean(KEY_ENABLED, enabled).apply()
    }

    fun showNotifications(context: Context): Boolean {
        return getPrefs(context).getBoolean(KEY_SHOW_NOTIFICATIONS, true)
    }

    fun setShowNotifications(context: Context, show: Boolean) {
        getPrefs(context).edit().putBoolean(KEY_SHOW_NOTIFICATIONS, show).apply()
    }

    fun areToastsEnabled(context: Context): Boolean {
        return showNotifications(context)
    }

    fun setAreToastsEnabled(context: Context, enabled: Boolean) {
        setShowNotifications(context, enabled)
    }

    private const val KEY_AUTO_TRANSFER_WHEN_PLAYING = "ah_auto_transfer_when_playing"

    fun isAutoTransferWhenPlayingEnabled(context: Context): Boolean {
        return getPrefs(context).getBoolean(KEY_AUTO_TRANSFER_WHEN_PLAYING, true)
    }

    fun setAutoTransferWhenPlayingEnabled(context: Context, enabled: Boolean) {
        getPrefs(context).edit().putBoolean(KEY_AUTO_TRANSFER_WHEN_PLAYING, enabled).apply()
    }

    fun getManagedHeadphones(context: Context): Set<String> {
        val set = getPrefs(context).getStringSet(KEY_MANAGED_HEADPHONES, null)
        return set ?: emptySet()
    }

    fun setManagedHeadphones(context: Context, headphones: Set<String>) {
        getPrefs(context).edit().putStringSet(KEY_MANAGED_HEADPHONES, headphones).apply()
    }

    fun toggleManagedHeadphone(context: Context, key: String): Boolean {
        val current = getManagedHeadphones(context).toMutableSet()
        val isAdded: Boolean
        if (current.contains(key)) {
            current.remove(key)
            isAdded = false
        } else {
            current.add(key)
            isAdded = true
        }
        setManagedHeadphones(context, current)
        return isAdded
    }

    fun getMinPlaybackDurationSec(context: Context): Int {
        return getPrefs(context).getInt(KEY_MIN_PLAYBACK_DURATION_SEC, DEFAULT_MIN_PLAYBACK_DURATION_SEC)
    }

    fun setMinPlaybackDurationSec(context: Context, sec: Int) {
        getPrefs(context).edit().putInt(KEY_MIN_PLAYBACK_DURATION_SEC, sec).apply()
    }

    private const val KEY_DEVICE_ID = "device_id"

    fun getDeviceId(context: Context): String? {
        return getPrefs(context).getString(KEY_DEVICE_ID, null)
    }

    fun setDeviceId(context: Context, deviceId: String) {
        getPrefs(context).edit().putString(KEY_DEVICE_ID, deviceId).apply()
    }

    private const val KEY_IGNORED_PACKAGES = "ignored_packages"
    val DEFAULT_IGNORED_PACKAGES: Set<String> = setOf("com.phlox.tvwebbrowser", "com.tvbro")

    fun getIgnoredPackages(context: Context): Set<String> {
        val set = getPrefs(context).getStringSet(KEY_IGNORED_PACKAGES, null)
        return set ?: DEFAULT_IGNORED_PACKAGES
    }

    fun setIgnoredPackages(context: Context, packages: Set<String>) {
        getPrefs(context).edit().putStringSet(KEY_IGNORED_PACKAGES, packages).apply()
    }

    fun isPackageIgnored(context: Context, packageName: String?): Boolean {
        if (packageName.isNullOrBlank()) return false
        return getIgnoredPackages(context).contains(packageName)
    }

    fun toggleIgnoredPackage(context: Context, packageName: String): Boolean {
        val current = getIgnoredPackages(context).toMutableSet()
        val isAdded: Boolean
        if (current.contains(packageName)) {
            current.remove(packageName)
            isAdded = false
        } else {
            current.add(packageName)
            isAdded = true
        }
        setIgnoredPackages(context, current)
        return isAdded
    }

    fun isHeadphoneManaged(context: Context, name: String, address: String): Boolean {
        val managed = getManagedHeadphones(context)
        if (managed.isEmpty()) {
            val lower = name.lowercase()
            val audioKeywords = listOf("wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5")
            return audioKeywords.any { lower.contains(it) }
        }
        return managed.contains(address) || managed.contains(name)
    }
}
