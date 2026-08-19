import Foundation

public final class HandoffCoordinator: NSObject, MediaRemoteObserverDelegate, MeshNetworkDelegate {
    public static let shared = HandoffCoordinator()
    
    public var isEnabled: Bool = true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "AH_Enabled")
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
    
    // Live cache of which peer holds which device: [DeviceID: [ConnectedAddresses]]
    private var peerHolders: [String: [String]] = [:]
    
    private override init() {
        super.init()
        self.isEnabled = UserDefaults.standard.object(forKey: "AH_Enabled") as? Bool ?? true
        self.managedHeadphones = UserDefaults.standard.stringArray(forKey: "AH_ManagedHeadphones") ?? []
    }
    
    public func start() {
        MediaRemoteObserver.shared.delegate = self
        MediaRemoteObserver.shared.start()
        
        MeshNetworkManager.shared.delegate = self
        MeshNetworkManager.shared.start()
        
        print("[Coordinator] Started. Managed Headphones: \(managedHeadphones)")
        onStateChanged?(statusDescription)
    }
    
    public func isHeadphoneManaged(address: String, name: String) -> Bool {
        return managedHeadphones.contains(address) || managedHeadphones.contains(name)
    }
    
    public func toggleManagedHeadphone(address: String, name: String) {
        let key = address.isEmpty ? name : address
        if let idx = managedHeadphones.firstIndex(of: key) {
            managedHeadphones.remove(at: idx)
        } else {
            managedHeadphones.append(key)
        }
    }
    
    // MARK: - MediaRemoteObserverDelegate
    
    public func playbackStateDidChange(state: PlaybackState, appBundleId: String?, title: String?) {
        var targets = managedHeadphones
        if targets.isEmpty {
            targets = BluetoothController.shared.pairedDevices().map { $0.name }
        }
        guard isEnabled, !targets.isEmpty else { return }
        
        let currentlyConnected = BluetoothController.shared.isAnyConnected(targets: targets)
        
        if state == .playing {
            print("[Coordinator] Local playback started. Already connected to target? \(currentlyConnected?.name ?? "None")")
            lastPlaybackStartTime = Date().timeIntervalSince1970
            
            if currentlyConnected == nil && !isConnecting {
                // Check if any remote peer is known to hold one of our managed headphones
                let peerHolding = peerHolders.values.flatMap { $0 }.first(where: { targets.contains($0) })
                
                // Broadcast request to other nodes to release audio
                for target in targets {
                    MeshNetworkManager.shared.broadcast(
                        type: "REQUEST_AUDIO",
                        targetHeadphone: target,
                        targetAddress: target,
                        payload: HandoffPayload(playback_state: "playing", app_id: appBundleId, priority: 10, success: nil, latency_ms: nil)
                    )
                }
                
                pendingConnectWorkItem?.cancel()
                
                if peerHolding != nil {
                    // A peer has it connected: wait a moment (250ms) for release
                    print("[Coordinator] Peer currently holds target. Waiting for peer release handshake...")
                    let item = DispatchWorkItem { [weak self] in
                        self?.performDirectConnection(targets: targets, reason: "Peer Release Timeout / Direct Hijack")
                    }
                    pendingConnectWorkItem = item
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
                } else {
                    // No peer is known to hold it: Direct connect immediately (headphones idle / turned on)!
                    print("[Coordinator] No peer holds target. Attempting immediate direct connect...")
                    performDirectConnection(targets: targets, reason: "Immediate Direct Connect (Idle Headphone)")
                }
            }
        } else {
            print("[Coordinator] Local playback is \(state.rawValue)")
            pendingConnectWorkItem?.cancel()
        }
    }
    
    // MARK: - MeshNetworkDelegate
    
    public func didReceiveHandoffMessage(_ message: HandoffMessage, fromAddress: String) {
        guard isEnabled else { return }
        
        switch message.type {
        case "REQUEST_AUDIO":
            let requestedTarget = message.target_bt?.address ?? message.target_bt?.name ?? ""
            
            // Check if we currently have this device (or any of our managed devices) connected
            let targetsToCheck = requestedTarget.isEmpty ? managedHeadphones : [requestedTarget]
            if let activeDev = BluetoothController.shared.isAnyConnected(targets: targetsToCheck) {
                // If we are currently actively playing audio, DO NOT disconnect!
                if MediaRemoteObserver.shared.currentState == .playing {
                    print("[Coordinator] Remote '\(message.sender.name)' requested audio, but Mac is actively PLAYING. Denying takeover.")
                    MeshNetworkManager.shared.broadcast(
                        type: "AUDIO_IN_USE",
                        targetHeadphone: activeDev.name,
                        targetAddress: activeDev.address,
                        payload: HandoffPayload(playback_state: "playing", app_id: nil, priority: nil, success: false, latency_ms: nil)
                    )
                    return
                }
                
                print("[Coordinator] Remote device '\(message.sender.name)' requested audio (Mac is paused/idle). Yielding \(activeDev.name)...")
                
                BluetoothController.shared.disconnect(target: activeDev.address) { [weak self] success in
                    guard let self = self else { return }
                    MeshNetworkManager.shared.broadcast(
                        type: "RELEASE_AUDIO",
                        targetHeadphone: activeDev.name,
                        targetAddress: activeDev.address,
                        payload: HandoffPayload(playback_state: "paused", app_id: nil, priority: nil, success: success, latency_ms: nil)
                    )
                    self.onStateChanged?(self.statusDescription)
                }
            }
            
        case "AUDIO_IN_USE":
            print("[Coordinator] Remote device '\(message.sender.name)' is actively playing audio. Suppressing connection attempt.")
            pendingConnectWorkItem?.cancel()
            pendingConnectWorkItem = nil
            onStateChanged?(statusDescription)
            
        case "RELEASE_AUDIO":
            let isLocalPlaying = (MediaRemoteObserver.shared.currentState == .playing)
            let reqTarget = message.target_bt?.name ?? message.target_bt?.address ?? ""
            var targetsToConnect = managedHeadphones
            if !reqTarget.isEmpty && !targetsToConnect.contains(reqTarget) {
                targetsToConnect.insert(reqTarget, at: 0)
            }
            if targetsToConnect.isEmpty {
                // Fallback to all paired audio devices
                targetsToConnect = BluetoothController.shared.pairedDevices().map { $0.name }
            }
            
            if !targetsToConnect.isEmpty && (pendingConnectWorkItem != nil || isLocalPlaying) {
                print("[Coordinator] Remote node yielded audio. Connecting to \(targetsToConnect.first!) immediately! (isLocalPlaying: \(isLocalPlaying))")
                pendingConnectWorkItem?.cancel()
                pendingConnectWorkItem = nil
                performDirectConnection(targets: targetsToConnect, reason: "Peer Released Audio")
            }
            
        case "CLAIM_AUDIO":
            if let bt = message.target_bt?.address ?? message.target_bt?.name {
                peerHolders[message.sender.id] = [bt]
            }
            onStateChanged?(statusDescription)
            
        default:
            break
        }
    }
    
    private func performDirectConnection(targets: [String], reason: String) {
        guard !isConnecting, !targets.isEmpty else { return }
        
        if let already = BluetoothController.shared.isAnyConnected(targets: targets) {
            print("[Coordinator] Already connected to \(already.name)")
            onStateChanged?(statusDescription)
            return
        }
        
        isConnecting = true
        let startTs = Date().timeIntervalSince1970
        let targetToConnect = targets.first!
        print("[Coordinator] Connecting to \(targetToConnect) (Reason: \(reason))...")
        
        BluetoothController.shared.connect(target: targetToConnect) { [weak self] success in
            guard let self = self else { return }
            self.isConnecting = false
            let elapsedMs = (Date().timeIntervalSince1970 - startTs) * 1000.0
            
            if success {
                print("[Coordinator] Connected to \(targetToConnect) in \(Int(elapsedMs))ms!")
                MeshNetworkManager.shared.broadcast(
                    type: "CLAIM_AUDIO",
                    targetHeadphone: targetToConnect,
                    targetAddress: targetToConnect,
                    payload: HandoffPayload(playback_state: "connected", app_id: nil, priority: nil, success: true, latency_ms: elapsedMs)
                )
            } else {
                print("[Coordinator] Direct connect failed to \(targetToConnect)")
            }
            self.onStateChanged?(self.statusDescription)
        }
    }
}
