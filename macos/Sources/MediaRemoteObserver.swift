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

/// Observes macOS media playback state using the exact same strategy as MediaStateMonitorMac:
/// Executes getMediaInfo.scpt via /usr/bin/osascript periodically (2.0s) and on notifications,
/// querying MediaRemote.framework and media app states directly via AppleScript.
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
    
    // MediaRemote C function types for sending commands
    private typealias MRRegisterFunc = @convention(c) (DispatchQueue) -> Void
    private typealias MRSendCommandFunc = @convention(c) (Int32, AnyObject?) -> Bool
    
    private var mrSendCommand: MRSendCommandFunc?
    private var mrFrameworkHandle: UnsafeMutableRawPointer?
    
    private let darwinNotifications: [CFString] = [
        "com.apple.MediaRemote.nowPlayingApplicationPlaybackStateDidChange" as CFString,
        "com.apple.MediaRemote.nowPlayingInfoDidChange" as CFString,
        "com.apple.MediaRemote.nowPlayingApplicationIsPlayingDidChange" as CFString
    ]
    
    private override init() {
        super.init()
        loadMediaRemoteFramework()
    }
    
    private func loadMediaRemoteFramework() {
        let fwPath = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        mrFrameworkHandle = dlopen(fwPath, RTLD_LAZY | RTLD_GLOBAL)
        
        if let handle = mrFrameworkHandle,
           let cmdSym = dlsym(handle, "MRMediaRemoteSendCommand") {
            mrSendCommand = unsafeBitCast(cmdSym, to: MRSendCommandFunc.self)
        }
        
        AHLogMac("[MediaRemote] Framework loaded: \(mrFrameworkHandle != nil)")
    }
    
    // MARK: - Lifecycle
    
    public func start() {
        stop()
        
        // Register for MediaRemote notifications
        if let handle = mrFrameworkHandle,
           let regSym = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
            let register = unsafeBitCast(regSym, to: MRRegisterFunc.self)
            register(DispatchQueue.main)
        }
        
        setupNotifications()
        
        // 2.0s periodic update timer (matching MediaStateMonitor StatusBarController.swift)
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
    
    // MARK: - Query Logic (mirrors MediaStateMonitorMac exactly)
    
    public func checkCurrentState() {
        queryQueue.async { [weak self] in
            guard let self = self else { return }
            if self.isQuerying { return }
            self.isQuerying = true
            defer { self.isQuerying = false }
            
            let result = self.executeMediaInfoQuery()
            
            DispatchQueue.main.async {
                if result.state == .idle {
                    // Debounce: require 2 consecutive idle checks (~4 seconds) before dropping from active/paused to .idle
                    if self.currentState != .idle {
                        self.consecutiveIdleCount += 1
                        if self.consecutiveIdleCount < 2 {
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
    
    private func executeMediaInfoQuery() -> (state: PlaybackState, app: String?, track: String?) {
        let process = Process()
        process.launchPath = "/usr/bin/osascript"
        
        if let scriptPath = resolveScriptPath() {
            process.arguments = [scriptPath]
        } else {
            process.arguments = ["-e", fallbackScriptSource]
        }
        
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe() // Swallow stderr
        
        var output = ""
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            output = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            AHLogMac("[MediaRemote] osascript execution failed: \(error.localizedDescription)")
            return (.idle, nil, nil)
        }
        
        return parseScriptOutput(output)
    }
    
    private func parseScriptOutput(_ output: String) -> (state: PlaybackState, app: String?, track: String?) {
        guard !output.isEmpty, output != "Nothing is playing" else {
            return (.idle, nil, nil)
        }
        
        let state: PlaybackState
        let remaining: String
        
        if output.hasPrefix("Playing:") {
            state = .playing
            remaining = String(output.dropFirst("Playing:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if output.hasPrefix("Paused:") {
            state = .paused
            remaining = String(output.dropFirst("Paused:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            return (.idle, nil, nil)
        }
        
        var appName: String? = nil
        var trackName: String? = nil
        
        if !remaining.isEmpty {
            if let lastPipeRange = remaining.range(of: " | ", options: .backwards) {
                trackName = String(remaining[..<lastPipeRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                appName = String(remaining[lastPipeRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                trackName = remaining
                appName = "Media App"
            }
        }
        
        return (state, appName, trackName)
    }
    
    private func resolveScriptPath() -> String? {
        if let path = Bundle.main.path(forResource: "getMediaInfo", ofType: "scpt"),
           FileManager.default.fileExists(atPath: path) {
            return path
        }
        let appBundlePath = "/Applications/AudioHandoff.app/Contents/Resources/getMediaInfo.scpt"
        if FileManager.default.fileExists(atPath: appBundlePath) {
            return appBundlePath
        }
        let projectPath = "/Users/chrislapointe/Projects/CurrentProjects/AudioHandoff/macos/Resources/getMediaInfo.scpt"
        if FileManager.default.fileExists(atPath: projectPath) {
            return projectPath
        }
        return nil
    }
    
    // MARK: - State Management
    
    private func updateState(newState: PlaybackState, app: String?, track: String?) {
        if newState == currentState && app == currentApp && track == currentTrack { return }
        AHLogMac("[MediaRemote] State: \(currentState) -> \(newState), App: \(app ?? "nil"), Track: \(track ?? "nil")")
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
    
    // Fallback AppleScript source if getMediaInfo.scpt file is not found on disk
    private let fallbackScriptSource = """
    use framework "AppKit"

    on run
        try
            set result to getMediaInfoFromMediaRemote()
            if result is not "Nothing is playing" then
                return result
            end if
        end try
        
        try
            set result to getMediaInfoFromApps()
            if result is not "Nothing is playing" then
                return result
            end if
        end try
        
        return "Nothing is playing"
    end run

    on getMediaInfoFromMediaRemote()
        try
            set MediaRemote to current application's NSBundle's bundleWithPath:"/System/Library/PrivateFrameworks/MediaRemote.framework/"
            MediaRemote's load()
            set MRNowPlayingRequest to current application's NSClassFromString("MRNowPlayingRequest")
            
            set appName to "Unknown App"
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
                            on error
                                set appName to "Media App"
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
                
                if playbackRate > 0 or playbackRate = 1 then
                    return "Playing: " & title & " - " & album & " - " & artist & " | " & appName
                else if title ≠ "" then
                    return "Paused: " & title & " - " & album & " - " & artist & " | " & appName
                end if
            end if
        end try
        return "Nothing is playing"
    end getMediaInfoFromMediaRemote

    on getMediaInfoFromApps()
        try
            tell application "System Events"
                if exists process "Music" then
                    tell application "Music"
                        if player state is playing then
                            set currentTrack to current track
                            return "Playing: " & (name of currentTrack) & " - " & (album of currentTrack) & " - " & (artist of currentTrack) & " | Music"
                        else if player state is paused then
                            set currentTrack to current track
                            return "Paused: " & (name of currentTrack) & " - " & (album of currentTrack) & " - " & (artist of currentTrack) & " | Music"
                        end if
                    end tell
                end if
            end tell
        end try
        
        try
            tell application "System Events"
                if exists process "Spotify" then
                    tell process "Spotify"
                        if frontmost then
                            return "Playing: Spotify | Spotify"
                        end if
                    end tell
                end if
            end tell
        end try
        
        try
            tell application "System Events"
                if exists process "Google Chrome" then
                    tell process "Google Chrome"
                        if frontmost then
                            return "Playing: YouTube | Chrome"
                        end if
                    end tell
                end if
            end tell
        end try
        
        return "Nothing is playing"
    end getMediaInfoFromApps
    """
}
