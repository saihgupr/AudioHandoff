import Foundation
import AppKit
import ServiceManagement
import Combine

public struct DeviceRowModel: Identifiable, Equatable {
    public var id: String { address }
    public let name: String
    public let address: String
    public let isConnected: Bool
    public let isManaged: Bool
    public let connectedPeerName: String?
    
    public var iconName: String {
        let lower = name.lowercased()
        if lower.contains("airpods max") || lower.contains("wh-") || lower.contains("quietcomfort") || lower.contains("qc") || lower.contains("headphone") || lower.contains("over-ear") || lower.contains("xm4") || lower.contains("xm5") {
            return "headphones"
        } else if lower.contains("airpods pro") {
            return "airpodspro"
        } else if lower.contains("airpods") || lower.contains("buds") || lower.contains("wf-") || lower.contains("earbuds") {
            return "airpods"
        } else if lower.contains("speaker") || lower.contains("soundlink") || lower.contains("soundcore") || lower.contains("homepod") {
            return "hifispeaker.fill"
        } else {
            return "headphones"
        }
    }
}

public struct EcosystemDevice: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let isLocal: Bool
    public let platform: String
    public let iconName: String
    public let playbackState: PlaybackState
    public let playbackApp: String?
    public let trackTitle: String?
    public let hasHeadphones: Bool
    public let headphoneName: String?
    public let lastSeen: Date
    public let relativeTime: String
    
    public var isPlaying: Bool {
        playbackState == .playing
    }
    
    public var isPaused: Bool {
        playbackState == .paused
    }
    
    public var headphoneDisplayName: String {
        if hasHeadphones, let hp = headphoneName, !hp.isEmpty {
            return hp
        }
        return "No Headphones"
    }
    
    public var playbackSummary: String {
        if isPlaying {
            if let track = trackTitle, !track.isEmpty {
                if let app = playbackApp, !app.isEmpty && app != "Media" {
                    return "\(track) • \(app)"
                }
                return track
            } else if let app = playbackApp, !app.isEmpty {
                return "Playing (\(app))"
            }
            return "Playing"
        } else if isPaused {
            if let app = playbackApp, !app.isEmpty {
                return "Paused (\(app))"
            }
            return "Paused"
        } else {
            return "Idle"
        }
    }
}

/// One row in Settings → Devices. A device seen at least once keeps a row even while
/// offline, so hiding it can be undone later.
public struct DeviceVisibilityRow: Identifiable, Equatable {
    public let id: String
    /// The name to show: the user's alias when one is set.
    public let name: String
    /// The name the device reports for itself, used as the rename placeholder.
    public let deviceName: String
    public let platform: String
    public let iconName: String
    public let isLocal: Bool
    public let isVisible: Bool
    public let statusText: String
    public let isOnline: Bool
}

public final class MenubarViewModel: ObservableObject {
    public static let shared = MenubarViewModel()
    
    @Published public var isEnabled: Bool = true
    @Published public var showNotifications: Bool = true
    @Published public var autoTransferWhenPlaying: Bool = true
    @Published public var connectedDeviceVolume: Double = -1
    @Published public var isLaunchAtLogin: Bool = false
    @Published public var statusSummary: String = "Initializing..."
    @Published public var activePeerHolder: HandoffCoordinator.PeerHolderInfo? = nil
    @Published public var currentMedia: String = "Idle"
    @Published public var isPlaying: Bool = false
    @Published public var playbackState: PlaybackState = .idle
    @Published public var currentTrackTitle: String = ""
    @Published public var currentAppName: String = ""
    @Published public var lastStateChangeFormatted: String = ""
    @Published public var meshStatus: String = "Online"
    @Published public var devices: [DeviceRowModel] = []
    @Published public var recentEvents: [HandoffCoordinator.LogItem] = []
    @Published public var connectingDeviceId: String? = nil
    
    @Published public var clusterPeers: [HandoffCoordinator.ClusterPeerInfo] = []
    @Published public var diagnostics: [HandoffCoordinator.DiagnosticEntry] = []
    @Published public var localConnectedHeadphone: BTDeviceInfo? = nil
    
    @Published public var ecosystemDevices: [EcosystemDevice] = []
    @Published public var isProcessingAction: Bool = false
    @Published public var dismissedBannerKey: String? = nil
    
    private let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()
    
    private init() {
        DispatchQueue.main.async { [weak self] in
            self?.refresh()
        }
    }
    
    public func refresh() {
        let coord = HandoffCoordinator.shared
        let observer = MediaRemoteObserver.shared
        self.isEnabled = coord.isEnabled
        self.showNotifications = coord.showNotifications
        self.autoTransferWhenPlaying = coord.autoTransferWhenPlaying
        self.connectedDeviceVolume = coord.connectedDeviceVolume
        self.isLaunchAtLogin = checkLaunchAtLoginEnabled()
        self.statusSummary = coord.statusDescription
        self.activePeerHolder = coord.activePeerHolder
        self.currentMedia = coord.currentMediaDescription
        self.isPlaying = (observer.currentState == .playing)
        self.playbackState = observer.currentState
        self.currentTrackTitle = observer.currentTrack ?? ""
        self.currentAppName = observer.currentApp ?? (observer.currentState == .idle ? "" : "Media")
        self.lastStateChangeFormatted = timeFormatter.string(from: observer.lastStateChangeDate)
        self.meshStatus = coord.lastMeshEventDescription
        self.recentEvents = coord.recentEvents
        self.diagnostics = Array(coord.diagnostics.prefix(15))
        
        // Filter out stale peers (not heard from in > 60s) and sort by recency
        let now = Date()
        let activePeers = coord.clusterPeers.values
            .filter { now.timeIntervalSince($0.lastHeard) < 60.0 }
            .sorted(by: { $0.lastHeard > $1.lastHeard })
        self.clusterPeers = activePeers
        
        let connectedAudio = BluetoothController.shared.connectedDevices(audioOnly: true)
        let localHP = connectedAudio.first
        self.localConnectedHeadphone = localHP
        
        let paired = BluetoothController.shared.pairedDevices()
        self.devices = paired.map { dev in
            let isManaged = coord.isHeadphoneManaged(address: dev.address, name: dev.name)
            
            let peerName: String? = {
                guard let holder = coord.activePeerHolder else { return nil }
                let hDev = holder.deviceName.lowercased()
                let dName = dev.name.lowercased()
                let dAddr = dev.address.lowercased()
                if hDev.contains(dName) || dName.contains(hDev) || hDev == dAddr {
                    let holderId = coord.clusterPeers.values
                        .first(where: { $0.name.caseInsensitiveCompare(holder.peerName) == .orderedSame })?
                        .id
                    return coord.displayName(for: holderId ?? holder.peerName, fallback: holder.peerName)
                }
                return nil
            }()
            
            return DeviceRowModel(
                name: dev.name,
                address: dev.address,
                isConnected: dev.isConnected,
                isManaged: isManaged,
                connectedPeerName: peerName
            )
        }
        
        // Build Unified Ecosystem Devices
        var unified: [EcosystemDevice] = []
        
        // 1. Local Mac Device (Always first)
        let localDeviceName = MeshNetworkManager.shared.localDeviceName
        let localDeviceId = MeshNetworkManager.shared.localDeviceId
        let localMac = EcosystemDevice(
            id: localDeviceId,
            name: localDeviceName,
            isLocal: true,
            platform: "macOS",
            iconName: "laptopcomputer",
            playbackState: observer.currentState,
            playbackApp: observer.currentApp,
            trackTitle: observer.currentTrack,
            hasHeadphones: (localHP != nil),
            headphoneName: localHP?.name,
            lastSeen: now,
            relativeTime: "Now"
        )
        unified.append(localMac)
        
        // 2. Active Mesh Peers
        for peer in activePeers {
            let pState: PlaybackState = {
                switch peer.playbackState.lowercased() {
                case "playing": return .playing
                case "paused": return .paused
                case "stopped": return .stopped
                default: return .idle
                }
            }()
            
            // Check if this peer is holding headphones
            let heldName: String? = {
                if let direct = peer.heldDeviceName, !direct.isEmpty {
                    return direct
                }
                if let holder = coord.activePeerHolder, holder.peerName.lowercased() == peer.name.lowercased() {
                    return holder.deviceName
                }
                return nil
            }()
            
            let peerDev = EcosystemDevice(
                id: peer.id,
                name: peer.name,
                isLocal: false,
                platform: peer.platform,
                iconName: peer.iconName,
                playbackState: pState,
                playbackApp: peer.currentApp,
                trackTitle: nil,
                hasHeadphones: (heldName != nil && !heldName!.isEmpty),
                headphoneName: heldName,
                lastSeen: peer.lastHeard,
                relativeTime: peer.relativeTime
            )
            unified.append(peerDev)
        }
        
        self.ecosystemDevices = unified
    }
    
    // MARK: - Device Visibility (Settings)
    
    public var deviceVisibilityRows: [DeviceVisibilityRow] {
        let coord = HandoffCoordinator.shared
        let now = Date()
        let local = DeviceVisibilityRow(
            id: MeshNetworkManager.shared.localDeviceId,
            name: MeshNetworkManager.shared.localDeviceName,
            deviceName: MeshNetworkManager.shared.localDeviceName,
            platform: "macOS",
            iconName: "laptopcomputer",
            isLocal: true,
            isVisible: true,
            statusText: localVisibilityStatus,
            isOnline: true
        )
        
        let live = Dictionary(uniqueKeysWithValues: clusterPeers.map { ($0.id, $0) })
        let known = Dictionary(uniqueKeysWithValues: coord.allKnownPeers.map { ($0.id, $0) })
        var ids = Set(live.keys)
        ids.formUnion(known.keys)
        
        var peers: [(row: DeviceVisibilityRow, lastSeen: Date, online: Bool)] = []
        for id in ids {
            if let peer = live[id] {
                let online = now.timeIntervalSince(peer.lastHeard) < 120
                peers.append((
                    DeviceVisibilityRow(
                        id: id,
                        name: coord.displayName(for: id, fallback: peer.name),
                        deviceName: peer.name,
                        platform: peer.platform,
                        iconName: peer.iconName,
                        isLocal: false,
                        isVisible: !coord.isPeerHidden(id),
                        statusText: online ? visibilityStatus(for: peer) : "Last seen \(peer.relativeTime)",
                        isOnline: online
                    ),
                    peer.lastHeard,
                    online
                ))
            } else if let peer = known[id], coord.isPeerHidden(id) {
                // Offline and not hidden: it is only clutter or a ghost id from a client
                // that used to regenerate its identity. Hidden devices stay so they can
                // be brought back later.
                peers.append((
                    DeviceVisibilityRow(
                        id: id,
                        name: coord.displayName(for: id, fallback: peer.name),
                        deviceName: peer.name,
                        platform: peer.platform,
                        iconName: peer.iconName,
                        isLocal: false,
                        isVisible: !coord.isPeerHidden(id),
                        statusText: "Last seen \(peer.relativeTime)",
                        isOnline: false
                    ),
                    peer.lastSeen,
                    false
                ))
            }
        }
        
        peers.sort { left, right in
            if left.online != right.online { return left.online }
            return left.lastSeen > right.lastSeen
        }
        
        return [local] + peers.map { $0.row }
    }
    
    public func setDeviceVisible(_ id: String, _ visible: Bool) {
        HandoffCoordinator.shared.setPeerHidden(id, !visible)
        refresh()
    }

    public func setDeviceName(_ id: String, _ name: String?) {
        HandoffCoordinator.shared.setPeerAlias(id, name)
        refresh()
    }
    
    private var localVisibilityStatus: String {
        if let hp = localConnectedHeadphone {
            return "Holding \(hp.name)"
        }
        if isPlaying {
            return currentAppName.isEmpty ? "Playing" : "Playing · \(currentAppName)"
        }
        return "Idle"
    }
    
    private func visibilityStatus(for peer: HandoffCoordinator.ClusterPeerInfo) -> String {
        let held = (peer.heldDeviceName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !held.isEmpty {
            return "Holding \(held)"
        }
        if peer.isPlaying {
            return appSuffix("Playing", app: peer.currentApp)
        }
        if peer.playbackState.lowercased() == "paused" {
            return appSuffix("Paused", app: peer.currentApp)
        }
        return "Idle · \(peer.relativeTime)"
    }
    
    private func appSuffix(_ prefix: String, app: String?) -> String {
        guard let app, !app.isEmpty else { return prefix }
        return "\(prefix) · \(app)"
    }
    
    // MARK: - Device Context / Quick Actions
    
    public func handleDeviceAction(for device: EcosystemDevice) {
        if device.hasHeadphones {
            disconnectHeadphones(for: device)
        } else {
            connectHeadphones(for: device)
        }
    }
    
    public func connectHeadphones(for device: EcosystemDevice) {
        let coord = HandoffCoordinator.shared
        isProcessingAction = true
        
        if device.isLocal {
            // Local Mac: cooperative manual takeover — broadcast REQUEST_AUDIO so the
            // current holder (iPhone/iPad/TV) yields, then connect on RELEASE_AUDIO.
            // Works even when Mac is idle. Falls back to direct BT after 2s.
            var targets = coord.managedHeadphones
            if targets.isEmpty {
                let paired = BluetoothController.shared.pairedDevices()
                let audioKeywords = ["wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5"]
                let preferred = paired.filter { dev in
                    let n = dev.name.lowercased()
                    return audioKeywords.contains { n.contains($0) }
                }
                targets = preferred.isEmpty ? paired.map { $0.name } : preferred.map { $0.name }
            }
            
            guard let primaryTarget = targets.first, !primaryTarget.isEmpty else {
                AHLogMac("[ViewModel] No target headphone available to connect on Mac")
                isProcessingAction = false
                return
            }
            
            connectingDeviceId = primaryTarget
            coord.requestManualTakeover(targets: targets)
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.connectingDeviceId = nil
                self?.isProcessingAction = false
                self?.refresh()
            }
        } else {
            // Remote Peer: Request audio handoff or yield so peer takes headphones
            // If Mac has headphones connected, release them so the peer can take them
            if let active = BluetoothController.shared.connectedDevices(audioOnly: true).first {
                let devName = active.name
                let devAddr = active.address.replacingOccurrences(of: "-", with: ":").uppercased()
                BluetoothController.shared.disconnect(target: active.address) { [weak self] success in
                    MeshNetworkManager.shared.broadcast(
                        type: "RELEASE_AUDIO",
                        targetHeadphone: devName,
                        targetAddress: devAddr,
                        payload: HandoffPayload(
                            playback_state: "paused",
                            app_id: nil,
                            priority: nil,
                            success: success,
                            latency_ms: nil,
                            recipient_id: device.id,
                            recipient_name: device.name
                        )
                    )
                    DispatchQueue.main.async {
                        self?.isProcessingAction = false
                        self?.refresh()
                    }
                }
            } else {
                // Broadcast REQUEST_AUDIO addressed to the ecosystem on behalf of target peer
                let targetHp = coord.managedHeadphones.first ?? "Headphones"
                MeshNetworkManager.shared.broadcast(
                    type: "REQUEST_AUDIO",
                    targetHeadphone: targetHp,
                    targetAddress: "",
                    payload: HandoffPayload(
                        playback_state: "playing",
                        app_id: nil,
                        priority: 10,
                        success: nil,
                        latency_ms: nil,
                        recipient_id: device.id,
                        recipient_name: device.name
                    )
                )
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    self?.isProcessingAction = false
                    self?.refresh()
                }
            }
        }
    }
    
    public func disconnectHeadphones(for device: EcosystemDevice) {
        let coord = HandoffCoordinator.shared
        isProcessingAction = true
        
        if device.isLocal {
            // Local Mac: Disconnect currently connected headphone and broadcast RELEASE_AUDIO
            if let active = BluetoothController.shared.connectedDevices(audioOnly: true).first {
                let devName = active.name
                let devAddr = active.address.replacingOccurrences(of: "-", with: ":").uppercased()
                BluetoothController.shared.disconnect(target: active.address) { [weak self] success in
                    MeshNetworkManager.shared.broadcast(
                        type: "RELEASE_AUDIO",
                        targetHeadphone: devName,
                        targetAddress: devAddr,
                        payload: HandoffPayload(
                            playback_state: "paused",
                            app_id: nil,
                            priority: nil,
                            success: success,
                            latency_ms: nil
                        )
                    )
                    DispatchQueue.main.async {
                        self?.isProcessingAction = false
                        self?.refresh()
                    }
                }
            } else {
                isProcessingAction = false
            }
        } else {
            // Remote Peer: Broadcast RELEASE_AUDIO or handoff request instructing peer to release
            let hpTarget = device.headphoneName ?? coord.managedHeadphones.first ?? "Headphones"
            MeshNetworkManager.shared.broadcast(
                type: "RELEASE_AUDIO",
                targetHeadphone: hpTarget,
                targetAddress: "",
                payload: HandoffPayload(
                    playback_state: "paused",
                    app_id: nil,
                    priority: nil,
                    success: true,
                    latency_ms: nil,
                    recipient_id: device.id,
                    recipient_name: device.name
                )
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.isProcessingAction = false
                self?.refresh()
            }
        }
    }
    
    public func copyDiagnosticLog() {
        let lines = diagnostics.map { entry in
            let countStr = entry.count > 1 ? " (x\(entry.count))" : ""
            let details = entry.details != nil ? " (\(entry.details!))" : ""
            return "[\(entry.timeFormatted)]\(countStr) [\(entry.decision)] \(entry.reason)\(details)"
        }
        let text = lines.isEmpty ? "No diagnostics recorded yet." : lines.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
    
    public func toggleEnabled() {
        HandoffCoordinator.shared.isEnabled.toggle()
        refresh()
    }
    
    public func toggleNotifications() {
        HandoffCoordinator.shared.showNotifications.toggle()
        refresh()
    }
    
    public func toggleAutoTransferWhenPlaying() {
        HandoffCoordinator.shared.autoTransferWhenPlaying.toggle()
        refresh()
    }

    public func setConnectedDeviceVolume(_ value: Double) {
        connectedDeviceVolume = value
        HandoffCoordinator.shared.connectedDeviceVolume = value
    }
    
    public func toggleLaunchAtLogin() {
        let newState = !checkLaunchAtLoginEnabled()
        setLaunchAtLogin(enabled: newState)
        self.isLaunchAtLogin = newState
    }
    
    public func toggleManaged(device: DeviceRowModel) {
        HandoffCoordinator.shared.toggleManagedHeadphone(address: device.address, name: device.name)
        refresh()
    }
    
    public func connect(device: DeviceRowModel) {
        connectingDeviceId = device.address
        BluetoothController.shared.connect(target: device.address.isEmpty ? device.name : device.address) { [weak self] _ in
            DispatchQueue.main.async {
                self?.connectingDeviceId = nil
                self?.refresh()
            }
        }
    }
    
    public func disconnect(device: DeviceRowModel) {
        connectingDeviceId = device.address
        BluetoothController.shared.disconnect(target: device.address.isEmpty ? device.name : device.address) { [weak self] _ in
            DispatchQueue.main.async {
                self?.connectingDeviceId = nil
                self?.refresh()
            }
        }
    }
    
    public func clearActivity() {
        HandoffCoordinator.shared.clearLog()
        refresh()
    }
    
    public func quitApp() {
        NSApp.terminate(nil)
    }
    
    // MARK: - Launch at Login Helpers
    
    private func checkLaunchAtLoginEnabled() -> Bool {
        if #available(macOS 13.0, *) {
            if SMAppService.mainApp.status == .enabled {
                return true
            }
        }
        let plistPath = ("~/Library/LaunchAgents/com.saihgupr.AudioHandoffMac.plist" as NSString).expandingTildeInPath
        return FileManager.default.fileExists(atPath: plistPath)
    }
    
    private func setLaunchAtLogin(enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    if SMAppService.mainApp.status != .enabled {
                        try SMAppService.mainApp.register()
                    }
                } else {
                    if SMAppService.mainApp.status == .enabled {
                        try SMAppService.mainApp.unregister()
                    }
                }
            } catch {
                NSLog("[AudioHandoff] SMAppService note: \(error)")
            }
        }
        
        let launchAgentsDir = ("~/Library/LaunchAgents" as NSString).expandingTildeInPath
        let plistPath = (launchAgentsDir as NSString).appendingPathComponent("com.saihgupr.AudioHandoffMac.plist")
        let fm = FileManager.default
        
        if enabled {
            try? fm.createDirectory(atPath: launchAgentsDir, withIntermediateDirectories: true, attributes: nil)
            let targetExec = "/Applications/AudioHandoff.app/Contents/MacOS/AudioHandoffMac"
            let dict: [String: Any] = [
                "Label": "com.saihgupr.AudioHandoffMac",
                "ProgramArguments": [targetExec],
                "RunAtLoad": true,
                "ProcessType": "Interactive"
            ]
            let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
            try? data?.write(to: URL(fileURLWithPath: plistPath))
        } else {
            try? fm.removeItem(atPath: plistPath)
        }
    }
}

// MARK: - Menu Bar UI Adapters (thin, read-only over existing state)

public extension MenubarViewModel {
    /// Tint key shared by AppDelegate (maps to NSColor) and SwiftUI glyphs (maps to Color).
    enum MenuBarTint {
        case automatic, secondary, accent, green, orange, red
    }

    struct DeviceSection: Identifiable {
        public let title: String
        public let devices: [EcosystemDevice]
        public var id: String { title }
    }

    struct BannerModel: Identifiable {
        public enum Kind: String {
            case defend, busy, error, permission, offline
        }
        public let kind: Kind
        public let key: String
        public let title: String
        public let message: String
        public let fixTitle: String
        public var id: String { kind.rawValue + "|" + key }
    }

    // MARK: Menu bar icon state matrix (shared with AppDelegate)

    /// True when local playback and a peer holder disagree — we are defending the route.
    var isContested: Bool {
        isPlaying && localConnectedHeadphone != nil && activePeerHolder != nil
    }

    /// Most recent diagnostic worth surfacing (last ~2 minutes).
    var recentAlertDiagnostic: HandoffCoordinator.DiagnosticEntry? {
        let now = Date()
        return diagnostics.first(where: { now.timeIntervalSince($0.timestamp) < 120 })
    }

    var menuBarIconName: String {
        if !isEnabled { return "arrow.triangle.2.circlepath.slash" }
        if recentAlertDiagnostic?.decision == "ERROR" { return "headphones.slash.fill" }
        if recentAlertDiagnostic?.decision == "BUSY" || isContested { return "headphones.slash" }
        if isPlaying && localConnectedHeadphone != nil { return "waveform.circle.fill" }
        if activePeerHolder != nil { return "arrow.triangle.swap" }
        if localConnectedHeadphone != nil { return "headphones.circle.fill" }
        if statusSummary == "No Headphones Selected" { return "headphones.circle" }
        return "headphones"
    }

    var menuBarTint: MenuBarTint {
        if !isEnabled { return .secondary }
        if recentAlertDiagnostic?.decision == "ERROR" { return .red }
        if recentAlertDiagnostic?.decision == "BUSY" || isContested { return .orange }
        if isPlaying && localConnectedHeadphone != nil { return .green }
        if activePeerHolder != nil || localConnectedHeadphone != nil { return .accent }
        if statusSummary == "No Headphones Selected" { return .orange }
        return .secondary
    }

    // MARK: Header + hero

    var localEcosystemDevice: EcosystemDevice? {
        ecosystemDevices.first(where: { $0.isLocal })
    }

    var showNowPlayingHero: Bool {
        isPlaying || localConnectedHeadphone != nil
    }

    var heroOutputRoute: String {
        localConnectedHeadphone?.name ?? "Mac Speakers"
    }

    var heroPrimaryTitle: String {
        (localEcosystemDevice?.hasHeadphones ?? false) ? "Disconnect" : "Transfer Here"
    }

    var headerSubline: String {
        var parts: [String] = []
        if isPlaying {
            if !currentTrackTitle.isEmpty && !currentAppName.isEmpty {
                parts.append("\(currentTrackTitle) — \(currentAppName)")
            } else if !currentTrackTitle.isEmpty {
                parts.append(currentTrackTitle)
            } else if !currentAppName.isEmpty {
                parts.append("Playing — \(currentAppName)")
            } else {
                parts.append("Playing")
            }
        }
        if !lastStateChangeFormatted.isEmpty {
            parts.append("Last change \(lastStateChangeFormatted)")
        }
        parts.append("Mesh \(MeshNetworkManager.port)")
        return parts.joined(separator: "  •  ")
    }

    // MARK: Per-row connecting state

    func isConnectingRow(_ device: EcosystemDevice) -> Bool {
        guard let current = connectingDeviceId else { return false }
        if current == device.id || current == device.headphoneName { return true }
        if device.isLocal, let hp = localConnectedHeadphone, current == hp.name { return true }
        return false
    }

    var isLocalRowConnecting: Bool {
        guard let local = localEcosystemDevice else { return connectingDeviceId != nil }
        return isConnectingRow(local)
    }

    func isConnectingManagedRow(_ device: DeviceRowModel) -> Bool {
        connectingDeviceId == device.address
    }

    // MARK: Grouping + sorting (local > holding+playing > playing > holding idle > idle > stale)

    func isStaleDevice(_ device: EcosystemDevice) -> Bool {
        guard !device.isLocal else { return false }
        return Date().timeIntervalSince(device.lastSeen) > 60
    }

    func deviceRank(_ device: EcosystemDevice) -> Int {
        if device.isLocal { return 0 }
        switch (device.hasHeadphones, device.isPlaying) {
        case (true, true): return 1
        case (false, true): return 2
        case (true, false): return 3
        default: return isStaleDevice(device) ? 5 : 4
        }
    }

    var sortedPeerDevices: [EcosystemDevice] {
        ecosystemDevices.filter { !$0.isLocal }.sorted {
            let left = deviceRank($0), right = deviceRank($1)
            if left != right { return left < right }
            return $0.lastSeen > $1.lastSeen
        }
    }

    var peerSections: [DeviceSection] {
        let peers = sortedPeerDevices
        var out: [DeviceSection] = []
        let holdingNow = peers.filter { $0.hasHeadphones && $0.isPlaying }
        let playing = peers.filter { !$0.hasHeadphones && $0.isPlaying }
        let idle = peers.filter { !$0.isPlaying && !isStaleDevice($0) }
        let stale = peers.filter { isStaleDevice($0) }
        if !holdingNow.isEmpty { out.append(DeviceSection(title: "HOLDING NOW", devices: holdingNow)) }
        if !playing.isEmpty { out.append(DeviceSection(title: "PLAYING", devices: playing)) }
        if !idle.isEmpty { out.append(DeviceSection(title: "IDLE", devices: idle)) }
        if !stale.isEmpty { out.append(DeviceSection(title: "STALE", devices: stale)) }
        return out
    }

    // MARK: Mesh footer

    var meshPeerCount: Int { clusterPeers.count }

    var meshLastRxText: String {
        if let open = meshStatus.lastIndex(of: "("),
           let close = meshStatus.lastIndex(of: ")"),
           open < close {
            return String(meshStatus[meshStatus.index(after: open)..<close])
        }
        return "—"
    }

    var meshHealthTint: MenuBarTint {
        if !isEnabled { return .secondary }
        return meshPeerCount > 0 ? .green : .orange
    }

    // MARK: Settings helpers

    var volumeEnabled: Bool { connectedDeviceVolume >= 0 }

    func setVolumeEnabled(_ enabled: Bool) {
        setConnectedDeviceVolume(enabled ? 70 : -1)
    }

    var managedHeadphoneCount: Int {
        devices.filter { $0.isManaged }.count
    }

    // MARK: Inline banner (derived from diagnostics + recent events)

    var activeBanner: BannerModel? {
        guard isEnabled else { return nil }

        let permissionHit = recentEvents.first(where: { item in
            let text = (item.tag + " " + item.message).lowercased()
            return text.contains("permission") || text.contains("denied")
                || text.contains("not authorized") || text.contains("unauthorized")
        })

        let candidate: BannerModel?
        if let hit = permissionHit {
            candidate = BannerModel(
                kind: .permission,
                key: "perm|\(hit.id)",
                title: "Permission needed",
                message: "\(hit.tag): \(hit.message)",
                fixTitle: "Open Bluetooth Settings"
            )
        } else if let diag = recentAlertDiagnostic, diag.decision == "ERROR" {
            let details = diag.details.map { " (\($0))" } ?? ""
            candidate = BannerModel(
                kind: .error,
                key: "err|\(diag.id)",
                title: "Connection failed",
                message: "\(diag.reason)\(details)",
                fixTitle: "Copy Diagnostics"
            )
        } else if let diag = recentAlertDiagnostic, diag.decision == "BUSY" {
            candidate = BannerModel(
                kind: .busy,
                key: "busy|\(diag.id)",
                title: "Device is busy",
                message: diag.reason,
                fixTitle: "Retry"
            )
        } else if isContested, let holder = activePeerHolder {
            candidate = BannerModel(
                kind: .defend,
                key: "defend|\(holder.peerName)|\(holder.timestamp.timeIntervalSince1970)",
                title: "Holding against \(holder.peerName)",
                message: "Audio is actively flowing here. Take over anyway, or let \(holder.peerName) keep it.",
                fixTitle: "Connect Anyway"
            )
        } else if clusterPeers.isEmpty && sortedPeerDevices.isEmpty {
            candidate = BannerModel(
                kind: .offline,
                key: "offline",
                title: "Mesh offline",
                message: "No peers seen in the last 60 seconds.",
                fixTitle: "Rescan"
            )
        } else {
            candidate = nil
        }

        if let banner = candidate, banner.id == dismissedBannerKey { return nil }
        return candidate
    }

    func dismissBanner() {
        dismissedBannerKey = activeBanner?.id
    }

    func performBannerFix(_ banner: BannerModel) {
        switch banner.kind {
        case .offline, .busy:
            rescanPeers()
        case .error:
            copyDiagnosticLog()
        case .permission:
            openBluetoothSettings()
        case .defend:
            if let local = localEcosystemDevice {
                connectHeadphones(for: local)
            }
        }
    }

    // MARK: Thin action wrappers (no logic changes)

    func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    func copyAddress(for device: EcosystemDevice) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(device.id, forType: .string)
    }

    func revealLog() {
        let path = "/tmp/audiohandoff_mac.log"
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } else {
            copyDiagnosticLog()
        }
    }

    func rescanPeers() {
        refresh()
    }
}
