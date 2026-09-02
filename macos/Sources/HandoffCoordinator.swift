import Foundation
import AppKit
import UserNotifications

public final class HandoffCoordinator: NSObject, MediaRemoteObserverDelegate, MeshNetworkDelegate {
    public static let shared = HandoffCoordinator()
    
    public var isEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "AH_Enabled")
            logEvent("Switching is now \(isEnabled ? "ENABLED" : "DISABLED")", notify: false)
            onStateChanged?(statusDescription)
        }
    }
    
    public var showNotifications: Bool = true {
        didSet {
            UserDefaults.standard.set(showNotifications, forKey: "AH_ShowNotifications")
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
    
    public struct PeerHolderInfo: Equatable {
        public let peerName: String
        public let deviceName: String
        public let isPlaying: Bool
        public let app: String?
        public let timestamp: Date
    }
    
    public private(set) var activePeerHolder: PeerHolderInfo? = nil
    public private(set) var recentEvents: [String] = []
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
    private var isConnecting = false
    private var lastYieldDevice: String = ""
    private var lastYieldTime: TimeInterval = 0
    private var lastBannerText: String = ""
    private var lastBannerTime: TimeInterval = 0
    private let bannerLock = NSLock()
    
    // Live cache of which peer holds which device: [DeviceID: [ConnectedAddresses]]
    private var peerHolders: [String: [String]] = [:]
    private let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()
    
    private override init() {
        super.init()
        self.isEnabled = UserDefaults.standard.object(forKey: "AH_Enabled") as? Bool ?? true
        self.showNotifications = UserDefaults.standard.object(forKey: "AH_ShowNotifications") as? Bool ?? true
        self.managedHeadphones = UserDefaults.standard.stringArray(forKey: "AH_ManagedHeadphones") ?? []
        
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
        
        logEvent("AudioHandoff Mac companion started. Managed: \(managedHeadphones.count) devices", notify: false)
        onStateChanged?(statusDescription)
    }
    
    private struct LogEntry {
        var text: String
        var timestamp: Date
        var count: Int
    }
    private var lastLogEntry: LogEntry?
    private let logLock = NSLock()
    
    public func clearLog() {
        logLock.lock()
        lastLogEntry = nil
        logLock.unlock()
        recentEvents.removeAll()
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
    
    public func logEvent(_ text: String, notify: Bool = false, title: String = "AudioHandoff 🎧", subtitle: String = "") {
        let now = Date()
        
        logLock.lock()
        // Deduplication window: 4.0 seconds for exact text or repeated occurrences
        if let last = lastLogEntry, (now.timeIntervalSince(last.timestamp)) < 4.0 {
            if last.text == text {
                // Update count and modify the top item in recentEvents
                let newCount = last.count + 1
                lastLogEntry = LogEntry(text: text, timestamp: now, count: newCount)
                logLock.unlock()
                
                AHLogMac("[Coordinator] (Deduplicated x\(newCount)) \(text)")
                
                DispatchQueue.main.async { [weak self] in
                    guard let self = self, !self.recentEvents.isEmpty else { return }
                    let ts = self.dateFormatter.string(from: now)
                    self.recentEvents[0] = "[\(ts)] \(text) (x\(newCount))"
                    self.onStateChanged?(self.statusDescription)
                }
                return
            }
        }
        
        lastLogEntry = LogEntry(text: text, timestamp: now, count: 1)
        logLock.unlock()
        
        let ts = dateFormatter.string(from: now)
        let formatted = "[\(ts)] \(text)"
        AHLogMac("[Coordinator] \(formatted)")
        
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.recentEvents.insert(formatted, at: 0)
            if self.recentEvents.count > 25 {
                self.recentEvents.removeLast()
            }
            self.onStateChanged?(self.statusDescription)
        }
        
        if notify && isEnabled && showNotifications {
            sendNotificationBanner(title: title, subtitle: subtitle, body: text)
        }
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
            logEvent("Removed managed device: \(name.isEmpty ? key : name)", notify: false)
        } else {
            managedHeadphones.append(key)
            logEvent("Added managed device: \(name.isEmpty ? key : name)", notify: false)
        }
    }
    
    // MARK: - MediaRemoteObserverDelegate
    
    public func playbackStateDidChange(state: PlaybackState, appBundleId: String?, title: String?) {
        let app = appBundleId ?? "Media App"
        let trackStr = (title != nil && !title!.isEmpty) ? " - \(title!)" : ""
        
        switch state {
        case .playing:
            currentMediaDescription = "Playing: \(app)\(trackStr)"
            logEvent("Playing audio in \(app)", notify: false)
        case .paused:
            currentMediaDescription = "Paused: \(app)\(trackStr)"
            logEvent("Paused audio in \(app)", notify: false)
        case .stopped, .idle:
            currentMediaDescription = "Idle"
            logEvent("Media idle", notify: false)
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
        
        let currentlyConnected = BluetoothController.shared.isAnyConnected(targets: targets)
        
        if state == .playing {
            lastPlaybackStartTime = Date().timeIntervalSince1970
            
            if currentlyConnected == nil {
                let primaryTarget = targets.first ?? ""
                let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
                let rawAddr = devInfo?.addressString ?? primaryTarget
                let targetAddr = rawAddr.replacingOccurrences(of: "-", with: ":").uppercased()
                let targetName = (devInfo?.nameOrAddress ?? devInfo?.name ?? primaryTarget).trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedTarget = resolveDeviceName(target: targetName)
                
                logEvent("Requested audio for \(resolvedTarget)", notify: false)
                MeshNetworkManager.shared.broadcast(
                    type: "REQUEST_AUDIO",
                    targetHeadphone: targetName,
                    targetAddress: targetAddr,
                    payload: HandoffPayload(playback_state: "playing", app_id: appBundleId, priority: 10, success: nil, latency_ms: nil)
                )
            }
        }
        
        onStateChanged?(statusDescription)
    }
    
    // MARK: - MeshNetworkDelegate
    
    public func didReceiveHandoffMessage(_ message: HandoffMessage, fromAddress: String) {
        lastMeshEventDescription = "\(message.type) from \(message.sender.name) (\(dateFormatter.string(from: Date())))"
        guard isEnabled else { return }
        
        switch message.type {
        case "REQUEST_AUDIO":
            let targetAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let targetName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let requestedTarget = !targetName.isEmpty ? targetName : targetAddr
            let resolvedTarget = resolveDeviceName(target: requestedTarget)
            
            let targetsToCheck: [String]
            if !requestedTarget.isEmpty {
                targetsToCheck = [requestedTarget]
            } else if !managedHeadphones.isEmpty {
                targetsToCheck = managedHeadphones
            } else {
                let paired = BluetoothController.shared.pairedDevices()
                let audioKeywords = ["wh-", "wf-", "airpods", "bose", "qc", "buds", "headphone", "quietcomfort", "sony", "beats", "xm3", "xm4", "xm5"]
                let preferred = paired.filter { dev in
                    let n = dev.name.lowercased()
                    return audioKeywords.contains { n.contains($0) }
                }
                targetsToCheck = preferred.isEmpty ? paired.map { $0.name } : preferred.map { $0.name }
            }
            
            AHLogMac("[Coordinator] Recv REQUEST_AUDIO from '\(message.sender.name)' for '\(requestedTarget.isEmpty ? "all" : requestedTarget)'")
            
            activePeerHolder = PeerHolderInfo(
                peerName: message.sender.name,
                deviceName: resolvedTarget,
                isPlaying: true,
                app: message.payload?.app_id,
                timestamp: Date()
            )
            
            logEvent("\(message.sender.name) requested audio for \(resolvedTarget)", notify: false)
            
            if let activeDev = BluetoothController.shared.isAnyConnected(targets: targetsToCheck) {
                let now = Date().timeIntervalSince1970
                if activeDev.name == lastYieldDevice && (now - lastYieldTime) < 1.5 {
                    return
                }
                lastYieldDevice = activeDev.name
                lastYieldTime = now

                let activeName = resolveDeviceName(target: activeDev.name)
                logEvent("Releasing \(activeName) to \(message.sender.name)", notify: true, title: "AudioHandoff", subtitle: "")
                
                // Pause any local media on Mac
                MediaRemoteObserver.shared.sendPauseCommand()
                
                let requesterId = message.sender.id
                let requesterName = message.sender.name
                
                BluetoothController.shared.disconnect(target: activeDev.address) { [weak self] success in
                    guard let self = self else { return }
                    self.logEvent("Disconnected for \(message.sender.name)", notify: false)
                    
                    let sendRelease = {
                        MeshNetworkManager.shared.broadcast(
                            type: "RELEASE_AUDIO",
                            targetHeadphone: activeDev.name,
                            targetAddress: activeDev.address.replacingOccurrences(of: "-", with: ":").uppercased(),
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
            } else {
                onStateChanged?(statusDescription)
            }
            
        case "AUDIO_IN_USE":
            let btAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let btName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTarget = !btName.isEmpty ? btName : btAddr
            let resolved = resolveDeviceName(target: rawTarget)
            let hasResolvedDevice = !resolved.isEmpty && resolved != "Headphones" && !resolved.contains(":")
            
            let statusText = hasResolvedDevice ? "Active on \(resolved)" : "Playing audio"
            logEvent("\(message.sender.name): \(statusText)", notify: false)
            
        case "RELEASE_AUDIO":
            if activePeerHolder?.peerName == message.sender.name {
                activePeerHolder = nil
            }
            
            let reqTargetAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let reqTargetName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let reqTarget = !reqTargetName.isEmpty ? reqTargetName : reqTargetAddr
            let resolvedTarget = resolveDeviceName(target: reqTarget)
            
            logEvent("\(message.sender.name) released audio for \(resolvedTarget)", notify: false)
            
            // If release is addressed to a specific recipient, ignore if it is not for this Mac
            let myId = MeshNetworkManager.shared.localDeviceId
            let myName = MeshNetworkManager.shared.localDeviceName
            if let targetRecipient = message.payload?.recipient_id, !targetRecipient.isEmpty {
                let matchesId = (targetRecipient == myId)
                let matchesName = (message.payload?.recipient_name?.lowercased() == myName.lowercased())
                if !matchesId && !matchesName {
                    AHLogMac("[Coordinator] Recv RELEASE_AUDIO for '\(message.payload?.recipient_name ?? targetRecipient)' (not me: '\(myName)'). Ignoring.")
                    onStateChanged?(statusDescription)
                    return
                }
            }
            
            guard MediaRemoteObserver.shared.currentState == .playing || currentMediaDescription.lowercased().starts(with: "playing") else {
                AHLogMac("[Coordinator] Recv RELEASE_AUDIO from '\(message.sender.name)', but Mac is not playing media. Ignoring.")
                onStateChanged?(statusDescription)
                return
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
                // Allow Bluetooth radio 150ms to settle after peer disconnects
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.performDirectConnection(targets: targetsToConnect, reason: "Peer Released Audio")
                }
            }
            
        case "CLAIM_AUDIO":
            let btAddr = (message.target_bt?.address ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let btName = (message.target_bt?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTarget = !btName.isEmpty ? btName : btAddr
            let resolved = resolveDeviceName(target: rawTarget)
            let hasResolvedDevice = !resolved.isEmpty && resolved != "Headphones" && !resolved.contains(":")
            
            peerHolders[message.sender.id] = [resolved]
            activePeerHolder = PeerHolderInfo(
                peerName: message.sender.name,
                deviceName: resolved,
                isPlaying: message.payload?.playback_state == "playing",
                app: message.payload?.app_id,
                timestamp: Date()
            )
            
            let claimText = hasResolvedDevice
                ? "\(message.sender.name) connected to \(resolved)"
                : "\(message.sender.name) took headphone audio"
            logEvent(claimText, notify: false)
            onStateChanged?(statusDescription)
            
        default:
            break
        }
    }
    
    public func performDirectConnection(targets: [String], reason: String, retryCount: Int = 1) {
        guard !targets.isEmpty else { return }
        
        if let already = BluetoothController.shared.isAnyConnected(targets: targets) {
            let name = resolveDeviceName(target: already.name)
            logEvent("Already connected to \(name)", notify: false)
            activePeerHolder = nil
            onStateChanged?(statusDescription)
            return
        }
        
        if isConnecting {
            return
        }
        
        isConnecting = true
        let primaryTarget = targets.first ?? ""
        let devInfo = BluetoothController.shared.findDevice(target: primaryTarget)
        let displayName = resolveDeviceName(target: devInfo?.nameOrAddress ?? primaryTarget)
        
        logEvent("Connecting to \(displayName)", notify: true, title: "AudioHandoff", subtitle: "")
        
        BluetoothController.shared.connect(target: primaryTarget) { [weak self] success in
            guard let self = self else { return }
            self.isConnecting = false
            
            if success {
                self.activePeerHolder = nil
                self.logEvent("Connected to \(displayName)", notify: true, title: "AudioHandoff", subtitle: "")
                MeshNetworkManager.shared.broadcast(
                    type: "CLAIM_AUDIO",
                    targetHeadphone: devInfo?.nameOrAddress ?? primaryTarget,
                    targetAddress: (devInfo?.addressString ?? primaryTarget).replacingOccurrences(of: "-", with: ":").uppercased(),
                    payload: HandoffPayload(playback_state: "connected", app_id: nil, priority: nil, success: true, latency_ms: nil)
                )
            } else if retryCount > 0 {
                self.logEvent("Connect attempt 1 failed for \(displayName), retrying once in 600ms...", notify: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    self.performDirectConnection(targets: targets, reason: "\(reason) (Retry)", retryCount: retryCount - 1)
                }
            } else {
                self.logEvent("Failed to connect to \(displayName)", notify: true, title: "AudioHandoff", subtitle: "")
            }
            
            self.onStateChanged?(self.statusDescription)
        }
    }
}
