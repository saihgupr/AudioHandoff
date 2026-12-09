import Foundation
import AppKit
import UserNotifications

public final class HandoffCoordinator: NSObject, MediaRemoteObserverDelegate, MeshNetworkDelegate {
    public static let shared = HandoffCoordinator()
    
    public var isEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "AH_Enabled")
            logEvent(tag: "SYS", sender: "User", message: "AudioHandoff \(isEnabled ? "ENABLED" : "DISABLED")", notify: false)
            onStateChanged?(statusDescription)
        }
    }
    
    public var showNotifications: Bool = true {
        didSet {
            UserDefaults.standard.set(showNotifications, forKey: "AH_ShowNotifications")
            logEvent(tag: "SYS", sender: "User", message: "Notifications \(showNotifications ? "ENABLED" : "DISABLED")", notify: false)
            onStateChanged?(statusDescription)
        }
    }
    
    public var autoTransferWhenPlaying: Bool = true {
        didSet {
            UserDefaults.standard.set(autoTransferWhenPlaying, forKey: "AH_AutoTransferWhenPlaying")
            logEvent(tag: "SYS", sender: "User", message: "Auto-Transfer When Playing \(autoTransferWhenPlaying ? "ENABLED" : "DISABLED")", notify: false)
            onStateChanged?(statusDescription)
        }
    }

    /// Output volume to apply whenever a managed Bluetooth device connects.
    /// A value below zero disables automatic volume changes.
    public var connectedDeviceVolume: Double = -1 {
        didSet {
            UserDefaults.standard.set(connectedDeviceVolume, forKey: "AH_ConnectedDeviceVolume")
            onStateChanged?(statusDescription)
        }
    }
    
    /// Array of device MAC addresses or names enabled for automatic switching
    public var managedHeadphones: [String] = [] {
        didSet {
            UserDefaults.standard.set(managedHeadphones, forKey: "AH_ManagedHeadphones")
            onStateChanged?(statusDescription)
        }
    }

    /// Peers the user has hidden from the menu bar. Keyed by mesh device id so the
    /// choice survives the peer being offline and both apps restarting.
    public var hiddenPeerIDs: Set<String> = [] {
        didSet {
            UserDefaults.standard.set(Array(hiddenPeerIDs), forKey: "AH_HiddenPeerIDs")
            onStateChanged?(statusDescription)
        }
    }

    /// User-chosen display names for peers, keyed by mesh device id. The device keeps
    /// reporting its own name; only what this Mac shows changes.
    public var peerAliases: [String: String] = [:] {
        didSet {
            UserDefaults.standard.set(peerAliases, forKey: "AH_PeerAliases")
            onStateChanged?(statusDescription)
        }
    }
    
    public struct PeerHolderInfo: Equatable {
        public let peerName: String
        public let deviceName: String
        public let isPlaying: Bool
        public let app: String?
        public let timestamp: Date
    }
    
    public struct ClusterPeerInfo: Identifiable, Equatable {
        public var id: String
        public var name: String
        public var platform: String
        public var playbackState: String  // "playing", "paused", "idle"
        public var currentApp: String?
        public var heldDeviceName: String?
        public var lastHeard: Date
        
        public var isPlaying: Bool { playbackState.lowercased() == "playing" }
        
        public var relativeTime: String {
            let elapsed = Int(Date().timeIntervalSince(lastHeard))
            if elapsed < 5 { return "Active now" }
            if elapsed < 60 { return "\(elapsed)s ago" }
            let mins = elapsed / 60
            return "\(mins)m ago"
        }
        
        public var iconName: String {
            let p = platform.lowercased()
            let n = name.lowercased()
            if p.contains("ipad") || n.contains("ipad") { return "ipad" }
            if p.contains("iphone") || n.contains("iphone") { return "iphone" }
            if p.contains("tv") || n.contains("tv") || p.contains("android") { return "tv" }
            if n.contains("mini") { return "macmini" }
            if p.contains("mac") || n.contains("mac") { return "laptopcomputer" }
            return "display"
        }
    }

    /// A peer remembered across sessions, so it stays listed in Settings while offline.
    public struct KnownPeer: Identifiable, Equatable, Codable {
        public var id: String
        public var name: String
        public var platform: String
        public var lastSeen: Date

        public var iconName: String {
            let p = platform.lowercased()
            let n = name.lowercased()
            if p.contains("ipad") || n.contains("ipad") { return "ipad" }
            if p.contains("iphone") || n.contains("iphone") { return "iphone" }
            if p.contains("ios") { return "iphone" }
            if p.contains("tv") || n.contains("tv") || p.contains("android") { return "tv" }
            if n.contains("mini") { return "macmini" }
            if p.contains("mac") || n.contains("mac") { return "laptopcomputer" }
            return "display"
        }

        public var relativeTime: String {
            let elapsed = Int(Date().timeIntervalSince(lastSeen))
            if elapsed < 5 { return "Active now" }
            if elapsed < 60 { return "\(elapsed)s ago" }
            let mins = elapsed / 60
            if mins < 60 { return "\(mins)m ago" }
            let hours = mins / 60
            if hours < 24 { return "\(hours)h ago" }
            return "\(hours / 24)d ago"
        }
    }
    
    public struct DiagnosticEntry: Identifiable, Equatable {
        public let id: UUID
        public let timestamp: Date
        public let decision: String // "YIELDED", "IGNORED", "MISMATCH", "CLAIMED", "CONNECTED", "BUSY", "STANDBY", "ERROR"
        public let reason: String
        public let details: String?
        public var count: Int
        
        public init(id: UUID = UUID(), timestamp: Date = Date(), decision: String, reason: String, details: String? = nil, count: Int = 1) {
            self.id = id
            self.timestamp = timestamp
            self.decision = decision
            self.reason = reason
            self.details = details
            self.count = count
        }
        
        public var timeFormatted: String {
            let df = DateFormatter()
            df.dateFormat = "HH:mm:ss"
            return df.string(from: timestamp)
        }
    }
    
    public struct LogItem: Identifiable, Equatable {
        public let id = UUID()
        public let timestamp: String
        public let tag: String
        public let sender: String
        public let message: String
        public var count: Int
        
        public init(timestamp: String, tag: String, sender: String, message: String, count: Int = 1) {
            self.timestamp = timestamp
            self.tag = tag
            self.sender = sender
            self.message = message
            self.count = count
        }
    }
    
    public private(set) var activePeerHolder: PeerHolderInfo? = nil
    public private(set) var recentEvents: [LogItem] = []
    public private(set) var diagnostics: [DiagnosticEntry] = []
    public private(set) var clusterPeers: [String: ClusterPeerInfo] = [:]
    public private(set) var knownPeers: [String: KnownPeer] = [:]

    /// Every remembered peer, most recently seen first.
    public var allKnownPeers: [KnownPeer] {
        knownPeers.values.sorted { $0.lastSeen > $1.lastSeen }
    }

    public func isPeerHidden(_ id: String) -> Bool {
        hiddenPeerIDs.contains(id)
    }

    public func setPeerHidden(_ id: String, _ hidden: Bool) {
        if hidden {
            guard !hiddenPeerIDs.contains(id) else { return }
            hiddenPeerIDs.insert(id)
        } else {
            guard hiddenPeerIDs.contains(id) else { return }
            hiddenPeerIDs.remove(id)
        }
    }

    /// The name to show for a device: the user's alias when one is set, else the
    /// name the device reports for itself.
    public func displayName(for id: String, fallback: String) -> String {
        let alias = (peerAliases[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return alias.isEmpty ? fallback : alias
    }

    /// Set or clear the user's name for a device. Nil or empty input removes the
    /// alias, so the device's own name comes back.
    public func setPeerAlias(_ id: String, _ name: String?) {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            guard peerAliases[id] != nil else { return }
            peerAliases.removeValue(forKey: id)
        } else {
            guard peerAliases[id] != trimmed else { return }
            peerAliases[id] = trimmed
        }
    }
    
    public private(set) var currentMediaDescription: String = "Idle"
    public private(set) var lastMeshEventDescription: String = "Idle (Port \(MeshNetworkManager.port))"
    
    public var onStateChanged: ((String) -> Void)?
    
    public var statusDescription: String {
        guard isEnabled else { return "Disabled" }
        if managedHeadphones.isEmpty {
            return "No Headphones Selected"
        }
        if let conn = BluetoothController.shared.isAnyConnected(targets: managedHeadphones) {
            return "Connected to \(conn.name)"
        }
        if let holder = activePeerHolder {
            let action = holder.isPlaying ? "Playing on" : "Connected to"
            return "\(action) \(holder.peerName)"
        }
        return "Idle (Managed: \(managedHeadphones.count) devices)"
    }
    
    private var lastPlaybackStartTime: TimeInterval = 0
    private var lastPlaybackState: PlaybackState = .idle
    private var lastAudioRequestTime: [String: TimeInterval] = [:]
    private var isConnecting = false
    private var lastYieldDevice: String = ""
    private var lastYieldTime: TimeInterval = 0
    private var yieldGeneration: Int = 0
    private var lastBannerText: String = ""
    private var lastBannerTime: TimeInterval = 0
    private let bannerLock = NSLock()

    // Manual takeover: user clicked Connect in menu bar while Mac may be idle.
    // Auto-handoff requires Mac playing; manual must work even when idle, so we
    // track a short window where RELEASE_AUDIO/RELEASE_ACK are honored for connect.
    private var manualTakeoverUntil: Date? = nil
    private var manualTakeoverTarget: String = ""
    private let manualTakeoverWindow: TimeInterval = 12.0
    
    // Live cache of which peer holds which device: [DeviceID: [ConnectedAddresses]]
    private var peerHolders: [String: [String]] = [:]

    /// Remembered peers older than this are dropped, so the store cannot grow forever.
    private static let knownPeerRetention: TimeInterval = 30 * 24 * 60 * 60
    
    public struct PeerPlaybackState: Equatable {
        public let peerId: String
        public let peerName: String
        public let isPlaying: Bool
        public let lastUpdated: Date
    }
    private var peerPlaybackStates: [String: PeerPlaybackState] = [:]
    private let peerStateLock = NSLock()
    
    public func updatePeerPlaybackState(peerId: String, peerName: String, isPlaying: Bool) {
        peerStateLock.lock()
        peerPlaybackStates[peerId] = PeerPlaybackState(peerId: peerId, peerName: peerName, isPlaying: isPlaying, lastUpdated: Date())
        peerStateLock.unlock()
    }
    
    public func otherPeersPlayingCount(excluding: [String]) -> Int {
        peerStateLock.lock()
        defer { peerStateLock.unlock() }
        let now = Date()
        let count = peerPlaybackStates.values.filter { peer in
            if excluding.contains(peer.peerId) || excluding.contains(peer.peerName) { return false }
            // Only consider state fresh within 60 seconds
            guard now.timeIntervalSince(peer.lastUpdated) < 60.0 else { return false }
            return peer.isPlaying
        }.count
        return count
    }

    public func isManualTakeoverActive(for target: String? = nil) -> Bool {
        guard let until = manualTakeoverUntil, Date() < until else { return false }
        guard let t = target, !t.isEmpty else { return true }
        if manualTakeoverTarget.isEmpty { return true }
        return BluetoothController.matches(target: t, candidate: manualTakeoverTarget)
            || BluetoothController.matches(target: manualTakeoverTarget, candidate: t)
    }

    /// True if the Mac is actively playing audio, either via tracked native MediaRemote players
    /// or via sustained CoreAudio output flow (e.g. AirPlay receiver stream, untracked audio app).
    public var isMacAudioPlaying: Bool {
        return MediaRemoteObserver.shared.currentState == .playing
            || AudioActivityMonitor.shared.isSustainedActive()
            || currentMediaDescription.lowercased().starts(with: "playing")
    }

    /// Manual user-initiated takeover. Unlike auto-handoff (requires Mac playing),
    /// this works when Mac is idle: broadcast REQUEST_AUDIO so the holder yields,
    /// then connect on RELEASE_AUDIO. Falls back to direct BT connect after 2s if
    /// no holder releases (e.g. holder offline).
    public func requestManualTakeover(targets: [String], reason: String = "Manual User Connect from Menu Bar") {
        guard isEnabled else {
            recordDiagnostic(decision: "IGNORED", reason: "Manual takeover ignored: AudioHandoff disabled", userFacing: true)
            return
        }
        guard !targets.isEmpty else {
            recordDiagnostic(decision: "ERROR", reason: "Manual takeover failed: no managed headphones", userFacing: true)
            logEvent(tag: "ERROR", sender: "Local", message: "No managed headphones to connect", notify: true)
            return
        }
        let primaryTarget = targets.first ?? ""
        manualTakeoverTarget = primaryTarget
        manualTakeoverUntil = Date().addingTimeInterval(manualTakeoverWindow)

        let connectedLocal = BluetoothController.shared.connectedDevices(audioOnly: true)
        let connectedStr = connectedLocal.isEmpty ? "None" : connectedLocal.map { "\($0.name) (\($0.address))" }.joined(separator: ", ")
        let holderStr: String = {
            if let h = activePeerHolder { return "\(h.deviceName) on \(h.peerName) playing=\(h.isPlaying)" }
            return "none tracked"
        }()
        let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
        let rawAddr = devInfo?.addressString ?? primaryTarget
        let targetAddr = rawAddr.replacingOccurrences(of: "-", with: ":").uppercased()
        let targetName = (devInfo?.nameOrAddress ?? devInfo?.name ?? primaryTarget).trimmingCharacters(in: .whitespacesAndNewlines)

        AHLogMac("[Coordinator] Manual takeover requested for '\(targetName)' (\(targetAddr)). Local connected: [\(connectedStr)]. Tracked holder: \(holderStr). Mac playing: \(MediaRemoteObserver.shared.currentState)")
        logEvent(tag: "REQUEST", sender: "Local", message: "Manual takeover: requesting \(resolveDeviceName(target: targetName)) from peers...", notify: false)
        recordDiagnostic(decision: "MANUAL", reason: "Manual takeover requested for \(resolveDeviceName(target: targetName))", details: "Local: [\(connectedStr)] Holder: \(holderStr)")

        // 1. Cooperative path: ask holder to yield (dropping any local zombie link first).
        let sendRequestAndArmFallback = { [weak self] in
            guard let self = self, self.isManualTakeoverActive(for: primaryTarget) else { return }
            MeshNetworkManager.shared.broadcast(
                type: "REQUEST_AUDIO",
                targetHeadphone: targetName,
                targetAddress: targetAddr,
                payload: HandoffPayload(playback_state: "playing", app_id: "manual-takeover", priority: 50, success: nil, latency_ms: nil)
            )
            // Avoid auto-path 20s cooldown suppressing a follow-up play-triggered request.
            self.lastAudioRequestTime[targetName] = Date().timeIntervalSince1970

            // 2. Fallback: direct BT grab even if nobody releases (holder offline, etc).
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else { return }
                guard self.isManualTakeoverActive(for: primaryTarget) else { return }
                if let conn = BluetoothController.shared.isAnyConnected(targets: targets),
                   AudioOutput.isDefault(conn.name) || AudioOutput.setDefault(matching: conn.name) {
                    AHLogMac("[Coordinator] Manual takeover: already routed to \(conn.name), cancelling fallback")
                    self.clearManualTakeover()
                    return
                }
                AHLogMac("[Coordinator] Manual takeover fallback: no RELEASE in 2s, attempting direct BT connect to '\(primaryTarget)'")
                self.performDirectConnection(targets: targets, reason: "\(reason) (fallback: no peer release)")
            }
        }

        if let linkOnly = BluetoothController.shared.isAnyConnected(targets: targets) {
            if AudioOutput.isDefault(linkOnly.name) || AudioOutput.setDefault(matching: linkOnly.name) {
                AHLogMac("[Coordinator] Manual takeover: already routed to \(linkOnly.name)")
                clearManualTakeover()
                onStateChanged?(statusDescription)
                return
            }
            AHLogMac("[Coordinator] Manual takeover: '\(linkOnly.name)' is link-only with no CoreAudio output; dropping zombie link before REQUEST_AUDIO")
            BluetoothController.shared.disconnect(target: linkOnly.address) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    sendRequestAndArmFallback()
                }
            }
            return
        }

        sendRequestAndArmFallback()
    }

    public func clearManualTakeover() {
        manualTakeoverUntil = nil
        manualTakeoverTarget = ""
    }
    
    private let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()
    
    private override init() {
        super.init()
        self.isEnabled = UserDefaults.standard.object(forKey: "AH_Enabled") as? Bool ?? true
        self.showNotifications = UserDefaults.standard.object(forKey: "AH_ShowNotifications") as? Bool ?? true
        self.autoTransferWhenPlaying = UserDefaults.standard.object(forKey: "AH_AutoTransferWhenPlaying") as? Bool ?? true
        self.connectedDeviceVolume = UserDefaults.standard.object(forKey: "AH_ConnectedDeviceVolume") as? Double ?? -1
        self.managedHeadphones = UserDefaults.standard.stringArray(forKey: "AH_ManagedHeadphones") ?? []
        self.hiddenPeerIDs = Set(UserDefaults.standard.object(forKey: "AH_HiddenPeerIDs") as? [String] ?? [])
        self.peerAliases = UserDefaults.standard.object(forKey: "AH_PeerAliases") as? [String: String] ?? [:]
        if let data = UserDefaults.standard.data(forKey: "AH_KnownPeers"),
           let stored = try? JSONDecoder().decode([String: KnownPeer].self, from: data) {
            let cutoff = Date().addingTimeInterval(-Self.knownPeerRetention)
            self.knownPeers = stored.filter { $0.value.lastSeen > cutoff }
        }
        
        if self.managedHeadphones.isEmpty {
            let paired = BluetoothController.shared.pairedDevices()
            let audioKeywords = ["wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5"]
            let preferred = paired.filter { dev in
                let n = dev.name.lowercased()
                return audioKeywords.contains { n.contains($0) }
            }
            if !preferred.isEmpty {
                self.managedHeadphones = preferred.map { $0.name }
                UserDefaults.standard.set(self.managedHeadphones, forKey: "AH_ManagedHeadphones")
            }
        }
    }
    
    public func start() {
        MediaRemoteObserver.shared.delegate = self
        MediaRemoteObserver.shared.start()
        
        MeshNetworkManager.shared.delegate = self
        MeshNetworkManager.shared.start()

        AudioActivityMonitor.shared.onAudioBecameSustainedActive = { [weak self] in
            self?.handleAudioActivityStarted()
        }
        AudioActivityMonitor.shared.start()
        
        logEvent(tag: "SYS", sender: "Local", message: "AudioHandoff Mac companion started. Managed: \(managedHeadphones.count) devices", notify: false)
        onStateChanged?(statusDescription)
    }

    private func handleAudioActivityStarted() {
        // If native MediaRemote is already playing, mediaPlaybackStateChanged handles it
        guard MediaRemoteObserver.shared.currentState != .playing else { return }
        guard isEnabled else { return }
        
        var targets = managedHeadphones
        if targets.isEmpty {
            let paired = BluetoothController.shared.pairedDevices()
            let audioKeywords = ["wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5"]
            let preferred = paired.filter { dev in
                let n = dev.name.lowercased()
                return audioKeywords.contains { n.contains($0) }
            }
            targets = preferred.isEmpty ? paired.map { $0.name } : preferred.map { $0.name }
        }
        guard !targets.isEmpty else { return }
        
        if let conn = BluetoothController.shared.isAnyConnected(targets: targets),
           AudioOutput.hasDevice(matching: conn.name) {
            return
        }
        
        let primaryTarget = targets.first ?? ""
        let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
        let rawAddr = devInfo?.addressString ?? primaryTarget
        let targetAddr = rawAddr.replacingOccurrences(of: "-", with: ":").uppercased()
        let targetName = (devInfo?.nameOrAddress ?? devInfo?.name ?? primaryTarget).trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTarget = resolveDeviceName(target: targetName)
        
        let now = Date().timeIntervalSince1970
        let lastReq = lastAudioRequestTime[targetName] ?? 0
        guard (now - lastReq) >= 20.0 else {
            AHLogMac("[Coordinator] AudioActivity started: suppressed duplicate REQUEST_AUDIO for \(targetName) (last requested \(Int(now - lastReq))s ago)")
            return
        }
        
        if !autoTransferWhenPlaying {
            let myId = MeshNetworkManager.shared.localDeviceId
            let myName = MeshNetworkManager.shared.localDeviceName
            let othersPlaying = otherPeersPlayingCount(excluding: [myId, myName])
            if othersPlaying > 0 {
                AHLogMac("[Coordinator] AudioActivity started: suppressed REQUEST_AUDIO for \(targetName): \(othersPlaying) peer(s) playing and Auto-Transfer is OFF")
                return
            }
        }
        
        lastAudioRequestTime[targetName] = now
        logEvent(tag: "REQUEST", sender: "Local", message: "Requesting audio for \(resolvedTarget) (AirPlay / Audio Flow)", notify: false)
        MeshNetworkManager.shared.broadcast(
            type: "REQUEST_AUDIO",
            targetHeadphone: targetName,
            targetAddress: targetAddr,
            payload: HandoffPayload(
                playback_state: "playing",
                app_id: "AirPlay Receiver",
                priority: 10,
                success: nil,
                latency_ms: nil
            )
        )
    }
    
    private struct LastLogRecord {
        let tag: String
        let sender: String
        let message: String
        let timestamp: Date
        var count: Int
    }
    private var lastLogRecord: LastLogRecord?
    private let logLock = NSLock()
    
    private struct LastDiagnosticRecord {
        let decision: String
        let reason: String
        let timestamp: Date
        var count: Int
    }
    private var lastDiagnosticRecord: LastDiagnosticRecord?
    private let diagLock = NSLock()
    
    public func recordDiagnostic(decision: String, reason: String, details: String? = nil, userFacing: Bool = true) {
        AHLogMac("[DIAGNOSTIC] [\(decision)] \(reason)\(details != nil ? " (\(details!))" : "")")
        
        guard userFacing else { return }
        
        diagLock.lock()
        let now = Date()
        if let last = lastDiagnosticRecord,
           last.decision == decision && last.reason == reason,
           now.timeIntervalSince(last.timestamp) < 3.0 {
            let newCount = last.count + 1
            lastDiagnosticRecord = LastDiagnosticRecord(decision: decision, reason: reason, timestamp: now, count: newCount)
            diagLock.unlock()
            
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.diagnostics.isEmpty else { return }
                let existing = self.diagnostics[0]
                self.diagnostics[0] = DiagnosticEntry(
                    id: existing.id,
                    timestamp: existing.timestamp,
                    decision: existing.decision,
                    reason: existing.reason,
                    details: existing.details,
                    count: newCount
                )
                self.onStateChanged?(self.statusDescription)
            }
            return
        }
        
        lastDiagnosticRecord = LastDiagnosticRecord(decision: decision, reason: reason, timestamp: now, count: 1)
        diagLock.unlock()
        
        let entry = DiagnosticEntry(timestamp: now, decision: decision, reason: reason, details: details, count: 1)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.diagnostics.insert(entry, at: 0)
            if self.diagnostics.count > 30 {
                self.diagnostics.removeLast()
            }
            self.onStateChanged?(self.statusDescription)
        }
    }
    
    public func updatePeer(from sender: HandoffSender, playbackState: String?, currentApp: String?, heldDeviceName: String?) {
        let now = Date()
        recordKnownPeer(sender, now: now)
        // Prune peers not heard from in > 120 seconds
        clusterPeers = clusterPeers.filter { _, info in
            now.timeIntervalSince(info.lastHeard) < 120.0
        }
        
        var peer = clusterPeers[sender.id] ?? ClusterPeerInfo(
            id: sender.id,
            name: sender.name,
            platform: sender.platform,
            playbackState: playbackState ?? "idle",
            currentApp: currentApp,
            heldDeviceName: heldDeviceName,
            lastHeard: now
        )
        peer.name = sender.name
        peer.platform = sender.platform
        peer.lastHeard = now
        if let state = playbackState {
            peer.playbackState = state
        }
        if let app = currentApp {
            peer.currentApp = app
        }
        if let held = heldDeviceName {
            peer.heldDeviceName = held
        }
        clusterPeers[sender.id] = peer

        // Peer registry changes are state changes: the popover's route, targets and
        // hero are all derived from them. Without this, the UI keeps showing the
        // previous holder until something else fires.
        onStateChanged?(statusDescription)
    }

    private func recordKnownPeer(_ sender: HandoffSender, now: Date) {
        let previous = knownPeers[sender.id]
        knownPeers[sender.id] = KnownPeer(
            id: sender.id,
            name: sender.name,
            platform: sender.platform,
            lastSeen: now
        )

        let cutoff = now.addingTimeInterval(-Self.knownPeerRetention)
        let pruned = knownPeers.filter { $0.value.lastSeen > cutoff }
        if pruned.count != knownPeers.count {
            knownPeers = pruned
        }

        // A new or renamed peer is written at once; an unchanged one refreshes its
        // timestamp at most once a minute so announces do not churn UserDefaults.
        if let previous,
           previous.name == sender.name,
           previous.platform == sender.platform,
           now.timeIntervalSince(previous.lastSeen) < 60 {
            return
        }

        persistKnownPeers()
    }

    private func persistKnownPeers() {
        guard let data = try? JSONEncoder().encode(knownPeers) else { return }
        UserDefaults.standard.set(data, forKey: "AH_KnownPeers")
    }
    
    public func clearLog() {
        logLock.lock()
        lastLogRecord = nil
        logLock.unlock()
        recentEvents.removeAll()
        diagnostics.removeAll()
        onStateChanged?(statusDescription)
    }
    
    /// Resolve a device name from a MAC address, partial address, or raw identifier
    public func resolveDeviceName(target: String) -> String {
        let clean = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return managedHeadphones.first ?? "Headphones"
        }
        
        // If it looks like a MAC address (contains : or - or 12 hex digits) or raw ID, look up in BluetoothController
        if let dev = BluetoothController.shared.findDevice(target: clean) {
            let name = (dev.nameOrAddress ?? dev.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !name.contains(":") {
                return name
            }
        }
        
        // Check managedHeadphones if any entry contains or is contained by clean
        let cleanLower = clean.lowercased()
        for managed in managedHeadphones {
            let mLower = managed.lowercased()
            if mLower == cleanLower || mLower.contains(cleanLower) || cleanLower.contains(mLower) {
                if !managed.contains(":") {
                    return managed
                }
            }
        }
        
        // If it's a MAC address that couldn't be resolved to a friendly name, fall back to first managed headphone or generic
        if clean.contains(":") || clean.contains("-") || (clean.count == 12 && clean.allSatisfy({ $0.isHexDigit })) {
            return managedHeadphones.first ?? "Headphones"
        }
        
        return clean
    }
    
    public func logEvent(tag: String, sender: String, message: String, notify: Bool = false, title: String = "AudioHandoff 🎧", subtitle: String = "") {
        let now = Date()
        let timeStr = dateFormatter.string(from: now)
        
        logLock.lock()
        // Deduplication window: 4.0 seconds for exact match
        if let last = lastLogRecord, (now.timeIntervalSince(last.timestamp)) < 4.0 {
            if last.tag == tag && last.sender == sender && last.message == message {
                let newCount = last.count + 1
                lastLogRecord = LastLogRecord(tag: tag, sender: sender, message: message, timestamp: now, count: newCount)
                logLock.unlock()
                
                AHLogMac("[\(tag)] (Deduplicated x\(newCount)) \(sender): \(message)")
                
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, !self.recentEvents.isEmpty else { return }
                    let existing = self.recentEvents[0]
                    self.recentEvents[0] = LogItem(
                        timestamp: timeStr,
                        tag: existing.tag,
                        sender: existing.sender,
                        message: existing.message,
                        count: newCount
                    )
                    self.onStateChanged?(self.statusDescription)
                }
                return
            }
        }
        
        lastLogRecord = LastLogRecord(tag: tag, sender: sender, message: message, timestamp: now, count: 1)
        logLock.unlock()
        
        let item = LogItem(timestamp: timeStr, tag: tag, sender: sender, message: message, count: 1)
        AHLogMac("[\(tag)] \(sender): \(message)")
        
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.recentEvents.insert(item, at: 0)
            if self.recentEvents.count > 50 {
                self.recentEvents.removeLast()
            }
            self.onStateChanged?(self.statusDescription)
        }
        
        if notify && isEnabled && showNotifications {
            sendNotificationBanner(title: title, subtitle: subtitle, body: message)
        }
    }
    
    // Legacy / convenience overload
    public func logEvent(_ text: String, notify: Bool = false, title: String = "AudioHandoff 🎧", subtitle: String = "") {
        logEvent(tag: "SYS", sender: "Local", message: text, notify: notify, title: title, subtitle: subtitle)
    }
    
    private func sendNotificationBanner(title: String, subtitle: String, body: String) {
        bannerLock.lock()
        let now = Date().timeIntervalSince1970
        if body == lastBannerText && (now - lastBannerTime) < 2.5 {
            bannerLock.unlock()
            return
        }
        lastBannerText = body
        lastBannerTime = now
        bannerLock.unlock()

        let content = UNMutableNotificationContent()
        content.title = title
        if !subtitle.isEmpty {
            content.subtitle = subtitle
        }
        content.body = body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                AHLogMac("[Coordinator] Notification delivery error: \(error.localizedDescription)")
                // Fallback to desktop notification via osascript
                let cleanBody = body.replacingOccurrences(of: "\"", with: "\\\"")
                let cleanTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
                let script = "display notification \"\(cleanBody)\" with title \"\(cleanTitle)\""
                let proc = Process()
                proc.launchPath = "/usr/bin/osascript"
                proc.arguments = ["-e", script]
                try? proc.run()
            }
        }
    }
    
    public func isHeadphoneManaged(address: String, name: String) -> Bool {
        return managedHeadphones.contains(address) || managedHeadphones.contains(name)
    }
    
    public func toggleManagedHeadphone(address: String, name: String) {
        let key = address.isEmpty ? name : address
        if let idx = managedHeadphones.firstIndex(of: key) {
            managedHeadphones.remove(at: idx)
            let devName = name.isEmpty ? key : name
            logEvent(tag: "PREFS", sender: "User", message: "Removed managed headphone: \(devName)", notify: false)
        } else {
            managedHeadphones.append(key)
            let devName = name.isEmpty ? key : name
            logEvent(tag: "PREFS", sender: "User", message: "Added managed headphone: \(devName)", notify: false)
        }
    }
    
    // MARK: - MediaRemoteObserverDelegate
    
    public func playbackStateDidChange(state: PlaybackState, appBundleId: String?, title: String?) {
        let app = appBundleId ?? "Media App"
        let trackStr = (title != nil && !title!.isEmpty) ? " (\(title!))" : ""
        let previousState = lastPlaybackState
        lastPlaybackState = state
        
        switch state {
        case .playing:
            currentMediaDescription = "Playing: \(app)\(trackStr)"
            if previousState != .playing {
                logEvent(tag: "PLAY", sender: "Media", message: "Playback Started: \(app)\(trackStr)", notify: false)
            }
        case .paused:
            currentMediaDescription = "Paused: \(app)\(trackStr)"
            if previousState == .playing {
                logEvent(tag: "PAUSE", sender: "Media", message: "Playback Paused/Stopped: \(app)", notify: false)
            }
        case .stopped, .idle:
            currentMediaDescription = "Idle"
            if previousState == .playing {
                logEvent(tag: "PAUSE", sender: "Media", message: "Playback Paused/Stopped: \(app)", notify: false)
            }
        }
        
        var targets = managedHeadphones
        if targets.isEmpty {
            let paired = BluetoothController.shared.pairedDevices()
            let audioKeywords = ["wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5"]
            let preferred = paired.filter { dev in
                let n = dev.name.lowercased()
                return audioKeywords.contains { n.contains($0) }
            }
            targets = preferred.isEmpty ? paired.map { $0.name } : preferred.map { $0.name }
        }
        guard isEnabled, !targets.isEmpty else { return }
        
        let connectedRaw = BluetoothController.shared.isAnyConnected(targets: targets)
        let currentlyConnected = connectedRaw.flatMap { AudioOutput.hasDevice(matching: $0.name) ? $0 : nil }
        
        // Only trigger audio request when transitioning into .playing state
        if state == .playing && previousState != .playing {
            lastPlaybackStartTime = Date().timeIntervalSince1970
            
            if currentlyConnected == nil {
                let primaryTarget = targets.first ?? ""
                let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
                let rawAddr = devInfo?.addressString ?? primaryTarget
                let targetAddr = rawAddr.replacingOccurrences(of: "-", with: ":").uppercased()
                let targetName = (devInfo?.nameOrAddress ?? devInfo?.name ?? primaryTarget).trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedTarget = resolveDeviceName(target: targetName)
                
                // Cooldown: do not spam REQUEST_AUDIO if we already sent a request for this target within 20 seconds
                let now = Date().timeIntervalSince1970
                let lastReq = lastAudioRequestTime[targetName] ?? 0
                if (now - lastReq) >= 20.0 {
                    // Takeover protection: don't steal from a playing peer unless Auto-Transfer is ON.
                    // Manual takeover (menu Connect) bypasses this via requestManualTakeover (priority 50).
                    if !autoTransferWhenPlaying {
                        let myId = MeshNetworkManager.shared.localDeviceId
                        let myName = MeshNetworkManager.shared.localDeviceName
                        let othersPlaying = otherPeersPlayingCount(excluding: [myId, myName])
                        if othersPlaying > 0 {
                            AHLogMac("[Coordinator] Suppressed REQUEST_AUDIO for \(targetName): \(othersPlaying) peer(s) playing and Auto-Transfer is OFF")
                            recordDiagnostic(decision: "BUSY", reason: "Suppressed request for \(resolvedTarget): peer playing and Auto-Transfer OFF", details: "Enable Auto-Transfer When Playing to steal")
                            onStateChanged?(statusDescription)
                            return
                        }
                    }
                    lastAudioRequestTime[targetName] = now
                    logEvent(tag: "REQUEST", sender: "Local", message: "Requesting audio for \(resolvedTarget)", notify: false)
                    MeshNetworkManager.shared.broadcast(
                        type: "REQUEST_AUDIO",
                        targetHeadphone: targetName,
                        targetAddress: targetAddr,
                        payload: HandoffPayload(playback_state: "playing", app_id: appBundleId, priority: 10, success: nil, latency_ms: nil)
                    )
                } else {
                    AHLogMac("[Coordinator] Suppressed duplicate REQUEST_AUDIO for \(targetName) (last requested \(Int(now - lastReq))s ago)")
                }
            }
        }
        
        onStateChanged?(statusDescription)
    }
    
    // MARK: - MeshNetworkDelegate
    
    public func didReceiveHandoffMessage(_ message: HandoffMessage, fromAddress: String) {
        lastMeshEventDescription = "\(message.type) from \(message.sender.name) (\(dateFormatter.string(from: Date())))"
        guard isEnabled else { return }
        
        // Update cluster peer registry from every valid mesh message
        let msgApp = message.payload?.app_id
        
        switch message.type {
        case "REQUEST_AUDIO":
            let priorHolder = activePeerHolder
            updatePeerPlaybackState(peerId: message.sender.id, peerName: message.sender.name, isPlaying: true)
            updatePeer(from: message.sender, playbackState: "playing", currentApp: msgApp, heldDeviceName: nil)
            
            let targetAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let targetName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let requestedTarget = !targetName.isEmpty ? targetName : targetAddr
            let resolvedTarget = resolveDeviceName(target: requestedTarget)
            
            AHLogMac("[Coordinator] Recv REQUEST_AUDIO from '\(message.sender.name)' for '\(requestedTarget.isEmpty ? "all" : requestedTarget)'")
            
            activePeerHolder = PeerHolderInfo(
                peerName: message.sender.name,
                deviceName: resolvedTarget,
                isPlaying: true,
                app: message.payload?.app_id,
                timestamp: Date()
            )
            
            logEvent(tag: "REQUEST", sender: message.sender.name, message: "Requested audio for \(resolvedTarget)", notify: false)
            
            // Robust fuzzy matching against connected devices on Mac
            let matchResult = BluetoothController.shared.findMatchingConnectedDevice(
                requestedName: targetName.isEmpty ? nil : targetName,
                requestedAddress: targetAddr.isEmpty ? nil : targetAddr,
                managed: managedHeadphones
            )
            
            if let (activeDev, matchReason) = matchResult {
                let now = Date().timeIntervalSince1970
                if activeDev.name == lastYieldDevice && (now - lastYieldTime) < 1.5 {
                    recordDiagnostic(decision: "IGNORED", reason: "Duplicate REQUEST_AUDIO from \(message.sender.name) within cooldown", details: "Device: \(activeDev.name)", userFacing: false)
                    return
                }
                lastYieldDevice = activeDev.name
                lastYieldTime = now

                let activeName = resolveDeviceName(target: activeDev.name)
                let requestPriority = message.payload?.priority ?? 10

                // Defend: local output is producing audio that MediaRemote cannot see
                // (e.g. AirPlay-receiver audio, or any untracked player). Yielding here
                // would steal headphones that are audibly in use — unless the user
                // explicitly summoned them via manual takeover (priority 50+).
                AHLogMac("[AudioActivity] REQUEST decision probe: isActive=\(AudioActivityMonitor.shared.isActive), lastAudioAgo=\(AudioActivityMonitor.shared.secondsSinceLastAudio?.rounded() ?? -1)s, priority=\(requestPriority)")
                if AudioActivityMonitor.shared.isActive && requestPriority < 50 {
                    MeshNetworkManager.shared.broadcast(
                        type: "AUDIO_IN_USE",
                        targetHeadphone: activeDev.name,
                        targetAddress: activeDev.address.replacingOccurrences(of: "-", with: ":").uppercased(),
                        payload: HandoffPayload(
                            playback_state: "playing",
                            app_id: "audio-output",
                            priority: nil,
                            success: false,
                            latency_ms: nil,
                            recipient_id: message.sender.id,
                            recipient_name: message.sender.name
                        )
                    )
                    AHLogMac("[Coordinator] Defending headphones: local output is actively producing audio (untracked playback, e.g. AirPlay receiver). Ignoring REQUEST_AUDIO from '\(message.sender.name)'")
                    recordDiagnostic(decision: "IN_USE", reason: "Local output busy with untracked audio (AirPlay receiver / unregistered player)", details: "Requester: \(message.sender.name)", userFacing: true)
                    logEvent(tag: "DEFEND", sender: "Local", message: "Holding \(activeName) — audio actively flowing", notify: false)
                    onStateChanged?(statusDescription)
                    return
                }

                // Takeover protection: if Mac is playing and Auto-Transfer is OFF,
                // defend instead of yielding — unless the requester explicitly
                // asked to steal (manual takeover priority 50+, phone call 100).
                let holderPlaying = (MediaRemoteObserver.shared.currentState == .playing)
                if holderPlaying && !autoTransferWhenPlaying && requestPriority < 50 {
                    MeshNetworkManager.shared.broadcast(
                        type: "AUDIO_IN_USE",
                        targetHeadphone: activeDev.name,
                        targetAddress: activeDev.address.replacingOccurrences(of: "-", with: ":").uppercased(),
                        payload: HandoffPayload(
                            playback_state: "playing",
                            app_id: MediaRemoteObserver.shared.currentApp,
                            priority: nil,
                            success: false,
                            latency_ms: nil,
                            recipient_id: message.sender.id,
                            recipient_name: message.sender.name
                        )
                    )
                    AHLogMac("[Coordinator] Defending headphones: Mac is playing and Auto-Transfer is OFF. Rejecting REQUEST_AUDIO from '\(message.sender.name)' (priority \(requestPriority))")
                    recordDiagnostic(decision: "IN_USE", reason: "Holding \(activeName) — Mac playing and Auto-Transfer OFF", details: "Requester: \(message.sender.name). Enable Auto-Transfer to allow takeover, or use manual Connect.", userFacing: true)
                    logEvent(tag: "DEFEND", sender: "Local", message: "Holding \(activeName) — Mac playing (Auto-Transfer OFF)", notify: false)
                    onStateChanged?(statusDescription)
                    return
                }

                // Only acknowledge a yield we can actually deliver. A peer may
                // have claimed these headphones since IOBluetooth last refreshed
                // its connected-device list; in that case we are not the holder
                // and must not make the requester wait for a release from us.
                if let holder = priorHolder,
                   holder.peerName != message.sender.name,
                   holder.deviceName != "Headphones",
                   !holder.deviceName.contains(":"),
                   holder.deviceName.caseInsensitiveCompare(activeName) == .orderedSame,
                   Date().timeIntervalSince(holder.timestamp) < 60,
                   clusterPeers.values.contains(where: { peer in
                       peer.name == holder.peerName && Date().timeIntervalSince(peer.lastHeard) < 30
                   }) {
                    activePeerHolder = priorHolder
                    AHLogMac("[Coordinator] Not acknowledging REQUEST_AUDIO from '\(message.sender.name)': \(holder.peerName) claimed \(holder.deviceName) recently and has not released it")
                    recordDiagnostic(decision: "IGNORED", reason: "Another peer holds \(holder.deviceName)", details: "Holder: \(holder.peerName). Requester: \(message.sender.name)", userFacing: false)
                    onStateChanged?(statusDescription)
                    return
                }

                // Tell the requester we are yielding before the Bluetooth link
                // is free. iOS/Android initiators cancel their 600ms fallback
                // and wait for the real RELEASE_AUDIO instead of racing us.
                MeshNetworkManager.shared.broadcast(
                    type: "RELEASE_ACK",
                    targetHeadphone: activeDev.name,
                    targetAddress: activeDev.address.replacingOccurrences(of: "-", with: ":").uppercased(),
                    payload: HandoffPayload(
                        playback_state: "yielding",
                        app_id: nil,
                        priority: nil,
                        success: true,
                        latency_ms: nil,
                        recipient_id: message.sender.id,
                        recipient_name: message.sender.name
                    )
                )

                // Confirmation window: defer automatic releases by 0.8s so brief
                // AirPlay receiver audio has a chance to register. Manual summons
                // (priority 50+) yield immediately.
                yieldGeneration += 1
                let generation = yieldGeneration
                let requesterId = message.sender.id
                let requesterName = message.sender.name
                let capturedDev = activeDev
                let capturedName = activeName
                let capturedReason = matchReason
                let yieldDelay: TimeInterval = requestPriority >= 50 ? 0.0 : 0.8
                DispatchQueue.main.asyncAfter(deadline: .now() + yieldDelay) { [weak self] in
                    guard let self = self else { return }
                    guard generation == self.yieldGeneration else {
                        AHLogMac("[Coordinator] Yield to '\(requesterName)' superseded (generation \(generation) != \(self.yieldGeneration)). Cancelling pending yield.")
                        return
                    }

                    // Audio started flowing during the window (e.g. AirPlay receiver) — abort automatic yield.
                    if requestPriority < 50 && AudioActivityMonitor.shared.isActive {
                        MeshNetworkManager.shared.broadcast(
                            type: "AUDIO_IN_USE",
                            targetHeadphone: capturedDev.name,
                            targetAddress: capturedDev.address.replacingOccurrences(of: "-", with: ":").uppercased(),
                            payload: HandoffPayload(
                                playback_state: "playing",
                                app_id: "audio-output",
                                priority: nil,
                                success: false,
                                latency_ms: nil,
                                recipient_id: requesterId,
                                recipient_name: requesterName
                            )
                        )
                        AHLogMac("[AudioActivity] Yield aborted: local audio became active during confirmation window")
                        self.recordDiagnostic(decision: "IN_USE", reason: "Aborted yield: local audio started during confirmation window", details: "Requester: \(requesterName)", userFacing: true)
                        self.logEvent(tag: "DEFEND", sender: "Local", message: "Holding \(capturedName) — audio actively flowing", notify: false)
                        self.onStateChanged?(self.statusDescription)
                        return
                    }

                    self.recordDiagnostic(decision: "YIELDED", reason: "Released \(capturedName) to \(requesterName) (\(capturedReason))", details: "Playback initiated on \(requesterName)")
                    self.logEvent(tag: "YIELD", sender: "Local", message: "Releasing \(capturedName) to \(requesterName)", notify: true, title: "Audio Handoff", subtitle: "")

                    // 1. Pause local media immediately
                    MediaRemoteObserver.shared.sendPauseCommand()

                    // 2. Disconnect Bluetooth device
                    BluetoothController.shared.disconnect(target: capturedDev.address) { [weak self] success in
                        guard let self = self else { return }
                        self.logEvent(tag: "RELEASE", sender: "Local", message: "Disconnected \(capturedName) for \(requesterName)", notify: false)

                        // 3. Broadcast RELEASE_AUDIO over mesh
                        let sendRelease = {
                            MeshNetworkManager.shared.broadcast(
                                type: "RELEASE_AUDIO",
                                targetHeadphone: capturedDev.name,
                                targetAddress: capturedDev.address.replacingOccurrences(of: "-", with: ":").uppercased(),
                                payload: HandoffPayload(
                                    playback_state: "paused",
                                    app_id: nil,
                                    priority: nil,
                                    success: success,
                                    latency_ms: nil,
                                    recipient_id: requesterId,
                                    recipient_name: requesterName
                                )
                            )
                        }
                        sendRelease()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            sendRelease()
                        }
                        self.onStateChanged?(self.statusDescription)
                    }
                }
            } else {
                let connected = BluetoothController.shared.connectedDevices(audioOnly: true)
                let connectedStr = connected.isEmpty ? "None" : connected.map { "\($0.name) (\($0.address))" }.joined(separator: ", ")
                let reason = "REQUEST_AUDIO from \(message.sender.name) for '\(requestedTarget.isEmpty ? "any" : requestedTarget)': target not connected on Mac"
                recordDiagnostic(decision: "IGNORED", reason: reason, details: "Connected locally: [\(connectedStr)]", userFacing: false)
                onStateChanged?(statusDescription)
            }
            
        case "AUDIO_IN_USE":
            updatePeerPlaybackState(peerId: message.sender.id, peerName: message.sender.name, isPlaying: true)
            let btAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let btName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTarget = !btName.isEmpty ? btName : btAddr
            let resolved = resolveDeviceName(target: rawTarget)
            let hasResolvedDevice = !resolved.isEmpty && resolved != "Headphones" && !resolved.contains(":")
            
            updatePeer(from: message.sender, playbackState: "playing", currentApp: msgApp, heldDeviceName: hasResolvedDevice ? resolved : nil)
            
            let statusText = hasResolvedDevice ? "Active on \(resolved)" : "Playing audio"
            logEvent(tag: "STATUS", sender: message.sender.name, message: statusText, notify: false)
            if isManualTakeoverActive(for: rawTarget) {
                AHLogMac("[Coordinator] Manual takeover blocked: '\(message.sender.name)' replied AUDIO_IN_USE for '\(resolved)' (holder actively playing)")
                logEvent(tag: "BUSY", sender: message.sender.name, message: "Still playing — pause \(message.sender.name) first, then Connect again", notify: true, title: "AudioHandoff", subtitle: "")
                recordDiagnostic(decision: "BUSY", reason: "Manual takeover refused: \(message.sender.name) is actively playing \(resolved)", details: "Pause the holder, then retry manual Connect")
                clearManualTakeover()
            } else {
                recordDiagnostic(decision: "BUSY", reason: "Takeover refused: \(message.sender.name) is actively playing \(resolved)", details: "Holder defended with AUDIO_IN_USE. Enable Auto-Transfer to steal.", userFacing: false)
            }
            
        case "RELEASE_ACK":
            updatePeerPlaybackState(peerId: message.sender.id, peerName: message.sender.name, isPlaying: false)
            updatePeer(from: message.sender, playbackState: "paused", currentApp: msgApp, heldDeviceName: nil)
            
            let ackTargetAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ackTargetName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let ackTarget = !ackTargetName.isEmpty ? ackTargetName : ackTargetAddr
            let ackResolved = resolveDeviceName(target: ackTarget)
            
            let myId = MeshNetworkManager.shared.localDeviceId
            let myName = MeshNetworkManager.shared.localDeviceName
            if let targetRecipient = message.payload?.recipient_id, !targetRecipient.isEmpty {
                let matchesId = (targetRecipient == myId)
                let matchesName = (message.payload?.recipient_name?.lowercased() == myName.lowercased())
                if !matchesId && !matchesName {
                    AHLogMac("[Coordinator] Recv RELEASE_ACK for '\(message.payload?.recipient_name ?? targetRecipient)' (not me: '\(myName)'). Ignoring.")
                    recordDiagnostic(decision: "IGNORED", reason: "RELEASE_ACK addressed to '\(message.payload?.recipient_name ?? targetRecipient)', not this Mac", userFacing: false)
                    onStateChanged?(statusDescription)
                    return
                }
            }
            
            logEvent(tag: "RELEASE", sender: message.sender.name, message: "Acknowledged release for \(ackResolved), waiting for release...", notify: false)
            AHLogMac("[Coordinator] Recv RELEASE_ACK from '\(message.sender.name)' for '\(ackResolved)': peer yielding, waiting for RELEASE_AUDIO")
            recordDiagnostic(decision: "YIELDED", reason: "Peer \(message.sender.name) yielding \(ackResolved), waiting for RELEASE_AUDIO")

            let macPlaying = isMacAudioPlaying
            let manualActive = isManualTakeoverActive(for: ackTarget)
            guard macPlaying || manualActive else {
                AHLogMac("[Coordinator] Recv RELEASE_ACK from '\(message.sender.name)', but Mac has no active audio playing and no manual takeover pending. Waiting for RELEASE_AUDIO (will ignore without manual flag).")
                onStateChanged?(statusDescription)
                return
            }
            onStateChanged?(statusDescription)
            
        case "RELEASE_AUDIO":
            // Cancel any pending yield: the peer already gave up, so a deferred
            // release scheduled from an earlier REQUEST_AUDIO must not fire.
            yieldGeneration += 1
            AHLogMac("[Coordinator] Recv RELEASE_AUDIO from '\(message.sender.name)': cancelled pending yield (generation now \(yieldGeneration))")
            updatePeerPlaybackState(peerId: message.sender.id, peerName: message.sender.name, isPlaying: false)
            updatePeer(from: message.sender, playbackState: "paused", currentApp: msgApp, heldDeviceName: nil)
            if activePeerHolder?.peerName == message.sender.name {
                activePeerHolder = nil
            }
            
            let reqTargetAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let reqTargetName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let reqTarget = !reqTargetName.isEmpty ? reqTargetName : reqTargetAddr
            let resolvedTarget = resolveDeviceName(target: reqTarget)
            
            logEvent(tag: "RELEASE", sender: message.sender.name, message: "Released audio for \(resolvedTarget)", notify: false)
            
            // If release is addressed to a specific recipient, ignore if it is not for this Mac
            let myId = MeshNetworkManager.shared.localDeviceId
            let myName = MeshNetworkManager.shared.localDeviceName
            if let targetRecipient = message.payload?.recipient_id, !targetRecipient.isEmpty {
                let matchesId = (targetRecipient == myId)
                let matchesName = (message.payload?.recipient_name?.lowercased() == myName.lowercased())
                if !matchesId && !matchesName {
                    AHLogMac("[Coordinator] Recv RELEASE_AUDIO for '\(message.payload?.recipient_name ?? targetRecipient)' (not me: '\(myName)'). Ignoring.")
                    recordDiagnostic(decision: "IGNORED", reason: "RELEASE_AUDIO addressed to '\(message.payload?.recipient_name ?? targetRecipient)', not this Mac", userFacing: false)
                    onStateChanged?(statusDescription)
                    return
                }
            }
            
            guard isMacAudioPlaying || isManualTakeoverActive(for: reqTarget) else {
                AHLogMac("[Coordinator] Recv RELEASE_AUDIO from '\(message.sender.name)', but Mac has no active audio playing and no manual takeover pending. Ignoring.")
                recordDiagnostic(decision: "STANDBY", reason: "Headphones released by \(message.sender.name), but Mac is idle (no manual takeover)")
                onStateChanged?(statusDescription)
                return
            }

            // Manual takeover consumes the window so a stale RELEASE can't retrigger later.
            let wasManual = isManualTakeoverActive(for: reqTarget)
            if wasManual {
                AHLogMac("[Coordinator] Manual takeover active for '\(reqTarget)' — honoring RELEASE_AUDIO from '\(message.sender.name)' despite idle playback state")
                clearManualTakeover()
            }
            
            var targetsToConnect = managedHeadphones
            if !reqTarget.isEmpty && !targetsToConnect.contains(reqTarget) {
                targetsToConnect.insert(reqTarget, at: 0)
            }
            if targetsToConnect.isEmpty {
                let paired = BluetoothController.shared.pairedDevices()
                let audioKeywords = ["wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5"]
                let preferred = paired.filter { dev in
                    let n = dev.name.lowercased()
                    return audioKeywords.contains { n.contains($0) }
                }
                targetsToConnect = preferred.isEmpty ? paired.map { $0.name } : preferred.map { $0.name }
            }
            
            if !targetsToConnect.isEmpty {
                logEvent(tag: "CONNECT", sender: "Local", message: "Connecting to \(resolvedTarget)...", notify: false)
                recordDiagnostic(decision: "CONNECTED", reason: "Connecting to \(resolvedTarget) following peer release from \(message.sender.name)")
                // Allow Bluetooth radio 150ms to settle after peer disconnects
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.performDirectConnection(targets: targetsToConnect, reason: "Peer Released Audio")
                }
            }
            
        case "ANNOUNCE":
            let isAnnouncePlaying = (message.payload?.playback_state == "playing")
            updatePeerPlaybackState(peerId: message.sender.id, peerName: message.sender.name, isPlaying: isAnnouncePlaying)
            updatePeer(from: message.sender, playbackState: message.payload?.playback_state ?? "idle", currentApp: msgApp, heldDeviceName: nil)
            logEvent(tag: "ANNOUNCE", sender: message.sender.name, message: "Announced presence (\(message.sender.platform))", notify: false)
            
        case "CLAIM_AUDIO":
            // Cancel any pending yield: ownership changed, so a deferred release
            // scheduled from an earlier REQUEST_AUDIO must not fire.
            yieldGeneration += 1
            let btAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let btName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTarget = !btName.isEmpty ? btName : btAddr
            let resolved = resolveDeviceName(target: rawTarget)
            let hasResolvedDevice = !resolved.isEmpty && resolved != "Headphones" && !resolved.contains(":")
            
            let claimantPlaying = (message.payload?.playback_state == "playing")
            updatePeerPlaybackState(peerId: message.sender.id, peerName: message.sender.name, isPlaying: claimantPlaying)
            updatePeer(from: message.sender, playbackState: claimantPlaying ? "playing" : "idle", currentApp: msgApp, heldDeviceName: hasResolvedDevice ? resolved : nil)
            
            peerHolders[message.sender.id] = [resolved]
            activePeerHolder = PeerHolderInfo(
                peerName: message.sender.name,
                deviceName: resolved,
                isPlaying: claimantPlaying,
                app: message.payload?.app_id,
                timestamp: Date()
            )
            
            let claimText = hasResolvedDevice
                ? "Connected to \(resolved)"
                : "Took headphone audio"
            logEvent(tag: "CLAIM", sender: message.sender.name, message: claimText, notify: false)
            recordDiagnostic(decision: "CLAIMED", reason: "\(message.sender.name) claimed ownership of \(resolved)", details: "Playback state: \(claimantPlaying ? "playing" : "idle")")
            
            // Auto-Transfer When Playing:
            // If this Mac is playing media, the claimant peer is idle,
            // no other peers on the mesh network are playing, and the toggle is enabled:
            let hasSustainedAudio = AudioActivityMonitor.shared.isSustainedActive()
            let isLocallyPlaying = isMacAudioPlaying
            let connectedRouted = BluetoothController.shared.isAnyConnected(targets: managedHeadphones)
                .map { AudioOutput.hasDevice(matching: $0.name) } ?? false
            if autoTransferWhenPlaying,
               isLocallyPlaying,
               !claimantPlaying,
               !connectedRouted {
                
                let myId = MeshNetworkManager.shared.localDeviceId
                let myName = MeshNetworkManager.shared.localDeviceName
                let otherCount = otherPeersPlayingCount(excluding: [message.sender.id, message.sender.name, myId, myName])
                
                if otherCount == 0 {
                    let sourceDesc = MediaRemoteObserver.shared.currentState == .playing ? "Local Media" : "AirPlay / Audio Flow"
                    logEvent(tag: "REQUEST", sender: "Local", message: "Auto-transferring \(resolved): only Mac is playing (\(sourceDesc))", notify: false)
                    recordDiagnostic(decision: "YIELDED", reason: "Auto-transfer requested for \(resolved): only Mac is playing (\(sourceDesc))")
                    
                    let primaryTarget = !rawTarget.isEmpty ? rawTarget : (managedHeadphones.first ?? "")
                    let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
                    let rawAddr = devInfo?.addressString ?? primaryTarget
                    let targetAddr = rawAddr.replacingOccurrences(of: "-", with: ":").uppercased()
                    let targetName = (devInfo?.nameOrAddress ?? devInfo?.name ?? primaryTarget).trimmingCharacters(in: .whitespacesAndNewlines)
                    
                    let appName = MediaRemoteObserver.shared.currentApp ?? (hasSustainedAudio ? "AirPlay Receiver" : "Media")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        MeshNetworkManager.shared.broadcast(
                            type: "REQUEST_AUDIO",
                            targetHeadphone: targetName,
                            targetAddress: targetAddr,
                            payload: HandoffPayload(
                                playback_state: "playing",
                                app_id: appName,
                                priority: 10,
                                success: nil,
                                latency_ms: nil
                            )
                        )
                    }
                } else {
                    AHLogMac("[Coordinator] Skipping auto-transfer: \(otherCount) other peer(s) are actively playing.")
                    recordDiagnostic(decision: "BUSY", reason: "Skipped auto-transfer: \(otherCount) other peer(s) are actively playing")
                }
            }
            
            onStateChanged?(statusDescription)
            
        default:
            break
        }
    }
    
    public func performDirectConnection(targets: [String], reason: String, retryCount: Int = 1) {
        guard !targets.isEmpty else { return }
        
        if let already = BluetoothController.shared.isAnyConnected(targets: targets) {
            let name = resolveDeviceName(target: already.name)
            if AudioOutput.isDefault(already.name) || AudioOutput.setDefault(matching: already.name) {
                logEvent(tag: "CLAIM", sender: "Local", message: "Already connected to \(name)", notify: false)
                activePeerHolder = nil
                clearManualTakeover()
                onStateChanged?(statusDescription)
                return
            }
            if isConnecting {
                AHLogMac("[Coordinator] performDirectConnection skipped: already connecting while recycling '\(name)'")
                return
            }
            isConnecting = true
            AHLogMac("[Coordinator] '\(already.name)' is link-only with no CoreAudio output. Recycling link before connecting.")
            BluetoothController.shared.disconnect(target: already.address) { [weak self] disconnected in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    guard let self = self else { return }
                    self.isConnecting = false
                    guard disconnected || BluetoothController.shared.isAnyConnected(targets: targets) == nil else {
                        AHLogMac("[Coordinator] Failed to drop zombie link for '\(name)'")
                        self.recordDiagnostic(decision: "ERROR", reason: "Failed to disconnect link-only \(name) for audio recovery")
                        self.clearManualTakeover()
                        self.onStateChanged?(self.statusDescription)
                        return
                    }
                    self.performDirectConnection(targets: targets, reason: "\(reason) (Recycled Link)", retryCount: retryCount)
                }
            }
            return
        }
        
        if isConnecting {
            AHLogMac("[Coordinator] performDirectConnection skipped: already connecting (reason: \(reason))")
            return
        }

        // Debug snapshot: who do we think holds the headphones?
        let connectedLocal = BluetoothController.shared.connectedDevices(audioOnly: true)
        let connectedStr = connectedLocal.isEmpty ? "None" : connectedLocal.map { "\($0.name) (\($0.address))" }.joined(separator: ", ")
        let holderStr: String = {
            if let h = activePeerHolder { return "\(h.deviceName) on \(h.peerName) playing=\(h.isPlaying)" }
            return "none tracked"
        }()
        AHLogMac("[Coordinator] Direct connect start reason='\(reason)' targets=\(targets) localConnected=[\(connectedStr)] holder=\(holderStr) manualActive=\(isManualTakeoverActive())")
        
        isConnecting = true
        let primaryTarget = targets.first ?? ""
        let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
        let displayName = resolveDeviceName(target: devInfo?.nameOrAddress ?? primaryTarget)
        
        logEvent(tag: "CONNECT", sender: "Local", message: "Connecting to \(displayName)...", notify: true, title: "AudioHandoff", subtitle: "")
        recordDiagnostic(decision: "CONNECTING", reason: "Direct BT connect to \(displayName)", details: "Reason: \(reason) | Local: [\(connectedStr)] | Holder: \(holderStr)")
        
        BluetoothController.shared.connect(target: primaryTarget, verifyAudioRoute: true) { [weak self] success in
            guard let self = self else { return }
            self.isConnecting = false
            
            if success {
                self.activePeerHolder = nil
                self.clearManualTakeover()
                self.applyConnectedDeviceVolumeIfConfigured()
                self.logEvent(tag: "CONNECT", sender: "Local", message: "Connected to \(displayName)", notify: true, title: "AudioHandoff", subtitle: "")
                self.recordDiagnostic(decision: "CONNECTED", reason: "Connected to \(displayName)", details: reason)
                MeshNetworkManager.shared.broadcast(
                    type: "CLAIM_AUDIO",
                    targetHeadphone: devInfo?.nameOrAddress ?? primaryTarget,
                    targetAddress: (devInfo?.addressString ?? primaryTarget).replacingOccurrences(of: "-", with: ":").uppercased(),
                    payload: HandoffPayload(playback_state: "connected", app_id: nil, priority: nil, success: true, latency_ms: nil)
                )
            } else if let zombie = BluetoothController.shared.isAnyConnected(targets: targets) {
                AHLogMac("[Coordinator] '\(displayName)' connected link-only with NO CoreAudio output endpoint (retries left: \(retryCount))")
                if retryCount > 0 {
                    self.isConnecting = true
                    MeshNetworkManager.shared.broadcast(
                        type: "REQUEST_AUDIO",
                        targetHeadphone: devInfo?.nameOrAddress ?? primaryTarget,
                        targetAddress: (devInfo?.addressString ?? primaryTarget).replacingOccurrences(of: "-", with: ":").uppercased(),
                        payload: HandoffPayload(playback_state: "playing", app_id: "audio-route-recovery", priority: 50, success: nil, latency_ms: nil)
                    )
                    BluetoothController.shared.disconnect(target: zombie.address) { _ in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            self.isConnecting = false
                            self.performDirectConnection(targets: targets, reason: "\(reason) (Audio Recovery)", retryCount: retryCount - 1)
                        }
                    }
                    return
                } else {
                    BluetoothController.shared.disconnect(target: zombie.address) { _ in
                        self.onStateChanged?(self.statusDescription)
                    }
                    self.logEvent(tag: "ERROR", sender: "Local", message: "\(displayName) connected without audio output — disconnected", notify: true, title: "AudioHandoff", subtitle: "")
                    self.recordDiagnostic(decision: "ERROR", reason: "\(displayName) connected without CoreAudio output", details: "Link came up without A2DP/audio endpoint after recovery; dropped zombie link.")
                    self.clearManualTakeover()
                }
            } else if retryCount > 0 {
                self.logEvent(tag: "CONNECT", sender: "Local", message: "Connect attempt 1 failed for \(displayName), retrying once in 600ms...", notify: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    self.performDirectConnection(targets: targets, reason: "\(reason) (Retry)", retryCount: retryCount - 1)
                }
            } else {
                let postConnected = BluetoothController.shared.connectedDevices(audioOnly: true)
                let postStr = postConnected.isEmpty ? "None" : postConnected.map { "\($0.name) (\($0.address))" }.joined(separator: ", ")
                let holderNow: String = {
                    if let h = self.activePeerHolder { return "\(h.deviceName) on \(h.peerName) playing=\(h.isPlaying)" }
                    return "none tracked"
                }()
                AHLogMac("[Coordinator] Direct connect FAILED for '\(displayName)'. Post-check local=[\(postStr)] holder=\(holderNow). Likely holder still holds BT link (iPhone didn't release) or headphones out of range/powered off.")
                self.logEvent(tag: "ERROR", sender: "Local", message: "Failed to connect to \(displayName) — holder may still hold it (see Diagnostics)", notify: true, title: "AudioHandoff", subtitle: "")
                self.recordDiagnostic(decision: "ERROR", reason: "Failed to connect to \(displayName)", details: "Reason: \(reason) | Local after: [\(postStr)] | Holder: \(holderNow). If holder is iPhone/iPad: check its log for [REQUEST]/[YIELD]/[RELEASE]; run ./scripts/ah_doctor.sh + ./scripts/ah_watch.sh")
                self.clearManualTakeover()
            }
            
            self.onStateChanged?(self.statusDescription)
        }
    }

    private func applyConnectedDeviceVolumeIfConfigured() {
        guard connectedDeviceVolume >= 0 else { return }
        let volume = max(0, min(100, Int(connectedDeviceVolume.rounded())))
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", "set volume output volume \(volume)"]
            try? process.run()
            process.waitUntilExit()
        }
    }
}
