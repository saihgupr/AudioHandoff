import AppKit
import SwiftUI
import ServiceManagement

/// Custom NSPanel allowing key window status without title bar, ensuring full transparency for Tahoe Liquid Glass
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popdownPanel: KeyPanel?
    private var lastCloseTime: Date?
    private var globalEventMonitor: Any?
    
    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide dock icon, make it a true menu bar accessory app
        NSApp.setActivationPolicy(.accessory)
        
        setupPopdownPanel()
        setupStatusItem()
        
        HandoffCoordinator.shared.onStateChanged = { _ in
            DispatchQueue.main.async {
                MenubarViewModel.shared.refresh()
            }
        }
        
        HandoffCoordinator.shared.start()
        MenubarViewModel.shared.refresh()
    }
    
    private func setupPopdownPanel() {
        let panel = KeyPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 520),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        
        panel.isMovableByWindowBackground = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        
        let hostingController = NSHostingController(rootView: MenubarPopdownView(viewModel: MenubarViewModel.shared))
        panel.contentViewController = hostingController
        
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            self?.lastCloseTime = Date()
            self?.closePopdown()
        }
        
        self.popdownPanel = panel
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
            togglePopdown(relativeTo: sender)
        }
    }
    
    private func togglePopdown(relativeTo button: NSButton) {
        if let lastClose = lastCloseTime, Date().timeIntervalSince(lastClose) < 0.25 {
            lastCloseTime = nil
            return
        }
        
        guard let window = popdownPanel else { return }
        
        let isActuallyFrontmost = window.isVisible
            && window.occlusionState.contains(.visible)
            && NSApp.isActive
            && NSApp.keyWindow === window
            
        if isActuallyFrontmost {
            closePopdown()
        } else {
            showPopdown(relativeTo: button)
        }
    }
    
    private func showPopdown(relativeTo button: NSButton) {
        guard let window = popdownPanel, let buttonWindow = button.window else { return }
        
        MenubarViewModel.shared.refresh()
        
        if let hosting = window.contentViewController as? NSHostingController<MenubarPopdownView> {
            let fitting = hosting.sizeThatFits(in: NSSize(width: 320, height: 750))
            if fitting.height > 100 {
                window.setContentSize(NSSize(width: 320, height: min(fitting.height, 580)))
            }
        }
        
        NSRunningApplication.current.activate(options: [.activateIgnoringOtherApps])
        NSApp.activate(ignoringOtherApps: true)
        
        let buttonScreenRect = button.convert(button.bounds, to: nil)
        let buttonOrigin = buttonWindow.convertToScreen(buttonScreenRect).origin
        
        let windowWidth = window.frame.width
        let windowHeight = window.frame.height
        
        let screen = NSScreen.screens.first { $0.frame.contains(buttonOrigin) } ?? NSScreen.main ?? NSScreen.screens[0]
        let screenFrame = screen.visibleFrame
        
        var x = buttonOrigin.x + (button.bounds.width / 2) - (windowWidth / 2)
        var y = buttonOrigin.y - windowHeight + 11 // Position beak slightly overlapping status bar
        
        if x < screenFrame.minX {
            x = screenFrame.minX + 8
        } else if x + windowWidth > screenFrame.maxX {
            x = screenFrame.maxX - windowWidth - 8
        }
        if y < screenFrame.minY {
            y = screenFrame.minY + 8
        }
        
        window.setFrame(NSRect(x: x, y: y, width: windowWidth, height: windowHeight), display: true)
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        
        // Start monitoring outside clicks
        if globalEventMonitor == nil {
            globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.closePopdown()
            }
        }
    }
    
    private func closePopdown() {
        if let monitor = globalEventMonitor {
            NSEvent.removeMonitor(monitor)
            globalEventMonitor = nil
        }
        popdownPanel?.orderOut(nil)
    }
    
    private func showContextMenu(_ sender: NSStatusBarButton) {
        closePopdown()
        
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
}

