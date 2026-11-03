import AppKit
import SwiftUI
import Combine
import ServiceManagement
import UserNotifications

public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var eventMonitor: Any?
    private var localEventMonitor: Any?
    private var iconSync: AnyCancellable?
    
    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide dock icon, make it a true menu bar accessory app
        NSApp.setActivationPolicy(.accessory)
        
        // Setup UserNotifications so notifications appear with app icon and native banners
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error = error {
                AHLogMac("[AppDelegate] Notification authorization error: \(error.localizedDescription)")
            } else {
                AHLogMac("[AppDelegate] Notification authorization granted: \(granted)")
            }
        }
        
        setupPopover()
        setupStatusItem()

        // Keep the menu bar icon in sync with view-model state (debounced).
        iconSync = MenubarViewModel.shared.objectWillChange
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.updateMenuBarIcon() }

        DispatchQueue.main.async { [weak self] in
            HandoffCoordinator.shared.onStateChanged = { [weak self] status in
                DispatchQueue.main.async {
                    MenubarViewModel.shared.refresh()
                    self?.updateMenuBarIcon()
                    self?.statusItem?.button?.toolTip = "AudioHandoff: \(status)"
                }
            }
            
            HandoffCoordinator.shared.start()
            MenubarViewModel.shared.refresh()
        }
    }
    
    private func setupPopover() {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        
        let hostingController = NSHostingController(rootView: MenubarPopdownView(viewModel: MenubarViewModel.shared))
        if #available(macOS 13.0, *) {
            hostingController.sizingOptions = [.intrinsicContentSize]
        }
        popover.contentViewController = hostingController
        self.popover = popover
    }
    
    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }

        updateMenuBarIcon()
    }

    /// Menu bar icon state matrix. Yielding/connecting keeps the current icon
    /// steady — progress is shown inline in the popover rows instead.
    public func updateMenuBarIcon() {
        guard let button = statusItem?.button else { return }
        let vm = MenubarViewModel.shared

        if vm.connectingDeviceId != nil || vm.isProcessingAction {
            button.toolTip = "AudioHandoff: \(vm.statusSummary)"
            return
        }

        if let img = NSImage(systemSymbolName: vm.menuBarIconName, accessibilityDescription: "AudioHandoff") {
            img.size = NSSize(width: 18, height: 18)
            img.isTemplate = true
            button.image = img
            button.title = ""
        } else {
            button.title = "AudioHandoff"
        }

        button.contentTintColor = nsTint(for: vm.menuBarTint)
        button.toolTip = "AudioHandoff: \(vm.statusSummary)"
    }

    private func nsTint(for tint: MenubarViewModel.MenuBarTint) -> NSColor? {
        switch tint {
        case .automatic: return nil
        case .secondary: return .secondaryLabelColor
        case .accent: return .controlAccentColor
        case .green: return .systemGreen
        case .orange: return .systemOrange
        case .red: return .systemRed
        }
    }
    
    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover(sender)
            return
        }
        
        if event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            showContextMenu(sender)
        } else {
            togglePopover(sender)
        }
    }
    
    private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem.button else { return }
        
        if popover.isShown {
            closePopover(sender)
        } else {
            showPopover(button)
        }
    }
    
    private func showPopover(_ button: NSStatusBarButton) {
        MenubarViewModel.shared.refresh()
        updateMenuBarIcon()
        
        // Size popover dynamically to content's natural fitting size
        if let hc = popover.contentViewController {
            let fit = hc.view.fittingSize
            let w: CGFloat = fit.width > 0 ? fit.width : 350
            let h: CGFloat = fit.height > 0 ? fit.height : 100
            popover.contentSize = NSSize(width: w, height: h)
        }
        
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        
        // Bring app to foreground so popover gets active key status
        NSApp.activate(ignoringOtherApps: true)
        
        startEventMonitors()
    }
    
    private func closePopover(_ sender: AnyObject?) {
        popover.performClose(sender)
        stopEventMonitors()
    }
    
    private func startEventMonitors() {
        stopEventMonitors()
        
        // Monitor global clicks outside of this application's windows to close popover
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.popover.isShown else { return }
            self.closePopover(nil)
        }
    }
    
    private func stopEventMonitors() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
        if let localMonitor = localEventMonitor {
            NSEvent.removeMonitor(localMonitor)
            localEventMonitor = nil
        }
    }
    
    public func popoverDidClose(_ notification: Notification) {
        stopEventMonitors()
    }
    
    private func showContextMenu(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        }
        
        let menu = NSMenu()
        
        let isEnabled = HandoffCoordinator.shared.isEnabled
        let toggleItem = NSMenuItem(
            title: isEnabled ? "Disable Automatic Switching" : "Enable Automatic Switching",
            action: #selector(contextToggleEnabled),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)
        
        menu.addItem(NSMenuItem.separator())
        
        let quitItem = NSMenuItem(title: "Quit AudioHandoff", action: #selector(contextQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        DispatchQueue.main.async { [weak self] in
            self?.statusItem.menu = nil
        }
    }
    
    @objc private func contextToggleEnabled() {
        MenubarViewModel.shared.toggleEnabled()
    }
    
    @objc private func contextQuit() {
        NSApp.terminate(nil)
    }
    
    // MARK: - UNUserNotificationCenterDelegate
    
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if #available(macOS 11.0, *) {
            completionHandler([.banner, .sound, .list])
        } else {
            completionHandler([.alert, .sound])
        }
    }
}

