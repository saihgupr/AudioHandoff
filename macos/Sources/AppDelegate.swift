import AppKit
import SwiftUI
import ServiceManagement

public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var eventMonitor: Any?
    
    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Hide dock icon, make it a true menu bar accessory app
        NSApp.setActivationPolicy(.accessory)
        
        setupPopover()
        setupStatusItem()
        
        HandoffCoordinator.shared.onStateChanged = { _ in
            DispatchQueue.main.async {
                MenubarViewModel.shared.refresh()
            }
        }
        
        HandoffCoordinator.shared.start()
        MenubarViewModel.shared.refresh()
    }
    
    private func setupPopover() {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        
        let hostingController = NSHostingController(rootView: MenubarPopdownView(viewModel: MenubarViewModel.shared))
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
            popover.performClose(sender)
        } else {
            MenubarViewModel.shared.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
    
    private func showContextMenu(_ sender: NSStatusBarButton) {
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
        // Reset statusItem.menu after showing so regular clicks open the popover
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

