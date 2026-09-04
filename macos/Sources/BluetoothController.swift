import Foundation
import IOBluetooth

public struct BTDeviceInfo: Codable {
    public let name: String
    public let address: String
    public let isConnected: Bool
}

public final class BluetoothController: NSObject {
    public static let shared = BluetoothController()
    
    private let blueutilPath: String?
    
    private override init() {
        if FileManager.default.fileExists(atPath: "/opt/homebrew/bin/blueutil") {
            self.blueutilPath = "/opt/homebrew/bin/blueutil"
        } else if FileManager.default.fileExists(atPath: "/usr/local/bin/blueutil") {
            self.blueutilPath = "/usr/local/bin/blueutil"
        } else {
            self.blueutilPath = nil
        }
        super.init()
    }
    
    /// Safely fetches paired IOBluetoothDevices without deadlocking on the main queue during coordinator initialization
    private func safePairedIOBluetoothDevices() -> [IOBluetoothDevice] {
        if Thread.isMainThread {
            var fetched: [IOBluetoothDevice]?
            let sem = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                fetched = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]
                sem.signal()
            }
            let deadline = Date().addingTimeInterval(2.0)
            while sem.wait(timeout: .now() + .milliseconds(10)) == .timedOut {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
                if Date() > deadline { break }
            }
            return fetched ?? []
        } else {
            return (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        }
    }
    
    /// Returns all paired Bluetooth devices, filtering to audio output devices and deduplicating
    public func pairedDevices(audioOnly: Bool = true) -> [BTDeviceInfo] {
        let list = safePairedIOBluetoothDevices()
        guard !list.isEmpty else {
            return []
        }
        
        var seenAddresses = Set<String>()
        var result: [BTDeviceInfo] = []
        
        for dev in list {
            let rawAddress = (dev.addressString ?? "").replacingOccurrences(of: "-", with: ":").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawAddress.isEmpty else { continue }
            
            let name = (dev.nameOrAddress ?? dev.name ?? "Unknown Device").trimmingCharacters(in: .whitespacesAndNewlines)
            let lowerName = name.lowercased()
            
            // Deduplicate by normalized address
            let normAddr = rawAddress.lowercased().replacingOccurrences(of: ":", with: "")
            if seenAddresses.contains(normAddr) {
                continue
            }
            seenAddresses.insert(normAddr)
            
            if audioOnly {
                let majorClass = Int(dev.deviceClassMajor)
                // Exclude explicit non-audio peripherals (mice, keyboards, trackpads, watches, phones, computers)
                let nonAudioKeywords = [
                    "mouse", "trackpad", "keyboard", "watch", "apple watch", "pencil",
                    "iphone", "ipad", "macbook", "imac", "mac mini", "mac studio", "mac pro", "remote", "magic mouse", "magic trackpad"
                ]
                let hasNonAudioName = nonAudioKeywords.contains { lowerName.contains($0) }
                if hasNonAudioName {
                    continue
                }
                
                let isNonAudioClass = (majorClass == 5 || majorClass == 2 || majorClass == 1 || majorClass == 7)
                let audioKeywords = [
                    "airpod", "buds", "headphone", "earphone", "quietcomfort", "qc",
                    "wh-", "wf-", "wi-", "bose", "sony", "beats", "jabra", "sennheiser",
                    "shure", "anker", "soundcore", "soundlink", "speaker", "audio",
                    "hifi", "tb450", "em9", "earbuds", "wireless stereo", "headset", "dongle", "sound", "bt", "dac", "jbl", "tozo", "edifier"
                ]
                let hasAudioName = audioKeywords.contains { lowerName.contains($0) }
                
                if isNonAudioClass && !hasAudioName {
                    continue
                }
            }
            
            result.append(BTDeviceInfo(
                name: name,
                address: rawAddress,
                isConnected: dev.isConnected()
            ))
        }
        
        return result
    }
    
    /// Returns list of currently connected devices matching the whitelist
    public func connectedWhitelistedDevices(whitelist: [String]) -> [BTDeviceInfo] {
        return pairedDevices(audioOnly: false).filter { dev in
            dev.isConnected && (whitelist.contains(dev.address) || whitelist.contains(dev.name))
        }
    }
    
    /// Check if a specific device or any whitelisted device is connected
    public func isAnyConnected(targets: [String]) -> BTDeviceInfo? {
        let paired = pairedDevices()
        for target in targets {
            let clean = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let cleanNoPunct = clean.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
            if let found = paired.first(where: {
                let addr = ($0.address).lowercased().replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
                let name = ($0.name).lowercased()
                return ($0.isConnected && (addr == cleanNoPunct || name == clean || name.contains(clean) || clean.contains(name)))
            }) {
                return found
            }
        }
        return nil
    }
    
    /// Connects to a device by MAC address or name
    public func connect(target: String, completion: ((Bool) -> Void)? = nil) {
        guard let dev = findDevice(target: target) else {
            AHLogMac("[BT] Device not found: \(target)")
            completion?(false)
            return
        }
        
        let addr = dev.addressString ?? target
        let name = dev.nameOrAddress ?? target
        AHLogMac("[BT] Connecting to \(name) (\(addr)) ...")
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if let blueutil = self?.blueutilPath {
                let p = Process()
                p.launchPath = blueutil
                p.arguments = ["--connect", addr]
                try? p.run()
                p.waitUntilExit()
            }
            
            // If not connected yet, try IOBluetooth openConnection
            if !dev.isConnected() {
                _ = dev.openConnection()
                Thread.sleep(forTimeInterval: 0.5)
            }
            
            let success = dev.isConnected()
            
            DispatchQueue.main.async {
                AHLogMac("[BT] Connect result for \(target): \(success) (isConnected: \(dev.isConnected()))")
                completion?(success)
            }
        }
    }
    
    /// Disconnects from a device by MAC address or name
    public func disconnect(target: String, completion: ((Bool) -> Void)? = nil) {
        guard let dev = findDevice(target: target) else {
            AHLogMac("[BT] Disconnect: device not found: \(target)")
            completion?(false)
            return
        }
        
        let addr = (dev.addressString ?? "").replacingOccurrences(of: "-", with: ":")
        AHLogMac("[BT] Disconnecting from \(dev.nameOrAddress ?? target) (\(addr)) ...")
        
        // 1. Instantly sever connection via IOBluetooth (takes ~20ms)
        _ = dev.closeConnection()
        
        // 2. Also ensure blueutil cleans up state in background asynchronously
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if let blueutil = self?.blueutilPath {
                let p = Process()
                p.launchPath = blueutil
                p.arguments = ["--disconnect", addr]
                try? p.run()
                p.waitUntilExit()
            }
        }
        
        // 3. Immediately notify completion without blocking
        DispatchQueue.main.async {
            AHLogMac("[BT] Disconnect initiated for \(target)")
            completion?(true)
        }
    }
    
    /// Finds a paired device by address or friendly name
    public func findDevice(target: String) -> IOBluetoothDevice? {
        let list = safePairedIOBluetoothDevices()
        guard !list.isEmpty else { return nil }
        
        let targetTrimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetLower = targetTrimmed.lowercased()
        let targetNorm = targetLower.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        
        // 1. Match by address (both standard colon/hyphen and normalized)
        if let match = list.first(where: {
            let addrNorm = ($0.addressString ?? "").lowercased().replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
            return !addrNorm.isEmpty && addrNorm == targetNorm
        }) {
            return match
        }
        
        // 2. Match by exact name (case-insensitive)
        if let match = list.first(where: {
            let n = ($0.name ?? $0.nameOrAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return n == targetLower
        }) {
            return match
        }
        
        // 3. Match by normalized name (ignoring hyphens/spaces)
        if let match = list.first(where: {
            let nNorm = ($0.name ?? $0.nameOrAddress ?? "").lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
            return nNorm == targetNorm || nNorm.contains(targetNorm)
        }) {
            return match
        }
        
        // 4. Match by containment
        return list.first(where: {
            let n = ($0.name ?? $0.nameOrAddress ?? "").lowercased()
            return n.contains(targetLower)
        })
    }
}
