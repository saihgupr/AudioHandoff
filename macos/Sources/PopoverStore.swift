import Foundation
import AppKit
import Combine
import AudioHandoffPresentation

/// Owns the one snapshot the UI renders and the small amount of UI-local state
/// (an in-flight transfer) that is not part of the handoff core.
final class PopoverStore: ObservableObject {
    static let shared = PopoverStore()

    @Published private(set) var model: PopoverModel
    @Published private(set) var snapshot: AppSnapshot

    private var transfer: TransferSnapshot?
    private var transferTimer: DispatchWorkItem?
    private let transferWindow: TimeInterval = 8
    /// A local, actionable problem the core does not know about (e.g. no audio endpoint).
    private var localNotice: Notice?

    private init() {
        let snap = SnapshotBuilder.shared.build()
        self.snapshot = snap
        self.model = PopoverPresenter.make(snap)
    }

    // MARK: - Refresh

    func refresh() {
        var snap = SnapshotBuilder.shared.build(transfer: transfer, notice: localNotice)

        // A transfer ends as soon as the route shows the target, or when the window closes.
        if let inFlight = transfer, isSatisfied(inFlight, by: snap) {
            transfer = nil
            transferTimer?.cancel()
            transferTimer = nil
            snap = SnapshotBuilder.shared.build(notice: localNotice)
        }

        snapshot = snap
        let next = PopoverPresenter.make(snap)
        if next != model { model = next }
    }

    private func isSatisfied(_ transfer: TransferSnapshot, by snapshot: AppSnapshot) -> Bool {
        guard let route = snapshot.route else { return false }
        switch transfer.target {
        case .local:
            return route.owner.isLocal
        case .peer(let id, _):
            return route.owner.peerId == id
        }
    }

    // MARK: - Actions

    func perform(_ action: PopoverActionID) {
        switch action {
        case .bringHere, .connectHere:
            bringHere()
        case .release:
            release()
        case .cancel:
            cancel()
        }
    }

    func bringHere() {
        // Already linked but the sound is going somewhere else: move the system output.
        // A Bluetooth connect would be a no-op here.
        if let linked = BluetoothController.shared.connectedDevices(audioOnly: true).first,
           !AudioOutput.isDefault(linked.name) {
            if AudioOutput.setDefault(matching: linked.name) {
                localNotice = nil
            } else {
                // Bluetooth connected, but macOS exposes no output for it. Saying
                // "done" here is how the app used to lose the user's trust.
                localNotice = .failure(
                    reason: "macOS has no audio output for \(linked.name). Disconnect it from your other device, then try again."
                )
            }
            refresh()
            return
        }

        localNotice = nil
        beginTransfer(.local)
        guard let local = localDevice() else { return }
        MenubarViewModel.shared.connectHeadphones(for: local)
    }

    func send(to deviceID: String) {
        localNotice = nil
        MenubarViewModel.shared.refresh()
        guard let device = MenubarViewModel.shared.ecosystemDevices.first(where: { $0.id == deviceID }) else { return }
        beginTransfer(.peer(id: device.id, name: device.name))
        MenubarViewModel.shared.connectHeadphones(for: device)
    }

    func release() {
        guard let local = localDevice() else { return }
        MenubarViewModel.shared.disconnectHeadphones(for: local)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.refresh() }
    }

    func cancel() {
        localNotice = nil
        HandoffCoordinator.shared.clearManualTakeover()
        transfer = nil
        transferTimer?.cancel()
        transferTimer = nil
        refresh()
    }

    func retry() {
        bringHere()
    }

    func togglePaused() {
        HandoffCoordinator.shared.isEnabled.toggle()
        transfer = nil
        refresh()
    }

    func resume() {
        HandoffCoordinator.shared.isEnabled = true
        refresh()
    }

    func copyHeadphoneName() {
        let name = model.hero?.name ?? Copy.genericHeadphone
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(name, forType: .string)
    }

    func performMessageAction(_ action: MessageAction) {
        switch action {
        case .retryTransfer:
            retry()
        case .openBluetoothSettings:
            openBluetoothSettings()
        case .openHeadphoneSettings:
            SettingsWindowController.shared.show(tab: .headphones)
        case .openAdvancedDetails:
            SettingsWindowController.shared.show(tab: .advanced)
        }
    }

    func openSettings(_ tab: SettingsTab = .general) {
        SettingsWindowController.shared.show(tab: tab)
    }

    func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Transfer window

    private func beginTransfer(_ target: TransferTarget) {
        transfer = TransferSnapshot(target: target, startedAt: Date())
        transferTimer?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.transfer != nil else { return }
            self.transfer = nil
            self.transferTimer = nil
            self.refresh()
        }
        transferTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + transferWindow, execute: work)
        refresh()
    }

    private func localDevice() -> EcosystemDevice? {
        MenubarViewModel.shared.refresh()
        return MenubarViewModel.shared.ecosystemDevices.first(where: { $0.isLocal })
    }
}
