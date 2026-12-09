package com.saihgupr.audiohandoff

import android.content.Context
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import org.json.JSONObject
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.NetworkInterface
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

data class HandoffMessage(
    val version: Int,
    val type: String,
    val msgId: String,
    val timestamp: Double,
    val senderId: String,
    val senderName: String,
    val senderPlatform: String,
    val targetName: String?,
    val targetAddress: String?,
    val playbackState: String?,
    val appId: String?,
    val priority: Int?,
    val success: Boolean?,
    val recipientId: String? = null,
    val recipientName: String? = null,
    val holding: Boolean? = null,
    val btLinked: Boolean? = null,
    val intentClock: Long? = null,
    val manualSummon: Boolean? = null,
    val autoTransfer: Boolean? = null,
    val rawJson: JSONObject
)

interface MeshNetworkListener {
    fun onMessageReceived(message: HandoffMessage, fromIp: String)
}

class MeshNetworkManager private constructor(private val context: Context) {

    companion object {
        private const val TAG = "AHMesh"
        const val PORT = 58240
        private const val BROADCAST_IP = "255.255.255.255"

        @Volatile
        private var instance: MeshNetworkManager? = null

        fun isTv(context: Context): Boolean {
            val pm = context.packageManager
            val uiModeManager = context.getSystemService(Context.UI_MODE_SERVICE) as? android.app.UiModeManager
            return pm.hasSystemFeature(android.content.pm.PackageManager.FEATURE_LEANBACK) ||
                    (uiModeManager?.currentModeType == android.content.res.Configuration.UI_MODE_TYPE_TELEVISION)
        }

        fun isGoogleTv(context: Context): Boolean {
            val pm = context.packageManager
            // Check for Google TV specific package (Google TV launcher) or system features
            if (pm.hasSystemFeature("com.google.android.feature.AMATI_EXPERIENCE")) return true
            return try {
                pm.getPackageInfo("com.google.android.apps.tv.launcherx", 0)
                true
            } catch (e: Exception) {
                false
            }
        }

        fun getTvTypeName(context: Context): String {
            return if (isGoogleTv(context)) "Google TV" else "Android TV"
        }

        fun getPlatformName(context: Context): String {
            // Prefer the name the user set in Settings -> System -> About -> Device name.
            try {
                val deviceName = Settings.Global.getString(
                    context.contentResolver,
                    Settings.Global.DEVICE_NAME
                )
                if (!deviceName.isNullOrBlank()) return deviceName.trim()
            } catch (e: Exception) {
                Log.w(TAG, "Failed to read device name setting: ${e.message}")
            }

            val model = Build.MODEL?.trim()
            if (!model.isNullOrBlank()) return model

            return if (isTv(context)) {
                getTvTypeName(context)
            } else {
                val fallbackModel = Build.MODEL?.takeIf { it.isNotBlank() } ?: "Device"
                "Android ($fallbackModel)"
            }
        }

        fun getInstance(context: Context): MeshNetworkManager {
            return instance ?: synchronized(this) {
                instance ?: MeshNetworkManager(context.applicationContext).also { instance = it }
            }
        }
    }

    val isTvDevice: Boolean by lazy { isTv(context) }

    val localDeviceId: String by lazy {
        val stored = Prefs.getDeviceId(context)
        if (!stored.isNullOrBlank()) {
            stored
        } else {
            val name = Build.MODEL ?: "Android"
            val prefix = if (isTvDevice) "android-tv" else "android-mobile"
            val generated = "$prefix-${name.lowercase().replace(" ", "-")}-${UUID.randomUUID().toString().take(6)}"
            Prefs.setDeviceId(context, generated)
            generated
        }
    }

    val localDeviceName: String by lazy {
        getPlatformName(context)
    }

    private var socket: DatagramSocket? = null
    private var isListening = false
    private var multicastLock: WifiManager.MulticastLock? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val executor = Executors.newSingleThreadExecutor()
    private val sendExecutor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    private val seenMessageIds = ConcurrentHashMap.newKeySet<String>()
    private val peerIps = ConcurrentHashMap.newKeySet<String>()
    private val listeners = java.util.concurrent.CopyOnWriteArrayList<MeshNetworkListener>()

    fun addListener(listener: MeshNetworkListener) {
        if (!listeners.contains(listener)) {
            listeners.add(listener)
        }
    }

    fun removeListener(listener: MeshNetworkListener) {
        listeners.remove(listener)
    }

    fun start() {
        if (isListening) return
        isListening = true

        acquireLocks()

        executor.execute {
            try {
                val sock = DatagramSocket(null).apply {
                    reuseAddress = true
                    broadcast = true
                    bind(java.net.InetSocketAddress(PORT))
                }
                socket = sock
                Log.i(TAG, "AudioHandoff Mesh socket bound and listening on UDP $PORT")

                val buffer = ByteArray(65535)
                while (isListening && !sock.isClosed) {
                    val packet = DatagramPacket(buffer, buffer.size)
                    sock.receive(packet)

                    val fromIp = packet.address.hostAddress ?: "unknown"
                    val jsonStr = String(packet.data, 0, packet.length, Charsets.UTF_8)
                    handleIncomingPacket(jsonStr, fromIp)
                }
            } catch (e: Exception) {
                if (isListening) {
                    Log.e(TAG, "Error in mesh listener socket: ${e.message}", e)
                }
            }
        }
    }

    fun stop() {
        isListening = false
        try {
            socket?.close()
            socket = null
        } catch (e: Exception) {
            Log.e(TAG, "Error closing socket: ${e.message}")
        }
        releaseLocks()
    }

    private fun acquireLocks() {
        try {
            val wifiManager = context.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            multicastLock = wifiManager?.createMulticastLock("AudioHandoffMulticastLock")?.apply {
                setReferenceCounted(true)
                acquire()
                Log.d(TAG, "MulticastLock acquired")
            }

            val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
            wakeLock = powerManager?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "AudioHandoff::MeshLock")?.apply {
                acquire(10 * 60 * 1000L) // 10 min chunks or persistent
                Log.d(TAG, "WakeLock acquired")
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to acquire locks: ${e.message}")
        }
    }

    private fun releaseLocks() {
        try {
            multicastLock?.let {
                if (it.isHeld) it.release()
            }
            multicastLock = null

            wakeLock?.let {
                if (it.isHeld) it.release()
            }
            wakeLock = null
        } catch (e: Exception) {
            Log.w(TAG, "Failed to release locks: ${e.message}")
        }
    }

    private fun handleIncomingPacket(jsonStr: String, fromIp: String) {
        try {
            val json = JSONObject(jsonStr)
            val msgId = json.optString("msg_id", "")
            if (msgId.isNotBlank()) {
                if (seenMessageIds.contains(msgId)) {
                    return // Duplicate packet
                }
                seenMessageIds.add(msgId)
                if (seenMessageIds.size > 200) {
                    seenMessageIds.clear()
                }
            }

            val senderObj = json.optJSONObject("sender")
            val senderId = senderObj?.optString("id", "") ?: ""
            val senderPlatform = senderObj?.optString("platform", "unknown") ?: "unknown"
            val senderName = senderObj?.optString("name", "Unknown Node") ?: "Unknown Node"

            // Ignore our own broadcasts
            if (senderId == localDeviceId) {
                return
            }

            peerIps.add(fromIp)

            val targetBt = json.optJSONObject("target_bt")
            val targetName = targetBt?.optString("name", "")
            val targetAddress = targetBt?.optString("address", "")

            val payload = json.optJSONObject("payload")
            val playbackState = if (payload?.has("playback_state") == true) payload.optString("playback_state") else null
            val appId = if (payload?.has("app_id") == true) payload.optString("app_id") else null
            val priority = if (payload?.has("priority") == true) payload.optInt("priority") else null
            val success = if (payload?.has("success") == true) payload.optBoolean("success") else null
            val recipientId = if (payload?.has("recipient_id") == true) payload.optString("recipient_id") else null
            val recipientName = if (payload?.has("recipient_name") == true) payload.optString("recipient_name") else null
            val holding = if (payload?.has("holding") == true) payload.optBoolean("holding") else null
            val btLinked = if (payload?.has("bt_linked") == true) payload.optBoolean("bt_linked") else null
            val intentClock = if (payload?.has("intent_clock") == true) payload.optLong("intent_clock") else null
            val manualSummon = if (payload?.has("manual_summon") == true) payload.optBoolean("manual_summon") else null
            val autoTransfer = if (payload?.has("auto_transfer") == true) payload.optBoolean("auto_transfer") else null

            val message = HandoffMessage(
                version = json.optInt("v", 1),
                type = json.optString("type", "UNKNOWN"),
                msgId = msgId,
                timestamp = json.optDouble("timestamp", System.currentTimeMillis() / 1000.0),
                senderId = senderId,
                senderName = senderName,
                senderPlatform = senderPlatform,
                targetName = targetName,
                targetAddress = targetAddress,
                playbackState = playbackState,
                appId = appId,
                priority = priority,
                success = success,
                recipientId = recipientId,
                recipientName = recipientName,
                holding = holding,
                btLinked = btLinked,
                intentClock = intentClock,
                manualSummon = manualSummon,
                autoTransfer = autoTransfer,
                rawJson = json
            )

            mainHandler.post {
                for (listener in listeners) {
                    listener.onMessageReceived(message, fromIp)
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to parse mesh JSON packet: ${e.message}")
        }
    }

    @Volatile private var cachedBroadcasts: List<String> = emptyList()
    @Volatile private var cachedBroadcastsAt: Long = 0L

    private fun broadcastAddresses(): List<String> {
        val now = System.currentTimeMillis()
        if (cachedBroadcasts.isNotEmpty() && now - cachedBroadcastsAt < 30_000L) {
            return cachedBroadcasts
        }
        val addrs = mutableListOf(BROADCAST_IP)
        try {
            for (nic in NetworkInterface.getNetworkInterfaces()) {
                if (!nic.isUp || nic.isLoopback) continue
                for (ifAddr in nic.interfaceAddresses) {
                    val host = ifAddr.broadcast?.hostAddress ?: continue
                    if (!addrs.contains(host)) addrs.add(host)
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to enumerate broadcast addresses: ${e.message}")
        }
        cachedBroadcasts = addrs
        cachedBroadcastsAt = now
        return addrs
    }

    fun broadcast(
        type: String,
        targetHeadphone: String = "",
        targetAddress: String = "",
        playbackState: String? = null,
        appId: String? = null,
        priority: Int? = null,
        success: Boolean? = null,
        recipientId: String? = null,
        recipientName: String? = null,
        holding: Boolean? = null,
        btLinked: Boolean? = null,
        intentClock: Long? = null,
        manualSummon: Boolean? = null,
        autoTransfer: Boolean? = null
    ) {
        sendExecutor.execute {
            try {
                val msgId = UUID.randomUUID().toString()
                seenMessageIds.add(msgId)

                val json = JSONObject().apply {
                    put("v", 2)
                    put("type", type)
                    put("msg_id", msgId)
                    put("timestamp", System.currentTimeMillis() / 1000.0)
                    put("sender", JSONObject().apply {
                        put("id", localDeviceId)
                        put("name", localDeviceName)
                        put("platform", "android")
                    })
                    if (targetHeadphone.isNotEmpty() || targetAddress.isNotEmpty()) {
                        put("target_bt", JSONObject().apply {
                            put("name", targetHeadphone)
                            put("address", targetAddress)
                        })
                    }
                    put("payload", JSONObject().apply {
                        playbackState?.let { put("playback_state", it) }
                        appId?.let { put("app_id", it) }
                        priority?.let { put("priority", it) }
                        success?.let { put("success", it) }
                        recipientId?.let { put("recipient_id", it) }
                        recipientName?.let { put("recipient_name", it) }
                        holding?.let { put("holding", it) }
                        btLinked?.let { put("bt_linked", it) }
                        intentClock?.let { put("intent_clock", it) }
                        manualSummon?.let { put("manual_summon", it) }
                        autoTransfer?.let { put("auto_transfer", it) }
                    })
                }

                val data = json.toString().toByteArray(Charsets.UTF_8)
                val sock = socket ?: DatagramSocket()

                // Broadcast to the global address and to each interface's
                // subnet-directed address. iOS drops the global one on some
                // Wi-Fi setups while the subnet form arrives, and macOS already
                // sends both, so an Android sender needs both to reach a phone.
                for (dest in broadcastAddresses()) {
                    try {
                        sock.send(DatagramPacket(data, data.size, InetAddress.getByName(dest), PORT))
                    } catch (e: Exception) {
                        Log.w(TAG, "Broadcast to $dest failed: ${e.message}")
                    }
                }

                // Unicast to known peer IPs for reliability across subnets / Wi-Fi clients
                for (peerIp in peerIps) {
                    try {
                        val peerPacket = DatagramPacket(data, data.size, InetAddress.getByName(peerIp), PORT)
                        sock.send(peerPacket)
                    } catch (e: Exception) {
                        // ignore unreachable peer
                    }
                }

                if (type != "STATE") {
                    Log.d(TAG, "Sent $type packet: ${json.toString()}")
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed to send $type packet: ${e.message}", e)
            }
        }
    }
}
