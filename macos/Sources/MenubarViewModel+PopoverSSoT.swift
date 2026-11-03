import Foundation

// MARK: - Popover single-source-of-truth adapter (pure computed state, no logic changes)
//
// SSoT map — each datum appears in exactly one popover slot:
// - Media (track/app): ONLY MacRowData.line2 (Section C rows)
// - Headphone name: ONLY Section B hero
// - Transfer/connect action: whole-row tap in Section C + one hero button in Section B
// - Settings trigger: ONLY Section E footer gear
// - Mesh state: ONLY Section E pill + Section D diagnostics line
// - Master on/off: ONLY Section A toggle
// - Status: ONLY Section A pill

public extension MenubarViewModel {
    struct MacRowData: Identifiable {
        public let id: String
        public let name: String
        public let isLocal: Bool
        /// The ONLY place media appears in the popover. "Idle" when quiet.
        public let line2: String
        public let isPlaying: Bool
        public let hasHeadphones: Bool
        public let isActiveRoute: Bool
        public let isConnecting: Bool
        public let device: EcosystemDevice
    }

    // MARK: Section A — top bar

    var topBarPillText: String {
        isEnabled ? "Auto-Handoff On" : "Paused"
    }

    // MARK: Section B — hero headphone (sole owner of the headphone name)

    /// Preferred managed headphone, falling back to the first paired device.
    var heroHeadphone: DeviceRowModel? {
        devices.first(where: { $0.isManaged }) ?? devices.first
    }

    var heroSubtitle: String {
        guard let hp = heroHeadphone else { return "No headphones paired yet" }
        if hp.isConnected {
            if let route = macRows.first(where: { $0.hasHeadphones }) {
                return "Connected to \(route.name)"
            }
            return "Connected"
        }
        return "Paired • Idle"
    }

    var heroActionTitle: String {
        (heroHeadphone?.isConnected ?? false) ? "Disconnect" : "Connect"
    }

    var isHeroConnecting: Bool {
        guard let hp = heroHeadphone else { return false }
        return isConnectingManagedRow(hp)
    }

    // MARK: Section C — Mac rows (sole owner of media + transfer action)

    var macRows: [MacRowData] {
        var rows: [MacRowData] = []
        if let local = localEcosystemDevice {
            rows.append(macRow(for: local))
        }
        for peer in availablePeers {
            rows.append(macRow(for: peer))
        }
        return rows
    }

    private func macRow(for device: EcosystemDevice) -> MacRowData {
        let line2: String = (device.isPlaying || device.isPaused) ? device.playbackSummary : "Idle"
        return MacRowData(
            id: device.id,
            name: device.name,
            isLocal: device.isLocal,
            line2: line2,
            isPlaying: device.isPlaying,
            hasHeadphones: device.hasHeadphones,
            isActiveRoute: device.hasHeadphones,
            isConnecting: isConnectingRow(device),
            device: device
        )
    }

    /// The Mac currently routing the headphones, if any.
    var activeAudioRouteId: String? {
        macRows.first(where: { $0.hasHeadphones })?.id
    }

    var hasRemoteMacs: Bool {
        !availablePeers.isEmpty
    }

    // MARK: Section E — footer mesh pill (sole owner of mesh state in main view)

    var footerMeshText: String {
        macRows.count <= 1 ? "Local only" : "Mesh • \(macRows.count) Macs"
    }

    // MARK: Section D — settings diagnostics (sole owner of port/peer telemetry)

    var settingsMeshLine: String {
        let count = meshPeerCount
        return "Port \(MeshNetworkManager.port) • \(count) peer\(count == 1 ? "" : "s")"
    }
}
