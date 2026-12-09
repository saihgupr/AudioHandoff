package com.saihgupr.audiohandoff

import android.annotation.SuppressLint
import android.bluetooth.BluetoothA2dp
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothHeadset
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.lang.reflect.Method
import java.util.concurrent.CopyOnWriteArrayList

@SuppressLint("MissingPermission")
class BluetoothController(private val context: Context) {

    companion object {
        private const val TAG = "AHBluetooth"
        @Volatile
        private var instance: BluetoothController? = null

        fun getInstance(context: Context): BluetoothController {
            return instance ?: synchronized(this) {
                instance ?: BluetoothController(context.applicationContext).also { instance = it }
            }
        }
    }

    private val bluetoothAdapter: BluetoothAdapter? by lazy {
        val manager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        manager?.adapter ?: BluetoothAdapter.getDefaultAdapter()
    }

    private var a2dpProfile: BluetoothProfile? = null
    private var headsetProfile: BluetoothProfile? = null
    private var inputProfile: BluetoothProfile? = null
    private val profileLock = Object()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val listeners = CopyOnWriteArrayList<() -> Unit>()

    private val connectionReceiver = object : BroadcastReceiver() {
        override fun onReceive(c: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            Log.d(TAG, "Bluetooth state broadcast received: $action")
            synchronized(profileLock) {
                profileLock.notifyAll()
            }
            notifyChanged()
        }
    }

    init {
        initProfiles()
        registerBroadcastReceiver()
    }

    private fun registerBroadcastReceiver() {
        val filter = IntentFilter().apply {
            addAction(BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED)
            addAction(BluetoothHeadset.ACTION_CONNECTION_STATE_CHANGED)
            addAction(BluetoothDevice.ACTION_ACL_CONNECTED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
            addAction(BluetoothAdapter.ACTION_CONNECTION_STATE_CHANGED)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(connectionReceiver, filter, Context.RECEIVER_EXPORTED)
            } else {
                context.registerReceiver(connectionReceiver, filter)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to register Bluetooth state broadcast receiver: ${e.message}")
        }
    }

    fun addListener(listener: () -> Unit) {
        listeners.add(listener)
    }

    fun removeListener(listener: () -> Unit) {
        listeners.remove(listener)
    }

    private fun notifyChanged() {
        mainHandler.post {
            for (listener in listeners) {
                listener.invoke()
            }
        }
    }

    private fun initProfiles() {
        val adapter = bluetoothAdapter ?: return

        adapter.getProfileProxy(context, object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile?) {
                synchronized(profileLock) {
                    a2dpProfile = proxy
                    Log.d(TAG, "A2DP Profile Connected")
                    profileLock.notifyAll()
                }
                notifyChanged()
            }

            override fun onServiceDisconnected(profile: Int) {
                synchronized(profileLock) {
                    a2dpProfile = null
                    Log.d(TAG, "A2DP Profile Disconnected")
                }
                notifyChanged()
            }
        }, BluetoothProfile.A2DP)

        adapter.getProfileProxy(context, object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile?) {
                synchronized(profileLock) {
                    headsetProfile = proxy
                    Log.d(TAG, "Headset Profile Connected")
                    profileLock.notifyAll()
                }
                notifyChanged()
            }

            override fun onServiceDisconnected(profile: Int) {
                synchronized(profileLock) {
                    headsetProfile = null
                    Log.d(TAG, "Headset Profile Disconnected")
                }
                notifyChanged()
            }
        }, BluetoothProfile.HEADSET)

        adapter.getProfileProxy(context, object : BluetoothProfile.ServiceListener {
            override fun onServiceConnected(profile: Int, proxy: BluetoothProfile?) {
                synchronized(profileLock) {
                    inputProfile = proxy
                    Log.d(TAG, "Input Profile Connected")
                    profileLock.notifyAll()
                }
                notifyChanged()
            }

            override fun onServiceDisconnected(profile: Int) {
                synchronized(profileLock) {
                    inputProfile = null
                    Log.d(TAG, "Input Profile Disconnected")
                }
                notifyChanged()
            }
        }, 4) // BluetoothProfile.INPUT_DEVICE
    }

    fun getPairedDevices(): List<BluetoothDevice> {
        return bluetoothAdapter?.bondedDevices?.toList() ?: emptyList()
    }

    fun isLeDevice(device: BluetoothDevice): Boolean {
        val name = device.name?.trim() ?: ""
        if (name.startsWith("LE_", ignoreCase = true) || name.startsWith("LE-", ignoreCase = true)) {
            return true
        }
        // In Android BluetoothDevice, DEVICE_TYPE_LE = 2
        return try {
            device.type == BluetoothDevice.DEVICE_TYPE_LE
        } catch (e: Exception) {
            false
        }
    }

    fun findDevice(target: String): BluetoothDevice? {
        if (target.isBlank()) return null
        val devices = getPairedDevices()
        val cleanTarget = target.trim()
        val normTarget = cleanTarget.replace(":", "").replace("-", "")

        // Sort / partition so non-LE (Classic Bluetooth) devices are checked first
        val (classicDevices, leDevices) = devices.partition { !isLeDevice(it) }
        val orderedCandidates = classicDevices + leDevices

        // 1. Exact address match or normalized MAC match
        orderedCandidates.firstOrNull { dev ->
            dev.address.equals(cleanTarget, ignoreCase = true) ||
            (normTarget.isNotBlank() && dev.address.replace(":", "").replace("-", "").equals(normTarget, ignoreCase = true))
        }?.let { dev ->
            if (isLeDevice(dev)) {
                // If matched device is an LE device, check if a classic device with matching base name exists
                val baseName = dev.name?.replaceFirst(Regex("(?i)^LE[-_]"), "")?.trim() ?: ""
                if (baseName.isNotBlank()) {
                    classicDevices.firstOrNull { it.name?.trim()?.equals(baseName, ignoreCase = true) == true }?.let { classicDev ->
                        Log.i(TAG, "Filtered out LE device: ${dev.name} [${dev.address}] in favor of Classic A2DP device: ${classicDev.name} [${classicDev.address}]")
                        return classicDev
                    }
                }
            }
            return dev
        }

        // 2. Exact name match (Classic first)
        orderedCandidates.firstOrNull { it.name?.trim()?.equals(cleanTarget, ignoreCase = true) == true }?.let { dev ->
            if (isLeDevice(dev)) {
                val baseName = dev.name?.replaceFirst(Regex("(?i)^LE[-_]"), "")?.trim() ?: ""
                if (baseName.isNotBlank()) {
                    classicDevices.firstOrNull { it.name?.trim()?.equals(baseName, ignoreCase = true) == true }?.let { classicDev ->
                        Log.i(TAG, "Filtered out LE device: ${dev.name} [${dev.address}] in favor of Classic A2DP device: ${classicDev.name} [${classicDev.address}]")
                        return classicDev
                    }
                }
            }
            return dev
        }

        // 3. Partial name match (Classic first)
        orderedCandidates.firstOrNull { it.name?.trim()?.lowercase()?.contains(cleanTarget.lowercase()) == true }?.let { dev ->
            if (isLeDevice(dev)) {
                val baseName = dev.name?.replaceFirst(Regex("(?i)^LE[-_]"), "")?.trim() ?: ""
                if (baseName.isNotBlank()) {
                    classicDevices.firstOrNull { it.name?.trim()?.lowercase()?.contains(baseName.lowercase()) == true }?.let { classicDev ->
                        Log.i(TAG, "Filtered out LE device: ${dev.name} [${dev.address}] in favor of Classic A2DP device: ${classicDev.name} [${classicDev.address}]")
                        return classicDev
                    }
                }
            }
            return dev
        }

        return null
    }

    fun getConnectionState(device: BluetoothDevice): Int {
        synchronized(profileLock) {
            val a2dpState = a2dpProfile?.getConnectionState(device) ?: BluetoothProfile.STATE_DISCONNECTED
            val hfpState = headsetProfile?.getConnectionState(device) ?: BluetoothProfile.STATE_DISCONNECTED
            val inputState = inputProfile?.getConnectionState(device) ?: BluetoothProfile.STATE_DISCONNECTED

            return when {
                a2dpState == BluetoothProfile.STATE_CONNECTED || hfpState == BluetoothProfile.STATE_CONNECTED || inputState == BluetoothProfile.STATE_CONNECTED -> BluetoothProfile.STATE_CONNECTED
                a2dpState == BluetoothProfile.STATE_CONNECTING || hfpState == BluetoothProfile.STATE_CONNECTING || inputState == BluetoothProfile.STATE_CONNECTING -> BluetoothProfile.STATE_CONNECTING
                else -> BluetoothProfile.STATE_DISCONNECTED
            }
        }
    }

    fun isA2dpConnected(device: BluetoothDevice): Boolean {
        synchronized(profileLock) {
            return a2dpProfile?.getConnectionState(device) == BluetoothProfile.STATE_CONNECTED
        }
    }

    private fun ensureA2dpActiveDevice(device: BluetoothDevice) {
        val proxy = synchronized(profileLock) { a2dpProfile } ?: return
        try {
            val getActive = proxy.javaClass.getMethod("getActiveDevice")
            val current = getActive.invoke(proxy) as? BluetoothDevice
            if (current != null && current.address.equals(device.address, ignoreCase = true)) {
                return
            }
            val setActive = proxy.javaClass.getMethod("setActiveDevice", BluetoothDevice::class.java)
            val ok = setActive.invoke(proxy, device)
            Log.i(TAG, "setActiveDevice(${device.name}) -> $ok")
        } catch (e: Exception) {
            Log.d(TAG, "ensureA2dpActiveDevice unavailable: ${e.message}")
        }
    }

    fun isConnected(device: BluetoothDevice): Boolean {
        return getConnectionState(device) == BluetoothProfile.STATE_CONNECTED
    }

    fun isAnyConnected(targets: List<String>): BluetoothDevice? {
        for (target in targets) {
            val dev = findDevice(target)
            if (dev != null && isConnected(dev)) {
                return dev
            }
        }
        return null
    }

    /**
     * The managed headphones that are this device's live A2DP output right now.
     *
     * `isAnyConnected` also counts HFP and HID links, so a multipoint headset
     * that keeps a call/input link here while another device owns the audio
     * stream would still look "connected". Auto-transfer must decide on the
     * audio route, not on a lingering profile link.
     */
    fun activeA2dpDevice(targets: List<String>): BluetoothDevice? {
        if (targets.isEmpty()) return null
        val proxy = synchronized(profileLock) { a2dpProfile }
        if (proxy == null) {
            // Profile proxy is not ready yet. Fall back to the broader check so
            // this device never requests headphones it already holds.
            return isAnyConnected(targets)
        }

        // Prefer the hidden active-device query: the A2DP profile can stay
        // CONNECTED here while the headphones route audio from another source.
        var queryWorked = false
        var activeRaw: BluetoothDevice? = null
        try {
            val method: Method = proxy.javaClass.getMethod("getActiveDevice")
            activeRaw = method.invoke(proxy) as? BluetoothDevice
            queryWorked = true
        } catch (e: Exception) {
            Log.d(TAG, "getActiveDevice unavailable: ${e.message}")
        }

        if (queryWorked) {
            val active = activeRaw ?: return null
            for (target in targets) {
                val dev = findDevice(target)
                if (dev != null && dev.address.equals(active.address, ignoreCase = true)) {
                    return dev
                }
            }
            return null
        }

        // Fallback: only a live A2DP link counts, never HFP/HID alone.
        for (target in targets) {
            val dev = findDevice(target) ?: continue
            val state = synchronized(profileLock) { proxy.getConnectionState(dev) }
            if (state == BluetoothProfile.STATE_CONNECTED) return dev
        }
        return null
    }

    fun connect(target: String, callback: ((Boolean) -> Unit)? = null) {
        val device = findDevice(target)
        if (device == null) {
            Log.e(TAG, "Cannot connect: device not found for target '$target'")
            callback?.invoke(false)
            return
        }

        val alreadyReady = synchronized(profileLock) {
            if (a2dpProfile != null) {
                a2dpProfile?.getConnectionState(device) == BluetoothProfile.STATE_CONNECTED
            } else {
                isConnected(device)
            }
        }
        if (alreadyReady) {
            Log.i(TAG, "Device already A2DP connected: ${device.name} [${device.address}]")
            ensureA2dpActiveDevice(device)
            callback?.invoke(true)
            return
        }

        Log.i(TAG, "Connecting to Bluetooth device: ${device.name} [${device.address}]")
        performAction(device, "connect", callback)
    }

    fun disconnect(target: String, callback: ((Boolean) -> Unit)? = null) {
        val device = findDevice(target)
        if (device == null) {
            Log.e(TAG, "Cannot disconnect: device not found for target '$target'")
            callback?.invoke(false)
            return
        }

        if (!isConnected(device)) {
            Log.i(TAG, "Device already disconnected: ${device.name} [${device.address}]")
            callback?.invoke(true)
            return
        }

        Log.i(TAG, "Disconnecting Bluetooth device: ${device.name} [${device.address}]")
        performAction(device, "disconnect", callback)
    }

    private fun performAction(device: BluetoothDevice, actionName: String, callback: ((Boolean) -> Unit)?) {
        Thread {
            var invoked = false
            try {
                synchronized(profileLock) {
                    val timeout = 2000L
                    val start = System.currentTimeMillis()
                    while (a2dpProfile == null && (System.currentTimeMillis() - start) < timeout) {
                        try {
                            profileLock.wait(200L)
                        } catch (e: InterruptedException) {
                            break
                        }
                    }

                    val profiles = listOfNotNull(a2dpProfile, headsetProfile, inputProfile)
                    for (profile in profiles) {
                        try {
                            val method: Method = profile.javaClass.getMethod(actionName, BluetoothDevice::class.java)
                            val result = method.invoke(profile, device)
                            val ok = (result as? Boolean) ?: true
                            if (ok) invoked = true
                            Log.i(TAG, "$actionName on ${device.name} (${profile.javaClass.simpleName}) initiated: $ok")
                        } catch (e: Exception) {
                            Log.w(TAG, "Method $actionName failed on profile ${profile.javaClass.simpleName}: ${e.message}")
                        }
                    }
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed to execute $actionName on ${device.name}: ${e.message}", e)
            }

            if (!invoked) {
                Log.w(TAG, "Could not invoke $actionName on any profile for ${device.name}")
                mainHandler.post {
                    callback?.invoke(false)
                    notifyChanged()
                }
                return@Thread
            }

            // Verify actual A2DP audio readiness before declaring success.
            // Headsets routinely take 5-9s to bring A2DP up on Android TV, so a
            // short window reports a false failure for a connection that lands
            // a couple of seconds later, while HFP-only without A2DP is a zombie link.
            val maxWaitTime = if (actionName == "connect") 10000L else 2500L
            val pollInterval = 100L
            val startWait = System.currentTimeMillis()
            var succeeded = false

            while ((System.currentTimeMillis() - startWait) < maxWaitTime) {
                if (actionName == "connect") {
                    val ready = synchronized(profileLock) {
                        if (a2dpProfile != null) {
                            a2dpProfile?.getConnectionState(device) == BluetoothProfile.STATE_CONNECTED
                        } else {
                            isConnected(device)
                        }
                    }
                    if (ready) {
                        ensureA2dpActiveDevice(device)
                        succeeded = true
                        break
                    }
                } else if (actionName == "disconnect" && !isConnected(device)) {
                    succeeded = true
                    break
                }
                synchronized(profileLock) {
                    try {
                        profileLock.wait(pollInterval)
                    } catch (e: InterruptedException) {
                        return@Thread
                    }
                }
            }

            Log.i(TAG, "$actionName result for ${device.name}: $succeeded (isConnected: ${isConnected(device)})")

            mainHandler.post {
                callback?.invoke(succeeded)
                notifyChanged()
            }
        }.start()
    }
}
