import Foundation

public enum StatusTint: Equatable, Sendable {
    /// Monochrome template image, the menu bar default: white on a dark bar.
    case template
    case green
    case orange
    case red
}

public struct StatusItemPresentation: Equatable, Sendable {
    /// Fallback when the drawn glyph cannot be built.
    public let symbolName: String
    public let glyph: MenuBarGlyph
    public let tint: StatusTint
    public let accessibilityDescription: String
    public let tooltip: String

    public init(
        symbolName: String,
        glyph: MenuBarGlyph,
        tint: StatusTint,
        accessibilityDescription: String,
        tooltip: String
    ) {
        self.symbolName = symbolName
        self.glyph = glyph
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
        let glyph: MenuBarGlyph
        let tint: StatusTint

        switch state {
        case .disabled:
            // NOTE: arrow.triangle.2.circlepath.slash does not exist in SF Symbols;
            // asking for it yields a blank menu bar item.
            symbolName = "pause.circle"
            glyph = .slashSwap
            tint = .template
        case .noHeadphones:
            symbolName = "headphones.circle"
            glyph = .noHeadphones
            tint = .template
        case .noPeers:
            symbolName = "headphones"
            glyph = .headphones
            tint = .template
        case .idle:
            symbolName = "headphones"
            glyph = .headphones
            tint = .template
        case .localHoldingPlaying:
            symbolName = "waveform.circle.fill"
            glyph = .waveformCircle
            tint = .green
        case .localHoldingIdle:
            symbolName = "headphones.circle.fill"
            glyph = .headphones
            tint = .green
        case .peerHolding:
            // Not connected here: the mark stays the app's own and stays monochrome.
            // Swapping the shape made the app unrecognisable in the menu bar.
            symbolName = "arrow.triangle.swap"
            glyph = .headphones
            tint = .template
        case .transferring:
            symbolName = "arrow.triangle.swap"
            glyph = .swap
            tint = .orange
        case .attention:
            symbolName = "exclamationmark.circle"
            glyph = .warning
            tint = .orange
        case .error:
            symbolName = "headphones.slash"
            glyph = .headphonesSlash
            tint = .red
        }

        let status = Copy.statusText(snapshot, state: state)

        return StatusItemPresentation(
            symbolName: symbolName,
            glyph: glyph,
            tint: tint,
            accessibilityDescription: "\(Copy.appName), \(status)",
            tooltip: "\(Copy.appName): \(status)"
        )
    }
}
