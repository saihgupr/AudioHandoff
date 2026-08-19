import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var mediaMenuItem: NSMenuItem!
    private var meshMenuItem: NSMenuItem!
    private var enabledMenuItem: NSMenuItem!
    private var debugNotificationsMenuItem: NSMenuItem!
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
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "headphones", accessibilityDescription: "AudioHandoff") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "🎧"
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
        
        // Debug notifications toggle
        debugNotificationsMenuItem = NSMenuItem(title: "Show Debug Notifications", action: #selector(toggleDebugNotifications), keyEquivalent: "n")
        debugNotificationsMenuItem.target = self
        menu.addItem(debugNotificationsMenuItem)
        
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
        
        menu.delegate = self
        statusItem.menu = menu
    }
    
    public func menuWillOpen(_ menu: NSMenu) {
        updateMenuState()
    }
    
    public func updateMenuState() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            let coord = HandoffCoordinator.shared
            self.statusMenuItem.title = "Status: \(coord.statusDescription)"
            self.mediaMenuItem.title = "🎵 Media: \(coord.currentMediaDescription)"
            self.meshMenuItem.title = "📡 Mesh: \(coord.lastMeshEventDescription)"
            
            self.enabledMenuItem.state = coord.isEnabled ? .on : .off
            self.debugNotificationsMenuItem.state = coord.showDebugNotifications ? .on : .off
            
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
    
    @objc private func toggleDebugNotifications() {
        HandoffCoordinator.shared.showDebugNotifications.toggle()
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
