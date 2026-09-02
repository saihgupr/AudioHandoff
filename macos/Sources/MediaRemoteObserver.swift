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
    private var isQuerying = false
    private let queryQueue = DispatchQueue(label: "com.saihgupr.AudioHandoff.MediaRemoteQuery", qos: .userInitiated)
    
    private typealias MRRegisterFunc = @convention(c) (DispatchQueue) -> Void
    private typealias MRSendCommandFunc = @convention(c) (Int32, AnyObject?) -> Bool
    
    private override init() {
        super.init()
    }
    
    public func start() {
        stop()
        setupNotifications()
        
        // Gentle 1.5s timer fallback; system distributed and MediaRemote notifications handle instantaneous changes
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.checkCurrentState()
        }
        checkCurrentState()
    }
    
    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }
    
    private func setupNotifications() {
        // Register for private MediaRemote system-wide now playing notifications
        if let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
           let sym = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
            let register = unsafeBitCast(sym, to: MRRegisterFunc.self)
            register(DispatchQueue.main)
        }
        
        let mrNotifications = [
            "kMRMediaRemoteNowPlayingInfoDidChangeNotification",
            "kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
            "kMRMediaRemoteNowPlayingApplicationPlaybackStateDidChangeNotification"
        ]
        for name in mrNotifications {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(mediaNotificationReceived),
                name: NSNotification.Name(name),
                object: nil
            )
        }
        
        // Listen for Apple Music and Spotify distributed notifications
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(mediaNotificationReceived),
            name: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil
        )
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(mediaNotificationReceived),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil
        )
    }
    
    @objc private func mediaNotificationReceived() {
        checkCurrentState()
    }
    
    public func sendPauseCommand() {
        queryQueue.async { [weak self] in
            guard let self = self else { return }
            
            // Send MediaRemote pause command (kMRPause = 1)
            if let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
               let sym = dlsym(handle, "MRMediaRemoteSendCommand") {
                let sendCmd = unsafeBitCast(sym, to: MRSendCommandFunc.self)
                _ = sendCmd(1, NSDictionary())
            }
            
            // Only script running apps directly, never invoke System Events
            if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty {
                _ = self.runAppleScript(source: "tell application \"Music\" to pause")
            }
            if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty {
                _ = self.runAppleScript(source: "tell application \"Spotify\" to pause")
            }
        }
    }
    
    public func checkCurrentState() {
        queryQueue.async { [weak self] in
            guard let self = self else { return }
            if self.isQuerying { return }
            self.isQuerying = true
            defer { self.isQuerying = false }
            
            let result = self.queryMediaInfo()
            DispatchQueue.main.async {
                self.updateState(newState: result.state, app: result.app, track: result.track)
            }
        }
    }
    
    private func queryMediaInfo() -> (state: PlaybackState, app: String?, track: String?) {
        // 1. Check MediaRemote (works across Music, Spotify, Chrome, Safari, Podcasts, VLC, etc.)
        if let bundle = Bundle(path: "/System/Library/PrivateFrameworks/MediaRemote.framework"),
           bundle.load(),
           let requestClass = NSClassFromString("MRNowPlayingRequest") as? NSObject.Type {
            
            var appName: String?
            if let playerPath = requestClass.perform(NSSelectorFromString("localNowPlayingPlayerPath"))?.takeUnretainedValue() as? NSObject,
               let client = playerPath.perform(NSSelectorFromString("client"))?.takeUnretainedValue() as? NSObject {
                if let displayName = client.perform(NSSelectorFromString("displayName"))?.takeUnretainedValue() as? String, !displayName.isEmpty {
                    appName = displayName
                } else if let bundleId = client.perform(NSSelectorFromString("bundleIdentifier"))?.takeUnretainedValue() as? String, !bundleId.isEmpty {
                    appName = bundleId
                }
            }
            
            if let item = requestClass.perform(NSSelectorFromString("localNowPlayingItem"))?.takeUnretainedValue() as? NSObject,
               let infoDict = item.perform(NSSelectorFromString("nowPlayingInfo"))?.takeUnretainedValue() as? [String: Any] {
                
                let title = (infoDict["kMRMediaRemoteNowPlayingInfoTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let album = (infoDict["kMRMediaRemoteNowPlayingInfoAlbum"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let artist = (infoDict["kMRMediaRemoteNowPlayingInfoArtist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let playbackRate = (infoDict["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 0.0
                
                var parts: [String] = []
                if let t = title, !t.isEmpty { parts.append(t) }
                if let a = album, !a.isEmpty { parts.append(a) }
                if let ar = artist, !ar.isEmpty { parts.append(ar) }
                let track = parts.joined(separator: " - ")
                let resolvedApp = appName ?? "Media"
                
                if playbackRate > 0 {
                    return (.playing, resolvedApp, track.isEmpty ? nil : track)
                } else if !parts.isEmpty {
                    return (.paused, resolvedApp, track.isEmpty ? nil : track)
                }
            }
        }
        
        // 2. Direct fallback for Music app — ONLY if running (zero System Events overhead)
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty {
            let scriptText = """
            tell application "Music"
                if player state is playing then
                    return "Playing|" & (name of current track) & " - " & (artist of current track)
                else if player state is paused then
                    return "Paused|" & (name of current track) & " - " & (artist of current track)
                end if
            end tell
            """
            if let res = runAppleScript(source: scriptText), !res.isEmpty {
                let parts = res.components(separatedBy: "|")
                if parts.count >= 2 {
                    let state: PlaybackState = parts[0] == "Playing" ? .playing : .paused
                    return (state, "Music", parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        
        // 3. Direct fallback for Spotify app — ONLY if running (zero System Events overhead)
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty {
            let scriptText = """
            tell application "Spotify"
                if player state is playing then
                    return "Playing|" & (name of current track) & " - " & (artist of current track)
                else if player state is paused then
                    return "Paused|" & (name of current track) & " - " & (artist of current track)
                end if
            end tell
            """
            if let res = runAppleScript(source: scriptText), !res.isEmpty {
                let parts = res.components(separatedBy: "|")
                if parts.count >= 2 {
                    let state: PlaybackState = parts[0] == "Playing" ? .playing : .paused
                    return (state, "Spotify", parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        
        return (.idle, nil, nil)
    }
    
    private func updateState(newState: PlaybackState, app: String?, track: String?) {
        if newState == currentState && app == currentApp && track == currentTrack {
            return
        }
        
        currentState = newState
        currentApp = app
        currentTrack = track
        
        delegate?.playbackStateDidChange(state: newState, appBundleId: app, title: track)
    }
    
    private func runAppleScript(source: String) -> String? {
        if let script = NSAppleScript(source: source) {
            var error: NSDictionary?
            let result = script.executeAndReturnError(&error)
            return result.stringValue
        }
        return nil
    }
}
