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
            if let found = paired.first(where: {
                let addr = ($0.address).lowercased()
                let name = ($0.name).lowercased()
                return ($0.isConnected && (addr == clean || name == clean || name.contains(clean)))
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
        
        let cleanTarget = target.lowercased()
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            
        // 1. Match by address
        if let match = list.first(where: {
            let cleanAddr = ($0.addressString ?? "").lowercased()
                .replacingOccurrences(of: ":", with: "")
                .replacingOccurrences(of: "-", with: "")
            return cleanAddr == cleanTarget
        }) {
            return match
        }
        
        // 2. Match by exact name
        if let match = list.first(where: {
            let cleanName = ($0.name ?? $0.nameOrAddress ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            return cleanName == cleanTarget
        }) {
            return match
        }
        
        // 3. Match by prefix / containment
        return list.first(where: {
            let cleanName = ($0.name ?? $0.nameOrAddress ?? "").lowercased()
            return cleanName.contains(cleanTarget)
        })
    }
}
