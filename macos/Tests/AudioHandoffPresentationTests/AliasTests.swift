import XCTest
import AudioHandoffPresentation

/// Renaming a peer changes the name shown on this Mac, not the device's identity:
/// the peer id, the route, and hiding all keep working.
final class AliasTests: XCTestCase {
    private let now = Fixtures.now

    /// What SnapshotBuilder does after a rename: the peer id stays, the name changes.
    private func renamed(_ device: DeviceSnapshot, to name: String) -> DeviceSnapshot {
        DeviceSnapshot(
            id: device.id,
            name: name,
            platform: device.platform,
            iconName: device.iconName,
            isLocal: device.isLocal,
            playback: device.playback,
            mediaApp: device.mediaApp,
            heldHeadphoneName: device.heldHeadphoneName,
            lastSeen: device.lastSeen
        )
    }

    private func renamedRoute(
        _ route: RouteSnapshot?,
        peerID: String,
        to name: String
    ) -> RouteSnapshot? {
        guard let route, case .peer(let id, _) = route.owner, id == peerID else { return route }
        return RouteSnapshot(
            headphoneName: route.headphoneName,
            owner: .peer(id: id, name: name),
            playback: route.playback,
            mediaApp: route.mediaApp
        )
    }

    private var aliasedHolding: AppSnapshot {
        var snapshot = Fixtures.peerHolding
        snapshot.devices = snapshot.devices.map {
            $0.id == "iphone-1" ? renamed($0, to: "Kitchen iPhone") : $0
        }
        snapshot.route = renamedRoute(snapshot.route, peerID: "iphone-1", to: "Kitchen iPhone")
        return snapshot
    }

    func testAliasedPeerTargetUsesTheAlias() {
        let vm = PopoverPresenter.make(aliasedHolding, now: now)
        let target = vm.targets.first(where: { $0.id == "iphone-1" })

        XCTAssertEqual(target?.name, "Kitchen iPhone")
        XCTAssertEqual(vm.targets.first?.id, "iphone-1", "The alias must not change target ordering")
    }

    func testAliasDoesNotChangeThePeerIdentity() {
        let vm = PopoverPresenter.make(aliasedHolding, now: now)
        XCTAssertTrue(vm.targets.contains(where: { $0.id == "iphone-1" }))

        var hidden = aliasedHolding
        hidden.hiddenPeerIDs = ["iphone-1"]

        let hiddenVM = PopoverPresenter.make(hidden, now: now)
        XCTAssertFalse(hiddenVM.targets.contains(where: { $0.id == "iphone-1" }))
        XCTAssertEqual(hidden.peerDevices.map(\.id), ["tv-1"])
    }

    func testPeerHoldingHeroUsesTheAlias() {
        let vm = PopoverPresenter.make(aliasedHolding, now: now)

        XCTAssertEqual(vm.state, .peerHolding)
        XCTAssertEqual(vm.hero?.metaText, "On Kitchen iPhone · Apple Music")
        XCTAssertEqual(Copy.statusText(aliasedHolding, state: .peerHolding), "On Kitchen iPhone")
    }

    func testBusyNoticeNamesTheAliasedHolder() {
        var busy = aliasedHolding
        busy.notice = .busy(holder: "Kitchen iPhone")

        let vm = PopoverPresenter.make(busy, now: now)
        XCTAssertEqual(vm.message?.title, "Kitchen iPhone is still playing")
    }

    func testEmptyAliasFallsBackToTheReportedName() {
        // An empty alias is never written, so the snapshot carries the reported name
        // and the presenter shows it everywhere.
        let vm = PopoverPresenter.make(Fixtures.peerHolding, now: now)

        XCTAssertEqual(vm.targets.first(where: { $0.id == "iphone-1" })?.name, "Chris's iPhone")
        XCTAssertEqual(vm.hero?.metaText, "On Chris's iPhone · Apple Music")
    }
}
