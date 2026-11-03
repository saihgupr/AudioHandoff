import Foundation

// MARK: - Popover 3-tier helpers (additive; no changes to MenubarViewModel.swift)

public extension MenubarViewModel {
    /// Tier-1 hero state: local stream > peer holder > fully idle.
    enum ActiveStreamHeroState {
        case localActive
        case peerHolding
        case idle
    }

    /// Notification posted when the "No headphones selected" banner asks to expand Settings.
    static let expandSettingsNotification = Notification.Name("AudioHandoffExpandSettings")

    var heroState: ActiveStreamHeroState {
        if isPlaying || localConnectedHeadphone != nil { return .localActive }
        if heroPeerHolder != nil { return .peerHolding }
        return .idle
    }

    /// First non-stale peer that is holding headphones or playing (rank order preserved).
    var heroPeerHolder: EcosystemDevice? {
        availablePeers.first(where: { $0.hasHeadphones || $0.isPlaying })
    }

    /// Tier 2: local is rendered separately; this is every non-stale peer in rank order.
    var availablePeers: [EcosystemDevice] {
        sortedPeerDevices.filter { !isStaleDevice($0) }
    }

    /// Tier 3: stale peers only (rank order preserved).
    var stalePeers: [EcosystemDevice] {
        sortedPeerDevices.filter { isStaleDevice($0) }
    }

    /// Inline card shown only when nothing else claims the banner slot.
    var noHeadphonesBanner: BannerModel? {
        guard statusSummary == "No Headphones Selected" else { return nil }
        return BannerModel(
            kind: .offline,
            key: "no-hp",
            title: "No headphones selected",
            message: "Choose which headphones AudioHandoff should manage.",
            fixTitle: "Manage"
        )
    }

    /// Banner slot with the additive no-headphones card as fallback.
    /// Keeps permission / error / busy / defend / offline priority untouched.
    var bannerToShow: BannerModel? {
        activeBanner ?? noHeadphonesBanner
    }

    func requestExpandSettings() {
        NotificationCenter.default.post(name: Self.expandSettingsNotification, object: nil)
    }

    /// Stable hash for SwiftUI animation on hero state changes.
    var heroStateHash: Int {
        switch heroState {
        case .localActive: return 0
        case .peerHolding: return 1
        case .idle: return 2
        }
    }

    /// Tier-1 primary action shared by the hero button and full-card tap.
    func performHeroPrimaryAction() {
        switch heroState {
        case .localActive:
            guard let local = localEcosystemDevice else { return }
            if local.hasHeadphones {
                disconnectHeadphones(for: local)
            } else {
                connectHeadphones(for: local)
            }
        case .peerHolding:
            // Take over: cooperative manual takeover on this Mac.
            if let local = localEcosystemDevice {
                connectHeadphones(for: local)
            }
        case .idle:
            break
        }
    }
}
