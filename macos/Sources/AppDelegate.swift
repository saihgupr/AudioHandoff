import AppKit
import ServiceManagement

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var mediaMenuItem: NSMenuItem!
    private var meshMenuItem: NSMenuItem!
    private var enabledMenuItem: NSMenuItem!
    private var notificationsMenuItem: NSMenuItem!
    private var launchAtLoginMenuItem: NSMenuItem!
    private var devicesMenu: NSMenu!
    private var recentActivityMenu: NSMenu!
    private var recentActivityItem: NSMenuItem!
    
    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide dock icon, make it a true menu bar accessory app
        NSApp.setActivationPolicy(.accessory)
        
        setupMenu()
        
        HandoffCoordinator.shared.onStateChanged = { [weak self] _ in
            self?.updateMenuState()
        }
        
        HandoffCoordinator.shared.start()
        updateMenuState()
    }
    
    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        
        if let button = statusItem.button {
            let img: NSImage? = {
                if let named = NSImage(named: NSImage.Name("MenuBarIcon")) {
                    return named
                }
                if let resPath = Bundle.main.path(forResource: "MenuBarIcon", ofType: "png"),
                   let direct = NSImage(contentsOfFile: resPath) {
                    return direct
                }
                return nil
            }()
            
            if let icon = img {
                icon.size = NSSize(width: 18, height: 18)
                icon.isTemplate = true
                button.image = icon
            } else if let sysImg = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "AudioHandoff") {
                sysImg.isTemplate = true
                button.image = sysImg
            } else {
                button.title = "AudioHandoff"
            }
        }
        
        let menu = NSMenu()
        
        // Status header
        statusMenuItem = NSMenuItem(title: "Status: Initializing...", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        
        // Media Live Status
        mediaMenuItem = NSMenuItem(title: "🎵 Media: Idle", action: nil, keyEquivalent: "")
        mediaMenuItem.isEnabled = false
        menu.addItem(mediaMenuItem)
        
        // Mesh Live Status
        meshMenuItem = NSMenuItem(title: "📡 Mesh: Online", action: nil, keyEquivalent: "")
        meshMenuItem.isEnabled = false
        menu.addItem(meshMenuItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Enable toggle
        enabledMenuItem = NSMenuItem(title: "Enable Automatic Switching", action: #selector(toggleEnabled), keyEquivalent: "e")
        enabledMenuItem.target = self
        menu.addItem(enabledMenuItem)
        
        // Show Notifications toggle
        notificationsMenuItem = NSMenuItem(title: "Show Notifications", action: #selector(toggleNotifications), keyEquivalent: "n")
        notificationsMenuItem.target = self
        menu.addItem(notificationsMenuItem)
        
        // Launch at Login toggle
        launchAtLoginMenuItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "l")
        launchAtLoginMenuItem.target = self
        menu.addItem(launchAtLoginMenuItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Headphone device picker submenu (Multi-select checklist)
        let devicesItem = NSMenuItem(title: "Managed Headphones", action: nil, keyEquivalent: "")
        devicesMenu = NSMenu()
        devicesItem.submenu = devicesMenu
        menu.addItem(devicesItem)
        
        // Recent Activity Log submenu
        recentActivityItem = NSMenuItem(title: "📋 Recent Activity (0)", action: nil, keyEquivalent: "")
        recentActivityMenu = NSMenu()
        recentActivityItem.submenu = recentActivityMenu
        menu.addItem(recentActivityItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Manual Actions
        let connectItem = NSMenuItem(title: "Connect Managed Headphone Now", action: #selector(connectNow), keyEquivalent: "c")
        connectItem.target = self
        menu.addItem(connectItem)
        
        let disconnectItem = NSMenuItem(title: "Disconnect Managed Headphone", action: #selector(disconnectNow), keyEquivalent: "d")
        disconnectItem.target = self
        menu.addItem(disconnectItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Quit
        let quitItem = NSMenuItem(title: "Quit AudioHandoff", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        
        statusItem.menu = menu
    }
    
    private func updateMenuState() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let coord = HandoffCoordinator.shared
            
            self.statusMenuItem.title = "Status: \(coord.statusDescription)"
            self.mediaMenuItem.title = "🎵 Media: \(coord.currentMediaDescription)"
            self.meshMenuItem.title = "📡 Mesh: \(coord.lastMeshEventDescription)"
            self.enabledMenuItem.state = coord.isEnabled ? .on : .off
            self.notificationsMenuItem.state = coord.showNotifications ? .on : .off
            self.launchAtLoginMenuItem.state = self.isLaunchAtLoginEnabled ? .on : .off
            
            // Rebuild devices submenu with checkboxes
            self.devicesMenu.removeAllItems()
            let paired = BluetoothController.shared.pairedDevices()
            
            if paired.isEmpty {
                let emptyItem = NSMenuItem(title: "No paired Bluetooth devices found", action: nil, keyEquivalent: "")
                emptyItem.isEnabled = false
                self.devicesMenu.addItem(emptyItem)
            } else {
                let header = NSMenuItem(title: "Toggle devices to automatically switch:", action: nil, keyEquivalent: "")
                header.isEnabled = false
                self.devicesMenu.addItem(header)
                self.devicesMenu.addItem(NSMenuItem.separator())
                
                for dev in paired {
                    let isManaged = coord.isHeadphoneManaged(address: dev.address, name: dev.name)
                    let connBadge = dev.isConnected ? " [Connected]" : ""
                    let item = NSMenuItem(title: "\(dev.name)\(connBadge)", action: #selector(self.toggleDevice(_:)), keyEquivalent: "")
                    item.target = self
                    item.representedObject = dev
                    item.state = isManaged ? .on : .off
                    self.devicesMenu.addItem(item)
                }
            }
            
            // Rebuild Recent Activity log submenu
            self.recentActivityMenu.removeAllItems()
            let events = coord.recentEvents
            self.recentActivityItem.title = "📋 Recent Activity (\(events.count))"
            
            if events.isEmpty {
                let noEventsItem = NSMenuItem(title: "No activity recorded yet", action: nil, keyEquivalent: "")
                noEventsItem.isEnabled = false
                self.recentActivityMenu.addItem(noEventsItem)
            } else {
                for evt in events {
                    let evtItem = NSMenuItem(title: evt, action: nil, keyEquivalent: "")
                    evtItem.isEnabled = false
                    self.recentActivityMenu.addItem(evtItem)
                }
                
                self.recentActivityMenu.addItem(NSMenuItem.separator())
                let clearItem = NSMenuItem(title: "Clear Activity Log", action: #selector(self.clearLog), keyEquivalent: "")
                clearItem.target = self
                self.recentActivityMenu.addItem(clearItem)
            }
        }
    }
    
    @objc private func toggleEnabled() {
        HandoffCoordinator.shared.isEnabled.toggle()
        updateMenuState()
    }
    
    @objc private func toggleNotifications() {
        HandoffCoordinator.shared.showNotifications.toggle()
        updateMenuState()
    }
    
    private var isLaunchAtLoginEnabled: Bool {
        if #available(macOS 13.0, *) {
            if SMAppService.mainApp.status == .enabled {
                return true
            }
        }
        let plistPath = ("~/Library/LaunchAgents/com.saihgupr.AudioHandoffMac.plist" as NSString).expandingTildeInPath
        return FileManager.default.fileExists(atPath: plistPath)
    }
    
    private func setLaunchAtLogin(enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    if SMAppService.mainApp.status != .enabled {
                        try SMAppService.mainApp.register()
                    }
                } else {
                    if SMAppService.mainApp.status == .enabled {
                        try SMAppService.mainApp.unregister()
                    }
                }
            } catch {
                NSLog("[AudioHandoff] SMAppService note: \(error)")
            }
        }
        
        // Ensure LaunchAgents plist is managed for ad-hoc / standalone installs
        let launchAgentsDir = ("~/Library/LaunchAgents" as NSString).expandingTildeInPath
        let plistPath = (launchAgentsDir as NSString).appendingPathComponent("com.saihgupr.AudioHandoffMac.plist")
        let fm = FileManager.default
        
        if enabled {
            try? fm.createDirectory(atPath: launchAgentsDir, withIntermediateDirectories: true, attributes: nil)
            let targetExec = "/Applications/AudioHandoff.app/Contents/MacOS/AudioHandoffMac"
            let dict: [String: Any] = [
                "Label": "com.saihgupr.AudioHandoffMac",
                "ProgramArguments": [targetExec],
                "RunAtLoad": true,
                "ProcessType": "Interactive"
            ]
            let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try? data?.write(to: URL(fileURLWithPath: plistPath))
        } else {
            try? fm.removeItem(atPath: plistPath)
        }
    }
    
    @objc private func toggleLaunchAtLogin() {
        let newState = !isLaunchAtLoginEnabled
        setLaunchAtLogin(enabled: newState)
        updateMenuState()
    }
    
    @objc private func clearLog() {
        HandoffCoordinator.shared.clearLog()
        updateMenuState()
    }
    
    @objc private func toggleDevice(_ sender: NSMenuItem) {
        guard let dev = sender.representedObject as? BTDeviceInfo else { return }
        HandoffCoordinator.shared.toggleManagedHeadphone(address: dev.address, name: dev.name)
        updateMenuState()
    }
    
    @objc private func connectNow() {
        let coord = HandoffCoordinator.shared
        guard let target = coord.managedHeadphones.first else { return }
        BluetoothController.shared.connect(target: target) { [weak self] _ in
            self?.updateMenuState()
        }
    }
    
    @objc private func disconnectNow() {
        let coord = HandoffCoordinator.shared
        guard let target = coord.managedHeadphones.first else { return }
        BluetoothController.shared.disconnect(target: target) { [weak self] _ in
            self?.updateMenuState()
        }
    }
    
    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
