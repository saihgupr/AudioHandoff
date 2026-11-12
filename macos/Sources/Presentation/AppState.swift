import Foundation

/// The only states the UI is allowed to render. Precedence is fixed here, not in views.
public enum AppState: String, Equatable, Sendable, CaseIterable {
    case disabled
    case noHeadphones
    case noPeers
    case idle
    case localHoldingPlaying
    case localHoldingIdle
    case peerHolding
    case transferring
    case attention
    case error
}

public extension AppSnapshot {
    var state: AppState {
        if !isEnabled { return .disabled }
        if managedHeadphones.isEmpty { return .noHeadphones }
        if transfer != nil { return .transferring }
        if let notice, case .failure = notice { return .error }
        if notice != nil { return .attention }

        if let route {
            switch route.owner {
            case .local:
                return route.playback == .playing ? .localHoldingPlaying : .localHoldingIdle
            case .peer:
                return .peerHolding
            }
        }

        switch mesh {
        case .connected: return .idle
        case .notFound, .failed: return .noPeers
        }
    }
}
