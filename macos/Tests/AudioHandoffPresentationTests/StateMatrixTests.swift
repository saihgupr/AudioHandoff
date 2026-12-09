import XCTest
import AudioHandoffPresentation

/// One test per V2 state: the header sentence, the single verb, and the targets.
final class StateMatrixTests: XCTestCase {
    private let now = Fixtures.now

    private func model(_ snapshot: AppSnapshot) -> PopoverModel {
        PopoverPresenter.make(snapshot, now: now)
    }

    func testDisabled() {
        let snapshot = Fixtures.disabled
        XCTAssertEqual(snapshot.state, .disabled)

        let vm = model(snapshot)
        XCTAssertTrue(vm.isPaused, "A paused app announces itself above the object")
        XCTAssertNil(vm.action, "Pause has no primary verb; Resume lives in the banner")
        XCTAssertEqual(vm.hero?.tone, .muted)
        XCTAssertTrue(vm.targets.allSatisfy(\.isDisabled))

        let glyph = StatusItemPresenter.make(snapshot)
        XCTAssertEqual(glyph.symbolName, "pause.circle")
        XCTAssertTrue(
            NSImageSymbolProbe.exists(glyph.symbolName),
            "A glyph SF Symbols does not ship renders as an empty menu bar item"
        )
        XCTAssertEqual(glyph.tint, .template)
    }

    func testNoHeadphones() {
        let snapshot = Fixtures.noHeadphones
        XCTAssertEqual(snapshot.state, .noHeadphones)

        let vm = model(snapshot)
        XCTAssertNil(vm.hero, "With no object there is no header")
        XCTAssertNotNil(vm.coach)
        XCTAssertNil(vm.action)
        XCTAssertTrue(vm.targets.isEmpty)
        XCTAssertEqual(vm.coach?.actionTitle, "Choose…")
    }

    func testNoPeers() {
        let snapshot = Fixtures.noPeers
        XCTAssertEqual(snapshot.state, .noPeers)

        let vm = model(snapshot)
        XCTAssertEqual(vm.hero?.metaText, "Not connected")
        XCTAssertEqual(vm.action?.id, .connectHere)
        XCTAssertEqual(vm.action?.title, "Connect headphones here")
        XCTAssertEqual(vm.quiet, "No other devices on this network.")
        XCTAssertNil(vm.targetsTitle, "No targets means no section label")
        XCTAssertTrue(vm.targets.isEmpty)
    }

    func testIdle() {
        let snapshot = Fixtures.idle
        XCTAssertEqual(snapshot.state, .idle)

        let vm = model(snapshot)
        XCTAssertEqual(vm.hero?.metaText, "Not connected")
        XCTAssertEqual(vm.hero?.tone, .muted)
        XCTAssertEqual(vm.action?.id, .bringHere)
        XCTAssertEqual(vm.action?.kind, .primary)
        XCTAssertEqual(vm.targets.count, 2)
        XCTAssertEqual(vm.targetsTitle, "Move to")
        XCTAssertFalse(vm.targets.contains(where: \.isActive))
    }

    func testLocalHoldingPlaying() {
        let snapshot = Fixtures.localHoldingPlaying
        XCTAssertEqual(snapshot.state, .localHoldingPlaying)

        let vm = model(snapshot)
        XCTAssertEqual(vm.hero?.metaText, "Playing here · Apple Music")
        XCTAssertEqual(vm.hero?.tone, .green)
        XCTAssertEqual(vm.hero?.showsPlayingDot, true)
        XCTAssertEqual(vm.action?.id, .release)
        XCTAssertEqual(vm.action?.kind, .secondary)

        let local = snapshot.devices.first(where: \.isLocal)
        XCTAssertNotNil(local)
        XCTAssertFalse(vm.targets.contains(where: { $0.id == local?.id }), "This Mac is never its own target")

        let glyph = StatusItemPresenter.make(snapshot)
        XCTAssertEqual(glyph.symbolName, "waveform.circle.fill")
        XCTAssertEqual(glyph.tint, .green)
    }

    func testLocalHoldingIdle() {
        let snapshot = Fixtures.localHoldingIdle
        XCTAssertEqual(snapshot.state, .localHoldingIdle)

        let vm = model(snapshot)
        XCTAssertEqual(vm.hero?.metaText, "Connected here")
        XCTAssertEqual(vm.hero?.showsPlayingDot, false)
        XCTAssertEqual(vm.action?.id, .release)
        XCTAssertEqual(StatusItemPresenter.make(snapshot).symbolName, "headphones.circle.fill")
    }

    func testPeerHolding() {
        let snapshot = Fixtures.peerHolding
        XCTAssertEqual(snapshot.state, .peerHolding)

        let vm = model(snapshot)
        XCTAssertEqual(vm.hero?.metaText, "On Chris's iPhone · Apple Music")
        XCTAssertEqual(vm.hero?.tone, .blue)
        XCTAssertEqual(vm.action?.title, "Connect Headphones Here")

        let holder = vm.targets.first(where: { $0.id == "iphone-1" })
        XCTAssertEqual(holder?.isActive, true)
        XCTAssertEqual(holder?.isDisabled, true, "The holder is not a destination")
        XCTAssertEqual(holder?.accessibilityLabel, "Chris's iPhone, currently holding the headphones")

        let tv = vm.targets.first(where: { $0.id == "tv-1" })
        XCTAssertEqual(tv?.isDisabled, false)
        XCTAssertEqual(tv?.accessibilityLabel, "Living Room TV, move audio here")
    }

    func testTransferringToLocal() {
        let snapshot = Fixtures.transferringToLocal
        XCTAssertEqual(snapshot.state, .transferring)

        let vm = model(snapshot)
        XCTAssertEqual(vm.hero?.metaText, "Bringing audio here…")
        XCTAssertEqual(vm.hero?.tone, .orange)
        XCTAssertEqual(vm.action?.id, .cancel)
        XCTAssertTrue(vm.action?.isBusy ?? false)
        XCTAssertEqual(vm.action?.title, "Cancel")
        XCTAssertTrue(vm.targets.allSatisfy(\.isDisabled), "Targets lock while a transfer runs")
    }

    func testTransferringToPeerNamesTheDestination() {
        let snapshot = Fixtures.transferringToPeer
        XCTAssertEqual(snapshot.state, .transferring)

        let vm = model(snapshot)
        XCTAssertEqual(vm.hero?.metaText, "Handing off to Living Room TV…", "Never say 'here' when the audio is leaving")
    }

    func testAttentionBusy() {
        let snapshot = Fixtures.attentionBusy
        XCTAssertEqual(snapshot.state, .attention)

        let vm = model(snapshot)
        XCTAssertEqual(vm.message?.kind, .attention)
        XCTAssertEqual(vm.message?.title, "Chris's iPhone is still playing")
        XCTAssertEqual(vm.message?.primaryAction, .retryTransfer)
        XCTAssertEqual(vm.message?.secondaryAction, .openAdvancedDetails)
        XCTAssertNil(vm.action, "A message owns the primary action; there is no second button")
        XCTAssertEqual(vm.hero?.tone, .orange)
        XCTAssertEqual(StatusItemPresenter.make(snapshot).tint, .orange)
    }

    func testAttentionPermission() {
        let snapshot = Fixtures.attentionPermission
        XCTAssertEqual(snapshot.state, .attention)

        let vm = model(snapshot)
        XCTAssertEqual(vm.message?.title, "Bluetooth permission needed")
        XCTAssertEqual(vm.message?.primaryAction, .openBluetoothSettings)
        XCTAssertNil(vm.action)
    }

    func testError() {
        let snapshot = Fixtures.errorFailure
        XCTAssertEqual(snapshot.state, .error)

        let vm = model(snapshot)
        XCTAssertEqual(vm.message?.kind, .failure)
        XCTAssertEqual(vm.message?.title, "Bluetooth is unavailable")
        XCTAssertNil(vm.action)
        XCTAssertEqual(vm.hero?.tone, .red)
        XCTAssertTrue(vm.targets.allSatisfy(\.isDisabled))

        let glyph = StatusItemPresenter.make(snapshot)
        XCTAssertEqual(glyph.symbolName, "headphones.slash")
        XCTAssertEqual(glyph.tint, .red)
    }

    func testStressWrapsEveryTarget() {
        let vm = model(Fixtures.stress)
        XCTAssertEqual(vm.targets.count, 8, "Every peer stays reachable; the layout wraps")
        XCTAssertEqual(vm.targets.first?.isActive, true, "The holder sorts first")
        XCTAssertEqual(vm.targets.first?.name, "Chris's iPhone 15 Pro Max (Work Profile)")
    }
}
