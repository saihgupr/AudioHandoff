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

/// Observes macOS media playback state using the same strategy as MediaStateMonitorMac:
/// 1. Primary: MRNowPlayingRequest via in-process ObjC dynamic reflection
/// 2. Fallback: NSAppleScript for Music/Spotify (in-process, no subprocess)
/// 3. Subprocess osascript (getMediaInfo.scpt logic inline) as final fallback
///    when in-process MRNowPlayingRequest is blocked by TCC in the app bundle context.
public final class MediaRemoteObserver: NSObject {
    public static let shared = MediaRemoteObserver()
    
    public weak var delegate: MediaRemoteObserverDelegate?
    public private(set) var currentState: PlaybackState = .idle
    public private(set) var currentApp: String?
    public private(set) var currentTrack: String?
    public private(set) var lastStateChangeDate: Date = Date()
    
    private var pollTimer: Timer?
    private var isQuerying = false
    private var consecutiveIdleCount = 0
    private let queryQueue = DispatchQueue(label: "com.saihgupr.AudioHandoff.MediaRemoteQuery", qos: .userInitiated)
    
    // MediaRemote C function types
    private typealias MRRegisterFunc = @convention(c) (DispatchQueue) -> Void
    private typealias MRSendCommandFunc = @convention(c) (Int32, AnyObject?) -> Bool
    
    private var mrSendCommand: MRSendCommandFunc?
    private var mrFrameworkHandle: UnsafeMutableRawPointer?
    
    // Selectors for dynamic MRNowPlayingRequest ObjC reflection (primary path)
    private let selLocalPlayerPath     = NSSelectorFromString("localNowPlayingPlayerPath")
    private let selClient              = NSSelectorFromString("client")
    private let selDisplayName         = NSSelectorFromString("displayName")
    private let selBundleIdentifier    = NSSelectorFromString("bundleIdentifier")
    private let selLocalNowPlayingItem = NSSelectorFromString("localNowPlayingItem")
    private let selNowPlayingInfo      = NSSelectorFromString("nowPlayingInfo")
    private let selMetadata            = NSSelectorFromString("metadata")
    private let selTitle               = NSSelectorFromString("title")
    private let selTrackArtistName     = NSSelectorFromString("trackArtistName")
    private let selAlbumName           = NSSelectorFromString("albumName")
    private let selPlaybackRate        = NSSelectorFromString("playbackRate")
    
    // Concurrency and rate limiting for fallback osascript subprocess
    private var isRunningOsascript = false
    private var lastOsascriptTime: Date = .distantPast
    private let osascriptLock = NSLock()
    private var musicScript: NSAppleScript?
    private var spotifyScript: NSAppleScript?
    
    private let darwinNotifications: [CFString] = [
        "com.apple.MediaRemote.nowPlayingApplicationPlaybackStateDidChange" as CFString,
        "com.apple.MediaRemote.nowPlayingInfoDidChange" as CFString,
        "com.apple.MediaRemote.nowPlayingApplicationIsPlayingDidChange" as CFString
    ]
    
    private override init() {
        super.init()
        loadMediaRemoteFramework()
        compileAppleScripts()
    }
    
    private func loadMediaRemoteFramework() {
        let fwPath = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        mrFrameworkHandle = dlopen(fwPath, RTLD_LAZY | RTLD_GLOBAL)
        
        if let handle = mrFrameworkHandle,
           let cmdSym = dlsym(handle, "MRMediaRemoteSendCommand") {
            mrSendCommand = unsafeBitCast(cmdSym, to: MRSendCommandFunc.self)
        }
        
        AHLogMac("[MediaRemote] Framework loaded: \(mrFrameworkHandle != nil), MRNowPlayingRequest: \(NSClassFromString("MRNowPlayingRequest") != nil)")
    }
    
    private func compileAppleScripts() {
        // Music: "Playing|title|album|artist" or "Paused|title|album|artist"
        let musicSource = """
        tell application "Music"
            if player state is playing then
                set t to current track
                return "Playing|" & (name of t) & "|" & (album of t) & "|" & (artist of t)
            else if player state is paused then
                set t to current track
                return "Paused|" & (name of t) & "|" & (album of t) & "|" & (artist of t)
            end if
        end tell
        """
        musicScript = NSAppleScript(source: musicSource)
        _ = musicScript?.compileAndReturnError(nil)
        
        // Spotify: "Playing|title|album|artist" or "Paused|title|album|artist"
        let spotifySource = """
        tell application "Spotify"
            if player state is playing then
                set t to current track
                return "Playing|" & (name of t) & "|" & (album of t) & "|" & (artist of t)
            else if player state is paused then
                set t to current track
                return "Paused|" & (name of t) & "|" & (album of t) & "|" & (artist of t)
            end if
        end tell
        """
        spotifyScript = NSAppleScript(source: spotifySource)
        _ = spotifyScript?.compileAndReturnError(nil)
    }
    
    // MARK: - Lifecycle
    
    public func start() {
        stop()
        
        // Register for MediaRemote notifications — must be on main queue
        if let handle = mrFrameworkHandle,
           let regSym = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
            let register = unsafeBitCast(regSym, to: MRRegisterFunc.self)
            register(DispatchQueue.main)
        }
        
        setupNotifications()
        
        // 2.0s safety-net timer on main RunLoop (matching StatusBarController.swift)
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
                self?.checkCurrentState()
            }
            RunLoop.main.add(timer, forMode: .common)
            self.pollTimer = timer
        }
        
        checkCurrentState()
    }
    
    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        
        let darwinCenter = CFNotificationCenterGetDarwinNotifyCenter()
        let observerPtr = UnsafeRawPointer(Unmanaged.passUnretained(self).toOpaque())
        for notifName in darwinNotifications {
            CFNotificationCenterRemoveObserver(darwinCenter, observerPtr, CFNotificationName(notifName), nil)
        }
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }
    
    private func setupNotifications() {
        let darwinCenter = CFNotificationCenterGetDarwinNotifyCenter()
        let observerPtr = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        
        let darwinCallback: CFNotificationCallback = { _, observer, _, _, _ in
            guard let observer = observer else { return }
            let mySelf = Unmanaged<MediaRemoteObserver>.fromOpaque(observer).takeUnretainedValue()
            mySelf.checkCurrentState()
        }
        
        for notifName in darwinNotifications {
            CFNotificationCenterAddObserver(darwinCenter, observerPtr, darwinCallback, notifName, nil, .deliverImmediately)
        }
        
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(mediaNotificationReceived),
            name: NSNotification.Name("com.apple.Music.playerInfo"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(mediaNotificationReceived),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"), object: nil)
    }
    
    @objc private func mediaNotificationReceived() {
        checkCurrentState()
    }
    
    public func sendPauseCommand() {
        queryQueue.async { [weak self] in
            guard let self = self else { return }
            _ = self.mrSendCommand?(1, NSDictionary())   // kMRPause = 1
            
            if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty {
                self.runInlineScript(source: "tell application \"Music\" to pause")
            }
            if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty {
                self.runInlineScript(source: "tell application \"Spotify\" to pause")
            }
        }
    }
    
    // MARK: - Query Dispatch
    
    public func checkCurrentState() {
        queryQueue.async { [weak self] in
            guard let self = self else { return }
            if self.isQuerying { return }
            self.isQuerying = true
            defer { self.isQuerying = false }
            
            let result = self.queryMediaInfo()
            
            DispatchQueue.main.async {
                if result.state == .idle {
                    // Debounce: If we previously had active/paused media, require 3 consecutive idle checks
                    // (~6 seconds) before dropping to .idle, to avoid flipping on sporadic query drops.
                    if self.currentState != .idle {
                        self.consecutiveIdleCount += 1
                        if self.consecutiveIdleCount < 3 {
                            return
                        }
                    }
                    self.consecutiveIdleCount = 0
                    self.updateState(newState: .idle, app: nil, track: nil)
                } else {
                    self.consecutiveIdleCount = 0
                    self.updateState(newState: result.state, app: result.app, track: result.track)
                }
            }
        }
    }
    
    // MARK: - Query Logic (mirrors getMediaInfo.scpt from MediaStateMonitorMac)
    
    private func queryMediaInfo() -> (state: PlaybackState, app: String?, track: String?) {
        // Step 1: In-process MRNowPlayingRequest ObjC reflection (fastest, no subprocess)
        if let result = queryMRNowPlayingRequest() {
            return result
        }
        
        // Step 2: App-specific fallbacks via in-process NSAppleScript
        //         (getMediaInfoFromApps equivalent — Music, Spotify, Chrome)
        if let result = queryAppFallbacks() {
            return result
        }
        
        // Step 3: Only if MRNowPlayingRequest class is unavailable in-process,
        //         fall back to the osascript subprocess.
        //         If MRNowPlayingRequest is loaded, we already confirmed in-process that no media is playing;
        //         do NOT run subprocesses while idle!
        if NSClassFromString("MRNowPlayingRequest") == nil {
            if let result = queryViaOsascript() {
                return result
            }
        }
        
        return (.idle, nil, nil)
    }
    
    // MARK: - Step 1: Dynamic ObjC MRNowPlayingRequest reflection
    
    private func queryMRNowPlayingRequest() -> (state: PlaybackState, app: String?, track: String?)? {
        guard let cls = NSClassFromString("MRNowPlayingRequest") as? NSObject.Type else {
            return nil
        }
        
        // App name: localNowPlayingPlayerPath -> client -> displayName / bundleIdentifier
        var appName = "Media App"
        if cls.responds(to: selLocalPlayerPath),
           let playerPath = cls.perform(selLocalPlayerPath)?.takeUnretainedValue() as? NSObject,
           playerPath.responds(to: selClient),
           let client = playerPath.perform(selClient)?.takeUnretainedValue() as? NSObject {
            if client.responds(to: selDisplayName),
               let name = client.perform(selDisplayName)?.takeUnretainedValue() as? String, !name.isEmpty {
                appName = name
            } else if client.responds(to: selBundleIdentifier),
                      let bid = client.perform(selBundleIdentifier)?.takeUnretainedValue() as? String, !bid.isEmpty {
                appName = bid
            }
        }
        
        // Media item
        guard cls.responds(to: selLocalNowPlayingItem) else { return nil }
        guard let itemRetained = cls.perform(selLocalNowPlayingItem)?.takeUnretainedValue(),
              let item = itemRetained as? NSObject else {
            return nil
        }
        
        var title = ""
        var album = ""
        var artist = ""
        var rate = 0.0
        
        // 1. Check item.metadata (MRContentItemMetadata) — modern macOS (Sonoma, Sequoia, etc.)
        if item.responds(to: selMetadata),
           let metadata = item.perform(selMetadata)?.takeUnretainedValue() as? NSObject {
            if metadata.responds(to: selTitle),
               let t = metadata.perform(selTitle)?.takeUnretainedValue() as? String {
                title = t.trimmed
            }
            if metadata.responds(to: selTrackArtistName),
               let a = metadata.perform(selTrackArtistName)?.takeUnretainedValue() as? String {
                artist = a.trimmed
            }
            if metadata.responds(to: selAlbumName),
               let alb = metadata.perform(selAlbumName)?.takeUnretainedValue() as? String {
                album = alb.trimmed
            }
            if metadata.responds(to: selPlaybackRate),
               let r = metadata.perform(selPlaybackRate)?.takeUnretainedValue() as? NSNumber {
                rate = r.doubleValue
            }
        }
        
        // 2. Check item.nowPlayingInfo() dictionary (legacy macOS or supplementary info)
        if item.responds(to: selNowPlayingInfo),
           let infoDict = item.perform(selNowPlayingInfo)?.takeUnretainedValue() as? NSDictionary {
            if title.isEmpty, let t = infoDict["kMRMediaRemoteNowPlayingInfoTitle"] as? String {
                title = t.trimmed
            }
            if album.isEmpty, let a = infoDict["kMRMediaRemoteNowPlayingInfoAlbum"] as? String {
                album = a.trimmed
            }
            if artist.isEmpty, let ar = infoDict["kMRMediaRemoteNowPlayingInfoArtist"] as? String {
                artist = ar.trimmed
            }
            if rate == 0.0, let r = infoDict["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber {
                rate = r.doubleValue
            }
        }
        
        let track = [title, album, artist].filter { !$0.isEmpty }.joined(separator: " - ").nonEmpty
        
        if rate > 0 {
            return (.playing, appName, track)
        } else if !title.isEmpty {
            return (.paused, appName, track)
        }
        return nil
    }
    
    // MARK: - Step 2: osascript subprocess (mirrors getMediaInfoFromMediaRemote in getMediaInfo.scpt)
    //         Only invoked when in-process reflection is unavailable. Cooldown + terminationHandler to avoid leaks.
    
    private func queryViaOsascript() -> (state: PlaybackState, app: String?, track: String?)? {
        osascriptLock.lock()
        guard !isRunningOsascript else {
            osascriptLock.unlock()
            return nil
        }
        let now = Date()
        guard now.timeIntervalSince(lastOsascriptTime) >= 3.0 else {
            osascriptLock.unlock()
            return nil
        }
        isRunningOsascript = true
        lastOsascriptTime = now
        osascriptLock.unlock()
        
        defer {
            osascriptLock.lock()
            isRunningOsascript = false
            osascriptLock.unlock()
        }
        
        // Inline AppleScript source mirroring getMediaInfoFromMediaRemote() from getMediaInfo.scpt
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
                            set appName to client's displayName()
                        on error
                            try
                                set appName to client's bundleIdentifier()
                            end try
                        end try
                    end if
                end if
            end try
            set infoDict to MRNowPlayingRequest's localNowPlayingItem()'s nowPlayingInfo()
            if infoDict is not missing value then
                set title to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoTitle") as text
                set album to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoAlbum") as text
                set artist to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoArtist") as text
                set playbackRate to (infoDict's valueForKey:"kMRMediaRemoteNowPlayingInfoPlaybackRate") as real
                if playbackRate > 0 then
                    return "PLAYING\t" & appName & "\t" & title & "\t" & album & "\t" & artist
                else if title is not "" then
                    return "PAUSED\t" & appName & "\t" & title & "\t" & album & "\t" & artist
                end if
            end if
        end try
        return "NOTHING"
        """
        
        let process = Process()
        process.launchPath = "/usr/bin/osascript"
        process.arguments = ["-e", scriptSource]
        
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()   // swallow stderr
        
        let sem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            sem.signal()
        }
        
        do {
            try process.run()
        } catch {
            return nil
        }
        
        let waitResult = sem.wait(timeout: .now() + .milliseconds(1500))
        if waitResult == .timedOut {
            process.terminationHandler = nil
            process.terminate()
            try? pipe.fileHandleForReading.close()
            return nil
        }
        
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        try? pipe.fileHandleForReading.close()
        let output = String(data: data, encoding: .utf8)?.trimmed ?? ""
        
        AHLogMac("[MediaRemote] osascript result: \(output)")
        
        guard !output.isEmpty, !output.hasPrefix("NOTHING") else { return nil }
        
        let parts = output.components(separatedBy: "\t")
        guard parts.count >= 2 else { return nil }
        
        let stateStr = parts[0]
        let appName  = parts[1].nonEmpty ?? "Media App"
        let title    = parts.count > 2 ? parts[2] : ""
        let album    = parts.count > 3 ? parts[3] : ""
        let artist   = parts.count > 4 ? parts[4] : ""
        
        let track = [title, album, artist].filter { !$0.trimmed.isEmpty }.joined(separator: " - ").nonEmpty
        let state: PlaybackState = stateStr == "PLAYING" ? .playing : .paused
        
        return (state, appName, track)
    }
    
    // MARK: - Step 3: App-specific NSAppleScript fallbacks (in-process, no subprocess)
    //         Mirrors getMediaInfoFromApps() in getMediaInfo.scpt
    
    private func queryAppFallbacks() -> (state: PlaybackState, app: String?, track: String?)? {
        // Music — only if running
        if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty,
           let result = runCompiledScript(musicScript, appName: "Music") {
            return result
        }
        
        // Spotify — only if running
        let spotifyApps = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client")
        if !spotifyApps.isEmpty {
            if let result = runCompiledScript(spotifyScript, appName: "Spotify") {
                return result
            }
            // Frontmost check per getMediaInfo.scpt
            if spotifyApps.first?.isActive == true {
                return (.playing, "Spotify", nil)
            }
        }
        
        // Chrome — frontmost per getMediaInfo.scpt
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first?.isActive == true {
            return (.playing, "Chrome", nil)
        }
        
        return nil
    }
    
    private func runCompiledScript(_ script: NSAppleScript?, appName: String) -> (state: PlaybackState, app: String?, track: String?)? {
        guard let script = script else { return nil }
        var error: NSDictionary?
        let res = script.executeAndReturnError(&error).stringValue ?? ""
        guard !res.isEmpty else { return nil }
        
        let parts = res.components(separatedBy: "|")
        let state: PlaybackState = parts[0] == "Playing" ? .playing : .paused
        let title  = parts.count > 1 ? parts[1].trimmed : ""
        let album  = parts.count > 2 ? parts[2].trimmed : ""
        let artist = parts.count > 3 ? parts[3].trimmed : ""
        let track  = [title, album, artist].filter { !$0.isEmpty }.joined(separator: " - ").nonEmpty
        
        return (state, appName, track)
    }
    
    // MARK: - State management
    
    private func updateState(newState: PlaybackState, app: String?, track: String?) {
        if newState == currentState && app == currentApp && track == currentTrack { return }
        currentState = newState
        currentApp = app
        currentTrack = track
        lastStateChangeDate = Date()
        delegate?.playbackStateDidChange(state: newState, appBundleId: app, title: track)
    }
    
    @discardableResult
    private func runInlineScript(source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var error: NSDictionary?
        return script.executeAndReturnError(&error).stringValue
    }
    
    deinit {
        stop()
        if let handle = mrFrameworkHandle { dlclose(handle) }
    }
}

// MARK: - String helpers

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonEmpty: String? { trimmed.isEmpty ? nil : trimmed }
}
