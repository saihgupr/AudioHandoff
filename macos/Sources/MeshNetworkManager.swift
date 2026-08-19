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
    private var isListening = false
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
        isListening = false
        if listenSocket >= 0 {
            Darwin.close(listenSocket)
            listenSocket = -1
        }
    }
    
    private func setupSocket() {
        listenSocket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard listenSocket >= 0 else {
            print("[Mesh] Failed to create socket: \(errno)")
            return
        }
        
        var reuse: Int32 = 1
        Darwin.setsockopt(listenSocket, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        Darwin.setsockopt(listenSocket, SOL_SOCKET, SO_REUSEPORT, &reuse, socklen_t(MemoryLayout<Int32>.size))
        
        var broadcast: Int32 = 1
        Darwin.setsockopt(listenSocket, SOL_SOCKET, SO_REUSEPORT, &broadcast, socklen_t(MemoryLayout<Int32>.size))
        Darwin.setsockopt(listenSocket, SOL_SOCKET, SO_BROADCAST, &broadcast, socklen_t(MemoryLayout<Int32>.size))
        
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = MeshNetworkManager.port.bigEndian
        addr.sin_addr.s_addr = INADDR_ANY.bigEndian
        
        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenSocket, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        
        guard bindResult == 0 else {
            print("[Mesh] Failed to bind socket on port \(MeshNetworkManager.port): \(errno)")
            Darwin.close(listenSocket)
            listenSocket = -1
            return
        }
        
        isListening = true
        print("[Mesh] Listening for AudioHandoff packets on UDP :\(MeshNetworkManager.port)")
        
        receiveLoop()
    }
    
    private func receiveLoop() {
        var buffer = [UInt8](repeating: 0, count: 65535)
        var clientAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        
        while isListening {
            let bytesRead = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.recvfrom(listenSocket, &buffer, buffer.count, 0, $0, &addrLen)
                }
            }
            
            guard bytesRead > 0 else { continue }
            
            let data = Data(buffer[0..<bytesRead])
            let ipStr = String(cString: inet_ntoa(clientAddr.sin_addr))
            
            do {
                let msg = try JSONDecoder().decode(HandoffMessage.self, from: data)
                
                // Ignore our own looped back messages
                if msg.sender.id == localDeviceId {
                    continue
                }
                
                DispatchQueue.main.async { [weak self] in
                    self?.delegate?.didReceiveHandoffMessage(msg, fromAddress: ipStr)
                }
            } catch {
                // Ignore non-json packets
            }
        }
    }
    
    public func broadcast(type: String, targetHeadphone: String?, targetAddress: String?, payload: HandoffPayload?) {
        let msg = HandoffMessage(
            v: 1,
            type: type,
            msg_id: UUID().uuidString,
            timestamp: Date().timeIntervalSince1970,
            sender: HandoffSender(
                id: localDeviceId,
                name: localDeviceName,
                platform: "macos"
            ),
            target_bt: HandoffTargetBT(
                name: targetHeadphone,
                address: targetAddress
            ),
            payload: payload
        )
        
        guard let data = try? JSONEncoder().encode(msg) else { return }
        
        queue.async { [weak self] in
            guard let self = self, self.listenSocket >= 0 else { return }
            
            var destAddr = sockaddr_in()
            destAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            destAddr.sin_family = sa_family_t(AF_INET)
            destAddr.sin_port = MeshNetworkManager.port.bigEndian
            destAddr.sin_addr.s_addr = inet_addr("255.255.255.255")
            
            data.withUnsafeBytes { rawBuffer in
                guard let baseAddr = rawBuffer.baseAddress else { return }
                withUnsafePointer(to: &destAddr) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        _ = Darwin.sendto(self.listenSocket, baseAddr, data.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
            print("[Mesh] Broadcasted \(type) -> 255.255.255.255:\(MeshNetworkManager.port)")
        }
    }
}
