import AppKit
import SwiftUI
import ServiceManagement
import UserNotifications

public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var eventMonitor: Any?
    private var localEventMonitor: Any?
    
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
        
        DispatchQueue.main.async { [weak self] in
            HandoffCoordinator.shared.onStateChanged = { [weak self] status in
                DispatchQueue.main.async {
                    MenubarViewModel.shared.refresh()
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
            
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }
    
    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp {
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
        if let hc = popover.contentViewController {
            let fitting = hc.view.fittingSize
            if fitting.width > 0 && fitting.height > 0 {
                popover.contentSize = fitting
            }
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        
        startEventMonitors()
    }
    
    private func closePopover(_ sender: AnyObject?) {
        popover.performClose(sender)
        stopEventMonitors()
    }
    
    private func startEventMonitors() {
        stopEventMonitors()
        
        // Monitor global clicks outside of this application's windows
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self = self, self.popover.isShown else { return }
            self.closePopover(nil)
        }
        
        // Monitor local clicks inside this application but outside the popover window/button
        localEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self, self.popover.isShown else { return event }
            
            if let eventWindow = event.window {
                // If the click is inside the popover window itself, let it proceed normally
                if eventWindow == self.popover.contentViewController?.view.window {
                    return event
                }
                // If the click is on the status bar button, togglePopover handles it
                if eventWindow == self.statusItem.button?.window {
                    return event
                }
            }
            
            self.closePopover(nil)
            return event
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

