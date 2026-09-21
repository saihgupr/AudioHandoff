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
    private lateinit var cardToggleAutoTransfer: View
    private lateinit var switchAutoTransfer: SwitchMaterial
    private lateinit var tvAutoTransferLabel: TextView
    private lateinit var cardIgnoredApps: View
    private lateinit var tvIgnoredAppsLabel: TextView
    private lateinit var tvIgnoredAppsBadge: TextView
    private lateinit var viewStatusDot: View
    private lateinit var tvStatusTitle: TextView
    private lateinit var tvStatusDetail: TextView
    private lateinit var tvDeviceCount: TextView
    private lateinit var tvDeviceBadge: TextView
    private lateinit var recyclerDevices: RecyclerView
    private lateinit var recyclerLogs: RecyclerView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        coordinator = HandoffCoordinator.getInstance(this)
        bluetoothController = BluetoothController.getInstance(this)

        // Start background foreground service immediately
        AudioHandoffService.startService(this)

        initViews()
        setupAdapters()
        checkPermissions()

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
        cardToggleAutoTransfer = findViewById(R.id.card_toggle_auto_transfer)
        switchAutoTransfer = findViewById(R.id.switch_auto_transfer)
        tvAutoTransferLabel = findViewById(R.id.tv_auto_transfer_label)
        cardIgnoredApps = findViewById(R.id.card_ignored_apps)
        tvIgnoredAppsLabel = findViewById(R.id.tv_ignored_apps_label)
        tvIgnoredAppsBadge = findViewById(R.id.tv_ignored_apps_badge)
        viewStatusDot = findViewById(R.id.view_status_dot)
        tvStatusTitle = findViewById(R.id.tv_status_title)
        tvStatusDetail = findViewById(R.id.tv_status_detail)
        tvDeviceCount = findViewById(R.id.tv_device_count)
        tvDeviceBadge = findViewById(R.id.tv_device_badge)
        recyclerDevices = findViewById(R.id.recycler_devices)
        recyclerLogs = findViewById(R.id.recycler_logs)

        tvDeviceBadge.text = if (MeshNetworkManager.isTv(this)) MeshNetworkManager.getTvTypeName(this) else "Android"

        val isEnabled = Prefs.isEnabled(this)
        val notifEnabled = Prefs.showNotifications(this)
        val autoTransferEnabled = Prefs.isAutoTransferWhenPlayingEnabled(this)
        switchEnabled.isChecked = isEnabled
        switchNotifications.isChecked = notifEnabled
        switchAutoTransfer.isChecked = autoTransferEnabled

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

        cardToggleAutoTransfer.setOnClickListener {
            val newState = !switchAutoTransfer.isChecked
            switchAutoTransfer.isChecked = newState
            Prefs.setAutoTransferWhenPlayingEnabled(this, newState)
            coordinator.logEvent("SYS", "User", "Auto-transfer when playing ${if (newState) "ENABLED" else "DISABLED"}")
            updateUi()
        }

        cardIgnoredApps.setOnClickListener {
            showIgnoredAppsDialog()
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

        val autoTransferEnabled = Prefs.isAutoTransferWhenPlayingEnabled(this)
        switchAutoTransfer.isChecked = autoTransferEnabled
        tvAutoTransferLabel.text = if (autoTransferEnabled) "Enabled" else "Disabled"
        tvAutoTransferLabel.setTextColor(
            ContextCompat.getColor(this, if (autoTransferEnabled) R.color.status_connected else R.color.status_disabled)
        )

        val ignoredPackages = Prefs.getIgnoredPackages(this)
        tvIgnoredAppsLabel.text = if (ignoredPackages.isEmpty()) {
            "No apps excluded (all sessions monitored)"
        } else if (ignoredPackages.contains("com.tvbro") && ignoredPackages.size == 1) {
            "TV Bro (com.tvbro) excluded"
        } else {
            "${ignoredPackages.size} apps excluded: " + ignoredPackages.joinToString(", ") { coordinator.resolveAppName(it) }
        }

        val pairedDevices = bluetoothController.getPairedDevices()
        val managedTargets = coordinator.getTargetHeadphones()
        val connectedDev = bluetoothController.isAnyConnected(managedTargets)

        tvDeviceCount.text = "(${managedTargets.size} managed)"

        val devicePlatformName = MeshNetworkManager.getPlatformName(this)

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
            tvStatusDetail.text = "Negotiating Bluetooth link on $devicePlatformName"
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

    private fun showIgnoredAppsDialog() {
        val currentIgnored = Prefs.getIgnoredPackages(this).toMutableSet()
        val candidatePackages = linkedSetOf("com.tvbro")
        
        // Also add currently installed or known packages that are ignored
        candidatePackages.addAll(currentIgnored)

        // Query installed packages with launcher or leanback intent or media sessions
        try {
            val pm = packageManager
            val packages = pm.getInstalledPackages(0)
            for (p in packages) {
                val pkgName = p.packageName
                if (pkgName.startsWith("com.android.") || pkgName == packageName) continue
                // Include if user already added it or if it's TV Bro or standard app
                if (pkgName == "com.tvbro" || currentIgnored.contains(pkgName)) {
                    candidatePackages.add(pkgName)
                }
            }
        } catch (e: Exception) {
            // ignore
        }

        val packageList = candidatePackages.toList()
        val displayNames = packageList.map { pkg ->
            val appLabel = coordinator.resolveAppName(pkg)
            if (appLabel.equals(pkg, ignoreCase = true)) pkg else "$appLabel ($pkg)"
        }.toTypedArray()

        val checkedItems = packageList.map { currentIgnored.contains(it) }.toBooleanArray()

        val builder = androidx.appcompat.app.AlertDialog.Builder(this)
        builder.setTitle("Excluded Apps (Ignore Playback)")
        builder.setMultiChoiceItems(displayNames, checkedItems) { _, which, isChecked ->
            val pkg = packageList[which]
            if (isChecked) {
                currentIgnored.add(pkg)
            } else {
                currentIgnored.remove(pkg)
            }
        }
        builder.setPositiveButton("Save") { dialog, _ ->
            Prefs.setIgnoredPackages(this, currentIgnored)
            coordinator.logEvent("PREFS", "User", "Updated excluded apps: ${currentIgnored.joinToString(", ")}")
            updateUi()
            dialog.dismiss()
        }
        builder.setNeutralButton("Add Custom") { dialog, _ ->
            dialog.dismiss()
            showAddCustomAppDialog()
        }
        builder.setNegativeButton("Cancel") { dialog, _ ->
            dialog.dismiss()
        }
        builder.show()
    }

    private fun showAddCustomAppDialog() {
        val input = android.widget.EditText(this)
        input.hint = "e.g. com.example.app"
        input.setSingleLine()

        val builder = androidx.appcompat.app.AlertDialog.Builder(this)
        builder.setTitle("Exclude App by Package Name")
        builder.setView(input)
        builder.setPositiveButton("Add") { dialog, _ ->
            val customPkg = input.text.toString().trim()
            if (customPkg.isNotBlank()) {
                val current = Prefs.getIgnoredPackages(this).toMutableSet()
                current.add(customPkg)
                Prefs.setIgnoredPackages(this, current)
                coordinator.logEvent("PREFS", "User", "Added excluded app: $customPkg")
                updateUi()
            }
            dialog.dismiss()
        }
        builder.setNegativeButton("Cancel") { dialog, _ ->
            dialog.dismiss()
        }
        builder.show()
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
