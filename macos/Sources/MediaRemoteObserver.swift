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
    public private(set) var lastStateChangeDate: Date = Date()
    
    private var pollTimer: Timer?
    private var isQuerying = false
    private let queryQueue = DispatchQueue(label: "com.saihgupr.AudioHandoff.MediaRemoteQuery", qos: .userInitiated)
    
    // Dynamic C function signatures for MediaRemote.framework
    private typealias MRRegisterFunc = @convention(c) (DispatchQueue) -> Void
    private typealias MRGetIsPlayingFunc = @convention(c) (DispatchQueue, @escaping (Bool) -> Void) -> Void
    private typealias MRGetInfoFunc = @convention(c) (DispatchQueue, @escaping (CFDictionary?) -> Void) -> Void
    private typealias MRSendCommandFunc = @convention(c) (Int32, AnyObject?) -> Bool
    
    private var mrGetIsPlaying: MRGetIsPlayingFunc?
    private var mrGetInfo: MRGetInfoFunc?
    private var mrSendCommand: MRSendCommandFunc?
    
    // Pre-compiled in-memory NSAppleScript objects for instant execution without Process spawning
    private var musicScript: NSAppleScript?
    private var spotifyScript: NSAppleScript?
    
    private let darwinNotifications: [CFString] = [
        "com.apple.MediaRemote.nowPlayingApplicationPlaybackStateDidChange" as CFString,
        "com.apple.MediaRemote.nowPlayingInfoDidChange" as CFString,
        "com.apple.MediaRemote.nowPlayingApplicationIsPlayingDidChange" as CFString
    ]
    
    private override init() {
        super.init()
        loadMediaRemoteSymbols()
        compileAppleScripts()
    }
    
    private func loadMediaRemoteSymbols() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY) else {
            return
        }
        
        if let regSym = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
            let register = unsafeBitCast(regSym, to: MRRegisterFunc.self)
            register(DispatchQueue.main)
        }
        
        if let isPlayingSym = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") {
            mrGetIsPlaying = unsafeBitCast(isPlayingSym, to: MRGetIsPlayingFunc.self)
        }
        
        if let infoSym = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") {
            mrGetInfo = unsafeBitCast(infoSym, to: MRGetInfoFunc.self)
        }
        
        if let cmdSym = dlsym(handle, "MRMediaRemoteSendCommand") {
            mrSendCommand = unsafeBitCast(cmdSym, to: MRSendCommandFunc.self)
        }
    }
    
    private func compileAppleScripts() {
        let musicSource = """
        tell application "Music"
            if player state is playing then
                return "Playing|" & (name of current track) & " - " & (artist of current track)
            else if player state is paused then
                return "Paused|" & (name of current track) & " - " & (artist of current track)
            end if
        end tell
        """
        musicScript = NSAppleScript(source: musicSource)
        _ = musicScript?.compileAndReturnError(nil)
        
        let spotifySource = """
        tell application "Spotify"
            if player state is playing then
                return "Playing|" & (name of current track) & " - " & (artist of current track)
            else if player state is paused then
                return "Paused|" & (name of current track) & " - " & (artist of current track)
            end if
        end tell
        """
        spotifyScript = NSAppleScript(source: spotifySource)
        _ = spotifyScript?.compileAndReturnError(nil)
    }
    
    public func start() {
        stop()
        setupNotifications()
        
        // Relaxed 2.5s timer fallback; Darwin and distributed notifications deliver real-time updates
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { [weak self] _ in
            self?.checkCurrentState()
        }
        checkCurrentState()
    }
    
    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        
        // Remove Darwin notification observers
        let darwinCenter = CFNotificationCenterGetDarwinNotifyCenter()
        let observerPtr = UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque())
        for notifName in darwinNotifications {
            CFNotificationCenterRemoveObserver(darwinCenter, observerPtr, CFNotificationName(notifName), nil)
        }
        
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }
    
    private func setupNotifications() {
        // 1. Register Darwin notifications for low-level MediaRemote state changes
        let darwinCenter = CFNotificationCenterGetDarwinNotifyCenter()
        let observerPtr = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        
        let darwinCallback: CFNotificationCallback = { _, observer, name, _, _ in
            guard let observer = observer else { return }
            let mySelf = Unmanaged<MediaRemoteObserver>.fromOpaque(observer).takeUnretainedValue()
            mySelf.checkCurrentState()
        }
        
        for notifName in darwinNotifications {
            CFNotificationCenterAddObserver(
                darwinCenter,
                observerPtr,
                darwinCallback,
                notifName,
                nil,
                .deliverImmediately
            )
        }
        
        // 2. Listen for Music and Spotify distributed notifications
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
            _ = self.mrSendCommand?(1, NSDictionary())
            
            // Script running players directly if needed
            if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty {
                _ = self.executeScript(source: "tell application \"Music\" to pause")
            }
            if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty {
                _ = self.executeScript(source: "tell application \"Spotify\" to pause")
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
        // 1. Check MediaRemote via private C APIs
        var mrIsPlaying: Bool? = nil
        var mrDict: [String: Any]? = nil
        
        if let getIsPlaying = mrGetIsPlaying {
            let sem = DispatchSemaphore(value: 0)
            getIsPlaying(queryQueue) { isPlaying in
                mrIsPlaying = isPlaying
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 0.15)
        }
        
        if let getInfo = mrGetInfo {
            let sem = DispatchSemaphore(value: 0)
            getInfo(queryQueue) { dict in
                if let d = dict as? [String: Any] {
                    mrDict = d
                }
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 0.15)
        }
        
        if let info = mrDict {
            let title = (info["kMRMediaRemoteNowPlayingInfoTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let album = (info["kMRMediaRemoteNowPlayingInfoAlbum"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 0.0
            
            var parts: [String] = []
            if let t = title, !t.isEmpty { parts.append(t) }
            if let a = album, !a.isEmpty { parts.append(a) }
            if let ar = artist, !ar.isEmpty { parts.append(ar) }
            let track = parts.isEmpty ? nil : parts.joined(separator: " - ")
            
            let isPlaying = (mrIsPlaying == true) || (rate > 0)
            if isPlaying {
                return (.playing, "Media", track)
            } else if track != nil || (mrIsPlaying == false && rate == 0) {
                if track != nil {
                    return (.paused, "Media", track)
                }
            }
        } else if mrIsPlaying == true {
            return (.playing, "Media", nil)
        }
        
        // 2. Direct fallback for Music app — ONLY if running (zero System Events overhead)
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty {
            if let script = musicScript {
                var error: NSDictionary?
                let res = script.executeAndReturnError(&error).stringValue ?? ""
                if !res.isEmpty {
                    let parts = res.components(separatedBy: "|")
                    if parts.count >= 2 {
                        let state: PlaybackState = parts[0] == "Playing" ? .playing : .paused
                        return (state, "Music", parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
        }
        
        // 3. Direct fallback for Spotify app — ONLY if running (zero System Events overhead)
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty {
            if let script = spotifyScript {
                var error: NSDictionary?
                let res = script.executeAndReturnError(&error).stringValue ?? ""
                if !res.isEmpty {
                    let parts = res.components(separatedBy: "|")
                    if parts.count >= 2 {
                        let state: PlaybackState = parts[0] == "Playing" ? .playing : .paused
                        return (state, "Spotify", parts[1].trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
        }
        
        // If MediaRemote reported explicitly paused with no track info
        if mrIsPlaying == false {
            return (.paused, "Media", nil)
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
        lastStateChangeDate = Date()
        
        delegate?.playbackStateDidChange(state: newState, appBundleId: app, title: track)
    }
    
    private func executeScript(source: String) -> String? {
        if let script = NSAppleScript(source: source) {
            var error: NSDictionary?
            let result = script.executeAndReturnError(&error)
            return result.stringValue
        }
        return nil
    }
    
    deinit {
        stop()
    }
}

