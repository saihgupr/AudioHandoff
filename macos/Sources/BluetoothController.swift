import Foundation
import IOBluetooth

public struct BTDeviceInfo: Codable {
    public let name: String
    public let address: String
    public let isConnected: Bool
}

public final class BluetoothController: NSObject {
    public static let shared = BluetoothController()
    
    private override init() {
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
                address: dev.addressString ?? "",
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
        
        if dev.isConnected() {
            print("[BT] Already connected to \(dev.nameOrAddress ?? target)")
            completion?(true)
            return
        }
        
        print("[BT] Connecting to \(dev.nameOrAddress ?? target) (\(dev.addressString ?? "")) ...")
        DispatchQueue.global(qos: .userInitiated).async {
            // Open baseband connection
            let status = dev.openConnection()
            let success = (status == kIOReturnSuccess)
            
            // Give audio profiles a moment to negotiate
            if success {
                Thread.sleep(forTimeInterval: 0.5)
            }
            
            DispatchQueue.main.async {
                print("[BT] Connect result for \(target): \(success) (code: \(status))")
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
        
        if !dev.isConnected() {
            print("[BT] Already disconnected from \(dev.nameOrAddress ?? target)")
            completion?(true)
            return
        }
        
        print("[BT] Disconnecting from \(dev.nameOrAddress ?? target) ...")
        DispatchQueue.global(qos: .userInitiated).async {
            let status = dev.closeConnection()
            let success = (status == kIOReturnSuccess)
            
            DispatchQueue.main.async {
                print("[BT] Disconnect result for \(target): \(success)")
                completion?(success)
            }
        }
    }
    
    private func findDevice(target: String) -> IOBluetoothDevice? {
        guard let list = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return nil
        }
        let cleanTarget = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        
        // Match by address first (e.g. "cc:98:8b:f4:97:ba" or "cc-98-8b-f4-97-ba")
        if let match = list.first(where: {
            let addr = ($0.addressString ?? "").lowercased().replacingOccurrences(of: "-", with: ":")
            let targetNorm = cleanTarget.replacingOccurrences(of: "-", with: ":")
            return addr == targetNorm
        }) {
            return match
        }
        
        // Match by exact or partial name
        if let match = list.first(where: { ($0.nameOrAddress ?? "").lowercased() == cleanTarget }) {
            return match
        }
        
        return list.first(where: { ($0.nameOrAddress ?? "").lowercased().contains(cleanTarget) })
    }
}
