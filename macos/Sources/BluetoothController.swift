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
    
    /// Returns all paired Bluetooth devices
    public func pairedDevices() -> [BTDeviceInfo] {
        guard let list = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return []
        }
        return list.map { dev in
            BTDeviceInfo(
                name: dev.nameOrAddress ?? "Unknown Device",
                address: (dev.addressString ?? "").replacingOccurrences(of: "-", with: ":"),
                isConnected: dev.isConnected()
            )
        }
    }
    
    /// Returns list of currently connected devices matching the whitelist
    public func connectedWhitelistedDevices(whitelist: [String]) -> [BTDeviceInfo] {
        return pairedDevices().filter { dev in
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
            print("[BT] Device not found: \(target)")
            completion?(false)
            return
        }
        
        let addr = dev.addressString ?? target
        let name = dev.nameOrAddress ?? target
        print("[BT] Connecting to \(name) (\(addr)) ...")
        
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
                print("[BT] Connect result for \(target): \(success) (isConnected: \(dev.isConnected()))")
                fflush(stdout)
                completion?(success)
            }
        }
    }
    
    /// Disconnects from a device by MAC address or name
    public func disconnect(target: String, completion: ((Bool) -> Void)? = nil) {
        guard let dev = findDevice(target: target) else {
            print("[BT] Device not found: \(target)")
            completion?(false)
            return
        }
        
        let addr = (dev.addressString ?? "").replacingOccurrences(of: "-", with: ":")
        print("[BT] Disconnecting from \(dev.nameOrAddress ?? target) (\(addr)) ...")
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            if let blueutil = self?.blueutilPath {
                let p = Process()
                p.launchPath = blueutil
                p.arguments = ["--disconnect", addr]
                try? p.run()
                p.waitUntilExit()
            }
            
            _ = dev.closeConnection()
            if dev.responds(to: NSSelectorFromString("disconnect")) {
                dev.perform(NSSelectorFromString("disconnect"))
            }
            Thread.sleep(forTimeInterval: 0.5)
            let success = !dev.isConnected()
            
            DispatchQueue.main.async {
                print("[BT] Disconnect result for \(target): \(success)")
                fflush(stdout)
                completion?(success)
            }
        }
    }
    
    /// Finds a paired device by address or friendly name
    public func findDevice(target: String) -> IOBluetoothDevice? {
        guard let list = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return nil }
        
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
