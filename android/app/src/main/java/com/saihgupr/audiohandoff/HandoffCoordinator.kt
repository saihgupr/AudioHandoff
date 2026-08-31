package com.saihgupr.audiohandoff

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.widget.Toast
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.CopyOnWriteArrayList

data class LogItem(
    val timestamp: String,
    val tag: String,
    val sender: String,
    val message: String
)

class HandoffCoordinator private constructor(private val context: Context) : MeshNetworkListener {

    companion object {
        private const val TAG = "AHCoordinator"
        @Volatile
        private var instance: HandoffCoordinator? = null

        fun getInstance(context: Context): HandoffCoordinator {
            return instance ?: synchronized(this) {
                instance ?: HandoffCoordinator(context.applicationContext).also { instance = it }
            }
        }
    }

    private val bluetoothController = BluetoothController.getInstance(context)
    private val meshManager = MeshNetworkManager.getInstance(context)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val timeFormat = SimpleDateFormat("HH:mm:ss", Locale.getDefault())

    var isCurrentlyPlaying = false
        private set
    var isConnecting = false
        private set
    var currentMediaApp: String = ""
        private set

    val recentLogs = CopyOnWriteArrayList<LogItem>()
    private val stateListeners = CopyOnWriteArrayList<() -> Unit>()

    private var lastConnectTarget: String = ""
    private var lastConnectTime: Long = 0L
    private var lastYieldTarget: String = ""
    private var lastYieldTime: Long = 0L

    init {
        meshManager.addListener(this)
        bluetoothController.addListener {
            notifyStateChanged()
        }
    }

    fun addStateListener(listener: () -> Unit) {
        if (!stateListeners.contains(listener)) {
            stateListeners.add(listener)
        }
    }

    fun removeStateListener(listener: () -> Unit) {
        stateListeners.remove(listener)
    }

    private fun notifyStateChanged() {
        mainHandler.post {
            for (listener in stateListeners) {
                listener.invoke()
            }
        }
    }

    fun showToast(text: String) {
        if (!Prefs.isEnabled(context) || !Prefs.areToastsEnabled(context) || text.isBlank()) return
        mainHandler.post {
            try {
                Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
            } catch (e: Exception) {
                Log.w(TAG, "Failed to show toast: ${e.message}")
            }
        }
    }

    fun start() {
        meshManager.start()
        logEvent("SYS", "Local", "AudioHandoff started on ${meshManager.localDeviceName}")

        // Announce presence after 1s
        mainHandler.postDelayed({
            val managed = getTargetHeadphones()
            val target = managed.firstOrNull() ?: ""
            meshManager.broadcast(
                type = "ANNOUNCE",
                targetHeadphone = target,
                playbackState = if (isCurrentlyPlaying) "playing" else "idle"
            )
            logEvent("ANNOUNCE", "Local", "Broadcasted ANNOUNCE to mesh")
        }, 1000L)
    }

    fun getTargetHeadphones(): List<String> {
        val managed = Prefs.getManagedHeadphones(context)
        if (managed.isNotEmpty()) {
            return managed.toList()
        }
        val paired = bluetoothController.getPairedDevices()
        val audioKeywords = listOf("wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5")
        val filtered = paired.filter { dev ->
            val name = dev.name?.lowercase() ?: ""
            audioKeywords.any { name.contains(it) }
        }
        return if (filtered.isNotEmpty()) {
            filtered.map { it.address }
        } else {
            paired.map { it.address }
        }
    }

    fun logEvent(tag: String, sender: String, message: String) {
        val timeStr = timeFormat.format(Date())
        val item = LogItem(timeStr, tag, sender, message)
        Log.i(TAG, "[$tag] $sender: $message")
        recentLogs.add(0, item)
        if (recentLogs.size > 50) {
            recentLogs.removeAt(recentLogs.size - 1)
        }
        notifyStateChanged()
    }

    fun clearLogs() {
        recentLogs.clear()
        notifyStateChanged()
    }

    fun onPlaybackStateChanged(isPlaying: Boolean, app: String, title: String) {
        if (isPlaying == isCurrentlyPlaying) return
        isCurrentlyPlaying = isPlaying
        currentMediaApp = app

        val enabled = Prefs.isEnabled(context)
        val targets = getTargetHeadphones()

        val trackInfo = if (title.isNotBlank()) " ($title)" else ""
        if (isPlaying) {
            logEvent("PLAY", "Media", "Playback Started: $app$trackInfo")
        } else {
            logEvent("PAUSE", "Media", "Playback Paused/Stopped: $app")
        }

        if (!enabled || targets.isEmpty()) return

        val connectedDev = bluetoothController.isAnyConnected(targets)

        if (isPlaying) {
            // --- METADATA GATE ---
            // Splash screens, launch animations, and UI sounds play with NO title metadata.
            // Real user content (movies, shows, music) ALWAYS has a non-blank title.
            // If title is blank: this is anonymous/system playback — skip handoff entirely.
            // Exception: AudioStream fallback events from AudioHandoffService lack MediaSession title metadata
            // but represent active media streams and should trigger handoff.
            // onMetadataChanged() will re-trigger evaluation when real content metadata arrives.
            if (title.isBlank() && app != "AudioStream") {
                logEvent("SYS", "Media", "Skipping handoff: playback has no title metadata (likely launch animation) for $app")
                return
            }

            if (connectedDev == null && !isConnecting) {
                val primaryTarget = targets.first()
                val devInfo = bluetoothController.findDevice(primaryTarget)
                val targetName = devInfo?.name ?: primaryTarget
                val targetAddr = devInfo?.address ?: primaryTarget

                val titleDesc = if (title.isNotBlank()) " (title: \"$title\")" else ""
                logEvent("REQUEST", "Local", "Broadcasting REQUEST_AUDIO for $targetName$titleDesc")
                meshManager.broadcast(
                    type = "REQUEST_AUDIO",
                    targetHeadphone = targetName,
                    targetAddress = targetAddr,
                    playbackState = "playing",
                    appId = app,
                    priority = 10
                )
            }
        }

        notifyStateChanged()
    }

    fun performConnection(targets: List<String>, reason: String, isUserInitiated: Boolean = false) {
        if (isConnecting || targets.isEmpty()) return
        val connectedDev = bluetoothController.isAnyConnected(targets)
        if (connectedDev != null) return

        val now = System.currentTimeMillis()
        val target = targets.first()
        if (target == lastConnectTarget && (now - lastConnectTime) < 1500L) {
            return
        }

        isConnecting = true
        lastConnectTarget = target
        lastConnectTime = now

        val dev = bluetoothController.findDevice(target)
        val displayName = dev?.name ?: target

        logEvent("CONNECT", "Local", "Connecting to $displayName (reason: $reason)...")
        showToast("Connecting to $displayName")

        bluetoothController.connect(target) { success ->
            isConnecting = false
            if (success) {
                logEvent("CONNECT", "Local", "Successfully connected to $displayName")
                showToast("Connected to $displayName")
                meshManager.broadcast(
                    type = "CLAIM_AUDIO",
                    targetHeadphone = displayName,
                    targetAddress = dev?.address ?: target,
                    success = true
                )
            } else {
                logEvent("ERROR", "Local", "Failed to connect to $displayName")
                // Only show failure toast on user action, never spam for background automated connection attempts
                if (isUserInitiated) {
                    showToast("Failed to connect to $displayName")
                }
            }
            notifyStateChanged()
        }
    }

    fun performDirectConnect(target: String) {
        performConnection(listOf(target), "User Action", isUserInitiated = true)
    }

    fun performDirectDisconnect(target: String) {
        val dev = bluetoothController.findDevice(target)
        val name = dev?.name ?: target
        logEvent("DISCONNECT", "Local", "Disconnecting $name...")
        bluetoothController.disconnect(target) { success ->
            logEvent("DISCONNECT", "Local", "Disconnected $name (success: $success)")
            showToast("Disconnected from $name")
            notifyStateChanged()
        }
    }

    override fun onMessageReceived(message: HandoffMessage, fromIp: String) {
        if (!Prefs.isEnabled(context)) return

        when (message.type) {
            "REQUEST_AUDIO" -> {
                val reqTarget = message.targetAddress ?: message.targetName ?: ""
                val targetsToCheck = if (reqTarget.isNotBlank()) listOf(reqTarget) else getTargetHeadphones()

                val activeDev = bluetoothController.isAnyConnected(targetsToCheck)
                logEvent("RECV", message.senderName, "Recv REQUEST_AUDIO for ${reqTarget.ifBlank { "managed" }}")

                if (activeDev != null) {
                    val now = System.currentTimeMillis()
                    if (activeDev.address == lastYieldTarget && (now - lastYieldTime) < 1500L) {
                        return
                    }
                    lastYieldTarget = activeDev.address
                    lastYieldTime = now

                    val devName = activeDev.name ?: "Headphones"
                    logEvent("YIELD", "Local", "Releasing $devName to ${message.senderName}")
                    showToast("Releasing $devName to ${message.senderName}")

                    // Pause active playback on Android TV
                    MediaSessionListenerService.pauseActiveMedia()

                    // Disconnect Bluetooth link
                    bluetoothController.disconnect(activeDev.address) { success ->
                        logEvent("RELEASE", "Local", "Disconnected $devName (success: $success) — sending RELEASE_AUDIO")
                        
                        val sendRelease = {
                            meshManager.broadcast(
                                type = "RELEASE_AUDIO",
                                targetHeadphone = devName,
                                targetAddress = activeDev.address,
                                playbackState = "paused",
                                success = success
                            )
                        }
                        sendRelease()
                        mainHandler.postDelayed(sendRelease, 150L) // Redundant packet for reliability
                        notifyStateChanged()
                    }
                }
            }

            "AUDIO_IN_USE" -> {
                logEvent("RECV", message.senderName, "Recv AUDIO_IN_USE: Remote peer is playing audio.")
            }

            "RELEASE_AUDIO" -> {
                val reqTarget = message.targetAddress ?: message.targetName ?: ""
                val targetsToConnect = if (reqTarget.isNotBlank()) {
                    listOf(reqTarget) + getTargetHeadphones().filter { it != reqTarget }
                } else {
                    getTargetHeadphones()
                }

                logEvent("RECV", message.senderName, "Recv RELEASE_AUDIO for ${reqTarget.ifBlank { "managed" }}")

                if (isCurrentlyPlaying && targetsToConnect.isNotEmpty()) {
                    logEvent("CONNECT", "Local", "Remote released audio. Connecting on Android TV...")
                    mainHandler.postDelayed({
                        performConnection(targetsToConnect, "Peer Released Audio")
                    }, 150L)
                } else {
                    logEvent("RECV", message.senderName, "Recv RELEASE_AUDIO, but Android TV is not playing media. Ignoring.")
                }
            }

            "ANNOUNCE" -> {
                logEvent("ANNOUNCE", message.senderName, "Peer announced presence (${message.senderPlatform})")
            }

            "CLAIM_AUDIO" -> {
                logEvent("CLAIM", message.senderName, "Peer claimed headphone connection")
            }
        }
    }
}
