package com.saihgupr.audiohandoff

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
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

    private fun registerAudioPlaybackCallback() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                playbackCallback = object : AudioManager.AudioPlaybackCallback() {
                    override fun onPlaybackConfigChanged(configs: List<AudioPlaybackConfiguration>) {
                        val activeConfigs = configs.filter { config ->
                            val usage = config.audioAttributes.usage
                            usage == android.media.AudioAttributes.USAGE_MEDIA ||
                            usage == android.media.AudioAttributes.USAGE_GAME ||
                            usage == android.media.AudioAttributes.USAGE_UNKNOWN
                        }
                        val isPlaying = activeConfigs.isNotEmpty()
                        Log.d(TAG, "AudioPlaybackCallback: active audio streams = ${activeConfigs.size}")

                        pendingAudioStreamRunnable?.let {
                            mainHandler.removeCallbacks(it)
                            pendingAudioStreamRunnable = null
                        }

                        if (isPlaying) {
                            // Debounce by 400ms to ignore short UI sounds, remote navigation clicks, etc.
                            val runnable = Runnable {
                                pendingAudioStreamRunnable = null
                                Log.i(TAG, "AudioPlaybackCallback: sustained audio stream detected -> onPlaybackStateChanged(true)")
                                HandoffCoordinator.getInstance(this@AudioHandoffService)
                                    .onPlaybackStateChanged(true, "AudioStream", "")
                            }
                            pendingAudioStreamRunnable = runnable
                            mainHandler.postDelayed(runnable, 400L)
                        } else {
                            // Audio stream ended
                            HandoffCoordinator.getInstance(this@AudioHandoffService)
                                .onPlaybackStateChanged(false, "AudioStream", "")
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
