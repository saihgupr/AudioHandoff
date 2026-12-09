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

/// Observes macOS media playback state.
///
/// Why this is a stream instead of a poll:
/// On current macOS a third-party process cannot read the now-playing item
/// directly — `MRNowPlayingRequest.localNowPlayingItem()` and
/// `MRMediaRemoteGetNowPlayingInfo` both come back empty, while the exact same
/// calls made by `/usr/bin/osascript` return the full dictionary. Spawning a
/// fresh `osascript` every two seconds worked, but cost ~160 ms of CPU per tick
/// (AppKit + MediaRemote re-loaded into a new process each time), and the
/// notification observers added roughly another nine spawns per twenty seconds.
///
/// Instead one long-lived AppleScript loads the framework once and prints a
/// state line each tick. The query itself costs ~0.5 ms, the app never forks
/// per poll, and the notification triggers are no longer needed because the
/// stream is already continuous.
public final class MediaRemoteObserver: NSObject {
    public static let shared = MediaRemoteObserver()

    public weak var delegate: MediaRemoteObserverDelegate?
    public private(set) var currentState: PlaybackState = .idle
    public private(set) var currentApp: String?
    public private(set) var currentTrack: String?
    public private(set) var lastStateChangeDate: Date = Date()

    private let tickInterval: Double = 0.5

    // Streaming sensor
    private var streamProcess: Process?
    private var streamError: Pipe?
    private var lineBuffer = Data()
    private var started = false
    private var streamGeneration = 0
    private var failureCount = 0
    private var lastLineAt = Date()
    private var restartWork: DispatchWorkItem?
    private var watchdog: DispatchSourceTimer?
    private var heartbeatTimer: DispatchSourceTimer?
    private let heartbeatURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("AudioHandoff-media-stream.heartbeat")
    private let streamQueue = DispatchQueue(label: "com.saihgupr.AudioHandoff.MediaRemoteStream", qos: .utility)

    // Legacy fallback (one-shot osascript) used only if the stream cannot run
    private var pollTimer: Timer?
    private var isQuerying = false
    private var consecutiveIdleCount = 0
    private let queryQueue = DispatchQueue(label: "com.saihgupr.AudioHandoff.MediaRemoteQuery", qos: .userInitiated)

    // MediaRemote C function for sending commands
    private typealias MRSendCommandFunc = @convention(c) (Int32, AnyObject?) -> Bool
    private var mrSendCommand: MRSendCommandFunc?
    private var mrFrameworkHandle: UnsafeMutableRawPointer?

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
        started = true
        consecutiveIdleCount = 0

        if resolveStreamScriptPath() != nil {
            launchStream()
        } else {
            AHLogMac("[MediaRemote] Stream script missing; using legacy polling")
            startLegacyPolling()
        }
    }

    public func stop() {
        started = false
        restartWork?.cancel()
        restartWork = nil
        watchdog?.cancel()
        watchdog = nil
        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        teardownStream()
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: - Streaming sensor

    private func launchStream() {
        guard started, streamProcess == nil, let scriptPath = resolveStreamScriptPath() else { return }

        let process = Process()
        process.launchPath = "/usr/bin/osascript"
        process.arguments = [
            scriptPath,
            String(tickInterval),
            heartbeatURL.path
        ]

        let error = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = error

        streamGeneration += 1
        let generation = streamGeneration

        process.terminationHandler = { [weak self] proc in
            DispatchQueue.main.async {
                guard let self, self.started, generation == self.streamGeneration else { return }
                self.streamProcess = nil
                self.streamError?.fileHandleForReading.readabilityHandler = nil
                self.streamError = nil
                self.lineBuffer.removeAll()

                self.failureCount += 1
                AHLogMac("[MediaRemote] Stream exited (status \(proc.terminationStatus), failure \(self.failureCount))")
                if self.failureCount >= 5 {
                    AHLogMac("[MediaRemote] Stream failing repeatedly; falling back to polling")
                    self.startLegacyPolling()
                } else {
                    self.scheduleStreamRestart(after: min(pow(2.0, Double(self.failureCount)) * 0.5, 15))
                }
            }
        }

        error.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.ingest(data)
        }

        do {
            try process.run()
        } catch {
            AHLogMac("[MediaRemote] Stream failed to launch: \(error.localizedDescription)")
            startLegacyPolling()
            return
        }

        streamProcess = process
        streamError = error
        lastLineAt = Date()
        startHeartbeat()
        startWatchdog()
        AHLogMac("[MediaRemote] Stream started (pid \(process.processIdentifier), tick \(tickInterval)s)")
    }

    private func teardownStream() {
        streamGeneration += 1
        streamError?.fileHandleForReading.readabilityHandler = nil
        streamProcess?.terminationHandler = nil
        if let process = streamProcess, process.isRunning {
            process.terminate()
        }
        streamProcess = nil
        streamError = nil
        lineBuffer.removeAll()
        try? FileManager.default.removeItem(at: heartbeatURL)
    }

    private func scheduleStreamRestart(after delay: TimeInterval) {
        restartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.started, self.streamProcess == nil else { return }
            self.restartWork = nil
            self.launchStream()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The sensor exits if this file goes stale, so it cannot keep polling
    /// after the app crashes or is force-quit.
    private func startHeartbeat() {
        heartbeatTimer?.cancel()
        writeHeartbeat()

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 5, repeating: 5, leeway: .seconds(1))
        timer.setEventHandler { [weak self] in
            self?.writeHeartbeat()
        }
        timer.resume()
        heartbeatTimer = timer
    }

    private func writeHeartbeat() {
        let url = heartbeatURL
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: Data())
        }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func startWatchdog() {
        watchdog?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(2))
        timer.setEventHandler { [weak self] in
            self?.checkStreamHealth()
        }
        timer.resume()
        watchdog = timer
    }

    private func checkStreamHealth() {
        guard started, streamProcess != nil else { return }
        guard Date().timeIntervalSince(lastLineAt) > max(tickInterval * 6, 10.0) else { return }

        AHLogMac("[MediaRemote] Stream stalled for \(Int(Date().timeIntervalSince(lastLineAt)))s; restarting")
        restartStream()
    }

    private func restartStream() {
        // Bump the generation first so the old termination handler cannot also
        // schedule a restart for a process we are replacing ourselves.
        streamGeneration += 1
        streamError?.fileHandleForReading.readabilityHandler = nil
        if let process = streamProcess {
            process.terminationHandler = nil
            if process.isRunning { process.terminate() }
        }
        streamProcess = nil
        streamError = nil
        lineBuffer.removeAll()
        lastLineAt = Date()
        failureCount += 1
        scheduleStreamRestart(after: 0.5)
    }

    /// Reads stderr from the sensor and splits it into complete lines. The
    /// buffer is only touched on `streamQueue`.
    private func ingest(_ data: Data) {
        streamQueue.async { [weak self] in
            guard let self else { return }
            self.lineBuffer.append(data)

            while let newline = self.lineBuffer.firstIndex(of: 0x0A) {
                let lineData = self.lineBuffer[self.lineBuffer.startIndex..<newline]
                self.lineBuffer.removeSubrange(self.lineBuffer.startIndex...newline)

                guard let raw = String(data: lineData, encoding: .utf8) else { continue }
                let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { continue }

                DispatchQueue.main.async {
                    guard self.started else { return }
                    self.lastLineAt = Date()
                    self.failureCount = 0
                    self.handleStreamLine(line)
                }
            }
        }
    }

    private func handleStreamLine(_ line: String) {
        // The sensor also reports AppleScript errors on the same stream; keep
        // the previous state rather than mistaking diagnostics for "idle".
        guard line == "Nothing is playing"
            || line.hasPrefix("Playing:")
            || line.hasPrefix("Paused:") else { return }

        let result = parseScriptOutput(line)
        applyResult(state: result.state, app: result.app, track: result.track)
    }

    private func resolveStreamScriptPath() -> String? {
        if let path = Bundle.main.path(forResource: "mediaInfoStream", ofType: "scpt"),
           FileManager.default.fileExists(atPath: path) {
            return path
        }
        let appBundlePath = "/Applications/AudioHandoff.app/Contents/Resources/mediaInfoStream.scpt"
        if FileManager.default.fileExists(atPath: appBundlePath) {
            return appBundlePath
        }
        let projectPath = "/Users/chrislapointe/Projects/CurrentProjects/AudioHandoff/macos/Resources/mediaInfoStream.scpt"
        if FileManager.default.fileExists(atPath: projectPath) {
            return projectPath
        }
        return nil
    }

    // MARK: - Legacy polling fallback

    private func startLegacyPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, self.started, self.pollTimer == nil else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                self?.runLegacyQuery()
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            self.pollTimer = timer
        }
        runLegacyQuery()
    }

    /// Manual refresh hook. While the stream is running the state is already
    /// continuous, so this only does work when the fallback poller is active.
    public func checkCurrentState() {
        guard streamProcess == nil else { return }
        runLegacyQuery()
    }

    private func runLegacyQuery() {
        queryQueue.async { [weak self] in
            guard let self, !self.isQuerying else { return }
            self.isQuerying = true
            defer { self.isQuerying = false }

            let result = self.executeMediaInfoQuery()

            DispatchQueue.main.async {
                self.applyResult(state: result.state, app: result.app, track: result.track)
            }
        }
    }

    private func applyResult(state: PlaybackState, app: String?, track: String?) {
        if state == .idle {
            // Debounce: require 4 consecutive idle checks (~2 seconds at 0.5s tick) before
            // dropping from active/paused to .idle.
            if currentState != .idle {
                consecutiveIdleCount += 1
                if consecutiveIdleCount < 4 { return }
            }
            consecutiveIdleCount = 0
            updateState(newState: .idle, app: nil, track: nil)
        } else {
            consecutiveIdleCount = 0
            updateState(newState: state, app: app, track: track)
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

                if playbackRate > 0 then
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
