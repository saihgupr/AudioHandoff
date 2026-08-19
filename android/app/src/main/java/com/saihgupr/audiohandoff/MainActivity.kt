package com.saihgupr.audiohandoff

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.View
import android.widget.Button
import android.widget.TextView
import android.widget.Toast
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.recyclerview.widget.RecyclerView
import com.google.android.material.switchmaterial.SwitchMaterial

class MainActivity : AppCompatActivity() {

    private lateinit var coordinator: HandoffCoordinator
    private lateinit var bluetoothController: BluetoothController
    private lateinit var deviceAdapter: DeviceAdapter
    private lateinit var logAdapter: LogAdapter

    private lateinit var cardToggle: View
    private lateinit var switchEnabled: SwitchMaterial
    private lateinit var tvToggleLabel: TextView
    private lateinit var cardToggleNotifications: View
    private lateinit var switchNotifications: SwitchMaterial
    private lateinit var tvNotificationsLabel: TextView
    private lateinit var viewStatusDot: View
    private lateinit var tvStatusTitle: TextView
    private lateinit var tvStatusDetail: TextView
    private lateinit var tvDeviceCount: TextView
    private lateinit var btnSimulateRequest: Button
    private lateinit var btnSendAnnounce: Button
    private lateinit var btnClearLogs: Button
    private lateinit var recyclerDevices: RecyclerView
    private lateinit var recyclerLogs: RecyclerView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        coordinator = HandoffCoordinator.getInstance(this)
        bluetoothController = BluetoothController.getInstance(this)

        initViews()
        setupAdapters()
        checkPermissions()

        // Start background foreground service
        AudioHandoffService.startService(this)

        updateUi()
    }

    override fun onResume() {
        super.onResume()
        coordinator.addStateListener(::updateUi)
        updateUi()
    }

    override fun onPause() {
        super.onPause()
        coordinator.removeStateListener(::updateUi)
    }

    private fun initViews() {
        cardToggle = findViewById(R.id.card_toggle)
        switchEnabled = findViewById(R.id.switch_enabled)
        tvToggleLabel = findViewById(R.id.tv_toggle_label)
        cardToggleNotifications = findViewById(R.id.card_toggle_notifications)
        switchNotifications = findViewById(R.id.switch_notifications)
        tvNotificationsLabel = findViewById(R.id.tv_notifications_label)
        viewStatusDot = findViewById(R.id.view_status_dot)
        tvStatusTitle = findViewById(R.id.tv_status_title)
        tvStatusDetail = findViewById(R.id.tv_status_detail)
        tvDeviceCount = findViewById(R.id.tv_device_count)
        btnSimulateRequest = findViewById(R.id.btn_simulate_request)
        btnSendAnnounce = findViewById(R.id.btn_send_announce)
        btnClearLogs = findViewById(R.id.btn_clear_logs)
        recyclerDevices = findViewById(R.id.recycler_devices)
        recyclerLogs = findViewById(R.id.recycler_logs)

        val isEnabled = Prefs.isEnabled(this)
        val notifEnabled = Prefs.showNotifications(this)
        switchEnabled.isChecked = isEnabled
        switchNotifications.isChecked = notifEnabled

        cardToggle.setOnClickListener {
            val newState = !switchEnabled.isChecked
            switchEnabled.isChecked = newState
            Prefs.setEnabled(this, newState)
            coordinator.logEvent("SYS", "User", "AudioHandoff ${if (newState) "ENABLED" else "DISABLED"}")
            updateUi()
        }

        cardToggleNotifications.setOnClickListener {
            val newState = !switchNotifications.isChecked
            switchNotifications.isChecked = newState
            Prefs.setShowNotifications(this, newState)
            coordinator.logEvent("SYS", "User", "Toast notifications ${if (newState) "ENABLED" else "DISABLED"}")
            updateUi()
        }

        btnSimulateRequest.setOnClickListener {
            val targets = coordinator.getTargetHeadphones()
            val primary = targets.firstOrNull() ?: "Sony WH-1000XM3"
            val dev = bluetoothController.findDevice(primary)
            val name = dev?.name ?: primary
            val addr = dev?.address ?: primary

            coordinator.logEvent("TEST", "User", "Simulating REQUEST_AUDIO for '$name'")
            MeshNetworkManager.getInstance(this).broadcast(
                type = "REQUEST_AUDIO",
                targetHeadphone = name,
                targetAddress = addr,
                playbackState = "playing",
                appId = "com.saihgupr.audiohandoff",
                priority = 10
            )
            Toast.makeText(this, "Broadcasted REQUEST_AUDIO for $name", Toast.LENGTH_SHORT).show()
        }

        btnSendAnnounce.setOnClickListener {
            val targets = coordinator.getTargetHeadphones()
            val target = targets.firstOrNull() ?: ""
            MeshNetworkManager.getInstance(this).broadcast(
                type = "ANNOUNCE",
                targetHeadphone = target,
                playbackState = if (coordinator.isCurrentlyPlaying) "playing" else "idle"
            )
            coordinator.logEvent("ANNOUNCE", "User", "Broadcasted manual ANNOUNCE")
            Toast.makeText(this, "Sent ANNOUNCE to mesh", Toast.LENGTH_SHORT).show()
        }

        btnClearLogs.setOnClickListener {
            coordinator.clearLogs()
        }
    }

    private fun setupAdapters() {
        deviceAdapter = DeviceAdapter(
            context = this,
            onItemClick = { device ->
                val key = device.address ?: device.name ?: ""
                val added = Prefs.toggleManagedHeadphone(this, key)
                val action = if (added) "Added" else "Removed"
                coordinator.logEvent("PREFS", "User", "$action managed headphone: ${device.name ?: key}")
                updateUi()
            },
            onItemLongClick = { device ->
                val isConnected = bluetoothController.isConnected(device)
                if (isConnected) {
                    coordinator.performDirectDisconnect(device.address)
                } else {
                    coordinator.performDirectConnect(device.address)
                }
            }
        )
        recyclerDevices.adapter = deviceAdapter

        logAdapter = LogAdapter(this)
        recyclerLogs.adapter = logAdapter
    }

    private fun updateUi() {
        val enabled = Prefs.isEnabled(this)
        switchEnabled.isChecked = enabled
        tvToggleLabel.text = if (enabled) "Active" else "Disabled"
        tvToggleLabel.setTextColor(
            ContextCompat.getColor(this, if (enabled) R.color.status_connected else R.color.status_disabled)
        )

        val notifEnabled = Prefs.showNotifications(this)
        switchNotifications.isChecked = notifEnabled
        tvNotificationsLabel.text = if (notifEnabled) "Enabled" else "Disabled"
        tvNotificationsLabel.setTextColor(
            ContextCompat.getColor(this, if (notifEnabled) R.color.status_connected else R.color.status_disabled)
        )

        val pairedDevices = bluetoothController.getPairedDevices()
        val managedTargets = coordinator.getTargetHeadphones()
        val connectedDev = bluetoothController.isAnyConnected(managedTargets)

        tvDeviceCount.text = "(${managedTargets.size} managed)"

        if (!enabled) {
            tvStatusTitle.text = "AudioHandoff Disabled"
            tvStatusDetail.text = "Toggle active switch to enable mesh listening"
            viewStatusDot.backgroundTintList = ContextCompat.getColorStateList(this, R.color.status_disabled)
        } else if (connectedDev != null) {
            val mediaInfo = if (coordinator.isCurrentlyPlaying) " [Playing: ${coordinator.currentMediaApp}]" else " [Idle]"
            tvStatusTitle.text = "Connected: ${connectedDev.name}"
            tvStatusDetail.text = "Audio routed to ${connectedDev.address}$mediaInfo (UDP 58240)"
            viewStatusDot.backgroundTintList = ContextCompat.getColorStateList(this, R.color.status_connected)
        } else if (coordinator.isConnecting) {
            tvStatusTitle.text = "Connecting to Headphone..."
            tvStatusDetail.text = "Negotiating Bluetooth link on Android TV"
            viewStatusDot.backgroundTintList = ContextCompat.getColorStateList(this, R.color.status_connecting)
        } else if (coordinator.isCurrentlyPlaying) {
            tvStatusTitle.text = "Playing Media (${coordinator.currentMediaApp})"
            tvStatusDetail.text = "Requesting headphone access from peer nodes..."
            viewStatusDot.backgroundTintList = ContextCompat.getColorStateList(this, R.color.status_connecting)
        } else {
            tvStatusTitle.text = "Standby (Listening)"
            tvStatusDetail.text = "Monitoring mesh on UDP 58240 — Idle"
            viewStatusDot.backgroundTintList = ContextCompat.getColorStateList(this, R.color.status_idle)
        }

        deviceAdapter.submitList(pairedDevices)
        logAdapter.submitList(coordinator.recentLogs.toList())
    }

    private fun checkPermissions() {
        val permissions = mutableListOf<String>()

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED) {
                permissions.add(Manifest.permission.BLUETOOTH_CONNECT)
            }
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) != PackageManager.PERMISSION_GRANTED) {
                permissions.add(Manifest.permission.BLUETOOTH_SCAN)
            }
        }

        if (permissions.isNotEmpty()) {
            ActivityCompat.requestPermissions(this, permissions.toTypedArray(), 101)
        }

        // Check Notification Listener Permission
        val enabledListeners = Settings.Secure.getString(contentResolver, "enabled_notification_listeners")
        val pkgName = packageName
        if (enabledListeners == null || !enabledListeners.contains(pkgName)) {
            try {
                startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            } catch (e: Exception) {
                // Leanback or custom settings fallback
            }
        }
    }
}
