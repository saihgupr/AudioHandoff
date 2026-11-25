import Foundation
import AudioHandoffPresentation

/// Reads the live handoff stack once and produces an `AppSnapshot`.
/// The only place in the app that touches the coordinator and observers for UI purposes.
///
/// Call on the main thread: the peer registry and media observers publish there.
public final class SnapshotBuilder {
    public static let shared = SnapshotBuilder()

    private let peerHorizon: TimeInterval = 120

    private init() {}

    public func build(
        transfer: TransferSnapshot? = nil,
        notice: Notice? = nil,
        now: Date = Date()
    ) -> AppSnapshot {
        let coordinator = HandoffCoordinator.shared
        let media = MediaRemoteObserver.shared
        let paired = BluetoothController.shared.pairedDevices()
        let connected = BluetoothController.shared.connectedDevices(audioOnly: true)
        let output = AudioOutput.defaultDevice()
        logRouteInputs(
            bluetooth: connected.map(\.name),
            output: output?.name,
            playing: media.currentState.rawValue,
            holder: coordinator.activePeerHolder.map { "\($0.deviceName) on \($0.peerName)" }
        )

        return AppSnapshot(
            isEnabled: coordinator.isEnabled,
            managedHeadphones: managedHeadphones(coordinator: coordinator, paired: paired),
            devices: devices(coordinator: coordinator, media: media, connected: connected, now: now),
            route: route(coordinator: coordinator, media: media, connected: connected, now: now),
            mesh: mesh(coordinator: coordinator, now: now),
            transfer: transfer,
            notice: notice ?? derivedNotice(coordinator: coordinator, now: now),
            audioOutputName: output?.name,
            hiddenPeerIDs: coordinator.hiddenPeerIDs,
            generatedAt: now
        )
    }

    // MARK: - Notice

    /// The popover only shows an exception card for a decision the user would want to act on.
    /// Routine decisions (YIELDED, IGNORED, STANDBY) never reach the UI.
    private func derivedNotice(coordinator: HandoffCoordinator, now: Date) -> Notice? {
        guard let entry = coordinator.diagnostics.first(where: { now.timeIntervalSince($0.timestamp) < 60 }) else {
            return nil
        }

        switch entry.decision {
        case "BUSY":
            guard let holder = coordinator.activePeerHolder else {
                return .busy(holder: "The other device")
            }
            let id = peerId(named: holder.peerName, in: coordinator) ?? holder.peerName
            return .busy(holder: coordinator.displayName(for: id, fallback: holder.peerName))
        case "ERROR":
            let text = (entry.reason + " " + (entry.details ?? "")).lowercased()
            let bluetoothFault = text.contains("bluetooth") || text.contains("not available")
                || text.contains("unavailable") || text.contains("unauthorized")
                || text.contains("permission")
            return bluetoothFault ? .failure(reason: entry.reason) : nil
        default:
            return nil
        }
    }

    private var lastRouteInputs = ""

    /// One line per change: the raw inputs behind the hero, so a wrong route can be
    /// diagnosed from the log instead of guessed at.
    private func logRouteInputs(bluetooth: [String], output: String?, playing: String, holder: String?) {
        let line = "bt=[\(bluetooth.joined(separator: ", "))] output=\(output ?? "none") "
            + "media=\(playing) holder=\(holder ?? "none")"
        guard line != lastRouteInputs else { return }
        lastRouteInputs = line
        AHLogMac("[Route] \(line)")
    }

    // MARK: - Managed headphones

    private func managedHeadphones(
        coordinator: HandoffCoordinator,
        paired: [BTDeviceInfo]
    ) -> [HeadphoneSnapshot] {
        var result: [HeadphoneSnapshot] = []
        var matched = Set<String>()

        for device in paired {
            guard coordinator.isHeadphoneManaged(address: device.address, name: device.name) else { continue }
            matched.insert(device.address.lowercased())
            matched.insert(device.name.lowercased())
            result.append(
                HeadphoneSnapshot(
                    id: device.address.isEmpty ? device.name : device.address,
                    name: device.name,
                    address: device.address,
                    isConnected: device.isConnected,
                    isManaged: true,
                    iconName: Icons.headphoneSymbol(for: device.name)
                )
            )
        }

        // Managed entries that are not paired any more (or were stored by name) still deserve a row.
        for entry in coordinator.managedHeadphones where !matched.contains(entry.lowercased()) {
            result.append(
                HeadphoneSnapshot(
                    id: entry,
                    name: entry,
                    address: entry,
                    isConnected: false,
                    isManaged: true,
                    iconName: Icons.headphoneSymbol(for: entry)
                )
            )
        }

        return result
    }

    // MARK: - Devices

    private func devices(
        coordinator: HandoffCoordinator,
        media: MediaRemoteObserver,
        connected: [BTDeviceInfo],
        now: Date
    ) -> [DeviceSnapshot] {
        var out: [DeviceSnapshot] = []

        out.append(
            DeviceSnapshot(
                id: MeshNetworkManager.shared.localDeviceId,
                name: MeshNetworkManager.shared.localDeviceName,
                platform: "macOS",
                iconName: Icons.deviceSymbol(platform: "macOS", name: MeshNetworkManager.shared.localDeviceName),
                isLocal: true,
                playback: PlaybackPhase(rawValue: media.currentState.rawValue) ?? .idle,
                mediaApp: media.currentApp,
                heldHeadphoneName: connected.first?.name,
                lastSeen: now
            )
        )

        let peers = coordinator.clusterPeers.values
            .filter { now.timeIntervalSince($0.lastHeard) < peerHorizon }
            .sorted { $0.lastHeard > $1.lastHeard }

        for peer in peers {
            out.append(
                DeviceSnapshot(
                    id: peer.id,
                    name: coordinator.displayName(for: peer.id, fallback: peer.name),
                    platform: peer.platform,
                    iconName: Icons.deviceSymbol(platform: peer.platform, name: peer.name),
                    isLocal: false,
                    playback: PlaybackPhase(meshState: peer.playbackState),
                    mediaApp: peer.currentApp,
                    heldHeadphoneName: peer.heldDeviceName,
                    lastSeen: peer.lastHeard
                )
            )
        }

        return out
    }

    // MARK: - Route

    /// Physical Bluetooth truth wins, then the coordinator's tracked holder, then a peer's
    /// self-reported held device. The UI shows exactly one of these.
    private func route(
        coordinator: HandoffCoordinator,
        media: MediaRemoteObserver,
        connected: [BTDeviceInfo],
        now: Date
    ) -> RouteSnapshot? {
        let localPhase = PlaybackPhase(rawValue: media.currentState.rawValue) ?? .idle
        let holder = coordinator.activePeerHolder
        // Bluetooth can report the headphone as connected while the system still plays
        // through the speakers. Only a real output route counts as "here".
        let localIsRouted = connected.first.map { AudioOutput.isDefault($0.name) } ?? false
        // A claim is only trusted briefly: long enough to cover the Bluetooth disconnect
        // that follows a yield, short enough that a defended request reverts to local.
        let claimIsFresh = holder.map { now.timeIntervalSince($0.timestamp) < 15 } ?? false

        if let local = connected.first, localIsRouted {
            // The Mac's Bluetooth stack keeps reporting the headphones as connected until
            // the disconnect lands. A fresh peer claim plus silence here means the peer
            // already has them, and saying "connected here" is simply wrong.
            if claimIsFresh, let holder, localPhase != .playing {
                return peerRoute(holder, coordinator: coordinator)
            }

            return RouteSnapshot(
                headphoneName: local.name,
                owner: .local,
                playback: localPhase,
                mediaApp: media.currentApp
            )
        }

        if let holder {
            return peerRoute(holder, coordinator: coordinator)
        }

        // Linked but not routed: no route to show. The popover offers "Use headphones here"
        // and reports where the audio is actually going.


        if let peer = coordinator.clusterPeers.values.first(where: { !($0.heldDeviceName ?? "").isEmpty }) {
            return RouteSnapshot(
                headphoneName: peer.heldDeviceName ?? "",
                owner: .peer(
                    id: peer.id,
                    name: coordinator.displayName(for: peer.id, fallback: peer.name)
                ),
                playback: peer.isPlaying ? .playing : .idle,
                mediaApp: peer.currentApp
            )
        }

        return nil
    }

    private func peerRoute(
        _ holder: HandoffCoordinator.PeerHolderInfo,
        coordinator: HandoffCoordinator
    ) -> RouteSnapshot {
        let id = peerId(named: holder.peerName, in: coordinator) ?? holder.peerName
        return RouteSnapshot(
            headphoneName: holder.deviceName,
            owner: .peer(
                id: id,
                name: coordinator.displayName(for: id, fallback: holder.peerName)
            ),
            playback: holder.isPlaying ? .playing : .idle,
            mediaApp: holder.app
        )
    }

    private func peerId(named name: String, in coordinator: HandoffCoordinator) -> String? {
        coordinator.clusterPeers.values
            .first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?
            .id
    }

    // MARK: - Mesh

    private func mesh(coordinator: HandoffCoordinator, now: Date) -> MeshHealth {
        let peers = coordinator.clusterPeers.values
            .filter { now.timeIntervalSince($0.lastHeard) < peerHorizon }
            .count
        return peers > 0 ? .connected(peers: peers) : .notFound
    }
}
