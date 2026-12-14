import Foundation
import AppKit
import UserNotifications
import AudioHandoffPresentation

/// Banner copy for a user-facing notification. Kept separate from the log
/// message so log history can stay descriptive while the banner stays compact.
public struct NotificationBannerCopy {
    public let title: String
    public let subtitle: String
    public let body: String?

    public init(title: String, subtitle: String = "", body: String? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.body = body
    }

    /// Standard handoff banner: the device name as the bold line, a short
    /// action underneath, and nothing else.
    public static func handoff(device: String, action: String) -> NotificationBannerCopy {
        NotificationBannerCopy(title: device, subtitle: action)
    }
}

public final class HandoffCoordinator: NSObject, MediaRemoteObserverDelegate, MeshNetworkDelegate {
    public static let shared = HandoffCoordinator()

    // MARK: - Preferences

    public var isEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "AH_Enabled")
            logEvent(tag: "SYS", sender: "User", message: "AudioHandoff \(isEnabled ? "ENABLED" : "DISABLED")", notify: false)
            if !isEnabled {
                manualSummon = false
                cancelYieldWait()
            } else if isMacAudioPlaying {
                // Resuming mid-playback: playback started while paused, so no
                // transition fired. Claim the clock now so reconcile can take over.
                bumpClock()
            }
            broadcastState(reason: "enabled_toggled")
            reconcile()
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
            broadcastState(reason: "auto_transfer_toggled")
            reconcile()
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

    public var hiddenPeerIDs: Set<String> = [] {
        didSet {
            UserDefaults.standard.set(Array(hiddenPeerIDs), forKey: "AH_HiddenPeerIDs")
            onStateChanged?(statusDescription)
        }
    }

    public var peerAliases: [String: String] = [:] {
        didSet {
            UserDefaults.standard.set(peerAliases, forKey: "AH_PeerAliases")
            onStateChanged?(statusDescription)
        }
    }

    // MARK: - Public Models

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
        public var playbackState: String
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
        public let decision: String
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

    public func displayName(for id: String, fallback: String) -> String {
        let alias = (peerAliases[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return alias.isEmpty ? fallback : alias
    }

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
        if effectiveTargets().isEmpty {
            return "No Headphones Selected"
        }
        if let conn = localRoutedHeadphone() {
            return "Connected to \(conn.name)"
        }
        if let holder = activePeerHolder {
            let action = holder.isPlaying ? "Playing on" : "Connected to"
            return "\(action) \(holder.peerName)"
        }
        return "Idle (Managed: \(managedHeadphones.count) devices)"
    }

    // MARK: - Reconciler State

    private struct PeerRecord {
        var state: NodeState
        var lastHeard: Date
        var app: String?
        var targetName: String?
    }

    private var peerStates: [String: PeerRecord] = [:]
    private let peerFreshnessSeconds: TimeInterval = 20.0
    private static let knownPeerRetention: TimeInterval = 30 * 24 * 60 * 60

    private var localClock: Int64 = 0
    private var maxSeenClock: Int64 = 0
    private var manualSummon: Bool = false
    private var lastConnectAttemptedClock: Int64 = -1
    private var lastConnectFailureAt: Date?
    // After a failed attempt (e.g. holder had not yielded yet), retrying is
    // allowed again once this has passed instead of once per clock forever.
    private let connectRetryCooldownSeconds: TimeInterval = 15
    private var lastConnectToastClock: Int64 = -1
    private var waitingForPeerYield: Bool = false
    private var yieldWaitWork: DispatchWorkItem?
    private var userReleasedSession: Bool = false

    private var lastEffectivePlaying: Bool = false
    private var lastLocalHolding: Bool = false
    private var lastLocalBtLinked: Bool = false
    private var lastPlaybackState: PlaybackState = .idle

    private var isConnecting: Bool = false
    private var isYielding: Bool = false
    private var lastDecisionSummary: String = ""
    private var lastBusyClockWarned: Int64 = -1
    private var heartbeatTimer: Timer?

    private var lastBannerKey: String = ""
    private var lastBannerTime: TimeInterval = 0
    private let bannerLock = NSLock()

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
            self?.handlePlaybackTransitionCheck()
        }
        AudioActivityMonitor.shared.start()

        BluetoothController.shared.onConnectionStateChanged = { [weak self] in
            self?.handleLocalRouteChanged()
        }
        // IOBluetooth registration can block on first-launch permission;
        // keep it off the main thread so startup and the heartbeat proceed.
        DispatchQueue.global(qos: .utility).async {
            BluetoothController.shared.startObservingConnections()
        }

        AudioOutput.startObservingDefaultOutputChanges { [weak self] in
            self?.handleLocalRouteChanged()
        }

        lastEffectivePlaying = isMacAudioPlaying
        lastLocalHolding = (localRoutedHeadphone() != nil)
        lastLocalBtLinked = (localLinkedHeadphone() != nil)

        logEvent(tag: "SYS", sender: "Local", message: "AudioHandoff Mac companion started (reconciler v2). Managed: \(managedHeadphones.count) devices", notify: false)
        broadcastState(reason: "startup")
        startHeartbeat()
        onStateChanged?(statusDescription)
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.handlePlaybackTransitionCheck()
            self.handleLocalRouteChanged(forceBroadcast: true)
        }
        if let timer = heartbeatTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    // MARK: - Local Sensors

    public var isMacAudioPlaying: Bool {
        return MediaRemoteObserver.shared.currentState == .playing
            || AudioActivityMonitor.shared.isSustainedActive()
            || currentMediaDescription.lowercased().starts(with: "playing")
    }

    private func effectiveTargets() -> [String] {
        if !managedHeadphones.isEmpty {
            return managedHeadphones
        }
        let paired = BluetoothController.shared.pairedDevices()
        let audioKeywords = ["wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5"]
        let preferred = paired.filter { dev in
            let n = dev.name.lowercased()
            return audioKeywords.contains { n.contains($0) }
        }
        return preferred.isEmpty ? paired.map(\.name) : preferred.map(\.name)
    }

    private func localLinkedHeadphone() -> BTDeviceInfo? {
        let targets = effectiveTargets()
        guard !targets.isEmpty else { return nil }
        return BluetoothController.shared.isAnyConnected(targets: targets)
    }

    private func localRoutedHeadphone() -> BTDeviceInfo? {
        guard let linked = localLinkedHeadphone() else { return nil }
        return AudioOutput.hasDevice(matching: linked.name) ? linked : nil
    }

    private func bumpClock() {
        localClock = max(localClock, maxSeenClock) + 1
    }

    /// True when a fresh connect attempt may start: not yet tried for this
    /// clock, or the last attempt failed long enough ago to retry. Without
    /// the retry half, a holder that yields after our attempts fail leaves
    /// this device as owner forever with no connection.
    private func canAttemptConnect(now: Date = Date()) -> Bool {
        guard lastConnectAttemptedClock != localClock else { return false }
        guard let failedAt = lastConnectFailureAt else { return true }
        return now.timeIntervalSince(failedAt) >= connectRetryCooldownSeconds
    }

    private func resetClockIfCompletelyIdle() {
        let holding = (localRoutedHeadphone() != nil)
        let linked = (localLinkedHeadphone() != nil)
        let playing = isMacAudioPlaying
        if !holding && !linked && !playing && !manualSummon {
            localClock = 0
            lastConnectAttemptedClock = -1
            lastConnectFailureAt = nil
            lastConnectToastClock = -1
        }
    }

    private func handleLocalRouteChanged(forceBroadcast: Bool = false) {
        let holding = (localRoutedHeadphone() != nil)
        let linked = (localLinkedHeadphone() != nil)
        let changed = (holding != lastLocalHolding) || (linked != lastLocalBtLinked)
        lastLocalHolding = holding
        lastLocalBtLinked = linked

        resetClockIfCompletelyIdle()

        if changed {
            AHLogMac("[State] Local route changed: holding=\(holding) bt_linked=\(linked) clock=\(localClock)")
            broadcastState(reason: "route_changed")
            reconcile()
            onStateChanged?(statusDescription)
        } else if forceBroadcast {
            broadcastState(reason: "heartbeat")
            reconcile()
        }
    }

    private func handlePlaybackTransitionCheck() {
        let playing = isMacAudioPlaying
        guard playing != lastEffectivePlaying else { return }
        lastEffectivePlaying = playing

        if playing {
            userReleasedSession = false
            manualSummon = false
            // While paused, don't race the intent clock: peers would treat this
            // Mac as the playing owner and yield, but reconcile won't connect.
            if isEnabled { bumpClock() }
            let startedClock = localClock
            AHLogMac("[State] Local playback started -> clock=\(localClock)")
            broadcastState(reason: "playback_started")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self = self, self.localClock == startedClock, self.isMacAudioPlaying else { return }
                self.broadcastState(reason: "playback_started_dup")
            }
        } else {
            AHLogMac("[State] Local playback stopped (holding=\(localRoutedHeadphone() != nil))")
            resetClockIfCompletelyIdle()
            broadcastState(reason: "playback_stopped")
        }

        reconcile()
        onStateChanged?(statusDescription)
    }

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

        handlePlaybackTransitionCheck()
        onStateChanged?(statusDescription)
    }

    // MARK: - User Actions

    public func requestManualTakeover(targets: [String], reason: String = "Manual User Connect from Menu Bar") {
        guard !targets.isEmpty else {
            recordDiagnostic(decision: "ERROR", reason: "Manual takeover failed: no managed headphones", userFacing: true)
            logEvent(tag: "ERROR", sender: "Local", message: "No managed headphones to connect", notify: false)
            return
        }

        let primaryTarget = targets.first ?? ""
        let resolved = resolveDeviceName(target: primaryTarget)

        if let routed = localRoutedHeadphone(), AudioOutput.isDefault(routed.name) || AudioOutput.setDefault(matching: routed.name) {
            AHLogMac("[Summon] Already holding active audio route '\(routed.name)'")
            clearManualTakeover()
            onStateChanged?(statusDescription)
            return
        }

        userReleasedSession = false
        bumpClock()
        manualSummon = true
        lastConnectAttemptedClock = -1
        lastConnectToastClock = localClock

        logEvent(tag: "REQUEST", sender: "Local", message: "Connecting to \(resolved)...", notify: true, banner: .handoff(device: resolved, action: "Connecting"))
        recordDiagnostic(decision: "MANUAL", reason: "Manual summon for \(resolved)", details: "Reason: \(reason) | clock=\(localClock)")

        broadcastState(reason: "manual_summon")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.broadcastState(reason: "manual_summon_dup")
        }
        reconcile()
        onStateChanged?(statusDescription)
    }

    public func clearManualTakeover() {
        let wasManual = manualSummon
        manualSummon = false
        cancelYieldWait()
        if wasManual {
            resetClockIfCompletelyIdle()
            broadcastState(reason: "clear_manual")
        }
    }

    public func releaseLocalHeadphones() {
        userReleasedSession = true
        manualSummon = false
        localClock = 0
        lastConnectAttemptedClock = -1
        lastConnectToastClock = -1
        cancelYieldWait()

        guard let active = localLinkedHeadphone() else {
            broadcastState(reason: "release_none")
            onStateChanged?(statusDescription)
            return
        }
        let name = resolveDeviceName(target: active.name)
        logEvent(tag: "RELEASE", sender: "Local", message: "Disconnecting \(name)...", notify: false)
        BluetoothController.shared.disconnect(target: active.address) { [weak self] _ in
            guard let self = self else { return }
            self.handleLocalRouteChanged()
            self.broadcastState(reason: "released_local")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                self.broadcastState(reason: "released_local_dup")
            }
            self.onStateChanged?(self.statusDescription)
        }
    }

    public func summonOnPeer(id: String, name: String) {
        let targets = effectiveTargets()
        let primaryTarget = targets.first ?? ""
        let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
        let targetName = (devInfo?.nameOrAddress ?? devInfo?.name ?? primaryTarget).trimmingCharacters(in: .whitespacesAndNewlines)
        let targetAddr = (devInfo?.addressString ?? primaryTarget).replacingOccurrences(of: "-", with: ":").uppercased()

        let summonClock = max(localClock, maxSeenClock) + 1
        maxSeenClock = summonClock
        let peerDisplayName = displayName(for: id, fallback: name)
        let resolvedTarget = resolveDeviceName(target: targetName)

        let summonPayload = HandoffPayload(
            playback_state: "idle",
            app_id: "remote-summon",
            priority: 50,
            success: nil,
            latency_ms: nil,
            recipient_id: id,
            recipient_name: name,
            intent_clock: summonClock,
            manual_summon: true
        )

        if let active = localLinkedHeadphone() {
            userReleasedSession = true
            manualSummon = false
            localClock = 0
            lastConnectAttemptedClock = -1
            lastConnectToastClock = -1
            let activeName = resolveDeviceName(target: active.name)
            logEvent(tag: "YIELD", sender: "Local", message: "Releasing \(activeName) to \(peerDisplayName)...", notify: true, banner: .handoff(device: activeName, action: "Releasing to \(peerDisplayName)"))
            MediaRemoteObserver.shared.sendPauseCommand()
            MeshNetworkManager.shared.broadcast(
                type: "SUMMON",
                targetHeadphone: targetName,
                targetAddress: targetAddr,
                payload: summonPayload
            )
            BluetoothController.shared.disconnect(target: active.address) { [weak self] _ in
                guard let self = self else { return }
                self.broadcastState(reason: "yield_for_send")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    self.broadcastState(reason: "yield_for_send_dup")
                }
                self.onStateChanged?(self.statusDescription)
            }
        } else {
            logEvent(tag: "REQUEST", sender: "Local", message: "Sending \(resolvedTarget) to \(peerDisplayName)...", notify: false)
            MeshNetworkManager.shared.broadcast(
                type: "SUMMON",
                targetHeadphone: targetName,
                targetAddress: targetAddr,
                payload: summonPayload
            )
        }
    }

    // MARK: - Mesh Broadcast & Receive

    private func currentLocalNodeState() -> NodeState {
        let holding = (localRoutedHeadphone() != nil)
        let linked = (localLinkedHeadphone() != nil)
        // A paused Mac must not advertise "playing": peers yield the headphones
        // to it, but its reconciler is off, so they simply disconnect.
        let playing = (isEnabled || manualSummon) && isMacAudioPlaying
        return NodeState(
            id: MeshNetworkManager.shared.localDeviceId,
            name: MeshNetworkManager.shared.localDeviceName,
            holding: holding,
            btLinked: linked,
            playing: playing,
            intentClock: localClock,
            manualSummon: manualSummon,
            autoTransfer: autoTransferWhenPlaying
        )
    }

    private func broadcastState(reason: String) {
        let targets = effectiveTargets()
        let primaryTarget = targets.first ?? ""
        let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
        let targetName = (devInfo?.nameOrAddress ?? devInfo?.name ?? primaryTarget).trimmingCharacters(in: .whitespacesAndNewlines)
        let targetAddr = (devInfo?.addressString ?? primaryTarget).replacingOccurrences(of: "-", with: ":").uppercased()

        let node = currentLocalNodeState()
        let appName = MediaRemoteObserver.shared.currentApp ?? (AudioActivityMonitor.shared.isSustainedActive() ? "AirPlay Receiver" : nil)
        let pbStr = node.playing ? "playing" : (MediaRemoteObserver.shared.currentState == .paused ? "paused" : "idle")

        MeshNetworkManager.shared.broadcast(
            type: "STATE",
            targetHeadphone: targetName,
            targetAddress: targetAddr,
            payload: HandoffPayload(
                playback_state: pbStr,
                app_id: appName,
                priority: node.manualSummon ? 50 : 10,
                success: nil,
                latency_ms: nil,
                holding: node.holding,
                bt_linked: node.btLinked,
                intent_clock: node.intentClock,
                manual_summon: node.manualSummon,
                auto_transfer: node.autoTransfer
            )
        )
    }

    private func refreshDerivedPeerHolders(now: Date = Date()) {
        peerStates = peerStates.filter { now.timeIntervalSince($0.value.lastHeard) < peerFreshnessSeconds }
        clusterPeers = clusterPeers.filter { now.timeIntervalSince($0.value.lastHeard) < 120.0 }

        if let holderRecord = peerStates.values.first(where: { $0.state.holding }) {
            let resolved = resolveDeviceName(target: holderRecord.targetName ?? "")
            activePeerHolder = PeerHolderInfo(
                peerName: holderRecord.state.name,
                deviceName: resolved,
                isPlaying: holderRecord.state.playing,
                app: holderRecord.app,
                timestamp: holderRecord.lastHeard
            )
        } else {
            activePeerHolder = nil
        }
    }

    public func didReceiveHandoffMessage(_ message: HandoffMessage, fromAddress: String) {
        lastMeshEventDescription = "\(message.type) from \(message.sender.name) (\(dateFormatter.string(from: Date())))"
        let now = Date()
        let msgApp = message.payload?.app_id

        switch message.type {
        case "STATE", "ANNOUNCE":
            let pb = message.payload?.playback_state?.lowercased() ?? "idle"
            let peerPlaying = (pb == "playing")
            let peerHolding = message.payload?.holding ?? false
            let peerBtLinked = message.payload?.bt_linked ?? peerHolding
            let peerClock = message.payload?.intent_clock ?? 0
            let peerManual = message.payload?.manual_summon ?? false
            let peerAuto = message.payload?.auto_transfer ?? true

            if peerClock > maxSeenClock {
                maxSeenClock = peerClock
            }

            let newState = NodeState(
                id: message.sender.id,
                name: message.sender.name,
                holding: peerHolding,
                btLinked: peerBtLinked,
                playing: peerPlaying,
                intentClock: peerClock,
                manualSummon: peerManual,
                autoTransfer: peerAuto
            )

            let rawTarget = (message.target_bt?.name?.isEmpty == false ? message.target_bt?.name : message.target_bt?.address) ?? ""
            let resolved = resolveDeviceName(target: rawTarget)
            let heldName = peerHolding && !resolved.isEmpty && resolved != "Headphones" ? resolved : nil

            let prev = peerStates[message.sender.id]?.state
            let stateChanged = (prev == nil) || (prev != newState)

            peerStates[message.sender.id] = PeerRecord(
                state: newState,
                lastHeard: now,
                app: msgApp,
                targetName: rawTarget
            )

            updatePeer(
                from: message.sender,
                playbackState: pb,
                currentApp: msgApp,
                heldDeviceName: heldName
            )
            refreshDerivedPeerHolders(now: now)

            if stateChanged {
                AHLogMac("[PeerState] \(message.sender.name): holding=\(peerHolding) bt=\(peerBtLinked) playing=\(peerPlaying) clock=\(peerClock) manual=\(peerManual) auto=\(peerAuto)")
            }

            reconcile()
            onStateChanged?(statusDescription)

        case "SUMMON":
            let myId = MeshNetworkManager.shared.localDeviceId
            let myName = MeshNetworkManager.shared.localDeviceName
            let recipientId = message.payload?.recipient_id ?? ""
            let recipientName = message.payload?.recipient_name ?? ""
            let matches = (recipientId == myId) || (!recipientName.isEmpty && recipientName.caseInsensitiveCompare(myName) == .orderedSame)
            guard matches else { return }

            if let clock = message.payload?.intent_clock, clock > maxSeenClock {
                maxSeenClock = clock
            }
            let targets = effectiveTargets()
            if !targets.isEmpty {
                requestManualTakeover(targets: targets, reason: "Remote Summon from \(message.sender.name)")
            }

        default:
            break
        }
    }

    // MARK: - Desired-State Reconciler

    private func cancelYieldWait() {
        yieldWaitWork?.cancel()
        yieldWaitWork = nil
        waitingForPeerYield = false
    }

    private func reconcile() {
        let now = Date()
        refreshDerivedPeerHolders(now: now)

        guard isEnabled || manualSummon else { return }
        let targets = effectiveTargets()
        guard !targets.isEmpty else { return }

        let local = currentLocalNodeState()
        let freshPeers = peerStates.values
            .filter { now.timeIntervalSince($0.lastHeard) < peerFreshnessSeconds }
            .map(\.state)
        let allNodes = [local] + freshPeers
        let decision = HandoffEngine.resolveDesiredOwner(nodes: allNodes)

        let summary = "owner=\(decision.ownerId ?? "none") reason=\(decision.reason.rawValue) local=(hold:\(local.holding),bt:\(local.btLinked),play:\(local.playing),clk:\(local.intentClock),man:\(local.manualSummon))"
        if summary != lastDecisionSummary {
            lastDecisionSummary = summary
            AHLogMac("[Reconcile] \(summary)")
        }

        // Branch 1: Local holds or has BT link, but another node should own the headphones -> YIELD.
        if (local.holding || local.btLinked), let ownerId = decision.ownerId, ownerId != local.id {
            if !isYielding && (!isConnecting || decision.reason == .manualSummon) {
                let winnerName = freshPeers.first(where: { $0.id == ownerId })?.name ?? ownerId
                performYield(to: winnerName, reason: decision.reason)
            }
            return
        }

        // Branch 2: This Mac should own the headphones, and we don't hold the active audio route yet.
        if decision.ownerId == local.id && !local.holding {
            if userReleasedSession && !manualSummon {
                return
            }

            if let linkedPeer = freshPeers.first(where: { $0.holding }) ?? freshPeers.first(where: { $0.btLinked }) {
                if lastConnectToastClock != localClock {
                    lastConnectToastClock = localClock
                    let primaryTarget = targets.first ?? ""
                    let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
                    let targetDisplayName = resolveDeviceName(target: devInfo?.nameOrAddress ?? primaryTarget)
                    let holderName = displayName(for: linkedPeer.id, fallback: linkedPeer.name)
                    logEvent(tag: "CONNECT", sender: "Local", message: "Connecting to \(targetDisplayName) (from \(holderName))...", notify: true, banner: .handoff(device: targetDisplayName, action: "Connecting from \(holderName)"))
                }
                if !waitingForPeerYield {
                    waitingForPeerYield = true
                    armYieldWaitTimer(delay: 3.0, reason: "Peer Yield Timeout")
                }
                return
            }

            if waitingForPeerYield {
                cancelYieldWait()
                lastConnectAttemptedClock = localClock
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                    guard let self = self else { return }
                    self.performDirectConnection(targets: targets, reason: "Peer Yielded Audio")
                }
                return
            }

            if manualSummon && canAttemptConnect(now: now) {
                if yieldWaitWork == nil {
                    armYieldWaitTimer(delay: 0.3, reason: "Manual Summon")
                }
                return
            }

            if (local.playing && localClock > 0 && canAttemptConnect(now: now)) ||
               (local.btLinked && !local.holding && canAttemptConnect(now: now)) {
                lastConnectAttemptedClock = localClock
                let reason = local.btLinked ? "Link-Only Recovery" : "Playback Started"
                performDirectConnection(targets: targets, reason: reason)
            }
            return
        }

        // Branch 3: Local holds the audio route and is the desired owner.
        if decision.ownerId == local.id && local.holding {
            cancelYieldWait()
            return
        }

        // Surface defending holder feedback when auto-transfer is blocked
        if decision.reason == .holderDefending,
           let holderId = decision.ownerId,
           holderId != local.id,
           local.playing,
           localClock > 0,
           lastBusyClockWarned != localClock {
            lastBusyClockWarned = localClock
            let holderName = freshPeers.first(where: { $0.id == holderId })?.name ?? "Peer"
            recordDiagnostic(decision: "BUSY", reason: "\(holderName) is actively playing (Auto-Transfer OFF on holder)", details: "Use Manual Summon to pull anyway", userFacing: true)
        }
    }

    private func armYieldWaitTimer(delay: TimeInterval, reason: String) {
        yieldWaitWork?.cancel()
        let expectedClock = localClock
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.yieldWaitWork = nil
            self.waitingForPeerYield = false
            guard self.localRoutedHeadphone() == nil else { return }
            let targets = self.effectiveTargets()
            guard !targets.isEmpty else { return }

            let freshPeers = self.peerStates.values
                .filter { Date().timeIntervalSince($0.lastHeard) < self.peerFreshnessSeconds }
                .map(\.state)
            let decision = HandoffEngine.resolveDesiredOwner(nodes: [self.currentLocalNodeState()] + freshPeers)
            guard decision.ownerId == MeshNetworkManager.shared.localDeviceId else { return }
            guard self.localClock == expectedClock else { return }

            self.lastConnectAttemptedClock = expectedClock
            self.performDirectConnection(targets: targets, reason: reason)
        }
        yieldWaitWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func performYield(to winnerName: String, reason: OwnerReason) {
        guard let linked = localLinkedHeadphone() else { return }
        isYielding = true
        cancelYieldWait()

        let activeName = resolveDeviceName(target: linked.name)
        manualSummon = false
        localClock = 0
        lastConnectAttemptedClock = -1
        lastConnectToastClock = -1

        recordDiagnostic(decision: "YIELDED", reason: "Released \(activeName) to \(winnerName) (\(reason.rawValue))")
        logEvent(tag: "YIELD", sender: "Local", message: "Releasing \(activeName) to \(winnerName)", notify: true, banner: .handoff(device: activeName, action: "Releasing to \(winnerName)"))

        MediaRemoteObserver.shared.sendPauseCommand()

        BluetoothController.shared.disconnect(target: linked.address) { [weak self] _ in
            guard let self = self else { return }
            self.isYielding = false
            self.lastLocalHolding = false
            self.lastLocalBtLinked = (self.localLinkedHeadphone() != nil)
            self.logEvent(tag: "RELEASE", sender: "Local", message: "Disconnected \(activeName) for \(winnerName)", notify: false)
            self.broadcastState(reason: "yield_complete")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                self.broadcastState(reason: "yield_complete_dup")
            }
            self.onStateChanged?(self.statusDescription)
        }
    }

    // MARK: - Verified Direct Connect

    public func performDirectConnection(targets: [String], reason: String, retryCount: Int = 1) {
        guard !targets.isEmpty else { return }

        if let already = BluetoothController.shared.isAnyConnected(targets: targets) {
            let name = resolveDeviceName(target: already.name)
            if AudioOutput.isDefault(already.name) || AudioOutput.setDefault(matching: already.name) {
                logEvent(tag: "CLAIM", sender: "Local", message: "Already connected to \(name)", notify: false)
                activePeerHolder = nil
                manualSummon = false
                broadcastState(reason: "already_routed")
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
                        self.manualSummon = false
                        self.broadcastState(reason: "zombie_drop_failed")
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

        isConnecting = true
        let primaryTarget = targets.first ?? ""
        let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
        let displayName = resolveDeviceName(target: devInfo?.nameOrAddress ?? primaryTarget)

        let shouldNotifyConnect = (lastConnectToastClock != localClock)
        if shouldNotifyConnect {
            lastConnectToastClock = localClock
        }
        logEvent(tag: "CONNECT", sender: "Local", message: "Connecting to \(displayName)...", notify: shouldNotifyConnect, banner: .handoff(device: displayName, action: "Connecting"))
        recordDiagnostic(decision: "CONNECTING", reason: "Direct BT connect to \(displayName)", details: "Reason: \(reason)")

        BluetoothController.shared.connect(target: primaryTarget, verifyAudioRoute: true) { [weak self] success in
            guard let self = self else { return }
            self.isConnecting = false

            if success {
                self.lastConnectFailureAt = nil
                self.activePeerHolder = nil
                self.lastLocalHolding = true
                self.lastLocalBtLinked = true
                self.applyConnectedDeviceVolumeIfConfigured()
                self.logEvent(tag: "CONNECT", sender: "Local", message: "Connected to \(displayName)", notify: true, banner: .handoff(device: displayName, action: "Connected"))
                self.recordDiagnostic(decision: "CONNECTED", reason: "Connected to \(displayName)", details: reason)
                self.broadcastState(reason: "connected")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    self.broadcastState(reason: "connected_dup")
                }
            } else if let zombie = BluetoothController.shared.isAnyConnected(targets: targets) {
                AHLogMac("[Coordinator] '\(displayName)' connected link-only with NO CoreAudio output endpoint (retries left: \(retryCount))")
                if retryCount > 0 {
                    self.isConnecting = true
                    BluetoothController.shared.disconnect(target: zombie.address) { _ in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            self.isConnecting = false
                            self.performDirectConnection(targets: targets, reason: "\(reason) (Audio Recovery)", retryCount: retryCount - 1)
                        }
                    }
                    return
                } else {
                    BluetoothController.shared.disconnect(target: zombie.address) { _ in
                        self.broadcastState(reason: "zombie_dropped")
                        self.onStateChanged?(self.statusDescription)
                    }
                    self.manualSummon = false
                    self.lastConnectAttemptedClock = -1
                    self.lastConnectFailureAt = Date()
                    self.logEvent(tag: "ERROR", sender: "Local", message: "\(displayName) connected without audio output — disconnected", notify: false)
                    self.recordDiagnostic(decision: "ERROR", reason: "\(displayName) connected without CoreAudio output", details: "Link came up without A2DP/audio endpoint after recovery; dropped zombie link.")
                }
            } else if retryCount > 0 {
                self.logEvent(tag: "CONNECT", sender: "Local", message: "Connect attempt 1 failed for \(displayName), retrying once in 600ms...", notify: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    self.performDirectConnection(targets: targets, reason: "\(reason) (Retry)", retryCount: retryCount - 1)
                }
                return
            } else {
                self.manualSummon = false
                self.lastConnectAttemptedClock = -1
                self.lastConnectFailureAt = Date()
                self.broadcastState(reason: "connect_failed")
                AHLogMac("[Coordinator] Direct connect FAILED for '\(displayName)'.")
                self.logEvent(tag: "ERROR", sender: "Local", message: "Failed to connect to \(displayName)", notify: false)
                self.recordDiagnostic(decision: "ERROR", reason: "Failed to connect to \(displayName)", details: "Reason: \(reason)")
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

    // MARK: - Peer Registry & Logging Helpers

    public func updatePeer(from sender: HandoffSender, playbackState: String?, currentApp: String?, heldDeviceName: String?) {
        let now = Date()
        recordKnownPeer(sender, now: now)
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
        peer.currentApp = currentApp
        peer.heldDeviceName = heldDeviceName
        clusterPeers[sender.id] = peer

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

    public func resolveDeviceName(target: String) -> String {
        let clean = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            return managedHeadphones.first ?? "Headphones"
        }

        if let dev = BluetoothController.shared.findDevice(target: clean) {
            let name = (dev.nameOrAddress ?? dev.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty && !name.contains(":") {
                return name
            }
        }

        let cleanLower = clean.lowercased()
        for managed in managedHeadphones {
            let mLower = managed.lowercased()
            if mLower == cleanLower || mLower.contains(cleanLower) || cleanLower.contains(mLower) {
                if !managed.contains(":") {
                    return managed
                }
            }
        }

        if clean.contains(":") || clean.contains("-") || (clean.count == 12 && clean.allSatisfy({ $0.isHexDigit })) {
            return managedHeadphones.first ?? "Headphones"
        }

        return clean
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

    public func logEvent(tag: String, sender: String, message: String, notify: Bool = false, title: String = "AudioHandoff 🎧", subtitle: String = "", banner: NotificationBannerCopy? = nil) {
        let now = Date()
        let timeStr = dateFormatter.string(from: now)

        logLock.lock()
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
            let copy = banner ?? NotificationBannerCopy(title: title, subtitle: subtitle, body: message)
            sendNotificationBanner(copy)
        }
    }

    public func logEvent(_ text: String, notify: Bool = false, title: String = "AudioHandoff 🎧", subtitle: String = "", banner: NotificationBannerCopy? = nil) {
        logEvent(tag: "SYS", sender: "Local", message: text, notify: notify, title: title, subtitle: subtitle, banner: banner)
    }

    private func sendNotificationBanner(_ copy: NotificationBannerCopy) {
        let key = "\(copy.title)|\(copy.subtitle)|\(copy.body ?? "")"
        bannerLock.lock()
        let now = Date().timeIntervalSince1970
        if key == lastBannerKey && (now - lastBannerTime) < 2.5 {
            bannerLock.unlock()
            return
        }
        lastBannerKey = key
        lastBannerTime = now
        bannerLock.unlock()

        let content = UNMutableNotificationContent()
        content.title = copy.title
        if !copy.subtitle.isEmpty {
            content.subtitle = copy.subtitle
        }
        if let body = copy.body, !body.isEmpty {
            content.body = body
        }
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                AHLogMac("[Coordinator] Notification delivery error: \(error.localizedDescription)")
                let fallbackBody = copy.body.flatMap { $0.isEmpty ? nil : $0 } ?? copy.title
                let cleanBody = fallbackBody.replacingOccurrences(of: "\"", with: "\\\"")
                let cleanTitle = copy.title.replacingOccurrences(of: "\"", with: "\\\"")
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
}
