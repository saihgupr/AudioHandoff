import Foundation

/// One immutable description of everything the macOS UI is allowed to render.
/// Built once per state change by `SnapshotBuilder`; never mutated by views.
public struct AppSnapshot: Equatable, Sendable {
    public var isEnabled: Bool
    public var managedHeadphones: [HeadphoneSnapshot]
    public var devices: [DeviceSnapshot]
    public var route: RouteSnapshot?
    public var mesh: MeshHealth
    public var transfer: TransferSnapshot?
    public var notice: Notice?
    /// The output macOS is actually playing through. Bluetooth connectivity alone is
    /// not a route: a headphone can be linked while audio stays on the speakers.
    public var audioOutputName: String?
    /// Peers hidden from the menu bar. `devices` itself stays complete so route
    /// detection and mesh health keep working for a hidden holder.
    public var hiddenPeerIDs: Set<String>
    public var generatedAt: Date

    public init(
        isEnabled: Bool = true,
        managedHeadphones: [HeadphoneSnapshot] = [],
        devices: [DeviceSnapshot] = [],
        route: RouteSnapshot? = nil,
        mesh: MeshHealth = .notFound,
        transfer: TransferSnapshot? = nil,
        notice: Notice? = nil,
        audioOutputName: String? = nil,
        hiddenPeerIDs: Set<String> = [],
        generatedAt: Date = Date()
    ) {
        self.isEnabled = isEnabled
        self.managedHeadphones = managedHeadphones
        self.devices = devices
        self.route = route
        self.mesh = mesh
        self.transfer = transfer
        self.notice = notice
        self.audioOutputName = audioOutputName
        self.hiddenPeerIDs = hiddenPeerIDs
        self.generatedAt = generatedAt
    }
}

// MARK: - Headphones

public struct HeadphoneSnapshot: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let address: String
    public let isConnected: Bool
    public let isManaged: Bool
    public let iconName: String

    public init(
        id: String,
        name: String,
        address: String,
        isConnected: Bool,
        isManaged: Bool,
        iconName: String
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.isConnected = isConnected
        self.isManaged = isManaged
        self.iconName = iconName
    }
}

// MARK: - Machines

public enum PlaybackPhase: String, Equatable, Sendable {
    case playing
    case paused
    case idle

    /// Mesh peers report their phase as a free-form string.
    public init(meshState: String) {
        switch meshState.lowercased() {
        case "playing": self = .playing
        case "paused": self = .paused
        default: self = .idle
        }
    }
}

public struct DeviceSnapshot: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let platform: String
    public let iconName: String
    public let isLocal: Bool
    public let playback: PlaybackPhase
    public let mediaApp: String?
    public let heldHeadphoneName: String?
    public let lastSeen: Date

    public init(
        id: String,
        name: String,
        platform: String,
        iconName: String,
        isLocal: Bool,
        playback: PlaybackPhase,
        mediaApp: String? = nil,
        heldHeadphoneName: String? = nil,
        lastSeen: Date
    ) {
        self.id = id
        self.name = name
        self.platform = platform
        self.iconName = iconName
        self.isLocal = isLocal
        self.playback = playback
        self.mediaApp = mediaApp
        self.heldHeadphoneName = heldHeadphoneName
        self.lastSeen = lastSeen
    }
}

// MARK: - Route

public enum RouteOwner: Equatable, Sendable {
    case local
    case peer(id: String, name: String)

    public var isLocal: Bool { self == .local }

    public var peerId: String? {
        if case .peer(let id, _) = self { return id }
        return nil
    }

    public var peerName: String? {
        if case .peer(_, let name) = self { return name }
        return nil
    }
}

public struct RouteSnapshot: Equatable, Sendable {
    public let headphoneName: String
    public let owner: RouteOwner
    public let playback: PlaybackPhase
    public let mediaApp: String?

    public init(
        headphoneName: String,
        owner: RouteOwner,
        playback: PlaybackPhase,
        mediaApp: String? = nil
    ) {
        self.headphoneName = headphoneName
        self.owner = owner
        self.playback = playback
        self.mediaApp = mediaApp
    }
}

// MARK: - Mesh

public enum MeshHealth: Equatable, Sendable {
    case connected(peers: Int)
    case notFound
    case failed(reason: String)
}

// MARK: - Transfer / notice

public enum TransferTarget: Equatable, Sendable {
    case local
    case peer(id: String, name: String)
}

public struct TransferSnapshot: Equatable, Sendable {
    public let target: TransferTarget
    public let startedAt: Date

    public init(target: TransferTarget, startedAt: Date) {
        self.target = target
        self.startedAt = startedAt
    }
}

public enum Notice: Equatable, Sendable {
    case busy(holder: String)
    case permission
    case timeout(holder: String?)
    case failure(reason: String)
    /// Bluetooth link exists but macOS exposes no audio device to play through.
    case noAudioOutput(device: String)
}

// MARK: - Derived helpers

public extension AppSnapshot {
    /// Peers older than this are shown dimmed and are not actionable.
    static let staleAfter: TimeInterval = 60

    var localDevice: DeviceSnapshot? { devices.first(where: { $0.isLocal }) }
    var peerDevices: [DeviceSnapshot] {
        devices.filter { !$0.isLocal && !hiddenPeerIDs.contains($0.id) }
    }

    func isStale(_ device: DeviceSnapshot, now: Date) -> Bool {
        guard !device.isLocal else { return false }
        return now.timeIntervalSince(device.lastSeen) > Self.staleAfter
    }

    /// The machine currently routing the headphones, if any.
    func isRouteOwner(_ device: DeviceSnapshot) -> Bool {
        guard let owner = route?.owner else { return false }
        switch owner {
        case .local: return device.isLocal
        case .peer(let id, _): return id == device.id
        }
    }

    func isTransferTarget(_ device: DeviceSnapshot) -> Bool {
        guard let transfer else { return false }
        switch transfer.target {
        case .local: return device.isLocal
        case .peer(let id, _): return id == device.id
        }
    }
}
