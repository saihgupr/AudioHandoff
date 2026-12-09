import Foundation

/// Snapshot of one node's live audio and intent state used by the distributed
/// desired-state reconciler. Every platform evaluates the same pure function
/// over `(local + fresh peers)` so all nodes agree on who should hold audio.
public struct NodeState: Equatable, Hashable {
    public let id: String
    public let name: String
    public let holding: Bool
    public let btLinked: Bool
    public let playing: Bool
    public let intentClock: Int64
    public let manualSummon: Bool
    public let autoTransfer: Bool

    public init(
        id: String,
        name: String,
        holding: Bool,
        btLinked: Bool,
        playing: Bool,
        intentClock: Int64,
        manualSummon: Bool,
        autoTransfer: Bool
    ) {
        self.id = id
        self.name = name
        self.holding = holding
        self.btLinked = btLinked
        self.playing = playing
        self.intentClock = intentClock
        self.manualSummon = manualSummon
        self.autoTransfer = autoTransfer
    }
}

public enum OwnerReason: String, Equatable {
    case manualSummon = "manual_summon"
    case singlePlayer = "single_player"
    case autoTransfer = "auto_transfer"
    case holderDefending = "holder_defending"
    case keepIdleHolder = "keep_idle_holder"
    case none = "none"
}

public struct OwnerDecision: Equatable {
    public let ownerId: String?
    public let reason: OwnerReason

    public init(ownerId: String?, reason: OwnerReason) {
        self.ownerId = ownerId
        self.reason = reason
    }
}

public enum HandoffEngine {
    private static func isHigher(_ a: NodeState, than b: NodeState) -> Bool {
        if a.intentClock != b.intentClock {
            return a.intentClock > b.intentClock
        }
        return a.id > b.id
    }

    private static func best(in nodes: [NodeState]) -> NodeState? {
        nodes.max { isHigher($1, than: $0) }
    }

    /// Pure deterministic ownership rule shared across macOS, iOS, and Android.
    public static func resolveDesiredOwner(nodes: [NodeState]) -> OwnerDecision {
        let currentHolder = best(in: nodes.filter(\.holding))

        if let bestManual = best(in: nodes.filter(\.manualSummon)) {
            let supersededByNewPlay = nodes.contains {
                $0.playing && $0.intentClock > bestManual.intentClock
            }
            if !supersededByNewPlay {
                return OwnerDecision(ownerId: bestManual.id, reason: .manualSummon)
            }
        }

        let playingNodes = nodes.filter(\.playing)
        if playingNodes.isEmpty {
            if let holder = currentHolder {
                return OwnerDecision(ownerId: holder.id, reason: .keepIdleHolder)
            }
            return OwnerDecision(ownerId: nil, reason: .none)
        }

        if let holder = currentHolder, holder.playing {
            if !holder.autoTransfer {
                return OwnerDecision(ownerId: holder.id, reason: .holderDefending)
            }
            let winner = best(in: playingNodes)!
            let reason: OwnerReason = (winner.id == holder.id) ? .holderDefending : .autoTransfer
            return OwnerDecision(ownerId: winner.id, reason: reason)
        }

        if let holder = currentHolder {
            let eligible = playingNodes.filter { $0.intentClock >= holder.intentClock }
            if let winner = best(in: eligible) {
                return OwnerDecision(ownerId: winner.id, reason: .singlePlayer)
            }
            return OwnerDecision(ownerId: holder.id, reason: .keepIdleHolder)
        }

        let winner = best(in: playingNodes)!
        return OwnerDecision(ownerId: winner.id, reason: .singlePlayer)
    }
}
