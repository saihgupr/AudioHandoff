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
import androidx.lifecycle.lifecycleScope
import androidx.recyclerview.widget.RecyclerView
import com.google.android.material.switchmaterial.SwitchMaterial
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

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
    private var btnConnectHere: Button? = null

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
        btnConnectHere = findViewById(R.id.btn_connect_here)

        btnConnectHere?.setOnClickListener { onConnectHereClicked() }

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

    /**
     * One primary action, like the Mac's "Connect headphones here": take the
     * headphones from wherever they are, or release them if we already hold them.
     */
    private fun onConnectHereClicked() {
        val connected = bluetoothController.activeA2dpDevice(coordinator.getTargetHeadphones())
        if (connected != null) {
            coordinator.performDirectDisconnect(connected.address)
        } else {
            coordinator.requestManualTakeover()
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
        val connectedDev = bluetoothController.activeA2dpDevice(managedTargets)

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
        } else if (coordinator.isManualTakeoverPending) {
            tvStatusTitle.text = "Taking Headphones..."
            tvStatusDetail.text = "Asking the other device to release them"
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

        val connectButton = btnConnectHere
        if (connectButton != null) {
            when {
                !enabled -> {
                    connectButton.text = "Connect Headphones Here"
                    connectButton.isEnabled = false
                    connectButton.alpha = 0.5f
                }
                coordinator.isConnecting -> {
                    connectButton.text = "Connecting..."
                    connectButton.isEnabled = false
                    connectButton.alpha = 0.7f
                }
                coordinator.isManualTakeoverPending -> {
                    connectButton.text = "Taking Headphones..."
                    connectButton.isEnabled = false
                    connectButton.alpha = 0.7f
                }
                connectedDev != null -> {
                    connectButton.text = "Disconnect Headphones"
                    connectButton.isEnabled = true
                    connectButton.alpha = 1f
                }
                else -> {
                    connectButton.text = "Connect Headphones Here"
                    connectButton.isEnabled = true
                    connectButton.alpha = 1f
                }
            }
        }

        deviceAdapter.submitList(pairedDevices)
        logAdapter.submitList(coordinator.recentLogs.toList())
    }

    private fun showIgnoredAppsDialog() {
        val dialogView = layoutInflater.inflate(R.layout.dialog_manage_excluded_apps, null)
        val tvEmpty = dialogView.findViewById<TextView>(R.id.tv_empty_excluded)
        val recycler = dialogView.findViewById<RecyclerView>(R.id.recycler_excluded_apps)
        val btnAdd = dialogView.findViewById<Button>(R.id.btn_add_app)
        val btnClose = dialogView.findViewById<Button>(R.id.btn_close_excluded)

        val dialog = androidx.appcompat.app.AlertDialog.Builder(this, R.style.Theme_AudioHandoff_Dialog)
            .setView(dialogView)
            .create()

        recycler.layoutManager = androidx.recyclerview.widget.LinearLayoutManager(this)

        lateinit var adapter: ExcludedAppsAdapter

        fun refreshList() {
            val ignoredPackages = Prefs.getIgnoredPackages(this)
            if (ignoredPackages.isEmpty()) {
                tvEmpty.visibility = View.VISIBLE
                recycler.visibility = View.GONE
            } else {
                tvEmpty.visibility = View.GONE
                recycler.visibility = View.VISIBLE
                val pm = packageManager
                val items = ignoredPackages.sorted().map { pkg ->
                    val appName = coordinator.resolveAppName(pkg)
                    val icon = try {
                        pm.getApplicationIcon(pkg)
                    } catch (e: Exception) {
                        null
                    }
                    ExcludedAppItem(
                        packageName = pkg,
                        appName = if (appName.isBlank() || appName.equals(pkg, ignoreCase = true)) pkg else appName,
                        icon = icon
                    )
                }
                adapter.submitList(items)
            }
        }

        adapter = ExcludedAppsAdapter { itemToRemove ->
            val current = Prefs.getIgnoredPackages(this).toMutableSet()
            current.remove(itemToRemove.packageName)
            Prefs.setIgnoredPackages(this, current)
            coordinator.logEvent("PREFS", "User", "Removed excluded app: ${itemToRemove.packageName}")
            refreshList()
            updateUi()
        }
        recycler.adapter = adapter

        refreshList()

        btnAdd.setOnClickListener {
            showVisualAppPickerDialog {
                refreshList()
                updateUi()
            }
        }

        btnClose.setOnClickListener {
            dialog.dismiss()
        }

        dialog.show()
    }

    private fun showVisualAppPickerDialog(onAppsUpdated: () -> Unit) {
        val dialogView = layoutInflater.inflate(R.layout.dialog_app_picker, null)
        val tvEmpty = dialogView.findViewById<TextView>(R.id.tv_empty_picker)
        val progressBar = dialogView.findViewById<android.widget.ProgressBar>(R.id.progress_loading_apps)
        val recycler = dialogView.findViewById<RecyclerView>(R.id.recycler_picker_apps)
        val btnManual = dialogView.findViewById<Button>(R.id.btn_manual_package)
        val btnCancel = dialogView.findViewById<Button>(R.id.btn_cancel_picker)

        val dialog = androidx.appcompat.app.AlertDialog.Builder(this, R.style.Theme_AudioHandoff_Dialog)
            .setView(dialogView)
            .create()

        recycler.layoutManager = androidx.recyclerview.widget.LinearLayoutManager(this)

        val adapter = AppPickerAdapter { selectedItem ->
            val current = Prefs.getIgnoredPackages(this).toMutableSet()
            current.add(selectedItem.packageName)
            Prefs.setIgnoredPackages(this, current)
            coordinator.logEvent("PREFS", "User", "Added excluded app: ${selectedItem.packageName}")
            onAppsUpdated()
            dialog.dismiss()
        }
        recycler.adapter = adapter

        btnManual.setOnClickListener {
            dialog.dismiss()
            showAddCustomAppDialog(onAppsUpdated)
        }

        btnCancel.setOnClickListener {
            dialog.dismiss()
        }

        progressBar.visibility = View.VISIBLE
        recycler.visibility = View.GONE
        tvEmpty.visibility = View.GONE

        // Load apps in background coroutine to prevent any UI lag or ANR
        lifecycleScope.launch(Dispatchers.IO) {
            val currentIgnored = Prefs.getIgnoredPackages(this@MainActivity)
            val pm = packageManager
            val discoveredPackages = mutableSetOf<String>()

            // System services / low-level daemons to exclude
            val excludedPrefixes = listOf(
                "com.android.internal",
                "com.google.android.overlay",
                "com.android.tv.overlay",
                "com.google.android.tv.overlay",
                "com.android.networkstack",
                "com.google.android.networkstack",
                "com.google.android.safetycenter",
                "com.google.android.wifi.resources",
                "com.google.android.uwb.resources",
                "com.google.android.connectivity.resources"
            )

            val excludedExact = setOf(
                "android",
                "android.chromecast",
                "com.android.systemui",
                "com.android.shell",
                "com.android.providers.settings",
                "com.android.keychain",
                "com.android.certinstaller",
                "com.android.dynsystem",
                "com.android.externalstorage",
                "com.android.server.telecom",
                "com.android.se",
                "com.android.pacprocessor",
                "com.android.vpndialogs",
                "com.android.htmlviewer",
                "com.android.managedprovisioning",
                "com.android.backupconfirm",
                "com.android.sharedstoragebackup",
                "com.android.wallpaperbackup",
                "com.android.localtransport",
                "com.android.cts.ctsshim",
                "com.android.cts.priv.ctsshim",
                "com.google.android.gsf",
                "com.google.android.feedback",
                "com.google.android.onetimeinitializer",
                "com.google.android.partnersetup",
                "com.google.android.devicelockcontroller",
                "com.google.android.configupdater",
                "com.google.android.modulemetadata",
                "com.google.android.sdksandbox",
                "com.google.android.rkpdapp",
                "com.google.android.marvin.talkback",
                packageName
            )

            fun shouldExclude(pkg: String): Boolean {
                if (pkg == packageName) return true
                if (excludedExact.contains(pkg)) return true
                return excludedPrefixes.any { pkg.startsWith(it) }
            }

            // 1. Check all installed packages
            try {
                val allPackages = pm.getInstalledPackages(0)
                for (p in allPackages) {
                    val pkg = p.packageName
                    if (shouldExclude(pkg)) continue
                    val appInfo = p.applicationInfo ?: continue

                    val isSystemApp = (appInfo.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0
                    val isUpdatedSystemApp = (appInfo.flags and android.content.pm.ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0

                    // Check if it has a launcher intent (leanback or regular)
                    val hasLauncher = pm.getLeanbackLaunchIntentForPackage(pkg) != null || pm.getLaunchIntentForPackage(pkg) != null

                    // Include if:
                    // - It is user-installed (not a system app, or updated system app)
                    // - Or has a launcher / TV launcher icon
                    // - Or has a recognizable UI label
                    if (!isSystemApp || isUpdatedSystemApp || hasLauncher) {
                        discoveredPackages.add(pkg)
                    }
                }
            } catch (e: Exception) {
                // ignore
            }

            // 2. Explicitly ensure any launcher activity is captured
            try {
                val tvIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LEANBACK_LAUNCHER)
                val tvApps = pm.queryIntentActivities(tvIntent, 0)
                for (info in tvApps) {
                    val pkg = info.activityInfo?.packageName
                    if (pkg != null && !shouldExclude(pkg)) {
                        discoveredPackages.add(pkg)
                    }
                }
            } catch (e: Exception) {
                // ignore
            }

            try {
                val launcherIntent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                val regularApps = pm.queryIntentActivities(launcherIntent, 0)
                for (info in regularApps) {
                    val pkg = info.activityInfo?.packageName
                    if (pkg != null && !shouldExclude(pkg)) {
                        discoveredPackages.add(pkg)
                    }
                }
            } catch (e: Exception) {
                // ignore
            }

            // Filter out apps already in excluded list
            val availablePackages = discoveredPackages.filter { !currentIgnored.contains(it) }

            val items = availablePackages.map { pkg ->
                val appLabel = try {
                    val appInfo = pm.getApplicationInfo(pkg, 0)
                    pm.getApplicationLabel(appInfo).toString()
                } catch (e: Exception) {
                    pkg
                }
                val icon = try {
                    pm.getApplicationIcon(pkg)
                } catch (e: Exception) {
                    null
                }
                AppPickerItem(
                    packageName = pkg,
                    appName = if (appLabel.isBlank()) pkg else appLabel,
                    icon = icon
                )
            }.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.appName })

            withContext(Dispatchers.Main) {
                progressBar.visibility = View.GONE
                if (items.isEmpty()) {
                    tvEmpty.visibility = View.VISIBLE
                    recycler.visibility = View.GONE
                } else {
                    tvEmpty.visibility = View.GONE
                    recycler.visibility = View.VISIBLE
                    adapter.submitList(items)
                }
            }
        }

        dialog.show()
    }

    private fun showAddCustomAppDialog(onAppsUpdated: () -> Unit = {}) {
        val input = android.widget.EditText(this).apply {
            hint = "e.g. com.example.app"
            setSingleLine()
            setTextColor(ContextCompat.getColor(this@MainActivity, R.color.white))
            setHintTextColor(ContextCompat.getColor(this@MainActivity, R.color.text_secondary))
            backgroundTintList = ContextCompat.getColorStateList(this@MainActivity, R.color.colorPrimary)
            setPadding(32, 24, 32, 24)
        }

        val container = android.widget.FrameLayout(this).apply {
            setPadding(40, 20, 40, 10)
            addView(input)
        }

        val builder = androidx.appcompat.app.AlertDialog.Builder(this, R.style.Theme_AudioHandoff_Dialog)
        builder.setTitle("Exclude App by Package Name")
        builder.setView(container)
        builder.setPositiveButton("Add") { dialog, _ ->
            val customPkg = input.text.toString().trim()
            if (customPkg.isNotBlank()) {
                val current = Prefs.getIgnoredPackages(this).toMutableSet()
                current.add(customPkg)
                Prefs.setIgnoredPackages(this, current)
                coordinator.logEvent("PREFS", "User", "Added excluded app: $customPkg")
                onAppsUpdated()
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
