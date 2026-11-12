import Foundation

/// V2 popover model. One scarce object (the headphones), N claimants, one verb per state,
/// one exception path. Views render this and never derive their own copy.
public struct PopoverModel: Equatable, Sendable {
    public let state: AppState
    public let hero: HeroModel?
    public let isPaused: Bool
    public let coach: CoachModel?
    public let action: PopoverActionModel?
    public let quiet: String?
    public let targetsTitle: String?
    public let targets: [TargetModel]
    public let message: MessageModel?

    public init(
        state: AppState,
        hero: HeroModel? = nil,
        isPaused: Bool = false,
        coach: CoachModel? = nil,
        action: PopoverActionModel? = nil,
        quiet: String? = nil,
        targetsTitle: String? = nil,
        targets: [TargetModel] = [],
        message: MessageModel? = nil
    ) {
        self.state = state
        self.hero = hero
        self.isPaused = isPaused
        self.coach = coach
        self.action = action
        self.quiet = quiet
        self.targetsTitle = targetsTitle
        self.targets = targets
        self.message = message
    }

    /// The "⋯" menu only exists when there is an object to act on.
    public var showsMoreButton: Bool { hero != nil }
}

public enum HeroTone: Equatable, Sendable {
    case blue
    case green
    case orange
    case red
    case muted
}

public struct HeroModel: Equatable, Sendable {
    public let name: String
    public let metaText: String
    public let tone: HeroTone
    public let showsPlayingDot: Bool
    public let symbolName: String

    public init(
        name: String,
        metaText: String,
        tone: HeroTone,
        showsPlayingDot: Bool = false,
        symbolName: String = "headphones"
    ) {
        self.name = name
        self.metaText = metaText
        self.tone = tone
        self.showsPlayingDot = showsPlayingDot
        self.symbolName = symbolName
    }
}

public enum PopoverActionKind: Equatable, Sendable {
    case primary
    case secondary
}

public enum PopoverActionID: Equatable, Sendable {
    case bringHere
    case connectHere
    case release
    case cancel
}

public struct PopoverActionModel: Equatable, Sendable {
    public let title: String
    public let kind: PopoverActionKind
    public let id: PopoverActionID
    public let isBusy: Bool

    public init(title: String, kind: PopoverActionKind, id: PopoverActionID, isBusy: Bool = false) {
        self.title = title
        self.kind = kind
        self.id = id
        self.isBusy = isBusy
    }
}

public struct TargetModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let symbolName: String
    public let isActive: Bool
    public let isPlaying: Bool
    /// Inert: not a destination right now (the holder, a stale peer, or a locked panel).
    public let isDisabled: Bool
    /// Visually faded. The holder stays at full strength so the green route reads clearly.
    public let isDimmed: Bool
    public let isStale: Bool
    public let accessibilityLabel: String

    public init(
        id: String,
        name: String,
        symbolName: String,
        isActive: Bool,
        isPlaying: Bool,
        isDisabled: Bool,
        isDimmed: Bool,
        isStale: Bool,
        accessibilityLabel: String
    ) {
        self.id = id
        self.name = name
        self.symbolName = symbolName
        self.isActive = isActive
        self.isPlaying = isPlaying
        self.isDisabled = isDisabled
        self.isDimmed = isDimmed
        self.isStale = isStale
        self.accessibilityLabel = accessibilityLabel
    }
}

public struct CoachModel: Equatable, Sendable {
    public static let standard = CoachModel()

    public init() {}

    public var title: String { Copy.coachTitle }
    public var body: String { Copy.coachBody }
    public var actionTitle: String { Copy.chooseHeadphones }
}

public enum MessageKind: Equatable, Sendable {
    case attention
    case failure
}

public enum MessageAction: Equatable, Sendable {
    case retryTransfer
    case openBluetoothSettings
    case openSoundSettings
    case reconnectHeadphones
    case openHeadphoneSettings
    case openAdvancedDetails
}

public struct MessageModel: Equatable, Sendable {
    public let kind: MessageKind
    public let title: String
    public let body: String
    public let primaryTitle: String
    public let primaryAction: MessageAction
    public let secondaryTitle: String
    public let secondaryAction: MessageAction

    public init(
        kind: MessageKind,
        title: String,
        body: String,
        primaryTitle: String,
        primaryAction: MessageAction,
        secondaryTitle: String = Copy.details,
        secondaryAction: MessageAction = .openAdvancedDetails
    ) {
        self.kind = kind
        self.title = title
        self.body = body
        self.primaryTitle = primaryTitle
        self.primaryAction = primaryAction
        self.secondaryTitle = secondaryTitle
        self.secondaryAction = secondaryAction
    }
}
