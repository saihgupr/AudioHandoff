package com.saihgupr.audiohandoff

import android.content.ComponentName
import android.content.Context
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Handler
import android.os.Looper
import android.service.notification.NotificationListenerService
import android.util.Log
import android.view.KeyEvent

class MediaSessionListenerService : NotificationListenerService(), MediaSessionManager.OnActiveSessionsChangedListener {

    companion object {
        private const val TAG = "AHMediaSession"
        private var instance: MediaSessionListenerService? = null

        fun pauseActiveMedia() {
            instance?.pauseCurrentPlayback()
        }
    }

    private lateinit var mediaSessionManager: MediaSessionManager
    private val controllers = mutableMapOf<String, MediaController>()
    private val callbacks = mutableMapOf<String, MediaController.Callback>()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onCreate() {
        super.onCreate()
        instance = this
        Log.i(TAG, "MediaSessionListenerService Created")
        mediaSessionManager = getSystemService(Context.MEDIA_SESSION_SERVICE) as MediaSessionManager

        // Ensure background service and mesh UDP listener are active
        try {
            AudioHandoffService.startService(this)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to start AudioHandoffService from onCreate: ${e.message}")
        }
        HandoffCoordinator.getInstance(this).start()
    }

    override fun onDestroy() {
        super.onDestroy()
        if (instance == this) instance = null
        try {
            mediaSessionManager.removeOnActiveSessionsChangedListener(this)
        } catch (e: Exception) {
            // ignore
        }
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instance = this
        Log.i(TAG, "MediaSessionListener Connected")
        val componentName = ComponentName(this, MediaSessionListenerService::class.java)
        try {
            mediaSessionManager.addOnActiveSessionsChangedListener(this, componentName)
            updateActiveSessions(mediaSessionManager.getActiveSessions(componentName))
        } catch (e: Exception) {
            Log.e(TAG, "Error registering active session listener: ${e.message}", e)
        }

        // Keep background service running and mesh socket listening
        try {
            AudioHandoffService.startService(this)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to start AudioHandoffService from onListenerConnected: ${e.message}")
        }
        HandoffCoordinator.getInstance(this).start()
    }

    override fun onActiveSessionsChanged(activeControllers: List<MediaController>?) {
        Log.d(TAG, "Active media sessions count: ${activeControllers?.size ?: 0}")
        updateActiveSessions(activeControllers)
    }

    private fun updateActiveSessions(activeControllers: List<MediaController>?) {
        val activePackages = activeControllers?.map { it.packageName }?.toSet() ?: emptySet()

        val iterator = controllers.entries.iterator()
        while (iterator.hasNext()) {
            val (pkg, controller) = iterator.next()
            if (pkg !in activePackages) {
                callbacks[pkg]?.let { controller.unregisterCallback(it) }
                callbacks.remove(pkg)
                iterator.remove()
            }
        }

        activeControllers?.forEach { controller ->
            val pkg = controller.packageName
            if (!controllers.containsKey(pkg)) {
                val callback = object : MediaController.Callback() {
                    override fun onPlaybackStateChanged(state: PlaybackState?) {
                        evaluateAggregatePlaybackState()
                    }

                    override fun onMetadataChanged(metadata: MediaMetadata?) {
                        // Re-evaluate when metadata arrives. HandoffCoordinator gates on
                        // non-blank title, so if an app starts playing with no title
                        // (splash/animation) then later sets a real title (actual content),
                        // this callback triggers the handoff at the right moment.
                        evaluateAggregatePlaybackState()
                    }
                }
                controller.registerCallback(callback)
                controllers[pkg] = controller
                callbacks[pkg] = callback
                Log.d(TAG, "Registered controller for $pkg")
            }
        }

        evaluateAggregatePlaybackState()
    }

    private fun evaluateAggregatePlaybackState() {
        var isAnyPlaying = false
        var activeApp = ""
        var activeTitle = ""
        var activeDurationMs = -1L

        val minDurationSec = Prefs.getMinPlaybackDurationSec(this)
        val minDurationMs = minDurationSec * 1000L

        for ((pkg, controller) in controllers) {
            if (Prefs.isPackageIgnored(this, pkg)) {
                Log.d(TAG, "Ignoring playback from excluded app: $pkg")
                continue
            }

            val playbackState = controller.playbackState
            val state = playbackState?.state
            val speed = playbackState?.playbackSpeed ?: 0f
            // Only consider actively playing if in STATE_PLAYING and speed > 0.
            // Do NOT consider STATE_BUFFERING as playing, because YouTube / SmartTube briefly buffers
            // paused videos on application launch, which erroneously grabs headphone audio.
            if (state == PlaybackState.STATE_PLAYING && speed > 0f) {
                val metadata = controller.metadata

                // Duration filter: secondary safety net for explicitly short clips (< 60s).
                // Note: splash screens report -1 or 0 for duration, not a short positive value,
                // so this filter alone is insufficient — the title gate in HandoffCoordinator
                // is the primary defence.
                val duration = try {
                    metadata?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: -1L
                } catch (e: Exception) {
                    try { metadata?.getString(MediaMetadata.METADATA_KEY_DURATION)?.toLongOrNull() ?: -1L } catch (e2: Exception) { -1L }
                }
                if (minDurationMs > 0 && duration in 1 until minDurationMs) {
                    Log.d(TAG, "Ignoring short-duration playback ($duration ms < $minDurationMs ms) for $pkg")
                    continue
                }

                val rawTitle = metadata?.getString(MediaMetadata.METADATA_KEY_TITLE)
                    ?: metadata?.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE)
                    ?: metadata?.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE)
                    ?: ""
                val title = rawTitle.trim()
                Log.d(TAG, "Active playing session: pkg=$pkg title='$title' duration=${duration}ms")

                isAnyPlaying = true
                activeApp = pkg
                activeTitle = title
                activeDurationMs = duration
                break
            }
        }

        if (!isAnyPlaying && controllers.isNotEmpty()) {
            val nonIgnoredControllers = controllers.values.filter { !Prefs.isPackageIgnored(this, it.packageName) }
            if (nonIgnoredControllers.isNotEmpty()) {
                val first = nonIgnoredControllers.first()
                activeApp = first.packageName
                val firstMeta = first.metadata
                activeTitle = (firstMeta?.getString(MediaMetadata.METADATA_KEY_TITLE)
                    ?: firstMeta?.getString(MediaMetadata.METADATA_KEY_DISPLAY_TITLE)
                    ?: firstMeta?.getString(MediaMetadata.METADATA_KEY_DISPLAY_SUBTITLE)
                    ?: "").trim()
            }
        }

        Log.d(TAG, "Aggregate state: isPlaying=$isAnyPlaying activeApp='$activeApp' title='$activeTitle' duration=${activeDurationMs}ms")

        mainHandler.post {
            HandoffCoordinator.getInstance(this).onPlaybackStateChanged(isAnyPlaying, activeApp, activeTitle, activeDurationMs)
        }
    }

    fun pauseCurrentPlayback() {
        for ((pkg, controller) in controllers) {
            val state = controller.playbackState?.state
            if (state == PlaybackState.STATE_PLAYING || state == PlaybackState.STATE_BUFFERING) {
                Log.i(TAG, "Pausing playback for active session: $pkg")
                try {
                    controller.transportControls.pause()
                } catch (e: Exception) {
                    Log.w(TAG, "Failed to pause controller for $pkg: ${e.message}")
                }
            }
        }
        try {
            val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            audioManager?.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PAUSE))
            audioManager?.dispatchMediaKeyEvent(KeyEvent(KeyEvent.ACTION_UP, KeyEvent.KEYCODE_MEDIA_PAUSE))
        } catch (e: Exception) {
            Log.w(TAG, "Failed to dispatch KEYCODE_MEDIA_PAUSE: ${e.message}")
        }
    }
}
