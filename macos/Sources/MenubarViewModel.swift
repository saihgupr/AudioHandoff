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

public final class MenubarViewModel: ObservableObject {
    public static let shared = MenubarViewModel()
    
    @Published public var isEnabled: Bool = true
    @Published public var showNotifications: Bool = true
    @Published public var autoTransferWhenPlaying: Bool = true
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
        self.clusterPeers = coord.clusterPeers.values
            .filter { now.timeIntervalSince($0.lastHeard) < 60.0 }
            .sorted(by: { $0.lastHeard > $1.lastHeard })
        
        let connectedAudio = BluetoothController.shared.connectedDevices(audioOnly: true)
        self.localConnectedHeadphone = connectedAudio.first
        
        let paired = BluetoothController.shared.pairedDevices()
        self.devices = paired.map { dev in
            let isManaged = coord.isHeadphoneManaged(address: dev.address, name: dev.name)
            
            let peerName: String? = {
                guard let holder = coord.activePeerHolder else { return nil }
                let hDev = holder.deviceName.lowercased()
                let dName = dev.name.lowercased()
                let dAddr = dev.address.lowercased()
                if hDev.contains(dName) || dName.contains(hDev) || hDev == dAddr {
                    return holder.peerName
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
