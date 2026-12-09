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
import java.util.concurrent.ConcurrentHashMap

data class LogItem(
    val timestamp: String,
    val tag: String,
    val sender: String,
    val message: String,
    val count: Int = 1
)

data class PeerPlaybackState(
    val peerId: String,
    val peerName: String,
    val isPlaying: Boolean,
    val isHolding: Boolean,
    val lastUpdated: Long
)

class HandoffCoordinator private constructor(private val context: Context) : MeshNetworkListener {

    companion object {
        private const val TAG = "AHCoordinator"
        private const val AUTO_RETRY_DELAY_MS = 2000L
        private const val RECONNECT_COOLDOWN_MS = 60 * 1000L
        private const val MANUAL_TAKEOVER_WINDOW_MS = 12_000L
        private const val MANUAL_TAKEOVER_RETRY_MS = 1000L
        private const val ANNOUNCE_HEARTBEAT_MS = 20 * 1000L
        private const val ANNOUNCE_PULL_COOLDOWN_MS = 60 * 1000L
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

    private val peerPlaybackStates = ConcurrentHashMap<String, PeerPlaybackState>()

    fun updatePeerPlayback(peerId: String, peerName: String, isPlaying: Boolean) {
        if (peerId.isBlank()) return
        val prev = peerPlaybackStates[peerId]
        peerPlaybackStates[peerId] = PeerPlaybackState(
            peerId = peerId,
            peerName = peerName,
            isPlaying = isPlaying,
            isHolding = prev?.isHolding ?: false,
            lastUpdated = System.currentTimeMillis()
        )
    }

    fun updatePeerHold(peerId: String, peerName: String, isHolding: Boolean) {
        if (peerId.isBlank()) return
        val prev = peerPlaybackStates[peerId]
        peerPlaybackStates[peerId] = PeerPlaybackState(
            peerId = peerId,
            peerName = peerName,
            isPlaying = prev?.isPlaying ?: false,
            isHolding = isHolding,
            lastUpdated = System.currentTimeMillis()
        )
    }

    private fun isPeerHolding(peerId: String): Boolean {
        if (peerId.isBlank()) return false
        return peerPlaybackStates[peerId]?.isHolding == true
    }

    fun otherPeersPlayingCount(excluding: List<String>): Int {
        val now = System.currentTimeMillis()
        return peerPlaybackStates.values.count { peer ->
            peer.peerId !in excluding && peer.peerName !in excluding &&
                    (now - peer.lastUpdated < 60_000L) && peer.isPlaying
        }
    }

    private var lastConnectTarget: String = ""
    private var lastConnectTime: Long = 0L
    private var lastYieldTarget: String = ""
    private var lastYieldTime: Long = 0L

    private var lastRequestBroadcastTime = 0L
    private var lastAnnouncePullTime = 0L
    private var lastFailedTarget: String = ""
    private var lastFailedAt: Long = 0L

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

        // Announce presence after 1s, then keep announcing. A peer only learns
        // another peer's IP address by receiving a packet from it, and iOS drops
        // broadcast frames while its Wi-Fi naps, so a once-at-startup announce
        // leaves a freshly installed peer unable to reach a phone at all. With a
        // heartbeat both sides have each other's address and requests go unicast.
        mainHandler.postDelayed({
            announcePresence(log = true)
            scheduleAnnounceHeartbeat()
        }, 1000L)
    }

    private var heartbeatRunnable: Runnable? = null

    private fun announcePresence(log: Boolean = false) {
        val managed = getTargetHeadphones()
        // Report ownership, not just a profile link: a multipoint headset can
        // stay linked here while another device owns the audio stream.
        val holding = managed.isNotEmpty() && bluetoothController.activeA2dpDevice(managed) != null
        meshManager.broadcast(
            type = "ANNOUNCE",
            targetHeadphone = managed.firstOrNull() ?: "",
            playbackState = if (isCurrentlyPlaying) "playing" else "idle",
            holding = holding
        )
        if (log) logEvent("ANNOUNCE", "Local", "Broadcasted ANNOUNCE to mesh")
    }

    private fun scheduleAnnounceHeartbeat() {
        heartbeatRunnable?.let { mainHandler.removeCallbacks(it) }
        val runnable = object : Runnable {
            override fun run() {
                announcePresence()
                mainHandler.postDelayed(this, ANNOUNCE_HEARTBEAT_MS)
            }
        }
        heartbeatRunnable = runnable
        mainHandler.postDelayed(runnable, ANNOUNCE_HEARTBEAT_MS)
    }

    private var fallbackConnectRunnable: Runnable? = null
    private var manualTakeoverRunnable: Runnable? = null
    private var manualTakeoverUntil: Long = 0L
    private var manualTakeoverTargets: List<String> = emptyList()
    private var manualTakeoverName: String = ""
    private var manualTakeoverAddress: String = ""
    private var manualTakeoverElapsedMs: Long = 0L

    /** True while a user-initiated "connect here" takeover is waiting for peers to yield. */
    val isManualTakeoverPending: Boolean
        get() = manualTakeoverUntil > System.currentTimeMillis()

    private fun clearManualTakeover() {
        manualTakeoverUntil = 0L
        manualTakeoverTargets = emptyList()
        manualTakeoverName = ""
        manualTakeoverAddress = ""
        manualTakeoverElapsedMs = 0L
        manualTakeoverRunnable?.let { mainHandler.removeCallbacks(it) }
        manualTakeoverRunnable = null
    }

    private fun cancelFallbackTimeout() {
        fallbackConnectRunnable?.let {
            mainHandler.removeCallbacks(it)
            fallbackConnectRunnable = null
        }
    }

    private fun isConnectCoolingDown(target: String): Boolean {
        if (target.isBlank() || lastFailedTarget.isBlank()) return false
        if (!target.equals(lastFailedTarget, ignoreCase = true)) return false
        return System.currentTimeMillis() - lastFailedAt < RECONNECT_COOLDOWN_MS
    }

    private fun connectCooldownRemainingMinutes(target: String): Long {
        if (!isConnectCoolingDown(target)) return 0L
        val remaining = RECONNECT_COOLDOWN_MS - (System.currentTimeMillis() - lastFailedAt)
        return (remaining / 60_000L).coerceAtLeast(1L)
    }

    private fun markConnectFailure(target: String) {
        lastFailedTarget = target
        lastFailedAt = System.currentTimeMillis()
    }

    private fun clearConnectCooldown() {
        lastFailedTarget = ""
        lastFailedAt = 0L
    }

    private fun armFallbackTimeout(
        targets: List<String>,
        targetName: String,
        delayMs: Long = 600L,
        reason: String = "Fallback Timeout (No Peer Holding Link)"
    ) {
        cancelFallbackTimeout()
        val runnable = Runnable {
            fallbackConnectRunnable = null
            if (!isCurrentlyPlaying || isConnecting) {
                return@Runnable
            }
            val connectedDev = bluetoothController.activeA2dpDevice(targets)
            if (connectedDev != null) {
                return@Runnable
            }
            val resolvedTarget = resolveDeviceName(targetName)
            logEvent("CONNECT", "Local", "Fallback timeout expired -> triggering direct connect to $resolvedTarget")
            performConnection(targets, reason)
        }
        fallbackConnectRunnable = runnable
        mainHandler.postDelayed(runnable, delayMs)
        logEvent("SYS", "Local", "Fallback armed (${delayMs}ms) for $targetName")
    }

    private fun startManualTakeoverLoop() {
        manualTakeoverRunnable?.let { mainHandler.removeCallbacks(it) }
        manualTakeoverElapsedMs = 0L
        val runnable = object : Runnable {
            override fun run() {
                if (!isManualTakeoverPending) return
                val targets = manualTakeoverTargets
                if (targets.isEmpty()) {
                    clearManualTakeover()
                    return
                }
                if (bluetoothController.activeA2dpDevice(targets) != null) {
                    clearManualTakeover()
                    return
                }

                manualTakeoverElapsedMs += MANUAL_TAKEOVER_RETRY_MS

                if (isConnecting) {
                    mainHandler.postDelayed(this, MANUAL_TAKEOVER_RETRY_MS)
                    return
                }

                if (manualTakeoverElapsedMs <= MANUAL_TAKEOVER_RETRY_MS * 3) {
                    rebroadcastManualTakeover()
                }

                if (manualTakeoverElapsedMs == MANUAL_TAKEOVER_RETRY_MS * 2 ||
                    manualTakeoverElapsedMs == MANUAL_TAKEOVER_RETRY_MS * 5 ||
                    manualTakeoverElapsedMs == MANUAL_TAKEOVER_RETRY_MS * 8
                ) {
                    logEvent("CONNECT", "Local", "Manual takeover: direct connect attempt")
                    performConnection(targets, "Manual Takeover", isUserInitiated = true, showConnectToast = false)
                }

                if (manualTakeoverElapsedMs >= 10_000L) {
                    val name = if (manualTakeoverName.isNotBlank()) resolveDeviceName(manualTakeoverName) else "the headphones"
                    logEvent("ERROR", "Local", "Manual takeover failed: $name unreachable")
                    showToast("Couldn't connect to $name")
                    clearManualTakeover()
                    return
                }

                mainHandler.postDelayed(this, MANUAL_TAKEOVER_RETRY_MS)
            }
        }
        manualTakeoverRunnable = runnable
        mainHandler.postDelayed(runnable, MANUAL_TAKEOVER_RETRY_MS)
    }

    private fun rebroadcastManualTakeover() {
        if (manualTakeoverTargets.isEmpty() || manualTakeoverName.isBlank()) return
        meshManager.broadcast(
            type = "REQUEST_AUDIO",
            targetHeadphone = manualTakeoverName,
            targetAddress = manualTakeoverAddress,
            playbackState = if (isCurrentlyPlaying) "playing" else "idle",
            appId = if (currentMediaApp.isNotBlank()) currentMediaApp else "manual-takeover",
            priority = 50
        )
        logEvent("REQUEST", "User", "Manual takeover: re-requesting ${resolveDeviceName(manualTakeoverName)}")
    }

    fun getTargetHeadphones(): List<String> {
        val managed = Prefs.getManagedHeadphones(context)
        if (managed.isNotEmpty()) {
            return managed.toList()
        }
        val paired = bluetoothController.getPairedDevices()
        // Filter out BLE GATT/LE_ endpoints when selecting default target audio sinks
        val (classic, _) = paired.partition { !bluetoothController.isLeDevice(it) }
        val audioKeywords = listOf("wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5")
        val filtered = classic.filter { dev ->
            val name = dev.name?.lowercase() ?: ""
            audioKeywords.any { name.contains(it) }
        }
        return if (filtered.isNotEmpty()) {
            filtered.map { it.address }
        } else if (classic.isNotEmpty()) {
            classic.map { it.address }
        } else {
            paired.map { it.address }
        }
    }

    private data class LastLogRecord(
        val tag: String,
        val sender: String,
        val message: String,
        val timestamp: Long,
        var count: Int
    )
    private var lastLogRecord: LastLogRecord? = null
    private val logLock = Object()

    fun resolveDeviceName(target: String): String {
        val clean = target.trim()
        if (clean.isBlank()) {
            return getTargetHeadphones().firstOrNull()?.let { bluetoothController.findDevice(it)?.name ?: it } ?: "Headphones"
        }

        // Try Bluetooth device match first
        bluetoothController.findDevice(clean)?.let { dev ->
            val n = dev.name?.trim() ?: ""
            if (n.isNotBlank() && !n.contains(":")) {
                return n
            }
        }

        // If it's a MAC address that couldn't be resolved, fallback to first target or generic
        if (clean.contains(":") || clean.contains("-") || (clean.length == 12 && clean.all { it.isLetterOrDigit() })) {
            val fallback = getTargetHeadphones().firstOrNull()?.let { bluetoothController.findDevice(it)?.name ?: it }
            return fallback ?: "Headphones"
        }

        return clean
    }

    fun logEvent(tag: String, sender: String, message: String) {
        val now = System.currentTimeMillis()
        val timeStr = timeFormat.format(Date(now))

        synchronized(logLock) {
            val last = lastLogRecord
            // Deduplicate matching events within 4.0 seconds
            if (last != null && (now - last.timestamp) < 4000L && last.tag == tag && last.sender == sender && last.message == message) {
                last.count += 1
                val updatedCount = last.count
                Log.i(TAG, "[$tag] (Deduplicated x$updatedCount) $sender: $message")
                
                if (recentLogs.isNotEmpty()) {
                    val existing = recentLogs[0]
                    recentLogs[0] = existing.copy(
                        timestamp = timeStr,
                        count = updatedCount
                    )
                }
                notifyStateChanged()
                return
            }

            lastLogRecord = LastLogRecord(tag, sender, message, now, 1)
        }

        val item = LogItem(timeStr, tag, sender, message, 1)
        Log.i(TAG, "[$tag] $sender: $message")
        recentLogs.add(0, item)
        if (recentLogs.size > 50) {
            recentLogs.removeAt(recentLogs.size - 1)
        }
        notifyStateChanged()
    }

    fun clearLogs() {
        synchronized(logLock) {
            lastLogRecord = null
        }
        recentLogs.clear()
        notifyStateChanged()
    }

    fun resolveAppName(packageName: String): String {
        if (packageName.isBlank() || packageName == "AudioStream") return packageName
        return try {
            val pm = context.packageManager
            val appInfo = pm.getApplicationInfo(packageName, 0)
            pm.getApplicationLabel(appInfo).toString()
        } catch (e: Exception) {
            packageName
        }
    }

    private val mediaWhitelist = setOf(
        "com.roku.web.trc",
        "com.teamsmart.videomanager.tv",
        "com.liskovsoft.smarttubetv.beta",
        "org.smarttube.stable",
        "com.google.android.youtube.tv",
        "com.netflix.ninja",
        "com.amazon.amazonvideo.livingroom",
        "com.plexapp.android",
        "org.xbmc.kodi",
        "tv.pluto.android",
        "com.tubitv",
        "com.disney.disneyplus",
        "com.hulu.livingroomplus",
        "com.wbd.stream",
        "com.cbs.ott",
        "com.peacocktve.peacockandroid",
        "com.sling.tv",
        "com.philo.philo"
    )

    fun onPlaybackStateChanged(isPlaying: Boolean, app: String, title: String, durationMs: Long = -1L) {
        if (Prefs.isPackageIgnored(context, app)) {
            Log.d(TAG, "Playback event for excluded app '$app' (isPlaying=$isPlaying) ignored by coordinator")
            if (isPlaying) {
                return
            }
            if (currentMediaApp == app) {
                isCurrentlyPlaying = false
                currentMediaApp = ""
                cancelFallbackTimeout()
                notifyStateChanged()
            }
            return
        }

        val stateChanged = (isPlaying != isCurrentlyPlaying)
        isCurrentlyPlaying = isPlaying
        currentMediaApp = app

        val enabled = Prefs.isEnabled(context)
        val targets = getTargetHeadphones()

        // Clean track / stream label
        val isRecognizedVideoApp = app in mediaWhitelist
        val effectiveTitle = if (title.isNotBlank()) {
            title
        } else if (durationMs >= 60_000L || isRecognizedVideoApp || app == "AudioStream") {
            val friendlyName = resolveAppName(app)
            if (app == "AudioStream") "Audio Stream" else "$friendlyName (Video Stream)"
        } else {
            ""
        }

        val trackInfo = if (effectiveTitle.isNotBlank()) " ($effectiveTitle)" else ""
        if (stateChanged) {
            if (isPlaying) {
                logEvent("PLAY", "Media", "Playback Started: $app$trackInfo")
            } else {
                logEvent("PAUSE", "Media", "Playback Paused/Stopped: $app")
            }
        }

        if (!isPlaying) {
            cancelFallbackTimeout()
            lastRequestBroadcastTime = 0L
        }

        if (!enabled || targets.isEmpty()) return

        val connectedDev = bluetoothController.activeA2dpDevice(targets)
        if (connectedDev != null) {
            clearConnectCooldown()
            lastRequestBroadcastTime = 0L
        }

        if (isPlaying) {
            // --- METADATA GATE ---
            // Splash screens, launch animations, and UI sounds play with NO title metadata and <= 0 duration.
            // Allow handoff if ANY of the following are met:
            // 1. title.isNotBlank() (standard media with title metadata).
            // 2. durationMs >= 60_000L (stream duration exceeds 60s, proving it's a movie/show/stream, not a 3s animation).
            // 3. app == "AudioStream" when active audio configs indicate sustained playback.
            // 4. app is in mediaWhitelist (YouTube, SmartTube, Netflix, Prime Video, Plex, Kodi, Roku, etc.).
            val isLegitimateStream = title.isNotBlank() ||
                    durationMs >= 60_000L ||
                    app == "AudioStream" ||
                    isRecognizedVideoApp

            if (!isLegitimateStream) {
                logEvent("SYS", "Media", "Skipping handoff: playback has no title metadata (likely launch animation or idle stream) for $app")
                return
            }

            if (connectedDev == null && isConnectCoolingDown(targets.first())) {
                // A failed direct connect is no reason to stay quiet: asking
                // peers is how a holder gets a chance to yield, and the peer
                // releasing clears the cooldown again. Only the direct connect
                // in performConnection() stays blocked.
                val cooldownName = resolveDeviceName(targets.first())
                val remaining = connectCooldownRemainingMinutes(targets.first())
                logEvent(
                    "SYS",
                    "Local",
                    "$cooldownName failed to connect recently (cooldown ${remaining}m left); asking peers anyway"
                )
            }

            if (connectedDev == null && !isConnecting) {
                // Takeover protection: don't steal from a playing peer unless Auto-Transfer is ON.
                if (!Prefs.isAutoTransferWhenPlayingEnabled(context)) {
                    val myId = meshManager.localDeviceId
                    val myName = meshManager.localDeviceName
                    if (otherPeersPlayingCount(listOf(myId, myName)) > 0) {
                        logEvent("SYS", "Local", "Suppressed request: peer playing and Auto-Transfer OFF (enable to steal)")
                        return
                    }
                }
                val now = System.currentTimeMillis()
                if (now - lastRequestBroadcastTime >= AUTO_RETRY_DELAY_MS) {
                    val primaryTarget = targets.first()
                    val devInfo = bluetoothController.findDevice(primaryTarget)
                    val targetName = devInfo?.name ?: primaryTarget
                    val targetAddr = devInfo?.address ?: primaryTarget

                    lastRequestBroadcastTime = now
                    val titleDesc = if (effectiveTitle.isNotBlank()) " (title: \"$effectiveTitle\")" else ""
                    val resolvedTarget = resolveDeviceName(targetName)
                    logEvent("REQUEST", "Local", "Requesting audio for $resolvedTarget$titleDesc")
                    meshManager.broadcast(
                        type = "REQUEST_AUDIO",
                        targetHeadphone = targetName,
                        targetAddress = targetAddr,
                        playbackState = "playing",
                        appId = app,
                        priority = 10
                    )

                    // Arm 600ms Protocol Fallback Timeout
                    armFallbackTimeout(targets, targetName)
                }
            }
        }

        notifyStateChanged()
    }

    /**
     * Shared auto-transfer decision for a peer that just took the headphones.
     * Runs for CLAIM_AUDIO (the normal trigger) and for a peer's ANNOUNCE
     * reporting it now holds them (recovery when the one-shot claim is lost).
     * Every skip is logged with its reason: this path used to fail silently.
     */
    private fun maybeAutoTransfer(
        trigger: String,
        peerId: String,
        peerName: String,
        peerPlaying: Boolean,
        requestTarget: String
    ) {
        val targets = getTargetHeadphones()
        if (targets.isEmpty()) {
            logEvent("SYS", "Local", "Auto-transfer skipped ($trigger): no managed headphones")
            return
        }
        if (!Prefs.isAutoTransferWhenPlayingEnabled(context)) {
            logEvent("SYS", "Local", "Auto-transfer skipped ($trigger): toggle OFF")
            return
        }
        if (!isCurrentlyPlaying) {
            logEvent("SYS", "Local", "Auto-transfer skipped ($trigger): TV is not playing")
            return
        }
        if (peerPlaying) {
            logEvent("SYS", "Local", "Auto-transfer skipped ($trigger): $peerName is playing")
            return
        }
        if (Prefs.isPackageIgnored(context, currentMediaApp)) {
            val app = if (currentMediaApp.isBlank()) "current app" else currentMediaApp
            logEvent("SYS", "Local", "Auto-transfer skipped ($trigger): $app is excluded")
            return
        }
        val heldLocally = bluetoothController.activeA2dpDevice(targets)
        if (heldLocally != null) {
            logEvent("SYS", "Local", "Auto-transfer skipped ($trigger): already connected to ${resolveDeviceName(heldLocally.name ?: heldLocally.address)}")
            return
        }

        val myId = meshManager.localDeviceId
        val myName = meshManager.localDeviceName
        val otherCount = otherPeersPlayingCount(listOf(peerId, peerName, myId, myName))
        if (otherCount != 0) {
            logEvent("SYS", "Local", "Auto-transfer skipped ($trigger): $otherCount other peer(s) playing")
            return
        }

        val resolved = resolveDeviceName(requestTarget)
        logEvent("REQUEST", "Local", "Auto-transferring $resolved: only TV is playing ($trigger)")
        showToast("Transferring audio to TV")

        mainHandler.postDelayed({
            clearConnectCooldown()
            lastRequestBroadcastTime = System.currentTimeMillis()
            val primaryTarget = if (requestTarget.isNotBlank()) requestTarget else (targets.firstOrNull() ?: "")
            val devInfo = bluetoothController.findDevice(primaryTarget)
            val targetName = devInfo?.name ?: primaryTarget
            val targetAddr = devInfo?.address ?: primaryTarget

            meshManager.broadcast(
                type = "REQUEST_AUDIO",
                targetHeadphone = targetName,
                targetAddress = targetAddr,
                playbackState = "playing",
                appId = currentMediaApp,
                priority = 10
            )
            armFallbackTimeout(targets, targetName)
        }, 150L)
    }

    fun performConnection(
        targets: List<String>,
        reason: String,
        isUserInitiated: Boolean = false,
        showConnectToast: Boolean = true,
        recoveryAttempt: Int = 0
    ) {
        if (isConnecting || targets.isEmpty()) return
        val connectedDev = bluetoothController.activeA2dpDevice(targets)
        if (connectedDev != null) {
            clearConnectCooldown()
            clearManualTakeover()
            return
        }

        val linkOnlyDev = bluetoothController.isAnyConnected(targets)
        if (linkOnlyDev != null) {
            isConnecting = true
            val linkName = resolveDeviceName(linkOnlyDev.name ?: linkOnlyDev.address)
            logEvent("SYS", "Local", "$linkName is link-only (no A2DP); recycling link before connecting")
            bluetoothController.disconnect(linkOnlyDev.address) { _ ->
                mainHandler.postDelayed({
                    isConnecting = false
                    lastConnectTime = 0L
                    performConnection(targets, "$reason (Recycled Link)", isUserInitiated, showConnectToast, recoveryAttempt)
                }, 600L)
            }
            return
        }

        val now = System.currentTimeMillis()
        val target = targets.first()
        if (recoveryAttempt == 0 && target == lastConnectTarget && (now - lastConnectTime) < 1500L) {
            return
        }

        if (!isUserInitiated && isConnectCoolingDown(target)) {
            val coolingName = resolveDeviceName(target)
            logEvent(
                "SYS",
                "Local",
                "Skipping connect to $coolingName: cooldown ${connectCooldownRemainingMinutes(target)}m"
            )
            return
        }

        if (isUserInitiated) {
            clearConnectCooldown()
        }

        isConnecting = true
        lastConnectTarget = target
        lastConnectTime = now

        val dev = bluetoothController.findDevice(target)
        val rawName = dev?.name ?: target
        val displayName = resolveDeviceName(rawName)

        logEvent("CONNECT", "Local", "Connecting to $displayName (reason: $reason)...")
        if (recoveryAttempt == 0 && showConnectToast && (isUserInitiated || reason.contains("Peer Released", ignoreCase = true))) {
            showToast("Connecting to $displayName")
        }

        bluetoothController.connect(target) { success ->
            isConnecting = false
            if (success) {
                clearConnectCooldown()
                clearManualTakeover()
                lastRequestBroadcastTime = 0L
                logEvent("CONNECT", "Local", "Connected to $displayName")
                if (!meshManager.isTvDevice) {
                    showToast("Connected to $displayName")
                }
                meshManager.broadcast(
                    type = "CLAIM_AUDIO",
                    targetHeadphone = displayName,
                    targetAddress = dev?.address ?: target,
                    playbackState = if (isCurrentlyPlaying) "playing" else "idle",
                    appId = currentMediaApp,
                    success = true
                )
            } else {
                val zombie = bluetoothController.isAnyConnected(targets)
                if (zombie != null) {
                    if (recoveryAttempt < 1) {
                        isConnecting = true
                        logEvent("SYS", "Local", "$displayName connected without A2DP; recycling link and retrying...")
                        meshManager.broadcast(
                            type = "REQUEST_AUDIO",
                            targetHeadphone = displayName,
                            targetAddress = dev?.address ?: target,
                            playbackState = if (isCurrentlyPlaying) "playing" else "idle",
                            appId = "a2dp-recovery",
                            priority = 50
                        )
                        bluetoothController.disconnect(zombie.address) { _ ->
                            mainHandler.postDelayed({
                                isConnecting = false
                                lastConnectTime = 0L
                                performConnection(targets, "$reason (A2DP Recovery)", isUserInitiated, showConnectToast, recoveryAttempt + 1)
                            }, 800L)
                        }
                        return@connect
                    } else {
                        logEvent("ERROR", "Local", "$displayName connected without A2DP audio route; dropping link")
                        bluetoothController.disconnect(zombie.address) { _ ->
                            notifyStateChanged()
                        }
                        if (isUserInitiated && showConnectToast) {
                            showToast("Audio route failed for $displayName")
                        }
                        clearManualTakeover()
                        notifyStateChanged()
                        return@connect
                    }
                }
                logEvent("ERROR", "Local", "Failed to connect to $displayName")
                if (isUserInitiated && showConnectToast) {
                    // Only show failure toast on user action, never spam for background automated connection attempts
                    showToast("Failed to connect to $displayName")
                } else {
                    markConnectFailure(target)
                    val cooldownMin = RECONNECT_COOLDOWN_MS / 60_000L
                    logEvent(
                        "SYS",
                        "Local",
                        "$displayName unreachable; pausing auto-connect for ${cooldownMin}m"
                    )
                }
            }
            notifyStateChanged()
        }
    }

    /**
     * User-initiated "connect here". Broadcasts REQUEST_AUDIO with priority 50,
     * which bypasses the peers' take-over protection (priority < 50) so a peer
     * that is currently playing pauses and releases the headphones even with
     * Auto-Transfer OFF. Falls back to a direct Bluetooth connect if nobody
     * releases, so an offline holder or an unmanaged device cannot block it.
     */
    fun requestManualTakeover() {
        if (!Prefs.isEnabled(context)) {
            logEvent("SYS", "User", "Manual takeover ignored: AudioHandoff disabled")
            return
        }
        val targets = getTargetHeadphones()
        if (targets.isEmpty()) {
            logEvent("ERROR", "Local", "Manual takeover failed: no managed headphones")
            showToast("No headphones selected")
            return
        }
        val connectedDev = bluetoothController.activeA2dpDevice(targets)
        if (connectedDev != null) {
            val name = resolveDeviceName(connectedDev.name ?: connectedDev.address)
            logEvent("SYS", "User", "Manual takeover skipped: already connected to $name")
            showToast("Already connected to $name")
            return
        }
        if (isConnecting) return

        clearManualTakeover()
        manualTakeoverTargets = targets
        manualTakeoverUntil = System.currentTimeMillis() + MANUAL_TAKEOVER_WINDOW_MS
        lastRequestBroadcastTime = System.currentTimeMillis()

        val primaryTarget = targets.first()
        val devInfo = bluetoothController.findDevice(primaryTarget)
        val targetName = devInfo?.name ?: primaryTarget
        val targetAddr = devInfo?.address ?: primaryTarget
        val resolvedName = resolveDeviceName(targetName)

        manualTakeoverName = targetName
        manualTakeoverAddress = targetAddr

        logEvent("REQUEST", "User", "Manual takeover: requesting $resolvedName from peers")
        showToast("Connecting $resolvedName")

        val startTakeover = {
            if (isManualTakeoverPending && !isConnecting) {
                meshManager.broadcast(
                    type = "REQUEST_AUDIO",
                    targetHeadphone = targetName,
                    targetAddress = targetAddr,
                    playbackState = if (isCurrentlyPlaying) "playing" else "idle",
                    appId = if (currentMediaApp.isNotBlank()) currentMediaApp else "manual-takeover",
                    priority = 50
                )

                startManualTakeoverLoop()
                notifyStateChanged()
            }
        }

        val linkOnly = bluetoothController.isAnyConnected(targets)
        if (linkOnly != null) {
            logEvent("SYS", "User", "Manual takeover: dropping link-only connection to $resolvedName before REQUEST_AUDIO")
            bluetoothController.disconnect(linkOnly.address) { _ ->
                mainHandler.postDelayed({ startTakeover() }, 400L)
            }
            return
        }

        startTakeover()
    }

    fun performDirectConnect(target: String) {
        performConnection(listOf(target), "User Action", isUserInitiated = true)
    }

    fun performDirectDisconnect(target: String) {
        val dev = bluetoothController.findDevice(target)
        val rawName = dev?.name ?: target
        val name = resolveDeviceName(rawName)
        logEvent("DISCONNECT", "Local", "Disconnecting $name...")
        bluetoothController.disconnect(target) { _ ->
            logEvent("DISCONNECT", "Local", "Disconnected $name")
            showToast("Disconnected from $name")
            notifyStateChanged()
        }
    }

    override fun onMessageReceived(message: HandoffMessage, fromIp: String) {
        if (!Prefs.isEnabled(context)) return

        when (message.type) {
            "REQUEST_AUDIO" -> {
                updatePeerPlayback(message.senderId, message.senderName, true)
                val targetCandidates = mutableListOf<String>()
                val name = message.targetName?.trim() ?: ""
                val addr = message.targetAddress?.trim() ?: ""
                if (name.isNotBlank()) targetCandidates.add(name)
                if (addr.isNotBlank()) targetCandidates.add(addr)

                val targetsToCheck = if (targetCandidates.isNotEmpty()) targetCandidates else getTargetHeadphones()
                val displayTarget = if (name.isNotBlank()) name else (if (addr.isNotBlank()) addr else "")
                val resolvedReqTarget = resolveDeviceName(displayTarget)

                val activeDev = bluetoothController.isAnyConnected(targetsToCheck)
                logEvent("REQUEST", message.senderName, "Requested audio for $resolvedReqTarget")

                if (activeDev != null) {
                    // Takeover protection: if TV is playing and Auto-Transfer is OFF,
                    // defend instead of yielding — unless explicit steal (manual priority 50+, phone 100).
                    val requestPriority = message.priority ?: 10
                    if (isCurrentlyPlaying && !Prefs.isAutoTransferWhenPlayingEnabled(context) && requestPriority < 50) {
                        val heldName = resolveDeviceName(activeDev.name ?: "Headphones")
                        logEvent("DEFEND", "Local", "Holding $heldName — playing and Auto-Transfer OFF, rejecting ${message.senderName}")
                        meshManager.broadcast(
                            type = "AUDIO_IN_USE",
                            targetHeadphone = activeDev.name ?: heldName,
                            targetAddress = activeDev.address,
                            playbackState = "playing",
                            success = false,
                            recipientId = message.senderId,
                            recipientName = message.senderName
                        )
                        return
                    }
                    val now = System.currentTimeMillis()
                    if (activeDev.address == lastYieldTarget && (now - lastYieldTime) < 1500L) {
                        return
                    }
                    lastYieldTarget = activeDev.address
                    lastYieldTime = now

                    val devName = resolveDeviceName(activeDev.name ?: "Headphones")
                    logEvent("YIELD", "Local", "Releasing $devName to ${message.senderName}")
                    showToast("Releasing $devName to ${message.senderName}")

                    // Acknowledge before pausing/disconnecting so the requester
                    // cancels its 600ms fallback instead of racing the A2DP drop.
                    meshManager.broadcast(
                        type = "RELEASE_ACK",
                        targetHeadphone = activeDev.name ?: devName,
                        targetAddress = activeDev.address,
                        playbackState = "yielding",
                        success = true,
                        recipientId = message.senderId,
                        recipientName = message.senderName
                    )

                    // Pause active playback on Google TV
                    MediaSessionListenerService.pauseActiveMedia()

                    // Disconnect Bluetooth link
                    bluetoothController.disconnect(activeDev.address) { success ->
                        logEvent("RELEASE", "Local", "Disconnected for ${message.senderName}")
                        
                        val sendRelease = {
                            meshManager.broadcast(
                                type = "RELEASE_AUDIO",
                                targetHeadphone = devName,
                                targetAddress = activeDev.address,
                                playbackState = "paused",
                                success = success,
                                recipientId = message.senderId,
                                recipientName = message.senderName
                            )
                        }
                        sendRelease()
                        mainHandler.postDelayed(sendRelease, 150L) // Redundant packet for reliability
                        notifyStateChanged()
                    }
                }
            }

            "AUDIO_IN_USE" -> {
                updatePeerPlayback(message.senderId, message.senderName, true)
                cancelFallbackTimeout()
                logEvent("STATUS", message.senderName, "Playing audio")
                if (isCurrentlyPlaying) {
                    showToast("${message.senderName} is playing — takeover blocked (Auto-Transfer OFF)")
                }
            }

            "RELEASE_ACK" -> {
                val myId = meshManager.localDeviceId
                val myName = meshManager.localDeviceName
                if (!message.recipientId.isNullOrBlank()) {
                    val matchesId = message.recipientId == myId
                    val matchesName = message.recipientName?.equals(myName, ignoreCase = true) == true
                    if (!matchesId && !matchesName) {
                        Log.i(TAG, "RELEASE_ACK was for '${message.recipientName ?: message.recipientId}' (not me: '$myName') — ignoring")
                        return
                    }
                }

                val name = message.targetName?.trim() ?: ""
                val addr = message.targetAddress?.trim() ?: ""
                val displayTarget = if (name.isNotBlank()) name else if (addr.isNotBlank()) addr else ""
                val resolved = resolveDeviceName(displayTarget)
                val targets = mutableListOf<String>()
                if (name.isNotBlank()) targets.add(name)
                if (addr.isNotBlank() && addr !in targets) targets.add(addr)
                getTargetHeadphones().filter { it !in targets }.forEach { targets.add(it) }

                logEvent("RELEASE", message.senderName, "Acknowledged release for $resolved; waiting for release")
                armFallbackTimeout(targets, displayTarget, 4000L, "Release Ack Timeout")
            }

            "RELEASE_AUDIO" -> {
                updatePeerPlayback(message.senderId, message.senderName, false)
                updatePeerHold(message.senderId, message.senderName, false)
                val myId = meshManager.localDeviceId
                val myName = meshManager.localDeviceName
                if (!message.recipientId.isNullOrBlank()) {
                    val matchesId = message.recipientId == myId
                    val matchesName = message.recipientName?.equals(myName, ignoreCase = true) == true
                    if (!matchesId && !matchesName) {
                        Log.i(TAG, "RELEASE_AUDIO was for '${message.recipientName ?: message.recipientId}' (not me: '$myName') — ignoring")
                        return
                    }
                }

                cancelFallbackTimeout()

                val targetCandidates = mutableListOf<String>()
                val name = message.targetName?.trim() ?: ""
                val addr = message.targetAddress?.trim() ?: ""
                if (name.isNotBlank()) targetCandidates.add(name)
                if (addr.isNotBlank()) targetCandidates.add(addr)

                val displayTarget = if (name.isNotBlank()) name else (if (addr.isNotBlank()) addr else "")
                val resolvedReqTarget = resolveDeviceName(displayTarget)
                val targetsToConnect = if (targetCandidates.isNotEmpty()) {
                    targetCandidates + getTargetHeadphones().filter { it !in targetCandidates }
                } else {
                    getTargetHeadphones()
                }

                logEvent("RELEASE", message.senderName, "Released audio for $resolvedReqTarget")
                logEvent("SYS", "Local", "Peer release received -> canceling fallback and connecting")

                if ((isCurrentlyPlaying || isManualTakeoverPending) && targetsToConnect.isNotEmpty()) {
                    val manualTakeover = isManualTakeoverPending
                    logEvent("CONNECT", "Local", "Connecting to $resolvedReqTarget...")
                    mainHandler.postDelayed({
                        clearConnectCooldown()
                        performConnection(
                            targetsToConnect,
                            "Peer Released Audio",
                            isUserInitiated = manualTakeover,
                            showConnectToast = !manualTakeover
                        )
                    }, 150L)
                }
            }

            "ANNOUNCE" -> {
                val wasHolding = isPeerHolding(message.senderId)
                val isAnnouncePlaying = (message.playbackState == "playing")
                updatePeerPlayback(message.senderId, message.senderName, isAnnouncePlaying)
                updatePeerHold(message.senderId, message.senderName, message.holding == true)
                logEvent("ANNOUNCE", message.senderName, "Announced presence (${message.senderPlatform})")

                // A CLAIM_AUDIO can be lost on the UDP mesh. A heartbeat saying
                // a peer now holds the headphones is the recovery path, so pull
                // on the false -> true transition only, rate-limited.
                if (!wasHolding && message.holding == true) {
                    val now = System.currentTimeMillis()
                    if (now - lastAnnouncePullTime >= ANNOUNCE_PULL_COOLDOWN_MS) {
                        lastAnnouncePullTime = now
                        maybeAutoTransfer(
                            trigger = "announce from ${message.senderName}",
                            peerId = message.senderId,
                            peerName = message.senderName,
                            peerPlaying = isAnnouncePlaying,
                            requestTarget = message.targetName ?: ""
                        )
                    }
                }
            }

            "CLAIM_AUDIO" -> {
                cancelFallbackTimeout()
                val claimantPlaying = (message.playbackState == "playing")
                updatePeerPlayback(message.senderId, message.senderName, claimantPlaying)
                updatePeerHold(message.senderId, message.senderName, true)

                val reqTarget = message.targetName ?: message.targetAddress ?: ""
                val resolved = resolveDeviceName(reqTarget)
                val hasResolved = resolved.isNotBlank() && resolved != "Headphones" && !resolved.contains(":")
                val msg = if (hasResolved) "Connected to $resolved" else "Took headphone audio"
                logEvent("CLAIM", message.senderName, msg)

                maybeAutoTransfer(
                    trigger = "claim from ${message.senderName}",
                    peerId = message.senderId,
                    peerName = message.senderName,
                    peerPlaying = claimantPlaying,
                    requestTarget = reqTarget
                )
            }
        }
    }
}
