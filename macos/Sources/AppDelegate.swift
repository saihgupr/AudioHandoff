import AppKit
import SwiftUI
import Combine
import ServiceManagement
import UserNotifications
import AudioHandoffPresentation

public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var eventMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    /// Lazily resolved: building a snapshot touches the coordinator and observers, which
    /// must not happen while the delegate is still being constructed.
    private var store: PopoverStore { PopoverStore.shared }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // UserNotifications asserts when the process has no bundle (plain `swift run`),
        // so notifications are bundle-only. Everything else works unbundled for development.
        if Bundle.main.bundleIdentifier != nil {
            let center = UNUserNotificationCenter.current()
            center.delegate = self
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
                if let error {
                    AHLogMac("[AppDelegate] Notification authorization error: \(error.localizedDescription)")
                } else {
                    AHLogMac("[AppDelegate] Notification authorization granted: \(granted)")
                }
            }
        }

        setupStatusItem()
        setupPopover()

        store.$model
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.applyStatusItem()
                self?.resizePopoverToFit()
            }
            .store(in: &cancellables)

        DispatchQueue.main.async { [weak self] in
            HandoffCoordinator.shared.onStateChanged = { [weak self] _ in
                DispatchQueue.main.async { self?.scheduleRefresh() }
            }

            HandoffCoordinator.shared.start()
            self?.store.refresh()
            self?.applyStatusItem()
            self?.logStatusItemState()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.logStatusItemState()
            }
        }
    }

    /// Re-opening the app (Finder, Launchpad, Spotlight) when it is already running is
    /// otherwise a no-op for an accessory app: no dock icon, no window, no feedback.
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag, let button = statusItem?.button {
            showPopover(button)
        }
        return true
    }

    // MARK: - Refresh

    private var refreshWork: DispatchWorkItem?

    /// Mesh traffic arrives in bursts (one message per field). Coalesce to a single
    /// rebuild per window instead of rebuilding for every packet; still event-driven.
    private func scheduleRefresh() {
        guard refreshWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.refreshWork = nil
            self.store.refresh()
            self.applyStatusItem()
            self.resizePopoverToFit()
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    // MARK: - Status item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }

        applyStatusItem()
    }

    private func applyStatusItem() {
        let presentation = StatusItemPresenter.make(store.snapshot)
        guard let button = statusItem.button else { return }

        // The icon the app shipped with, restored as-is: a template at 18pt, the
        // same drawing the pre-rebuild status item used. No state colour is applied
        // to it, which is also how it behaved originally.
        var image = legacyMenuBarIcon()?.copy() as? NSImage
        if let legacy = image {
            legacy.size = NSSize(width: 18, height: 18)
            legacy.isTemplate = true
        } else {
            // Fallback if the asset is missing from the bundle.
            let tintColor: NSColor?
            switch presentation.tint {
            case .template: tintColor = nil
            case .green: tintColor = NSColor(srgbRed: 0.29, green: 0.87, blue: 0.39, alpha: 1)
            case .orange: tintColor = NSColor(srgbRed: 1.0, green: 0.70, blue: 0.25, alpha: 1)
            case .red: tintColor = NSColor(srgbRed: 1.0, green: 0.41, blue: 0.38, alpha: 1)
            }
            image = presentation.glyph.image(color: tintColor, size: 15.75)
        }

        if image == nil {
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
            image = NSImage(systemSymbolName: presentation.symbolName, accessibilityDescription: presentation.accessibilityDescription)?
                .withSymbolConfiguration(config)
        }

        button.image = image
        // Never leave the item blank: title is the fallback when a symbol is unavailable.
        button.title = image == nil ? "AH" : ""
        button.imagePosition = image == nil ? .noImage : .imageOnly
        button.imageScaling = .scaleNone
        button.toolTip = presentation.tooltip
        button.setAccessibilityLabel(presentation.accessibilityDescription)
    }

    /// The mark used before the UI rebuild, loaded from the app bundle.
    private func legacyMenuBarIcon() -> NSImage? {
        for name in ["MenuBarIcon", "template_MenuBarIcon"] {
            if let named = NSImage(named: NSImage.Name(name)) {
                return named
            }
            if let path = Bundle.main.path(forResource: name, ofType: "png"),
               let direct = NSImage(contentsOfFile: path) {
                return direct
            }
        }
        return nil
    }

    private func logStatusItemState() {
        guard let button = statusItem?.button else {
            AHLogMac("[StatusItem] no button")
            return
        }
        let frame = button.window?.frame ?? .zero
        let imageSize = button.image?.size ?? .zero
        AHLogMac(
            "[StatusItem] image=\(button.image != nil) "
                + "size=\(Int(imageSize.width))x\(Int(imageSize.height)) title='\(button.title)' "
                + "button=\(Int(button.bounds.width))x\(Int(button.bounds.height)) "
                + "window=\(Int(frame.origin.x)),\(Int(frame.origin.y)) \(Int(frame.width))x\(Int(frame.height)) "
                + "visible=\(button.window?.isVisible ?? false)"
        )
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

    // MARK: - Popover

    private func setupPopover() {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let hosting = NSHostingController(rootView: PopoverView(store: store))
        if #available(macOS 13.0, *) {
            hosting.sizingOptions = [.intrinsicContentSize]
        }
        popover.contentViewController = hosting
        self.popover = popover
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
        store.refresh()
        MenubarViewModel.shared.refresh()
        resizePopoverToFit()

        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        startEventMonitors()
    }

    private func resizePopoverToFit() {
        guard let hosting = popover?.contentViewController else { return }
        hosting.view.layoutSubtreeIfNeeded()
        let fit = hosting.view.fittingSize
        let height = max(1, fit.height)
        let size = NSSize(width: 320, height: height)
        if popover.contentSize != size {
            popover.contentSize = size
        }
    }

    private func closePopover(_ sender: AnyObject?) {
        popover.performClose(sender)
        stopEventMonitors()
    }

    private func startEventMonitors() {
        stopEventMonitors()
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            guard let self, self.popover.isShown else { return }
            self.closePopover(nil)
        }
    }

    private func stopEventMonitors() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }

    public func popoverDidClose(_ notification: Notification) {
        stopEventMonitors()
    }

    // MARK: - Status menu (right click)

    private func showContextMenu(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
        }

        let menu = NSMenu()

        let copyItem = NSMenuItem(title: Copy.copyHeadphoneName, action: #selector(contextCopyName), keyEquivalent: "")
        copyItem.target = self
        menu.addItem(copyItem)

        let enabled = HandoffCoordinator.shared.isEnabled
        let toggleItem = NSMenuItem(
            title: enabled ? Copy.pauseAutomatic : Copy.resumeAutomatic,
            action: #selector(contextToggleEnabled),
            keyEquivalent: ""
        )
        toggleItem.target = self
        menu.addItem(toggleItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: Copy.settings, action: #selector(contextOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let bluetoothItem = NSMenuItem(
            title: Copy.openBluetoothSettings,
            action: #selector(contextOpenBluetooth),
            keyEquivalent: ""
        )
        bluetoothItem.target = self
        menu.addItem(bluetoothItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: Copy.quit, action: #selector(contextQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        DispatchQueue.main.async { [weak self] in
            self?.statusItem.menu = nil
        }
    }

    @objc private func contextCopyName() {
        store.copyHeadphoneName()
    }

    @objc private func contextToggleEnabled() {
        store.togglePaused()
        MenubarViewModel.shared.refresh()
    }

    @objc private func contextOpenSettings() {
        SettingsWindowController.shared.show(tab: .general)
    }

    @objc private func contextOpenBluetooth() {
        store.openBluetoothSettings()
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
