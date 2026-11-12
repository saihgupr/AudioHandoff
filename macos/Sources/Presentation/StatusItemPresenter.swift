import Foundation

public enum StatusTint: Equatable, Sendable {
    /// Monochrome template image, the menu bar default.
    case template
    case green
    case orange
    case red
}

public struct StatusItemPresentation: Equatable, Sendable {
    public let symbolName: String
    public let tint: StatusTint
    public let accessibilityDescription: String
    public let tooltip: String

    public init(symbolName: String, tint: StatusTint, accessibilityDescription: String, tooltip: String) {
        self.symbolName = symbolName
        self.tint = tint
        self.accessibilityDescription = accessibilityDescription
        self.tooltip = tooltip
    }
}

/// One glyph per state. The menu bar never decides its own appearance.
public enum StatusItemPresenter {
    public static func make(_ snapshot: AppSnapshot) -> StatusItemPresentation {
        let state = snapshot.state
        let symbolName: String
        let tint: StatusTint

        switch state {
        case .disabled:
            // NOTE: arrow.triangle.2.circlepath.slash does not exist in SF Symbols;
            // asking for it yields a blank menu bar item.
            symbolName = "pause.circle"
            tint = .template
        case .noHeadphones:
            symbolName = "headphones.circle"
            tint = .template
        case .noPeers:
            symbolName = "headphones"
            tint = .template
        case .idle:
            symbolName = "headphones"
            tint = .template
        case .localHoldingPlaying:
            symbolName = "waveform.circle.fill"
            tint = .green
        case .localHoldingIdle:
            symbolName = "headphones.circle.fill"
            tint = .green
        case .peerHolding:
            symbolName = "arrow.triangle.swap"
            tint = .template
        case .transferring:
            symbolName = "arrow.triangle.swap"
            tint = .orange
        case .attention:
            symbolName = "exclamationmark.circle"
            tint = .orange
        case .error:
            symbolName = "headphones.slash"
            tint = .red
        }

        let status = Copy.statusText(snapshot, state: state)

        return StatusItemPresentation(
            symbolName: symbolName,
            tint: tint,
            accessibilityDescription: "\(Copy.appName), \(status)",
            tooltip: "\(Copy.appName): \(status)"
        )
    }
}
