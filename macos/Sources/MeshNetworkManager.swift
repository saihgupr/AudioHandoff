import Foundation

public func AHLogMac(_ message: String) {
    let dateStr = ISO8601DateFormatter().string(from: Date())
    let line = "[\(dateStr)] \(message)\n"
    print(line, terminator: "")
    fflush(stdout)
    if let data = line.data(using: .utf8) {
        if let handle = FileHandle(forWritingAtPath: "/tmp/audiohandoff_mac.log") {
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        } else {
            try? data.write(to: URL(fileURLWithPath: "/tmp/audiohandoff_mac.log"))
        }
    }
}

public struct HandoffSender: Codable {
    public let id: String
    public let name: String
    public let platform: String
}

public struct HandoffTargetBT: Codable {
    public let name: String?
    public let address: String?
}

public struct HandoffPayload: Codable {
    public let playback_state: String?
    public let app_id: String?
    public let priority: Int?
    public let success: Bool?
    public let latency_ms: Double?
    public let recipient_id: String?
    public let recipient_name: String?
    public let holding: Bool?
    public let bt_linked: Bool?
    public let intent_clock: Int64?
    public let manual_summon: Bool?
    public let auto_transfer: Bool?
    
    public init(
        playback_state: String? = nil,
        app_id: String? = nil,
        priority: Int? = nil,
        success: Bool? = nil,
        latency_ms: Double? = nil,
        recipient_id: String? = nil,
        recipient_name: String? = nil,
        holding: Bool? = nil,
        bt_linked: Bool? = nil,
        intent_clock: Int64? = nil,
        manual_summon: Bool? = nil,
        auto_transfer: Bool? = nil
    ) {
        self.playback_state = playback_state
        self.app_id = app_id
        self.priority = priority
        self.success = success
        self.latency_ms = latency_ms
        self.recipient_id = recipient_id
        self.recipient_name = recipient_name
        self.holding = holding
        self.bt_linked = bt_linked
        self.intent_clock = intent_clock
        self.manual_summon = manual_summon
        self.auto_transfer = auto_transfer
    }
}

public struct HandoffMessage: Codable {
    public let v: Int
    public let type: String
    public let msg_id: String
    public let timestamp: Double
    public let sender: HandoffSender
    public let target_bt: HandoffTargetBT?
    public let payload: HandoffPayload?
}

public protocol MeshNetworkDelegate: AnyObject {
    func didReceiveHandoffMessage(_ message: HandoffMessage, fromAddress: String)
}

public final class MeshNetworkManager: NSObject {
    public static let shared = MeshNetworkManager()
    public static let port: UInt16 = 58240
    
    public weak var delegate: MeshNetworkDelegate?
    
    private var listenSocket: Int32 = -1
    private var readSource: DispatchSourceRead?
    private let receiveQueue = DispatchQueue(label: "com.audiohandoff.mesh.recv", qos: .userInitiated)
    // Concurrent, not serial: each broadcast uses its own socket, and one
    // slow/blocked sendto (dead peer IP, ARP wait) must never wedge every
    // later broadcast behind it.
    private let sendQueue = DispatchQueue(label: "com.audiohandoff.mesh.send", qos: .userInitiated, attributes: .concurrent)
    
    public let localDeviceId: String
    public let localDeviceName: String
    
    private var knownPeerIPs: [String: Date] = [:]
    private let peerIPLock = NSLock()
    // Peer IPs are powers of address assignment: a device that leaves the LAN
    // (DHCP churn, a hotspot APIPA address) must stop receiving unicasts.
    // A stale entry also risks a slow/blocking sendto on the send queue.
    private let peerIPFreshnessSeconds: TimeInterval = 600
    private var lastSendFailureLogs: [String: Date] = [:]
    
    private var seenMessageIds: [String] = []
    private var seenMessageIdSet: Set<String> = []
    private let seenMsgLock = NSLock()
    
    private override init() {
        self.localDeviceId = Host.current().name ?? UUID().uuidString
        self.localDeviceName = Host.current().localizedName ?? Host.current().name ?? "Mac"
        super.init()
    }
    
    public func start() {
        receiveQueue.async { [weak self] in
            self?.setupSocket()
        }
    }
    
    public func stop() {
        readSource?.cancel()
        readSource = nil
        if listenSocket >= 0 {
            Darwin.close(listenSocket)
            listenSocket = -1
        }
    }
    
    private var isRunning = false
    
    private func setupSocket() {
        stop()
        
        let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else {
            AHLogMac("[Mesh] Failed to create socket: \(errno)")
            return
        }
        
        var reuse: Int32 = 1
        Darwin.setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        Darwin.setsockopt(sock, SOL_SOCKET, SO_REUSEPORT, &reuse, socklen_t(MemoryLayout<Int32>.size))
        
        var broadcast: Int32 = 1
        Darwin.setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))
        
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = MeshNetworkManager.port.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian
        
        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        
        guard bindResult == 0 else {
            AHLogMac("[Mesh] Failed to bind socket on port \(MeshNetworkManager.port): \(errno)")
            Darwin.close(sock)
            return
        }
        
        listenSocket = sock
        isRunning = true
        AHLogMac("[Mesh] UDP listener active on port \(MeshNetworkManager.port)")
        
        // Run background recvfrom loop
        receiveQueue.async { [weak self] in
            guard let self = self else { return }
            var buffer = [UInt8](repeating: 0, count: 65535)
            var clientAddr = sockaddr_in()
            var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            
            while self.isRunning && self.listenSocket >= 0 {
                let bytesRead = withUnsafeMutablePointer(to: &clientAddr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.recvfrom(self.listenSocket, &buffer, buffer.count, 0, $0, &addrLen)
                    }
                }
                
                guard bytesRead > 0 else { continue }
                
                let data = Data(buffer[0..<bytesRead])
                let ipStr = String(cString: inet_ntoa(clientAddr.sin_addr))
                
                // Track this peer's IP immediately from any received packet (before decode)
                // so we can unicast to them even if the first packet was malformed
                let isLocal = (ipStr == "127.0.0.1")
                if !isLocal {
                    self.peerIPLock.lock()
                    let isNew = self.knownPeerIPs[ipStr] == nil
                    self.knownPeerIPs[ipStr] = Date()
                    self.peerIPLock.unlock()
                    if isNew {
                        AHLogMac("[Mesh] Learned new peer IP: \(ipStr)")
                    }
                }
                
                do {
                    let msg = try JSONDecoder().decode(HandoffMessage.self, from: data)
                    if msg.sender.id == self.localDeviceId {
                        continue
                    }
                    
                    if !msg.msg_id.isEmpty {
                        self.seenMsgLock.lock()
                        if self.seenMessageIdSet.contains(msg.msg_id) {
                            self.seenMsgLock.unlock()
                            continue
                        }
                        self.seenMessageIdSet.insert(msg.msg_id)
                        self.seenMessageIds.append(msg.msg_id)
                        if self.seenMessageIds.count > 300 {
                            let toRemove = self.seenMessageIds.prefix(100)
                            for id in toRemove {
                                self.seenMessageIdSet.remove(id)
                            }
                            self.seenMessageIds.removeFirst(100)
                        }
                        self.seenMsgLock.unlock()
                    }
                    
                    if msg.type != "STATE" {
                        AHLogMac("[Mesh] Received '\(msg.type)' from \(msg.sender.name) (\(ipStr)) for '\(msg.target_bt?.name ?? "all")'")
                    }
                    
                    DispatchQueue.main.async {
                        self.delegate?.didReceiveHandoffMessage(msg, fromAddress: ipStr)
                    }
                } catch {
                    AHLogMac("[Mesh] Failed to decode packet from \(ipStr): \(error)")
                }
            }
        }
    }
    
    private func getBroadcastAddresses() -> [String] {
        var addrs = ["255.255.255.255"]
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0 {
            var ptr = ifaddr
            while ptr != nil {
                guard let ifa = ptr?.pointee else { break }
                if ifa.ifa_addr != nil && ifa.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                    let flags = Int32(ifa.ifa_flags)
                    if (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0 {
                        if let addrPtr = ifa.ifa_addr, let netmaskPtr = ifa.ifa_netmask {
                            let sin_addr = addrPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                            let sin_mask = netmaskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
                            let bcastInt = (sin_addr & sin_mask) | (~sin_mask)
                            let inAddr = in_addr(s_addr: bcastInt)
                            let bcastStr = String(cString: inet_ntoa(inAddr))
                            if !addrs.contains(bcastStr) {
                                addrs.append(bcastStr)
                            }
                        }
                    }
                }
                ptr = ifa.ifa_next
            }
            freeifaddrs(ifaddr)
        }
        return addrs
    }

    public func broadcast(type: String, targetHeadphone: String?, targetAddress: String?, payload: HandoffPayload?) {
        let msgId = UUID().uuidString
        seenMsgLock.lock()
        seenMessageIdSet.insert(msgId)
        seenMessageIds.append(msgId)
        if seenMessageIds.count > 300 {
            let toRemove = seenMessageIds.prefix(100)
            for id in toRemove {
                seenMessageIdSet.remove(id)
            }
            seenMessageIds.removeFirst(100)
        }
        seenMsgLock.unlock()

        let msg = HandoffMessage(
            v: 2,
            type: type,
            msg_id: msgId,
            timestamp: Date().timeIntervalSince1970,
            sender: HandoffSender(id: localDeviceId, name: localDeviceName, platform: "macos"),
            target_bt: HandoffTargetBT(name: targetHeadphone, address: targetAddress),
            payload: payload
        )
        
        guard let data = try? JSONEncoder().encode(msg) else { return }
        var destinations = getBroadcastAddresses()
        
        // Add unicast to all known peers — macOS sometimes blocks outgoing broadcast
        // but unicast always works. We learn peer IPs from received messages.
        peerIPLock.lock()
        let now = Date()
        knownPeerIPs = knownPeerIPs.filter { now.timeIntervalSince($0.value) < peerIPFreshnessSeconds }
        let peers = Set(knownPeerIPs.keys)
        peerIPLock.unlock()
        for peerIP in peers {
            if !destinations.contains(peerIP) {
                destinations.append(peerIP)
            }
        }
        
        sendQueue.async {
            let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard sock >= 0 else { return }
            
            var broadcast: Int32 = 1
            Darwin.setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))

            // Non-blocking: a sendto to a dead/link-local peer can otherwise
            // stall on address resolution instead of returning an error.
            let flags = Darwin.fcntl(sock, F_GETFL, 0)
            if flags >= 0 {
                _ = Darwin.fcntl(sock, F_SETFL, flags | O_NONBLOCK)
            }

            for dest in destinations {
                var destAddr = sockaddr_in()
                destAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                destAddr.sin_family = sa_family_t(AF_INET)
                destAddr.sin_port = MeshNetworkManager.port.bigEndian
                destAddr.sin_addr.s_addr = inet_addr(dest)
                
                var sent = data.withUnsafeBytes { ptr in
                    withUnsafePointer(to: &destAddr) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.sendto(sock, ptr.baseAddress, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
                // EAGAIN on a non-blocking socket usually means ARP for that
                // peer is still resolving (sleeping Wi-Fi device). One short
                // retry covers the common case; broadcasts/other dests are
                // unaffected either way.
                if sent < 0 && errno == EAGAIN {
                    Thread.sleep(forTimeInterval: 0.02)
                    sent = data.withUnsafeBytes { ptr in
                        withUnsafePointer(to: &destAddr) {
                            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                                Darwin.sendto(sock, ptr.baseAddress, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                            }
                        }
                    }
                }
                if sent < 0 {
                    let err = errno
                    self.peerIPLock.lock()
                    let lastLogged = self.lastSendFailureLogs[dest]
                    if lastLogged == nil || Date().timeIntervalSince(lastLogged!) > 60 {
                        self.lastSendFailureLogs[dest] = Date()
                        AHLogMac("[Mesh] Send to \(dest):\(MeshNetworkManager.port) failed (errno \(err))")
                    }
                    self.peerIPLock.unlock()
                } else if type != "STATE" {
                    AHLogMac("[Mesh] Sent \(type) -> \(dest):\(MeshNetworkManager.port) (\(sent) bytes)")
                }
            }
            Darwin.close(sock)
        }
    }
}
