import XCTest
import AudioHandoffPresentation

/// Hiding a device removes it from the menu bar targets and nothing else:
/// the local Mac, the route, and the popover state stay untouched.
final class HiddenPeerTests: XCTestCase {
    private let now = Fixtures.now

    private func withHidden(_ ids: Set<String>, on snapshot: AppSnapshot) -> AppSnapshot {
        var copy = snapshot
        copy.hiddenPeerIDs = ids
        return copy
    }

    func testHiddenPeerIsNotAPeerDevice() {
        let snapshot = withHidden(["iphone-1"], on: Fixtures.idle)

        XCTAssertEqual(snapshot.peerDevices.map(\.id), ["tv-1"])
    }

    func testHidingPeersNeverRemovesTheLocalDevice() {
        let snapshot = withHidden(["iphone-1", "tv-1"], on: Fixtures.idle)

        XCTAssertEqual(snapshot.localDevice?.id, "local-mac")
        XCTAssertTrue(snapshot.peerDevices.isEmpty)
    }

    func testHiddenHolderStillOwnsTheRoute() {
        let snapshot = withHidden(["iphone-1"], on: Fixtures.peerHolding)

        XCTAssertEqual(snapshot.state, .peerHolding)

        let vm = PopoverPresenter.make(snapshot, now: now)
        XCTAssertEqual(vm.state, .peerHolding)
        XCTAssertEqual(vm.hero?.metaText, "On Chris's iPhone · Apple Music")
    }

    func testHiddenHolderIsNotATarget() {
        let snapshot = withHidden(["iphone-1"], on: Fixtures.peerHolding)

        let vm = PopoverPresenter.make(snapshot, now: now)
        XCTAssertFalse(vm.targets.contains(where: { $0.id == "iphone-1" }))
        XCTAssertEqual(vm.targets.map(\.id), ["tv-1"])
    }
}
