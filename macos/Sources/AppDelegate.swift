import AppKit

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var enabledMenuItem: NSMenuItem!
    private var devicesMenu: NSMenu!
    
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
            if #available(macOS 11.0, *) {
                button.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: "AudioHandoff")
            } else {
                button.title = "🎧"
            }
        }
        
        let menu = NSMenu()
        
        // Status header
        statusMenuItem = NSMenuItem(title: "Status: Initializing...", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Enable toggle
        enabledMenuItem = NSMenuItem(title: "Enable Automatic Switching", action: #selector(toggleEnabled), keyEquivalent: "e")
        enabledMenuItem.target = self
        menu.addItem(enabledMenuItem)
        menu.addItem(NSMenuItem.separator())
        
        // Headphone device picker submenu (Multi-select checklist)
        let devicesItem = NSMenuItem(title: "Managed Headphones", action: nil, keyEquivalent: "")
        devicesMenu = NSMenu()
        devicesItem.submenu = devicesMenu
        menu.addItem(devicesItem)
        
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
    
    public func updateMenuState() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            
            let coord = HandoffCoordinator.shared
            self.statusMenuItem.title = "Status: \(coord.statusDescription)"
            self.enabledMenuItem.state = coord.isEnabled ? .on : .off
            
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
        }
    }
    
    @objc private func toggleEnabled() {
        HandoffCoordinator.shared.isEnabled.toggle()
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
