import XCTest
import AudioHandoffPresentation

/// Rules that hold across states: target ordering, staleness, message ownership,
/// copy, and gallery coverage.
final class PresenterTests: XCTestCase {
    private let now = Fixtures.now

    func testThisMacIsNeverATarget() {
        let vm = PopoverPresenter.make(Fixtures.stress, now: now)
        let localIDs = Set(Fixtures.stress.devices.filter(\.isLocal).map(\.id))

        XCTAssertTrue(vm.targets.allSatisfy { !localIDs.contains($0.id) })
        XCTAssertEqual(Set(vm.targets.map(\.id)).count, vm.targets.count)
    }

    func testHolderSortsAbovePlayingPeer() {
        let vm = PopoverPresenter.make(Fixtures.stress, now: now)
        XCTAssertEqual(vm.targets.first?.id, "peer-0", "The holder is the first thing you see")
    }

    func testEqualRankTargetsKeepAStableOrder() {
        func peer(id: String, lastSeen: Date) -> DeviceSnapshot {
            DeviceSnapshot(
                id: id,
                name: id,
                platform: "ios",
                iconName: "iphone",
                isLocal: false,
                playback: .idle,
                lastSeen: lastSeen
            )
        }

        var snapshot = Fixtures.idle
        snapshot.devices = [
            Fixtures.macBook,
            peer(id: "peer-a", lastSeen: now.addingTimeInterval(-2)),
            peer(id: "peer-b", lastSeen: now.addingTimeInterval(-30))
        ]
        let first = PopoverPresenter.make(snapshot, now: now).targets.map(\.id)

        // The other peer now spoke most recently, and the input order flipped too.
        snapshot.devices = [
            Fixtures.macBook,
            peer(id: "peer-b", lastSeen: now.addingTimeInterval(-2)),
            peer(id: "peer-a", lastSeen: now.addingTimeInterval(-30))
        ]
        let second = PopoverPresenter.make(snapshot, now: now).targets.map(\.id)

        XCTAssertEqual(first, ["peer-a", "peer-b"])
        XCTAssertEqual(second, first, "Equal-rank tiles must not swap places when heartbeats alternate")
    }

    func testStalePeerIsDimmedAndInert() {
        var snapshot = Fixtures.idle
        snapshot.devices.append(Fixtures.iPad)

        let vm = PopoverPresenter.make(snapshot, now: now)
        let stale = vm.targets.first(where: { $0.id == "ipad-1" })

        XCTAssertEqual(stale?.isStale, true)
        XCTAssertEqual(stale?.isDisabled, true)
    }

    func testPlayingTargetCarriesADot() {
        var snapshot = Fixtures.idle
        snapshot.devices[1] = Fixtures.iPhone

        let vm = PopoverPresenter.make(snapshot, now: now)
        XCTAssertEqual(vm.targets.first(where: { $0.id == "iphone-1" })?.isPlaying, true)
    }

    func testLongNamesSurvivePresentation() {
        let vm = PopoverPresenter.make(Fixtures.stress, now: now)
        let long = vm.targets.first(where: { $0.id == "peer-0" })

        XCTAssertEqual(long?.name, "Chris's iPhone 15 Pro Max (Work Profile)")
        XCTAssertTrue(long?.accessibilityLabel.contains("Chris's iPhone 15 Pro Max") ?? false)
    }

    func testMessageSuppressesTheActionBar() {
        for snapshot in [Fixtures.attentionBusy, Fixtures.attentionPermission, Fixtures.errorFailure] {
            let vm = PopoverPresenter.make(snapshot, now: now)
            XCTAssertNotNil(vm.message)
            XCTAssertNil(vm.action, "Only one primary action may exist at a time")
        }
    }

    func testEveryStateHasADistinctGlyphWhereItMatters() {
        let attention = StatusItemPresenter.make(Fixtures.attentionBusy)
        let error = StatusItemPresenter.make(Fixtures.errorFailure)
        let idle = StatusItemPresenter.make(Fixtures.idle)

        XCTAssertNotEqual(attention.symbolName, error.symbolName)
        XCTAssertNotEqual(attention.tint, error.tint)
        XCTAssertEqual(idle.tint, .template)
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.peerHolding).symbolName, "arrow.triangle.swap")
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.transferringToLocal).tint, .orange)
    }

    func testOnlyAnInFlightTransferUsesTheArrows() {
        let peer = StatusItemPresenter.make(Fixtures.peerHolding)
        let moving = StatusItemPresenter.make(Fixtures.transferringToLocal)

        XCTAssertEqual(peer.glyph, .headphones, "A peer holding must not change the app's mark")
        XCTAssertEqual(peer.tint, .template, "Not connected here stays white")
        XCTAssertEqual(moving.glyph, .swap)
        XCTAssertEqual(moving.tint, .orange)
    }

    func testLinkedHeadphonesAreNotPresentedAsTheRoute() {
        var snapshot = Fixtures.idle
        snapshot.managedHeadphones = [Fixtures.xm4Connected]
        snapshot.audioOutputName = "Mac mini Speakers"

        let vm = PopoverPresenter.make(snapshot, now: now)
        XCTAssertNil(snapshot.route, "Bluetooth connected is not an audio route")
        XCTAssertEqual(vm.hero?.metaText, "Audio on Mac mini Speakers")
        XCTAssertEqual(vm.action?.title, "Use headphones here")
        XCTAssertEqual(vm.action?.id, .connectHere)
    }

    func testLinkedWithoutAudioOutputIsNotPresentedAsBluetoothFailure() {
        var snapshot = Fixtures.idle
        snapshot.managedHeadphones = [Fixtures.xm4Connected]
        snapshot.audioOutputName = "Mac mini Speakers"
        snapshot.notice = .noAudioOutput(device: "Sony WH-1000XM4")

        let vm = PopoverPresenter.make(snapshot, now: now)
        XCTAssertEqual(vm.state, .attention, "Bluetooth works; only the audio route is missing")
        XCTAssertEqual(vm.message?.kind, .attention)
        XCTAssertEqual(vm.message?.title, "No audio output for Sony WH-1000XM4")
        XCTAssertEqual(vm.message?.primaryAction, .reconnectHeadphones, "Recovery, not a dead end")
        XCTAssertEqual(vm.message?.secondaryAction, .openSoundSettings)
        XCTAssertNil(vm.action)
        XCTAssertEqual(vm.hero?.tone, .orange)
        XCTAssertEqual(vm.hero?.metaText, "Audio on Mac mini Speakers")
    }

    func testRoutedLocalAudioKeepsTheNormalAction() {
        let vm = PopoverPresenter.make(Fixtures.idle, now: now)
        XCTAssertEqual(vm.hero?.metaText, "Not connected")
        XCTAssertEqual(vm.action?.id, .bringHere)
    }

    func testEveryFixtureDrawsAMenuBarGlyph() throws {
        for fixture in Fixtures.gallery {
            let presentation = StatusItemPresenter.make(fixture.snapshot)
            let image = presentation.glyph.image(color: nil)
            XCTAssertGreaterThan(image.size.width, 0, "\(fixture.id) glyph is blank")
            XCTAssertNotNil(image.tiffRepresentation, "\(fixture.id) glyph did not render")
        }
    }

    func testMenuBarGlyphFollowsTheMockupPerState() {
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.idle).glyph, .headphones)
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.localHoldingPlaying).glyph, .waveformCircle)
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.localHoldingIdle).glyph, .headphones)
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.noHeadphones).glyph, .noHeadphones)
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.errorFailure).glyph, .headphonesSlash)
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.peerHolding).glyph, .headphones, "The app's own mark stays put")
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.peerHolding).tint, .template, "Not connected here stays white")
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.transferringToLocal).glyph, .swap, "Only an in-flight move uses the arrows")
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.disabled).glyph, .slashSwap)
        XCTAssertEqual(StatusItemPresenter.make(Fixtures.attentionBusy).glyph, .warning)
    }

    func testEveryGlyphExistsInSFSymbols() {
        for fixture in Fixtures.gallery {
            let glyph = StatusItemPresenter.make(fixture.snapshot)
            XCTAssertTrue(NSImageSymbolProbe.exists(glyph.symbolName), "Missing status glyph: \(glyph.symbolName) (\(fixture.id))")

            let vm = PopoverPresenter.make(fixture.snapshot, now: now)
            if let hero = vm.hero {
                XCTAssertTrue(NSImageSymbolProbe.exists(hero.symbolName), "Missing hero glyph: \(hero.symbolName)")
            }
            for target in vm.targets {
                XCTAssertTrue(NSImageSymbolProbe.exists(target.symbolName), "Missing target glyph: \(target.symbolName)")
            }
        }
    }

    func testGalleryCoversEveryState() {
        let covered = Set(Fixtures.gallery.map { $0.snapshot.state })
        let missing = Set(AppState.allCases).subtracting(covered)

        XCTAssertTrue(missing.isEmpty, "Gallery is missing: \(missing.map(\.rawValue))")
        XCTAssertEqual(Set(Fixtures.gallery.map(\.id)).count, Fixtures.gallery.count)
    }

    func testHeroTextNeverRepeatsTheStatusSentence() {
        let vm = PopoverPresenter.make(Fixtures.peerHolding, now: now)
        XCTAssertFalse(vm.hero?.metaText.contains("Headphones on") ?? false)
        XCTAssertEqual(vm.hero?.metaText, "On Chris's iPhone · Apple Music")
    }

    func testRelativeTimeFormatting() {
        XCTAssertEqual(Copy.relativeTime(since: now.addingTimeInterval(-2), now: now), "just now")
        XCTAssertEqual(Copy.relativeTime(since: now.addingTimeInterval(-22), now: now), "22s ago")
        XCTAssertEqual(Copy.relativeTime(since: now.addingTimeInterval(-120), now: now), "2m ago")
        XCTAssertEqual(Copy.relativeTime(since: now.addingTimeInterval(-7200), now: now), "2h ago")
    }
}
