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
    
    private var cachedPairedDevices: [IOBluetoothDevice] = []
    private var lastPairedDevicesFetch: Date = .distantPast
    private var pairedFetchInFlight = false
    private let cacheLock = NSLock()

    public var onConnectionStateChanged: (() -> Void)?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]

    public func startObservingConnections() {
        if connectNotification == nil {
            connectNotification = IOBluetoothDevice.register(
                forConnectNotifications: self,
                selector: #selector(handleBluetoothConnect(_:device:))
            )
        }
        for dev in getPairedIOBluetoothDevices(forceRefresh: true) {
            registerDisconnectIfNeeded(for: dev)
        }
    }

    private func registerDisconnectIfNeeded(for device: IOBluetoothDevice) {
        let key = (device.addressString ?? "").lowercased()
        guard !key.isEmpty, disconnectNotifications[key] == nil else { return }
        if let token = device.register(
            forDisconnectNotification: self,
            selector: #selector(handleBluetoothDisconnect(_:device:))
        ) {
            disconnectNotifications[key] = token
        }
    }

    @objc private func handleBluetoothConnect(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        if let device {
            registerDisconnectIfNeeded(for: device)
        }
        invalidateDeviceCache()
        DispatchQueue.main.async { [weak self] in
            self?.onConnectionStateChanged?()
        }
    }

    @objc private func handleBluetoothDisconnect(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        invalidateDeviceCache()
        DispatchQueue.main.async { [weak self] in
            self?.onConnectionStateChanged?()
        }
    }
    
    /// Thread-safe fetch of paired IOBluetoothDevices with a 1.0s TTL cache to avoid redundant IPC and eliminate runloop spinning.
    /// Never blocks the caller on IOBluetoothDevice.pairedDevices(): that call
    /// can stall indefinitely (e.g. first-launch Bluetooth permission prompt
    /// while the screen is locked), which used to freeze the main thread at
    /// startup before the mesh socket was even bound. Returns the current
    /// cache immediately and refreshes it on a background queue.
    private func getPairedIOBluetoothDevices(forceRefresh: Bool = false) -> [IOBluetoothDevice] {
        cacheLock.lock()
        let fresh = !forceRefresh && Date().timeIntervalSince(lastPairedDevicesFetch) < 1.0
        let cached = cachedPairedDevices
        let shouldFetch = !fresh && !pairedFetchInFlight
        if shouldFetch {
            pairedFetchInFlight = true
        }
        cacheLock.unlock()

        if shouldFetch {
            fetchPairedDevicesInBackground()
        }
        return cached
    }

    private func fetchPairedDevicesInBackground() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let list = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
            cacheLock.lock()
            cachedPairedDevices = list
            lastPairedDevicesFetch = Date()
            pairedFetchInFlight = false
            cacheLock.unlock()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for dev in list {
                    registerDisconnectIfNeeded(for: dev)
                }
                onConnectionStateChanged?()
            }
        }
    }
    
    /// Invalidates the device cache (e.g. after connection state changes)
    public func invalidateDeviceCache() {
        cacheLock.lock()
        lastPairedDevicesFetch = .distantPast
        cacheLock.unlock()
    }
    
    /// Returns all paired Bluetooth devices, filtering to audio output devices and deduplicating
    public func pairedDevices(audioOnly: Bool = true) -> [BTDeviceInfo] {
        let list = getPairedIOBluetoothDevices()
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
    
    /// Returns all currently connected paired devices (audio or all)
    public func connectedDevices(audioOnly: Bool = true) -> [BTDeviceInfo] {
        return pairedDevices(audioOnly: audioOnly).filter { $0.isConnected }
    }
    
    /// Normalizes a name or MAC address string for robust cross-platform fuzzy comparison
    public static func normalizeIdentifier(_ str: String) -> String {
        return str.lowercased()
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    /// Checks if two device names/identifiers match using robust fuzzy comparison
    public static func matches(target: String, candidate: String) -> Bool {
        let t = normalizeIdentifier(target)
        let c = normalizeIdentifier(candidate)
        guard !t.isEmpty && !c.isEmpty else { return false }
        if t == c { return true }
        if t.contains(c) || c.contains(t) { return true }
        
        // Handle common variations: "qc45" vs "quietcomfort45", "xm4" vs "wh1000xm4"
        let tExp = t.replacingOccurrences(of: "quietcomfort", with: "qc")
        let cExp = c.replacingOccurrences(of: "quietcomfort", with: "qc")
        if tExp == cExp || tExp.contains(cExp) || cExp.contains(tExp) { return true }
        
        return false
    }

    /// Check if a specific device or any whitelisted device is connected
    public func isAnyConnected(targets: [String]) -> BTDeviceInfo? {
        let paired = pairedDevices()
        for target in targets {
            let clean = target.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            if let found = paired.first(where: {
                $0.isConnected && (
                    BluetoothController.matches(target: clean, candidate: $0.address) ||
                    BluetoothController.matches(target: clean, candidate: $0.name)
                )
            }) {
                return found
            }
        }
        return nil
    }
    
    /// Flexible fuzzy matcher to identify if the requested target is connected locally on the Mac.
    /// Falls back to checking managed headphones and any connected audio device.
    public func findMatchingConnectedDevice(requestedName: String?, requestedAddress: String?, managed: [String] = []) -> (device: BTDeviceInfo, matchType: String)? {
        let connected = connectedDevices(audioOnly: true)
        guard !connected.isEmpty else { return nil }
        
        let reqName = requestedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let reqAddr = requestedAddress?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        
        // 1. Direct address match
        if !reqAddr.isEmpty {
            if let dev = connected.first(where: { BluetoothController.matches(target: reqAddr, candidate: $0.address) }) {
                return (dev, "Direct address match '\(reqAddr)'")
            }
        }
        
        // 2. Direct name match / substring match
        if !reqName.isEmpty {
            if let dev = connected.first(where: { BluetoothController.matches(target: reqName, candidate: $0.name) }) {
                return (dev, "Direct name match '\(reqName)'")
            }
        }
        
        // 3. Match against any managed headphones that are currently connected
        for m in managed {
            let cleanM = m.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanM.isEmpty else { continue }
            
            // If requested target mentions the managed item or vice versa
            let matchesReq = (!reqName.isEmpty && BluetoothController.matches(target: reqName, candidate: cleanM)) ||
                             (!reqAddr.isEmpty && BluetoothController.matches(target: reqAddr, candidate: cleanM))
            
            if matchesReq {
                if let dev = connected.first(where: {
                    BluetoothController.matches(target: cleanM, candidate: $0.address) ||
                    BluetoothController.matches(target: cleanM, candidate: $0.name)
                }) {
                    return (dev, "Managed headphone match '\(cleanM)'")
                }
            }
        }
        
        // 4. If requestedTarget was specified but didn't match directly, check if ANY managed headphone is connected
        for m in managed {
            let cleanM = m.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanM.isEmpty else { continue }
            if let dev = connected.first(where: {
                BluetoothController.matches(target: cleanM, candidate: $0.address) ||
                BluetoothController.matches(target: cleanM, candidate: $0.name)
            }) {
                return (dev, "Fallback to connected managed headphone '\(dev.name)'")
            }
        }
        
        // 5. If only 1 audio device is connected to the Mac, yield it as best-effort fallback
        if connected.count == 1, let singleDev = connected.first {
            return (singleDev, "Single active connected audio device fallback '\(singleDev.name)'")
        }
        
        return nil
    }
    
    /// Connects to a device by MAC address or name
    public func connect(target: String, verifyAudioRoute: Bool = true, completion: ((Bool) -> Void)? = nil) {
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
                let sem = DispatchSemaphore(value: 0)
                p.terminationHandler = { _ in sem.signal() }
                if (try? p.run()) != nil {
                    _ = sem.wait(timeout: .now() + .seconds(4))
                }
            }
            
            // If not connected yet, try IOBluetooth openConnection and poll briefly
            if !dev.isConnected() {
                _ = dev.openConnection()
                let deadline = Date().addingTimeInterval(4.0)
                while !dev.isConnected() && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.08)
                }
            }
            
            self?.invalidateDeviceCache()
            let success = dev.isConnected()
            
            DispatchQueue.main.async {
                AHLogMac("[BT] Connect link result for \(target): \(success) (isConnected: \(dev.isConnected()))")
                guard success else {
                    completion?(false)
                    return
                }
                if verifyAudioRoute {
                    // A Bluetooth link is not a route. Wait for the CoreAudio output
                    // endpoint to appear and switch default output before claiming.
                    AudioOutput.setDefaultWhenAvailable(name, attempts: 24, delay: 0.15) { routed in
                        AHLogMac("[BT] Audio route verification for '\(name)': \(routed)")
                        completion?(routed)
                    }
                } else {
                    AudioOutput.setDefaultWhenAvailable(name)
                    AHLogMac("[BT] Audio route requested for '\(name)'")
                    completion?(true)
                }
            }
        }
    }
    
    /// Disconnects from a device by MAC address or name, waiting until the link actually drops
    public func disconnect(target: String, completion: ((Bool) -> Void)? = nil) {
        guard let dev = findDevice(target: target) else {
            AHLogMac("[BT] Disconnect: device not found: \(target)")
            completion?(false)
            return
        }
        
        let addr = (dev.addressString ?? "").replacingOccurrences(of: "-", with: ":")
        let name = dev.nameOrAddress ?? target
        if !dev.isConnected() {
            AHLogMac("[BT] Disconnect: \(name) already disconnected")
            completion?(true)
            return
        }
        AHLogMac("[BT] Disconnecting from \(name) (\(addr)) ...")
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            _ = dev.closeConnection()

            let closeWaitDeadline = Date().addingTimeInterval(0.20)
            while dev.isConnected() && Date() < closeWaitDeadline {
                Thread.sleep(forTimeInterval: 0.025)
            }

            if dev.isConnected(), let blueutil = self?.blueutilPath {
                let p = Process()
                p.launchPath = blueutil
                p.arguments = ["--disconnect", addr]
                let sem = DispatchSemaphore(value: 0)
                p.terminationHandler = { _ in sem.signal() }
                if (try? p.run()) != nil {
                    _ = sem.wait(timeout: .now() + .seconds(2))
                }
            }
            
            let deadline = Date().addingTimeInterval(2.0)
            while dev.isConnected() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            
            self?.invalidateDeviceCache()
            let disconnected = !dev.isConnected()
            
            DispatchQueue.main.async {
                AHLogMac("[BT] Disconnect result for \(name): \(disconnected ? "disconnected" : "still connected")")
                completion?(disconnected)
            }
        }
    }
    
    public static func isLeDeviceName(_ name: String) -> Bool {
        let lower = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("le_") || lower.hasPrefix("le-")
    }

    private func preferClassicCounterpart(for matched: IOBluetoothDevice, in classicDevices: [IOBluetoothDevice]) -> IOBluetoothDevice {
        let rawName = (matched.name ?? matched.nameOrAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.isLeDeviceName(rawName) else { return matched }
        let baseLower = String(rawName.dropFirst(3)).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !baseLower.isEmpty else { return matched }
        if let classic = classicDevices.first(where: {
            ($0.name ?? $0.nameOrAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == baseLower
        }) {
            AHLogMac("[BT] Filtered out LE device '\(rawName)' in favor of Classic '\(classic.name ?? baseLower)'")
            return classic
        }
        return matched
    }

    /// Finds a paired device by address or friendly name, preferring Classic BT over LE_ companions
    public func findDevice(target: String) -> IOBluetoothDevice? {
        let list = getPairedIOBluetoothDevices()
        guard !list.isEmpty else { return nil }
        
        let targetTrimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetLower = targetTrimmed.lowercased()
        let targetNorm = targetLower.replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
        
        let classic = list.filter { !Self.isLeDeviceName($0.name ?? $0.nameOrAddress ?? "") }
        let le = list.filter { Self.isLeDeviceName($0.name ?? $0.nameOrAddress ?? "") }

        for group in [classic, le] {
            // 1. Match by address (both standard colon/hyphen and normalized)
            if let match = group.first(where: {
                let addrNorm = ($0.addressString ?? "").lowercased().replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "")
                return !addrNorm.isEmpty && addrNorm == targetNorm
            }) {
                return preferClassicCounterpart(for: match, in: classic)
            }
            
            // 2. Match by exact name (case-insensitive)
            if let match = group.first(where: {
                let n = ($0.name ?? $0.nameOrAddress ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return n == targetLower
            }) {
                return preferClassicCounterpart(for: match, in: classic)
            }
            
            // 3. Match by normalized name (ignoring hyphens/spaces)
            if let match = group.first(where: {
                let nNorm = ($0.name ?? $0.nameOrAddress ?? "").lowercased().replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "")
                return nNorm == targetNorm || nNorm.contains(targetNorm)
            }) {
                return preferClassicCounterpart(for: match, in: classic)
            }
            
            // 4. Match by containment
            if let match = group.first(where: {
                let n = ($0.name ?? $0.nameOrAddress ?? "").lowercased()
                return n.contains(targetLower)
            }) {
                return preferClassicCounterpart(for: match, in: classic)
            }
        }
        return nil
    }
}
