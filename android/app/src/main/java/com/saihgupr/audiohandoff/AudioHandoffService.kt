package com.saihgupr.audiohandoff

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.media.AudioPlaybackConfiguration
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.NotificationCompat

class AudioHandoffService : Service() {

    companion object {
        private const val TAG = "AHService"
        private const val CHANNEL_ID = "audio_handoff_service_channel"
        private const val NOTIFICATION_ID = 1001

        fun startService(context: Context) {
            val intent = Intent(context, AudioHandoffService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }
    }

    private var audioManager: AudioManager? = null
    private var playbackCallback: AudioManager.AudioPlaybackCallback? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingAudioStreamRunnable: Runnable? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        Log.i(TAG, "AudioHandoffService onCreate")
        createNotificationChannel()
        startForeground(NOTIFICATION_ID, buildNotification())

        // Start coordinator and mesh socket
        HandoffCoordinator.getInstance(this).start()

        // Register AudioManager AudioPlaybackCallback as an additional layer of detection
        registerAudioPlaybackCallback()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.i(TAG, "AudioHandoffService onStartCommand")
        HandoffCoordinator.getInstance(this).start()
        return START_STICKY
    }

    override fun onDestroy() {
        super.onDestroy()
        Log.i(TAG, "AudioHandoffService onDestroy")
        unregisterAudioPlaybackCallback()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "AudioHandoff Background Service",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps AudioHandoff mesh active in the background"
                setShowBadge(false)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager?.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val launchIntent = Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("AudioHandoff Active")
            .setContentText("Automatic Bluetooth routing on UDP 58240")
            .setSmallIcon(R.drawable.ic_launcher_foreground)
            .setContentIntent(pendingIntent)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true)
            .build()
    }

    private var lastReportedAudioApp: String? = null

    private data class StreamClientInfo(
        val uid: Int,
        val packages: List<String>,
        val isSystem: Boolean
    )

    private fun extractClientInfo(config: AudioPlaybackConfiguration): StreamClientInfo {
        var uid = -1

        // 1. Try reflection for getClientUid()
        try {
            val method = config.javaClass.getMethod("getClientUid")
            val res = method.invoke(config)
            if (res is Int && res > 0) {
                uid = res
            }
        } catch (_: Throwable) {}

        // 2. Try reflection for mClientUid field
        if (uid <= 0) {
            try {
                val field = config.javaClass.getDeclaredField("mClientUid")
                field.isAccessible = true
                val res = field.getInt(config)
                if (res > 0) {
                    uid = res
                }
            } catch (_: Throwable) {}
        }

        // 3. Fallback: Parse toString() for "u/pid:<uid>/<pid>"
        if (uid <= 0) {
            try {
                val str = config.toString()
                val match = Regex("""u/pid:(\d+)""").find(str)
                if (match != null) {
                    uid = match.groupValues[1].toIntOrNull() ?: -1
                }
            } catch (_: Throwable) {}
        }

        val isSystem = uid in 1 until 10000 // Android Process.FIRST_APPLICATION_UID = 10000
        val pkgs = if (uid >= 10000) {
            try {
                packageManager.getPackagesForUid(uid)?.toList() ?: emptyList()
            } catch (_: Throwable) {
                emptyList()
            }
        } else {
            emptyList()
        }

        return StreamClientInfo(uid, pkgs, isSystem)
    }

    private fun getForegroundPackage(): String? {
        try {
            val usm = getSystemService(Context.USAGE_STATS_SERVICE) as? UsageStatsManager
            if (usm != null) {
                val time = System.currentTimeMillis()
                val events = usm.queryEvents(time - 30_000, time)
                val event = UsageEvents.Event()
                var lastResumedApp: String? = null
                var lastResumedTime = 0L

                while (events.hasNextEvent()) {
                    events.getNextEvent(event)
                    if (event.eventType == UsageEvents.Event.ACTIVITY_RESUMED) {
                        if (event.timeStamp >= lastResumedTime) {
                            lastResumedApp = event.packageName
                            lastResumedTime = event.timeStamp
                        }
                    }
                }

                if (!lastResumedApp.isNullOrBlank()) {
                    return lastResumedApp
                }

                val stats = usm.queryUsageStats(UsageStatsManager.INTERVAL_DAILY, time - 60_000, time)
                val mostRecent = stats?.maxByOrNull { it.lastTimeUsed }?.packageName
                if (!mostRecent.isNullOrBlank()) {
                    return mostRecent
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Error querying UsageStatsManager: ${e.message}")
        }

        try {
            val am = getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            val tasks = am?.getRunningTasks(1)
            val topPkg = tasks?.firstOrNull()?.topActivity?.packageName
            if (!topPkg.isNullOrBlank()) {
                return topPkg
            }
        } catch (_: Exception) {}

        return null
    }

    private fun registerAudioPlaybackCallback() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                playbackCallback = object : AudioManager.AudioPlaybackCallback() {
                    override fun onPlaybackConfigChanged(configs: List<AudioPlaybackConfiguration>) {
                        val fgApp = getForegroundPackage()
                        Log.d(TAG, "AudioPlaybackCallback: raw configs = ${configs.size}, foregroundApp = $fgApp")

                        // If the currently active foreground app is in the excluded apps list, NEVER trigger handoff!
                        if (!fgApp.isNullOrBlank() && Prefs.isPackageIgnored(this@AudioHandoffService, fgApp)) {
                            Log.i(TAG, "Suppressing audio stream because foreground app '$fgApp' is in excluded apps list")
                            pendingAudioStreamRunnable?.let {
                                mainHandler.removeCallbacks(it)
                                pendingAudioStreamRunnable = null
                            }
                            if (lastReportedAudioApp != null) {
                                val appToStop = lastReportedAudioApp ?: fgApp
                                lastReportedAudioApp = null
                                HandoffCoordinator.getInstance(this@AudioHandoffService)
                                    .onPlaybackStateChanged(false, appToStop, "")
                            }
                            return
                        }

                        val eligibleConfigs = mutableListOf<Pair<AudioPlaybackConfiguration, List<String>>>()

                        for (config in configs) {
                            val usage = config.audioAttributes.usage
                            val isValidUsage = (usage == android.media.AudioAttributes.USAGE_MEDIA ||
                                               usage == android.media.AudioAttributes.USAGE_GAME ||
                                               usage == android.media.AudioAttributes.USAGE_UNKNOWN)
                            if (!isValidUsage) continue

                            val clientInfo = extractClientInfo(config)
                            Log.d(TAG, "AudioPlaybackConfig: uid=${clientInfo.uid}, isSystem=${clientInfo.isSystem}, pkgs=${clientInfo.packages}, config=$config")

                            // Ignore system audio (UI clicks, beeps, system alerts)
                            if (clientInfo.isSystem) {
                                Log.d(TAG, "Ignoring system audio stream (UID ${clientInfo.uid})")
                                continue
                            }

                            // Ignore our own app audio
                            if (clientInfo.packages.contains(packageName)) {
                                continue
                            }

                            // Suppress streams from excluded/ignored packages
                            val isExcluded = clientInfo.packages.any { Prefs.isPackageIgnored(this@AudioHandoffService, it) }
                            if (isExcluded) {
                                Log.i(TAG, "Suppressing audio stream from excluded package(s): ${clientInfo.packages}")
                                continue
                            }

                            eligibleConfigs.add(Pair(config, clientInfo.packages))
                        }

                        val isPlaying = eligibleConfigs.isNotEmpty()
                        Log.d(TAG, "AudioPlaybackCallback: eligible audio streams = ${eligibleConfigs.size} (raw configs = ${configs.size})")

                        pendingAudioStreamRunnable?.let {
                            mainHandler.removeCallbacks(it)
                            pendingAudioStreamRunnable = null
                        }

                        if (isPlaying) {
                            val detectedFromConfig = eligibleConfigs.firstNotNullOfOrNull { it.second.firstOrNull() }
                            val detectedApp = when {
                                !detectedFromConfig.isNullOrBlank() -> detectedFromConfig
                                !fgApp.isNullOrBlank() && fgApp != packageName -> fgApp
                                else -> "AudioStream"
                            }

                            if (Prefs.isPackageIgnored(this@AudioHandoffService, detectedApp)) {
                                Log.i(TAG, "AudioPlaybackCallback: detectedApp '$detectedApp' is excluded, ignoring")
                                return
                            }

                            // Debounce by 400ms to ignore short UI sounds, remote navigation clicks, etc.
                            val runnable = Runnable {
                                pendingAudioStreamRunnable = null
                                lastReportedAudioApp = detectedApp
                                Log.i(TAG, "AudioPlaybackCallback: sustained audio stream detected from $detectedApp -> onPlaybackStateChanged(true)")
                                HandoffCoordinator.getInstance(this@AudioHandoffService)
                                    .onPlaybackStateChanged(true, detectedApp, "")
                            }
                            pendingAudioStreamRunnable = runnable
                            mainHandler.postDelayed(runnable, 400L)
                        } else {
                            // Audio stream ended
                            val appToStop = lastReportedAudioApp ?: "AudioStream"
                            lastReportedAudioApp = null
                            HandoffCoordinator.getInstance(this@AudioHandoffService)
                                .onPlaybackStateChanged(false, appToStop, "")
                        }
                    }
                }
                playbackCallback?.let {
                    audioManager?.registerAudioPlaybackCallback(it, mainHandler)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Failed to register AudioPlaybackCallback: ${e.message}")
            }
        }
    }

    private fun unregisterAudioPlaybackCallback() {
        pendingAudioStreamRunnable?.let {
            mainHandler.removeCallbacks(it)
            pendingAudioStreamRunnable = null
        }
        lastReportedAudioApp = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                playbackCallback?.let {
                    audioManager?.unregisterAudioPlaybackCallback(it)
                }
                playbackCallback = null
            } catch (e: Exception) {
                Log.w(TAG, "Failed to unregister AudioPlaybackCallback: ${e.message}")
            }
        }
    }
}
