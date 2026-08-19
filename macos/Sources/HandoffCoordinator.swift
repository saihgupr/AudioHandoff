import Foundation
import AppKit

public final class HandoffCoordinator: NSObject, MediaRemoteObserverDelegate, MeshNetworkDelegate {
    public static let shared = HandoffCoordinator()
    
    public var isEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "AH_Enabled")
            logEvent("Switching is now \(isEnabled ? "ENABLED" : "DISABLED")", notify: false)
            onStateChanged?(statusDescription)
        }
    }
    
    public var showDebugNotifications: Bool = true {
        didSet {
            UserDefaults.standard.set(showDebugNotifications, forKey: "AH_DebugNotifications")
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
        return "Idle (Managed: \(managedHeadphones.count) devices)"
    }
    
    private var lastPlaybackStartTime: TimeInterval = 0
    private var pendingConnectWorkItem: DispatchWorkItem?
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
        self.showDebugNotifications = UserDefaults.standard.object(forKey: "AH_DebugNotifications") as? Bool ?? true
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
    
    public func clearLog() {
        recentEvents.removeAll()
        onStateChanged?(statusDescription)
    }
    
    public func logEvent(_ text: String, notify: Bool = true, title: String = "AudioHandoff 🎧", subtitle: String = "") {
        let ts = dateFormatter.string(from: Date())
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
        
        if notify && showDebugNotifications {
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

        DispatchQueue.global(qos: .utility).async {
            let cleanTitle = title.replacingOccurrences(of: "\"", with: "\\\"")
            let cleanSubtitle = subtitle.replacingOccurrences(of: "\"", with: "\\\"")
            let cleanBody = body.replacingOccurrences(of: "\"", with: "\\\"")
            
            let script: String
            if cleanSubtitle.isEmpty {
                script = "display notification \"\(cleanBody)\" with title \"\(cleanTitle)\""
            } else {
                script = "display notification \"\(cleanBody)\" with title \"\(cleanTitle)\" subtitle \"\(cleanSubtitle)\""
            }
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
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
            logEvent("🎵 Media Playing: \(app)\(trackStr)", notify: false)
        case .paused:
            currentMediaDescription = "Paused: \(app)\(trackStr)"
            logEvent("⏸️ Media Paused: \(app)", notify: false)
        case .stopped, .idle:
            currentMediaDescription = "Idle"
            logEvent("⏹️ Media Idle", notify: false)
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
                let targetAddr = devInfo?.addressString ?? primaryTarget
                let targetName = devInfo?.nameOrAddress ?? primaryTarget
                
                logEvent("📡 Broadcasting REQUEST_AUDIO for '\(targetName)'", notify: false)
                MeshNetworkManager.shared.broadcast(
                    type: "REQUEST_AUDIO",
                    targetHeadphone: targetName,
                    targetAddress: targetAddr,
                    payload: HandoffPayload(playback_state: "playing", app_id: appBundleId, priority: 10, success: nil, latency_ms: nil)
                )
                
                // Cancel any pending fallback and schedule timeout connect after 2s
                pendingConnectWorkItem?.cancel()
                let item = DispatchWorkItem { [weak self] in
                    self?.performDirectConnection(targets: targets, reason: "Playback Fallback Timeout")
                }
                pendingConnectWorkItem = item
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
            }
        } else {
            pendingConnectWorkItem?.cancel()
            pendingConnectWorkItem = nil
        }
        
        onStateChanged?(statusDescription)
    }
    
    // MARK: - MeshNetworkDelegate
    
    public func didReceiveHandoffMessage(_ message: HandoffMessage, fromAddress: String) {
        lastMeshEventDescription = "\(message.type) from \(message.sender.name) (\(dateFormatter.string(from: Date())))"
        guard isEnabled else { return }
        
        switch message.type {
        case "REQUEST_AUDIO":
            let requestedTarget = message.target_bt?.address ?? message.target_bt?.name ?? ""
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
            
            if let activeDev = BluetoothController.shared.isAnyConnected(targets: targetsToCheck) {
                let now = Date().timeIntervalSince1970
                if activeDev.name == lastYieldDevice && (now - lastYieldTime) < 1.5 {
                    return
                }
                lastYieldDevice = activeDev.name
                lastYieldTime = now

                logEvent("🎧 Releasing \(activeDev.name) to '\(message.sender.name)'", notify: true, title: "AudioHandoff", subtitle: "")
                
                // Pause any local media on Mac
                MediaRemoteObserver.shared.sendPauseCommand()
                
                BluetoothController.shared.disconnect(target: activeDev.address) { [weak self] success in
                    guard let self = self else { return }
                    self.logEvent("🎧 Disconnected '\(activeDev.name)' (success: \(success))", notify: false)
                    
                    let sendRelease = {
                        MeshNetworkManager.shared.broadcast(
                            type: "RELEASE_AUDIO",
                            targetHeadphone: activeDev.name,
                            targetAddress: activeDev.address,
                            payload: HandoffPayload(playback_state: "paused", app_id: nil, priority: nil, success: success, latency_ms: nil)
                        )
                    }
                    sendRelease()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        sendRelease()
                    }
                    self.onStateChanged?(self.statusDescription)
                }
            }
            
        case "AUDIO_IN_USE":
            logEvent("📡 Recv AUDIO_IN_USE: '\(message.sender.name)' is playing audio. Suppressed.", notify: false)
            pendingConnectWorkItem?.cancel()
            pendingConnectWorkItem = nil
            onStateChanged?(statusDescription)
            
        case "RELEASE_AUDIO":
            guard currentMediaDescription.starts(with: "Playing") || pendingConnectWorkItem != nil else {
                AHLogMac("[Coordinator] Recv RELEASE_AUDIO from '\(message.sender.name)', but Mac is not playing media. Ignoring.")
                return
            }
            
            let reqTarget = message.target_bt?.name ?? message.target_bt?.address ?? ""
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
            
            logEvent("📡 Recv RELEASE_AUDIO from '\(message.sender.name)' for '\(reqTarget)'", notify: false)
            
            if !targetsToConnect.isEmpty {
                pendingConnectWorkItem?.cancel()
                pendingConnectWorkItem = nil
                
                // Allow Bluetooth radio 150ms to settle after peer disconnects
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                    self?.performDirectConnection(targets: targetsToConnect, reason: "Peer Released Audio")
                }
            }
            
        case "CLAIM_AUDIO":
            if let bt = message.target_bt?.address ?? message.target_bt?.name {
                peerHolders[message.sender.id] = [bt]
                logEvent("📡 Recv CLAIM_AUDIO: '\(message.sender.name)' holds '\(bt)'", notify: false)
            }
            onStateChanged?(statusDescription)
            
        default:
            break
        }
    }
    
    public func performDirectConnection(targets: [String], reason: String, retryCount: Int = 1) {
        guard !targets.isEmpty else { return }
        
        if let already = BluetoothController.shared.isAnyConnected(targets: targets) {
            logEvent("Already connected to '\(already.name)'", notify: false)
            onStateChanged?(statusDescription)
            return
        }
        
        if isConnecting {
            logEvent("Connection attempt already in progress...", notify: false)
            return
        }
        
        isConnecting = true
        let startTs = Date().timeIntervalSince1970
        let targetToConnect = targets.first!
        let devInfo = BluetoothController.shared.findDevice(target: targetToConnect)
        let displayName = devInfo?.nameOrAddress ?? devInfo?.name ?? targetToConnect
        
        logEvent("🎧 Connecting to \(displayName)", notify: true, title: "AudioHandoff", subtitle: "")
        
        BluetoothController.shared.connect(target: targetToConnect) { [weak self] success in
            guard let self = self else { return }
            self.isConnecting = false
            let elapsedMs = (Date().timeIntervalSince1970 - startTs) * 1000.0
            
            if success {
                self.logEvent("🎧 Connected to \(displayName)", notify: true, title: "AudioHandoff", subtitle: "")
                MeshNetworkManager.shared.broadcast(
                    type: "CLAIM_AUDIO",
                    targetHeadphone: displayName,
                    targetAddress: devInfo?.addressString ?? targetToConnect,
                    payload: HandoffPayload(playback_state: "connected", app_id: nil, priority: nil, success: true, latency_ms: elapsedMs)
                )
            } else if retryCount > 0 {
                self.logEvent("Retrying connection to \(displayName)...", notify: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    self.performDirectConnection(targets: targets, reason: "Retry after release", retryCount: retryCount - 1)
                }
            } else {
                self.logEvent("❌ Failed to connect to \(displayName)", notify: true, title: "AudioHandoff", subtitle: "")
            }
            self.onStateChanged?(self.statusDescription)
        }
    }
}
