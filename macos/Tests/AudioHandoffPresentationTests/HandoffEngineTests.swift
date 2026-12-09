import XCTest
import AudioHandoffPresentation

final class HandoffEngineTests: XCTestCase {
    private func node(
        _ id: String,
        holding: Bool = false,
        btLinked: Bool = false,
        playing: Bool = false,
        clock: Int64 = 0,
        manual: Bool = false,
        autoTransfer: Bool = true
    ) -> NodeState {
        NodeState(
            id: id,
            name: id,
            holding: holding,
            btLinked: btLinked || holding,
            playing: playing,
            intentClock: clock,
            manualSummon: manual,
            autoTransfer: autoTransfer
        )
    }

    func testPowerOnToIdleTVWhilePhonePlayingWithZeroClock() {
        let tv = node("tv", holding: true, playing: false, clock: 0)
        let phone = node("iphone", playing: true, clock: 0)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [tv, phone]),
            OwnerDecision(ownerId: "iphone", reason: .singlePlayer)
        )
    }

    func testPowerOnToIdleTVWhilePhonePlayingWithHigherClock() {
        let tv = node("tv", holding: true, playing: false, clock: 0)
        let phone = node("iphone", playing: true, clock: 5)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [tv, phone]),
            OwnerDecision(ownerId: "iphone", reason: .singlePlayer)
        )
    }

    func testPauseWhileHoldingDoesNotYieldToOlderBackgroundPlayer() {
        let ipad = node("ipad", holding: true, playing: false, clock: 10)
        let mac = node("mac", playing: true, clock: 5)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [ipad, mac]),
            OwnerDecision(ownerId: "ipad", reason: .keepIdleHolder)
        )
    }

    func testFreshPlayStealsFromPausedHolder() {
        let ipad = node("ipad", holding: true, playing: false, clock: 10)
        let mac = node("mac", playing: true, clock: 11)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [ipad, mac]),
            OwnerDecision(ownerId: "mac", reason: .singlePlayer)
        )
    }

    func testBothPlayingDefendsWhenHolderAutoTransferOff() {
        let iphone = node("iphone", holding: true, playing: true, clock: 4, autoTransfer: false)
        let mac = node("mac", playing: true, clock: 9, autoTransfer: true)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [iphone, mac]),
            OwnerDecision(ownerId: "iphone", reason: .holderDefending)
        )
    }

    func testBothPlayingAutoTransfersToHigherClockWhenEnabled() {
        let iphone = node("iphone", holding: true, playing: true, clock: 4, autoTransfer: true)
        let mac = node("mac", playing: true, clock: 9, autoTransfer: true)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [iphone, mac]),
            OwnerDecision(ownerId: "mac", reason: .autoTransfer)
        )
    }

    func testBothPlayingKeepsHolderWhenHolderHasHigherClock() {
        let iphone = node("iphone", holding: true, playing: true, clock: 12, autoTransfer: true)
        let mac = node("mac", playing: true, clock: 9, autoTransfer: true)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [iphone, mac]),
            OwnerDecision(ownerId: "iphone", reason: .holderDefending)
        )
    }

    func testManualSummonOverridesPlayingHolderWithAutoTransferOff() {
        let mac = node("mac", holding: true, playing: true, clock: 10, autoTransfer: false)
        let iphone = node("iphone", playing: false, clock: 11, manual: true)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [mac, iphone]),
            OwnerDecision(ownerId: "iphone", reason: .manualSummon)
        )
    }

    func testManualSummonPersistsWhileOldPlayerStillPlayingWithLowerClock() {
        let mac = node("mac", playing: true, clock: 10, autoTransfer: false)
        let iphone = node("iphone", holding: true, playing: false, clock: 11, manual: true)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [mac, iphone]),
            OwnerDecision(ownerId: "iphone", reason: .manualSummon)
        )
    }

    func testFreshPlaySupersedesEarlierManualSummon() {
        let iphone = node("iphone", holding: true, playing: false, clock: 11, manual: true)
        let mac = node("mac", playing: true, clock: 12)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [iphone, mac]),
            OwnerDecision(ownerId: "mac", reason: .singlePlayer)
        )
    }

    func testNewerManualSummonBeatsOlderManualSummon() {
        let iphone = node("iphone", clock: 11, manual: true)
        let ipad = node("ipad", clock: 12, manual: true)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [iphone, ipad]),
            OwnerDecision(ownerId: "ipad", reason: .manualSummon)
        )
    }

    func testNobodyPlayingAndNobodyHoldingReturnsNone() {
        let iphone = node("iphone", clock: 0)
        let mac = node("mac", clock: 0)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [iphone, mac]),
            OwnerDecision(ownerId: nil, reason: .none)
        )
    }

    func testNobodyPlayingWithIdleHolderKeepsHolder() {
        let tv = node("tv", holding: true, clock: 3)
        let mac = node("mac", clock: 8)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [tv, mac]),
            OwnerDecision(ownerId: "tv", reason: .keepIdleHolder)
        )
    }

    func testEqualClocksTieBreakDeterministicallyById() {
        let a = node("node-a", playing: true, clock: 7)
        let b = node("node-b", playing: true, clock: 7)
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [a, b]),
            OwnerDecision(ownerId: "node-b", reason: .singlePlayer)
        )
        XCTAssertEqual(
            HandoffEngine.resolveDesiredOwner(nodes: [b, a]),
            OwnerDecision(ownerId: "node-b", reason: .singlePlayer)
        )
    }
}
