import Foundation
import AppKit

public enum PlaybackState: String, Codable {
    case playing = "playing"
    case paused = "paused"
    case stopped = "stopped"
    case idle = "idle"
}

public protocol MediaRemoteObserverDelegate: AnyObject {
    func playbackStateDidChange(state: PlaybackState, appBundleId: String?, title: String?)
}

public final class MediaRemoteObserver: NSObject {
    public static let shared = MediaRemoteObserver()
    
    public weak var delegate: MediaRemoteObserverDelegate?
    public private(set) var currentState: PlaybackState = .idle
    public private(set) var currentApp: String?
    public private(set) var currentTrack: String?
    
    private var pollTimer: Timer?
    private var compiledScript: NSAppleScript?
    
    private override init() {
        super.init()
        setupAppleScript()
    }
    
    public func start() {
        pollTimer?.invalidate()
        // Fast 0.5s poll
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.checkCurrentState()
        }
        checkCurrentState()
    }
    
    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
    
    private func setupAppleScript() {
        let scriptSource = """
        use framework "AppKit"
        try
            set MediaRemote to current application's NSBundle's bundleWithPath:"/System/Library/PrivateFrameworks/MediaRemote.framework/"
            MediaRemote's load()
            set MRNowPlayingRequest to current application's NSClassFromString("MRNowPlayingRequest")
            
            set appName to "Media App"
            try
                set playerPath to MRNowPlayingRequest's localNowPlayingPlayerPath()
                if playerPath is not missing value then
                    set client to playerPath's client()
                    if client is not missing value then
                        try
                            set appName to (client's displayName()) as text
                        end try
                    end if
                end if
            end try
            
            set infoDict to MRNowPlayingRequest's localNowPlayingItem()'s nowPlayingInfo()
            if infoDict is not missing value then
                set title to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoTitle") as text
                set playbackRate to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoPlaybackRate") as real
                if playbackRate = 1 then
                    return "Playing:" & appName & ":" & title
                else if title ≠ "" then
                    return "Paused:" & appName & ":" & title
                end if
            end if
        end try
        return "Nothing"
        """
        compiledScript = NSAppleScript(source: scriptSource)
        var error: NSDictionary?
        compiledScript?.compileAndReturnError(&error)
        if let err = error {
            print("[MR] AppleScript compile error: \(err)")
        } else {
            print("[MR] AppleScript media state engine compiled successfully")
        }
    }
    
    public func checkCurrentState() {
        guard let script = compiledScript else { return }
        
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        let output = result.stringValue ?? "Nothing"
        
        if output.hasPrefix("Playing:") {
            let parts = output.components(separatedBy: ":")
            let app = parts.count > 1 ? parts[1] : "Media"
            let title = parts.count > 2 ? parts[2] : ""
            updateState(newState: .playing, app: app, track: title)
        } else if output.hasPrefix("Paused:") {
            let parts = output.components(separatedBy: ":")
            let app = parts.count > 1 ? parts[1] : "Media"
            let title = parts.count > 2 ? parts[2] : ""
            updateState(newState: .paused, app: app, track: title)
        } else {
            updateState(newState: .idle, app: nil, track: nil)
        }
    }
    
    private func updateState(newState: PlaybackState, app: String?, track: String?) {
        guard newState != currentState || app != currentApp else { return }
        let oldState = currentState
        currentState = newState
        currentApp = app
        currentTrack = track
        
        print("[MR] Playback changed: \(oldState.rawValue) -> \(newState.rawValue) (\(app ?? "unknown")) [\(track ?? "No Title")]")
        fflush(stdout)
        delegate?.playbackStateDidChange(state: newState, appBundleId: app, title: track)
    }
}
