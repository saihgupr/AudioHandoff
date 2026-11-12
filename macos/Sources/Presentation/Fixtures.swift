import Foundation

/// A labelled snapshot for the offline gallery and the state-matrix tests.
public struct GalleryFixture: Identifiable, Equatable, Sendable {
    public let id: String
    public let snapshot: AppSnapshot

    public init(id: String, snapshot: AppSnapshot) {
        self.id = id
        self.snapshot = snapshot
    }
}

/// Deterministic snapshots. Every date is derived from `Fixtures.now` so presenters and
/// tests never depend on the wall clock.
public enum Fixtures {
    public static let now = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Headphones

    public static let xm4Idle = HeadphoneSnapshot(
        id: "AC:80:0A:00:00:01",
        name: "Sony WH-1000XM4",
        address: "AC:80:0A:00:00:01",
        isConnected: false,
        isManaged: true,
        iconName: Icons.headphoneSymbol(for: "Sony WH-1000XM4")
    )

    public static let xm4Connected = HeadphoneSnapshot(
        id: "AC:80:0A:00:00:01",
        name: "Sony WH-1000XM4",
        address: "AC:80:0A:00:00:01",
        isConnected: true,
        isManaged: true,
        iconName: Icons.headphoneSymbol(for: "Sony WH-1000XM4")
    )

    // MARK: - Machines

    public static let macBook = DeviceSnapshot(
        id: "local-mac",
        name: "Chris's MacBook Pro",
        platform: "macOS",
        iconName: Icons.deviceSymbol(platform: "macOS", name: "Chris's MacBook Pro"),
        isLocal: true,
        playback: .idle,
        lastSeen: now
    )

    public static let macBookPlaying = DeviceSnapshot(
        id: "local-mac",
        name: "Chris's MacBook Pro",
        platform: "macOS",
        iconName: Icons.deviceSymbol(platform: "macOS", name: "Chris's MacBook Pro"),
        isLocal: true,
        playback: .playing,
        mediaApp: "Apple Music",
        heldHeadphoneName: "Sony WH-1000XM4",
        lastSeen: now
    )

    public static let iPhone = DeviceSnapshot(
        id: "iphone-1",
        name: "Chris's iPhone",
        platform: "ios",
        iconName: Icons.deviceSymbol(platform: "ios", name: "Chris's iPhone"),
        isLocal: false,
        playback: .playing,
        mediaApp: "Apple Music",
        lastSeen: now.addingTimeInterval(-4)
    )

    public static let iPhoneHolding = DeviceSnapshot(
        id: "iphone-1",
        name: "Chris's iPhone",
        platform: "ios",
        iconName: Icons.deviceSymbol(platform: "ios", name: "Chris's iPhone"),
        isLocal: false,
        playback: .playing,
        mediaApp: "Apple Music",
        heldHeadphoneName: "Sony WH-1000XM4",
        lastSeen: now.addingTimeInterval(-3)
    )

    public static let iPad = DeviceSnapshot(
        id: "ipad-1",
        name: "iPad Pro (Kitchen)",
        platform: "ios",
        iconName: Icons.deviceSymbol(platform: "ios", name: "iPad Pro (Kitchen)"),
        isLocal: false,
        playback: .idle,
        lastSeen: now.addingTimeInterval(-95)
    )

    public static let tv = DeviceSnapshot(
        id: "tv-1",
        name: "Living Room TV",
        platform: "androidtv",
        iconName: Icons.deviceSymbol(platform: "androidtv", name: "Living Room TV"),
        isLocal: false,
        playback: .idle,
        lastSeen: now.addingTimeInterval(-22)
    )

    // MARK: - States

    public static var disabled: AppSnapshot {
        AppSnapshot(
            isEnabled: false,
            managedHeadphones: [xm4Idle],
            devices: [macBook, iPhone],
            route: nil,
            mesh: .connected(peers: 1),
            generatedAt: now
        )
    }

    public static var noHeadphones: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [],
            devices: [macBook, iPhone, tv],
            route: nil,
            mesh: .connected(peers: 2),
            generatedAt: now
        )
    }

    public static var noPeers: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Idle],
            devices: [macBook],
            route: nil,
            mesh: .notFound,
            generatedAt: now
        )
    }

    public static var idle: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Idle],
            devices: [macBook, iPhone, tv],
            route: nil,
            mesh: .connected(peers: 2),
            generatedAt: now
        )
    }

    public static var localHoldingPlaying: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Connected],
            devices: [macBookPlaying, iPhone],
            route: RouteSnapshot(
                headphoneName: "Sony WH-1000XM4",
                owner: .local,
                playback: .playing,
                mediaApp: "Apple Music"
            ),
            mesh: .connected(peers: 1),
            generatedAt: now
        )
    }

    public static var localHoldingIdle: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Connected],
            devices: [macBook, iPhone],
            route: RouteSnapshot(
                headphoneName: "Sony WH-1000XM4",
                owner: .local,
                playback: .idle
            ),
            mesh: .connected(peers: 1),
            generatedAt: now
        )
    }

    public static var peerHolding: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Idle],
            devices: [macBook, iPhoneHolding, tv],
            route: RouteSnapshot(
                headphoneName: "Sony WH-1000XM4",
                owner: .peer(id: "iphone-1", name: "Chris's iPhone"),
                playback: .playing,
                mediaApp: "Apple Music"
            ),
            mesh: .connected(peers: 2),
            generatedAt: now
        )
    }

    public static var transferringToLocal: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Idle],
            devices: [macBook, iPhoneHolding],
            route: nil,
            mesh: .connected(peers: 1),
            transfer: TransferSnapshot(target: .local, startedAt: now.addingTimeInterval(-2)),
            generatedAt: now
        )
    }

    public static var transferringToPeer: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Idle],
            devices: [macBook, iPhoneHolding, tv],
            route: RouteSnapshot(
                headphoneName: "Sony WH-1000XM4",
                owner: .peer(id: "iphone-1", name: "Chris's iPhone"),
                playback: .playing,
                mediaApp: "Apple Music"
            ),
            mesh: .connected(peers: 2),
            transfer: TransferSnapshot(target: .peer(id: "tv-1", name: "Living Room TV"), startedAt: now),
            generatedAt: now
        )
    }

    public static var attentionBusy: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Idle],
            devices: [macBook, iPhoneHolding],
            route: RouteSnapshot(
                headphoneName: "Sony WH-1000XM4",
                owner: .peer(id: "iphone-1", name: "Chris's iPhone"),
                playback: .playing,
                mediaApp: "Apple Music"
            ),
            mesh: .connected(peers: 1),
            notice: .busy(holder: "Chris's iPhone"),
            generatedAt: now
        )
    }

    public static var attentionPermission: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Idle],
            devices: [macBook, iPhone],
            route: nil,
            mesh: .connected(peers: 1),
            notice: .permission,
            generatedAt: now
        )
    }

    public static var errorFailure: AppSnapshot {
        AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Connected],
            devices: [macBookPlaying],
            route: RouteSnapshot(
                headphoneName: "Sony WH-1000XM4",
                owner: .local,
                playback: .playing,
                mediaApp: "Apple Music"
            ),
            mesh: .connected(peers: 0),
            notice: .failure(reason: "Bluetooth is unavailable."),
            generatedAt: now
        )
    }

    /// Eight peers plus this Mac, long names, one holder. Layout stress case.
    public static var stress: AppSnapshot {
        var devices: [DeviceSnapshot] = [macBook]
        let names = [
            "Chris's iPhone 15 Pro Max (Work Profile)",
            "Living Room TV",
            "iPad Pro 12.9-inch (Kitchen)",
            "Bedroom Apple TV 4K",
            "Chris's MacBook Air",
            "Pixel Tablet",
            "Studio Mac mini",
            "Guest iPhone"
        ]
        for (index, name) in names.enumerated() {
            let platform: String
            switch index {
            case 0, 2, 7: platform = "ios"
            case 1, 3, 5: platform = "androidtv"
            default: platform = "macOS"
            }
            devices.append(
                DeviceSnapshot(
                    id: "peer-\(index)",
                    name: name,
                    platform: platform,
                    iconName: Icons.deviceSymbol(platform: platform, name: name),
                    isLocal: false,
                    playback: index == 1 ? .playing : .idle,
                    mediaApp: index == 1 ? "Netflix" : nil,
                    lastSeen: now.addingTimeInterval(TimeInterval(-index * 3))
                )
            )
        }
        return AppSnapshot(
            isEnabled: true,
            managedHeadphones: [xm4Idle],
            devices: devices,
            route: RouteSnapshot(
                headphoneName: "Sony WH-1000XM4",
                owner: .peer(id: "peer-0", name: "Chris's iPhone 15 Pro Max (Work Profile)"),
                playback: .idle
            ),
            mesh: .connected(peers: names.count),
            generatedAt: now
        )
    }

    // MARK: - Gallery

    public static var gallery: [GalleryFixture] {
        [
            GalleryFixture(id: "1 · paused", snapshot: disabled),
            GalleryFixture(id: "2 · no headphones", snapshot: noHeadphones),
            GalleryFixture(id: "3 · local only", snapshot: noPeers),
            GalleryFixture(id: "4 · headphones off", snapshot: idle),
            GalleryFixture(id: "5 · here · playing", snapshot: localHoldingPlaying),
            GalleryFixture(id: "6 · here · idle", snapshot: localHoldingIdle),
            GalleryFixture(id: "7 · peer holding", snapshot: peerHolding),
            GalleryFixture(id: "8 · transferring here", snapshot: transferringToLocal),
            GalleryFixture(id: "9 · handing off to a peer", snapshot: transferringToPeer),
            GalleryFixture(id: "10 · refused", snapshot: attentionBusy),
            GalleryFixture(id: "11 · permission", snapshot: attentionPermission),
            GalleryFixture(id: "12 · failure", snapshot: errorFailure),
            GalleryFixture(id: "13 · stress (8 targets)", snapshot: stress)
        ]
    }
}
