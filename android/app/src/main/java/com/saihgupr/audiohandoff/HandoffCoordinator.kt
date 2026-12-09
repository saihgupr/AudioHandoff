package com.saihgupr.audiohandoff

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.widget.Toast
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList

data class LogItem(
    val timestamp: String,
    val tag: String,
    val sender: String,
    val message: String,
    val count: Int = 1
)

private data class PeerRecord(
    val state: NodeState,
    val lastHeardMs: Long
)

class HandoffCoordinator private constructor(private val context: Context) : MeshNetworkListener {

    companion object {
        private const val TAG = "AHCoordinator"
        private const val PEER_FRESHNESS_MS = 20_000L
        private const val HEARTBEAT_INTERVAL_MS = 5_000L
        private const val YIELD_FALLBACK_MS = 3_000L
        private const val MANUAL_GRACE_MS = 300L
        private const val RECONNECT_COOLDOWN_MS = 60_000L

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

    val isManualTakeoverPending: Boolean
        get() = manualSummon

    val recentLogs = CopyOnWriteArrayList<LogItem>()
    private val stateListeners = CopyOnWriteArrayList<() -> Unit>()
    private val peerStates = ConcurrentHashMap<String, PeerRecord>()

    private var started = false
    private var localClock: Long = 0L
    private var maxSeenClock: Long = 0L
    private var manualSummon = false
    private var lastConnectAttemptedClock: Long = -1L
    private var lastConnectToastClock: Long = -1L
    private var waitingForPeerYield = false
    private var userReleasedSession = false
    private var isYielding = false

    private var lastLocalHolding = false
    private var lastLocalBtLinked = false
    private var lastConnectTarget: String = ""
    private var lastConnectTime: Long = 0L
    private var lastFailedTarget: String = ""
    private var lastFailedAt: Long = 0L
    private var lastDecisionSummary: String = ""

    private var heartbeatRunnable: Runnable? = null
    private var yieldWaitRunnable: Runnable? = null
    private var routeDebounceRunnable: Runnable? = null

    init {
        meshManager.addListener(this)
        bluetoothController.addListener {
            scheduleLocalRouteChanged()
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
        if ((!Prefs.isEnabled(context) && !manualSummon) || !Prefs.areToastsEnabled(context) || text.isBlank()) return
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
        if (started) return
        started = true

        val targets = getTargetHeadphones()
        lastLocalHolding = bluetoothController.activeA2dpDevice(targets) != null
        lastLocalBtLinked = bluetoothController.isAnyConnected(targets) != null

        logEvent("SYS", "Local", "AudioHandoff started on ${meshManager.localDeviceName} (reconciler v2)")
        mainHandler.postDelayed({
            broadcastState("startup")
            scheduleHeartbeat()
            reconcile()
        }, 500L)
    }

    private fun scheduleHeartbeat() {
        heartbeatRunnable?.let { mainHandler.removeCallbacks(it) }
        val runnable = object : Runnable {
            override fun run() {
                handleLocalRouteChanged(forceBroadcast = true)
                mainHandler.postDelayed(this, HEARTBEAT_INTERVAL_MS)
            }
        }
        heartbeatRunnable = runnable
        mainHandler.postDelayed(runnable, HEARTBEAT_INTERVAL_MS)
    }

    private fun scheduleLocalRouteChanged() {
        routeDebounceRunnable?.let { mainHandler.removeCallbacks(it) }
        val runnable = Runnable {
            routeDebounceRunnable = null
            handleLocalRouteChanged(forceBroadcast = false)
        }
        routeDebounceRunnable = runnable
        mainHandler.postDelayed(runnable, 50L)
    }

    // MARK: - Local Sensors & State

    private fun bumpClock() {
        localClock = maxOf(localClock, maxSeenClock) + 1L
    }

    private fun resetClockIfCompletelyIdle() {
        val targets = getTargetHeadphones()
        val holding = bluetoothController.activeA2dpDevice(targets) != null
        val linked = bluetoothController.isAnyConnected(targets) != null
        if (!holding && !linked && !isCurrentlyPlaying && !manualSummon) {
            localClock = 0L
            lastConnectAttemptedClock = -1L
            lastConnectToastClock = -1L
        }
    }

    private fun handleLocalRouteChanged(forceBroadcast: Boolean) {
        if (isConnecting || isYielding) {
            if (forceBroadcast) {
                broadcastState("heartbeat")
            }
            return
        }

        val targets = getTargetHeadphones()
        val holding = bluetoothController.activeA2dpDevice(targets) != null
        val linked = bluetoothController.isAnyConnected(targets) != null
        val changed = (holding != lastLocalHolding) || (linked != lastLocalBtLinked)
        lastLocalHolding = holding
        lastLocalBtLinked = linked

        if (holding) {
            clearConnectCooldown()
        }
        resetClockIfCompletelyIdle()

        if (changed) {
            Log.i(TAG, "[State] Local route changed: holding=$holding bt_linked=$linked clock=$localClock")
            broadcastState("route_changed")
            reconcile()
            notifyStateChanged()
        } else if (forceBroadcast) {
            broadcastState("heartbeat")
            reconcile()
        }
    }

    private fun currentLocalNodeState(): NodeState {
        val targets = getTargetHeadphones()
        val holding = bluetoothController.activeA2dpDevice(targets) != null
        val linked = bluetoothController.isAnyConnected(targets) != null
        return NodeState(
            id = meshManager.localDeviceId,
            name = meshManager.localDeviceName,
            holding = holding,
            btLinked = linked,
            playing = isCurrentlyPlaying,
            intentClock = localClock,
            manualSummon = manualSummon,
            autoTransfer = Prefs.isAutoTransferWhenPlayingEnabled(context)
        )
    }

    private fun broadcastState(reason: String) {
        val targets = getTargetHeadphones()
        val primaryTarget = targets.firstOrNull() ?: ""
        val devInfo = if (primaryTarget.isNotBlank()) bluetoothController.findDevice(primaryTarget) else null
        val targetName = devInfo?.name ?: primaryTarget
        val targetAddr = devInfo?.address ?: primaryTarget
        val node = currentLocalNodeState()

        meshManager.broadcast(
            type = "STATE",
            targetHeadphone = targetName,
            targetAddress = targetAddr,
            playbackState = if (node.playing) "playing" else "idle",
            appId = if (node.playing && currentMediaApp.isNotBlank()) currentMediaApp else null,
            priority = if (node.manualSummon) 50 else 10,
            holding = node.holding,
            btLinked = node.btLinked,
            intentClock = node.intentClock,
            manualSummon = node.manualSummon,
            autoTransfer = node.autoTransfer
        )
    }

    // MARK: - Playback & User Actions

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
            Log.d(TAG, "Playback event for excluded app '$app' (isPlaying=$isPlaying) ignored")
            if (isPlaying) return
            if (currentMediaApp == app && isCurrentlyPlaying) {
                isCurrentlyPlaying = false
                currentMediaApp = ""
                resetClockIfCompletelyIdle()
                broadcastState("excluded_stop")
                reconcile()
                notifyStateChanged()
            }
            return
        }

        val isRecognizedVideoApp = app in mediaWhitelist
        val effectivePlaying = if (isPlaying) {
            title.isNotBlank() || durationMs >= 60_000L || app == "AudioStream" || isRecognizedVideoApp
        } else {
            false
        }

        if (isPlaying && !effectivePlaying) {
            logEvent("SYS", "Media", "Skipping handoff: playback has no title metadata for $app")
            return
        }

        val stateChanged = (effectivePlaying != isCurrentlyPlaying)
        isCurrentlyPlaying = effectivePlaying
        currentMediaApp = if (effectivePlaying) app else ""

        if (!stateChanged) return

        val effectiveTitle = if (title.isNotBlank()) {
            title
        } else if (durationMs >= 60_000L || isRecognizedVideoApp || app == "AudioStream") {
            val friendlyName = resolveAppName(app)
            if (app == "AudioStream") "Audio Stream" else "$friendlyName (Video Stream)"
        } else {
            ""
        }
        val trackInfo = if (effectiveTitle.isNotBlank()) " ($effectiveTitle)" else ""

        if (effectivePlaying) {
            userReleasedSession = false
            manualSummon = false
            bumpClock()
            val startedClock = localClock
            logEvent("PLAY", "Media", "Playback Started: $app$trackInfo (clock=$localClock)")
            broadcastState("playback_started")
            mainHandler.postDelayed({
                if (localClock == startedClock && isCurrentlyPlaying) {
                    broadcastState("playback_started_dup")
                }
            }, 80L)
        } else {
            logEvent("PAUSE", "Media", "Playback Paused/Stopped: $app")
            resetClockIfCompletelyIdle()
            broadcastState("playback_stopped")
        }

        reconcile()
        notifyStateChanged()
    }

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

        cancelYieldWait()
        clearConnectCooldown()
        userReleasedSession = false
        bumpClock()
        manualSummon = true
        lastConnectAttemptedClock = -1L
        lastConnectToastClock = localClock

        val primaryTarget = targets.first()
        val devInfo = bluetoothController.findDevice(primaryTarget)
        val resolvedName = resolveDeviceName(devInfo?.name ?: primaryTarget)

        logEvent("REQUEST", "User", "Manual summon: taking $resolvedName (clock=$localClock)")
        showToast("Connecting $resolvedName")

        broadcastState("manual_summon")
        mainHandler.postDelayed({ broadcastState("manual_summon_dup") }, 80L)
        reconcile()
        notifyStateChanged()
    }

    fun performDirectConnect(target: String) {
        performConnection(listOf(target), "User Action", isUserInitiated = true)
    }

    fun performDirectDisconnect(target: String) {
        userReleasedSession = true
        manualSummon = false
        localClock = 0L
        lastConnectAttemptedClock = -1L
        lastConnectToastClock = -1L
        cancelYieldWait()

        val dev = bluetoothController.findDevice(target)
        val rawName = dev?.name ?: target
        val name = resolveDeviceName(rawName)
        logEvent("DISCONNECT", "Local", "Disconnecting $name...")
        bluetoothController.disconnect(target) { _ ->
            logEvent("DISCONNECT", "Local", "Disconnected $name")
            showToast("Disconnected from $name")
            broadcastState("released_local")
            mainHandler.postDelayed({ broadcastState("released_local_dup") }, 80L)
            notifyStateChanged()
        }
    }

    // MARK: - Mesh Receive & Desired-State Reconciler

    override fun onMessageReceived(message: HandoffMessage, fromIp: String) {
        when (message.type) {
            "STATE", "ANNOUNCE" -> {
                val pb = message.playbackState?.lowercase() ?: "idle"
                val peerPlaying = (pb == "playing")
                val peerHolding = message.holding == true
                val peerBtLinked = message.btLinked ?: peerHolding
                val peerClock = message.intentClock ?: 0L
                val peerManual = message.manualSummon == true
                val peerAuto = message.autoTransfer ?: true

                if (peerClock > maxSeenClock) {
                    maxSeenClock = peerClock
                }

                val newState = NodeState(
                    id = message.senderId,
                    name = message.senderName,
                    holding = peerHolding,
                    btLinked = peerBtLinked,
                    playing = peerPlaying,
                    intentClock = peerClock,
                    manualSummon = peerManual,
                    autoTransfer = peerAuto
                )

                val prev = peerStates[message.senderId]?.state
                val changed = (prev == null) || (prev != newState)
                peerStates[message.senderId] = PeerRecord(newState, System.currentTimeMillis())

                if (changed) {
                    Log.i(TAG, "[PeerState] ${message.senderName}: holding=$peerHolding bt=$peerBtLinked playing=$peerPlaying clock=$peerClock manual=$peerManual auto=$peerAuto")
                    if (prev == null) {
                        logEvent("ANNOUNCE", message.senderName, "Online (${message.senderPlatform})")
                    }
                }

                reconcile()
                notifyStateChanged()
            }

            "SUMMON" -> {
                val myId = meshManager.localDeviceId
                val myName = meshManager.localDeviceName
                val matches = (message.recipientId == myId) ||
                    (message.recipientName?.equals(myName, ignoreCase = true) == true)
                if (!matches) return

                message.intentClock?.let { if (it > maxSeenClock) maxSeenClock = it }
                requestManualTakeover()
            }
        }
    }

    private fun cancelYieldWait() {
        yieldWaitRunnable?.let { mainHandler.removeCallbacks(it) }
        yieldWaitRunnable = null
        waitingForPeerYield = false
    }

    private fun freshPeerNodeStates(): List<NodeState> {
        val now = System.currentTimeMillis()
        val out = mutableListOf<NodeState>()
        val expired = mutableListOf<String>()
        for ((id, rec) in peerStates) {
            if (now - rec.lastHeardMs > PEER_FRESHNESS_MS) {
                expired.add(id)
            } else {
                out.add(rec.state)
            }
        }
        for (id in expired) {
            peerStates.remove(id)
        }
        return out
    }

    private fun reconcile() {
        if (!Prefs.isEnabled(context) && !manualSummon) return
        val targets = getTargetHeadphones()
        if (targets.isEmpty()) return

        val local = currentLocalNodeState()
        val peers = freshPeerNodeStates()
        val decision = HandoffEngine.resolveDesiredOwner(listOf(local) + peers)

        val summary = "owner=${decision.ownerId ?: "none"} reason=${decision.reason.wireName} local=(hold:${local.holding},bt:${local.btLinked},play:${local.playing},clk:${local.intentClock},man:${local.manualSummon})"
        if (summary != lastDecisionSummary) {
            lastDecisionSummary = summary
            Log.i(TAG, "[Reconcile] $summary")
        }

        // Branch 1: Local holds or is BT-linked, and another node should own the headphones -> YIELD.
        if ((local.holding || local.btLinked) && decision.ownerId != null && decision.ownerId != local.id) {
            if (!isYielding && (!isConnecting || decision.reason == OwnerReason.MANUAL_SUMMON)) {
                val winnerName = peers.firstOrNull { it.id == decision.ownerId }?.name ?: decision.ownerId
                performYield(winnerName, decision.reason)
            }
            return
        }

        // Branch 2: This device should own the headphones and does not hold A2DP yet.
        if (decision.ownerId == local.id && !local.holding) {
            if (userReleasedSession && !manualSummon) return

            val anyPeerLinked = peers.any { it.holding || it.btLinked }
            if (anyPeerLinked) {
                if (lastConnectToastClock != localClock) {
                    lastConnectToastClock = localClock
                    val primaryTarget = targets.first()
                    val dev = bluetoothController.findDevice(primaryTarget)
                    val displayName = resolveDeviceName(dev?.name ?: primaryTarget)
                    showToast("Connecting to $displayName")
                }
                if (!waitingForPeerYield) {
                    waitingForPeerYield = true
                    armYieldWait(YIELD_FALLBACK_MS, "Peer Yield Timeout")
                }
                return
            }

            if (waitingForPeerYield) {
                cancelYieldWait()
                lastConnectAttemptedClock = localClock
                val userInit = manualSummon
                mainHandler.postDelayed({
                    performConnection(targets, "Peer Yielded Audio", isUserInitiated = userInit, showConnectToast = !userInit)
                }, 50L)
                return
            }

            if (manualSummon && lastConnectAttemptedClock != localClock) {
                if (yieldWaitRunnable == null) {
                    armYieldWait(MANUAL_GRACE_MS, "Manual Summon")
                }
                return
            }

            if ((local.playing && localClock > 0L && lastConnectAttemptedClock != localClock) ||
                (local.btLinked && !local.holding && lastConnectAttemptedClock != localClock)) {
                lastConnectAttemptedClock = localClock
                val reason = if (local.btLinked) "Link-Only Recovery" else "Playback Started"
                performConnection(targets, reason, isUserInitiated = false, showConnectToast = false)
            }
            return
        }

        // Branch 3: Local holds A2DP and is the desired owner.
        if (decision.ownerId == local.id && local.holding) {
            cancelYieldWait()
        }
    }

    private fun armYieldWait(delayMs: Long, reason: String) {
        yieldWaitRunnable?.let { mainHandler.removeCallbacks(it) }
        val expectedClock = localClock
        val runnable = Runnable {
            yieldWaitRunnable = null
            waitingForPeerYield = false
            val targets = getTargetHeadphones()
            if (targets.isEmpty() || bluetoothController.activeA2dpDevice(targets) != null) return@Runnable
            if (localClock != expectedClock) return@Runnable

            val local = currentLocalNodeState()
            val decision = HandoffEngine.resolveDesiredOwner(listOf(local) + freshPeerNodeStates())
            if (decision.ownerId != local.id) return@Runnable

            lastConnectAttemptedClock = expectedClock
            val userInit = manualSummon
            performConnection(targets, reason, isUserInitiated = userInit, showConnectToast = !userInit)
        }
        yieldWaitRunnable = runnable
        mainHandler.postDelayed(runnable, delayMs)
    }

    private fun performYield(winnerName: String, reason: OwnerReason) {
        val targets = getTargetHeadphones()
        val linked = bluetoothController.isAnyConnected(targets) ?: return

        isYielding = true
        cancelYieldWait()
        manualSummon = false
        localClock = 0L
        lastConnectAttemptedClock = -1L
        lastConnectToastClock = -1L

        val devName = resolveDeviceName(linked.name ?: linked.address)
        logEvent("YIELD", "Local", "Releasing $devName to $winnerName (${reason.wireName})")
        showToast("Releasing $devName to $winnerName")

        MediaSessionListenerService.pauseActiveMedia()

        bluetoothController.disconnect(linked.address) { _ ->
            isYielding = false
            lastLocalHolding = false
            lastLocalBtLinked = bluetoothController.isAnyConnected(targets) != null
            logEvent("RELEASE", "Local", "Disconnected $devName for $winnerName")
            broadcastState("yield_complete")
            mainHandler.postDelayed({ broadcastState("yield_complete_dup") }, 80L)
            notifyStateChanged()
        }
    }

    // MARK: - Verified Bluetooth Connect & Cooldown

    private fun isConnectCoolingDown(target: String): Boolean {
        if (target.isBlank() || lastFailedTarget.isBlank()) return false
        if (!target.equals(lastFailedTarget, ignoreCase = true)) return false
        return System.currentTimeMillis() - lastFailedAt < RECONNECT_COOLDOWN_MS
    }

    private fun markConnectFailure(target: String) {
        lastFailedTarget = target
        lastFailedAt = System.currentTimeMillis()
    }

    private fun clearConnectCooldown() {
        lastFailedTarget = ""
        lastFailedAt = 0L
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
            manualSummon = false
            broadcastState("already_routed")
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
            return
        }
        if (isUserInitiated) {
            clearConnectCooldown()
        }

        isConnecting = true
        lastConnectTarget = target
        lastConnectTime = now

        val dev = bluetoothController.findDevice(target)
        val displayName = resolveDeviceName(dev?.name ?: target)

        logEvent("CONNECT", "Local", "Connecting to $displayName (reason: $reason)...")
        if (recoveryAttempt == 0 && showConnectToast && lastConnectToastClock != localClock) {
            lastConnectToastClock = localClock
            showToast("Connecting to $displayName")
        }

        bluetoothController.connect(target) { success ->
            isConnecting = false
            if (success) {
                clearConnectCooldown()
                manualSummon = false
                lastLocalHolding = true
                lastLocalBtLinked = true
                logEvent("CONNECT", "Local", "Connected to $displayName")
                if (!meshManager.isTvDevice) {
                    showToast("Connected to $displayName")
                }
                broadcastState("connected")
                mainHandler.postDelayed({ broadcastState("connected_dup") }, 80L)
                reconcile()
            } else {
                val zombie = bluetoothController.isAnyConnected(targets)
                if (zombie != null) {
                    if (recoveryAttempt < 1) {
                        isConnecting = true
                        logEvent("SYS", "Local", "$displayName connected without A2DP; recycling link and retrying...")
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
                            manualSummon = false
                            broadcastState("audio_route_failed")
                            notifyStateChanged()
                        }
                        if (isUserInitiated) {
                            showToast("Audio route failed for $displayName")
                        }
                        return@connect
                    }
                }
                manualSummon = false
                broadcastState("connect_failed")
                logEvent("ERROR", "Local", "Failed to connect to $displayName")
                if (isUserInitiated) {
                    showToast("Failed to connect to $displayName")
                } else {
                    markConnectFailure(target)
                }
            }
            notifyStateChanged()
        }
    }

    // MARK: - Device & Logging Utilities

    fun getTargetHeadphones(): List<String> {
        val managed = Prefs.getManagedHeadphones(context)
        if (managed.isNotEmpty()) {
            return managed.toList()
        }
        val paired = bluetoothController.getPairedDevices()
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

        bluetoothController.findDevice(clean)?.let { dev ->
            val n = dev.name?.trim() ?: ""
            if (n.isNotBlank() && !n.contains(":")) {
                return n
            }
        }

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
}
