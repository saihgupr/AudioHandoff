import Foundation

/// Every user-visible string. Views never build sentences themselves.
public enum Copy {
    public static let appName = "AudioHandoff"
    public static let genericHeadphone = "Headphones"
    public static let thisMac = "This Mac"

    // MARK: - Actions

    public static let bringHere = "Connect Headphones Here"
    public static let connectHere = "Connect headphones here"
    public static let useHeadphones = "Use headphones here"
    public static let release = "Release headphones"
    public static let cancel = "Cancel"
    public static let tryAgain = "Try Again"
    public static let details = "Details"
    public static let openBluetoothSettings = "Open Bluetooth Settings"
    public static let chooseHeadphones = "Choose…"
    public static let resume = "Resume"

    // MARK: - Hero meta

    public static let notConnected = "Not connected"
    public static let connectedHere = "Connected here"
    public static let playingHere = "Playing here"
    public static let bringingHere = "Bringing audio here…"

    public static func onPeer(_ peer: String) -> String { "On \(peer)" }
    public static func audioOn(_ output: String) -> String { "Audio on \(output)" }
    public static func handingOff(to peer: String) -> String { "Handing off to \(peer)…" }

    // MARK: - Structure

    public static let moveToTitle = "Move to"
    public static let pausedBanner = "Automatic switching is paused"
    public static let noPeersQuiet = "No other devices on this network."

    // MARK: - Coach

    public static let coachTitle = "Choose headphones"
    public static let coachBody = "AudioHandoff needs to know which headphones it may move between your devices."

    // MARK: - Messages

    public static func busyTitle(_ holder: String) -> String { "\(holder) is still playing" }
    public static let busyBody = "Pause it there, then try again."
    public static let permissionTitle = "Bluetooth permission needed"
    public static let permissionBody = "Allow AudioHandoff to control Bluetooth in System Settings."
    public static let timeoutTitle = "No response"
    public static let timeoutBody = "The handoff didn't complete. Try again."
    public static let failureTitle = "Bluetooth is unavailable"
    public static let failureBody = "Reconnect the headphones, or check Bluetooth in System Settings."
    public static func noOutputTitle(_ device: String) -> String { "No audio output for \(device)" }
    public static let noOutputBody = "They are linked over Bluetooth, but macOS has no audio device for them. Reconnecting makes the headphones offer their audio profile again."
    public static let reconnect = "Reconnect"
    public static let openSoundSettings = "Open Sound Settings"

    // MARK: - Menus

    public static let copyHeadphoneName = "Copy Headphone Name"
    public static let pauseAutomatic = "Pause Automatic Switching"
    public static let resumeAutomatic = "Resume Automatic Switching"
    public static let settings = "Settings…"
    public static let quit = "Quit AudioHandoff"

    // MARK: - Status item / menu bar

    public static func statusText(_ snapshot: AppSnapshot, state: AppState) -> String {
        switch state {
        case .disabled:
            return "Automatic switching paused"
        case .noHeadphones:
            return "No headphones selected"
        case .noPeers:
            return "Local only"
        case .idle:
            return "Headphones not connected"
        case .localHoldingPlaying:
            return "Playing here"
        case .localHoldingIdle:
            return "Connected here, idle"
        case .peerHolding:
            if let name = snapshot.route?.owner.peerName { return "On \(name)" }
            return "On another device"
        case .transferring:
            if let target = snapshot.transfer?.target {
                switch target {
                case .local: return "Bringing audio here…"
                case .peer(_, let name): return "Handing off to \(name)…"
                }
            }
            return "Moving audio…"
        case .attention:
            return "Needs attention"
        case .error:
            return "Bluetooth unavailable"
        }
    }

    // MARK: - Targets

    public static func targetAccessibility(name: String, isActive: Bool) -> String {
        isActive ? "\(name), currently holding the headphones" : "\(name), move audio here"
    }

    /// " · Apple Music" when an app is known.
    public static func appSuffix(_ app: String?) -> String {
        guard let app, !app.isEmpty else { return "" }
        return " · \(app)"
    }

    // MARK: - Formatting

    public static func relativeTime(since date: Date, now: Date) -> String {
        let elapsed = max(0, Int(now.timeIntervalSince(date)))
        if elapsed < 5 { return "just now" }
        if elapsed < 60 { return "\(elapsed)s ago" }
        let minutes = elapsed / 60
        if minutes < 60 { return "\(minutes)m ago" }
        return "\(minutes / 60)h ago"
    }
}
