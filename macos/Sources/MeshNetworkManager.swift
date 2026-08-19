import Foundation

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
    private let queue = DispatchQueue(label: "com.audiohandoff.mesh", qos: .userInitiated)
    
    public let localDeviceId: String
    public let localDeviceName: String
    
    private override init() {
        self.localDeviceId = Host.current().name ?? UUID().uuidString
        self.localDeviceName = Host.current().localizedName ?? Host.current().name ?? "Mac"
        super.init()
    }
    
    public func start() {
        queue.async { [weak self] in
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
    
    private func setupSocket() {
        stop()
        
        let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard sock >= 0 else {
            print("[Mesh] Failed to create socket: \(errno)")
            fflush(stdout)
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
            print("[Mesh] Failed to bind socket on port \(MeshNetworkManager.port): \(errno)")
            fflush(stdout)
            Darwin.close(sock)
            return
        }
        
        listenSocket = sock
        
        let source = DispatchSource.makeReadSource(fileDescriptor: sock, queue: queue)
        source.setEventHandler { [weak self] in
            self?.readIncomingPacket()
        }
        source.resume()
        readSource = source
        
        print("[Mesh] DispatchSource UDP listener active on port \(MeshNetworkManager.port)")
        fflush(stdout)
    }
    
    private func readIncomingPacket() {
        guard listenSocket >= 0 else { return }
        
        var buffer = [UInt8](repeating: 0, count: 65535)
        var clientAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        
        let bytesRead = withUnsafeMutablePointer(to: &clientAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.recvfrom(listenSocket, &buffer, buffer.count, 0, $0, &addrLen)
            }
        }
        
        guard bytesRead > 0 else { return }
        
        let data = Data(buffer[0..<bytesRead])
        let ipStr = String(cString: inet_ntoa(clientAddr.sin_addr))
        
        do {
            let msg = try JSONDecoder().decode(HandoffMessage.self, from: data)
            
            // Ignore our own looped back messages
            if msg.sender.id == localDeviceId {
                return
            }
            
            print("[Mesh] Received '\(msg.type)' from \(msg.sender.name) (\(ipStr)) for '\(msg.target_bt?.name ?? "all")'")
            fflush(stdout)
            
            DispatchQueue.main.async { [weak self] in
                self?.delegate?.didReceiveHandoffMessage(msg, fromAddress: ipStr)
            }
        } catch {
            // Ignore malformed
        }
    }
    
    private func getBroadcastAddresses() -> [String] {
        var addrs = ["255.255.255.255"]
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0 {
            var ptr = ifaddr
            while ptr != nil {
                guard let interface = ptr?.pointee else { break }
                let flags = Int32(interface.ifa_flags)
                if interface.ifa_addr.pointee.sa_family == UInt8(AF_INET) {
                    if (flags & IFF_BROADCAST) != 0 && (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0 {
                        if let dst = interface.ifa_dstaddr {
                            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                            getnameinfo(dst, socklen_t(dst.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                            let ipStr = String(cString: hostname)
                            if !ipStr.isEmpty && !addrs.contains(ipStr) {
                                addrs.append(ipStr)
                            }
                        }
                    }
                }
                ptr = interface.ifa_next
            }
            freeifaddrs(ifaddr)
        }
        return addrs
    }

    public func broadcast(type: String, targetHeadphone: String?, targetAddress: String?, payload: HandoffPayload?) {
        let msg = HandoffMessage(
            v: 1,
            type: type,
            msg_id: UUID().uuidString,
            timestamp: Date().timeIntervalSince1970,
            sender: HandoffSender(id: localDeviceId, name: localDeviceName, platform: "macos"),
            target_bt: HandoffTargetBT(name: targetHeadphone, address: targetAddress),
            payload: payload
        )
        
        guard let data = try? JSONEncoder().encode(msg) else { return }
        let bcastAddrs = getBroadcastAddresses()
        
        queue.async {
            let sock = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard sock >= 0 else { return }
            
            var broadcast: Int32 = 1
            Darwin.setsockopt(sock, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))
            
            for bcastIP in bcastAddrs {
                var dest = sockaddr_in()
                dest.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                dest.sin_family = sa_family_t(AF_INET)
                dest.sin_port = MeshNetworkManager.port.bigEndian
                dest.sin_addr.s_addr = inet_addr(bcastIP)
                
                _ = data.withUnsafeBytes { ptr in
                    withUnsafePointer(to: &dest) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.sendto(sock, ptr.baseAddress, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }
            Darwin.close(sock)
            
            print("[Mesh] Broadcasted \(type) to \(bcastAddrs) for target \(targetHeadphone ?? "all")")
            fflush(stdout)
        }
    }
}
