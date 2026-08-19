import Foundation
import AppKit
import CoreAudio
import AudioToolbox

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
    private var isMediaRemoteLoaded = false
    
    private override init() {
        super.init()
        setupMediaRemote()
    }
    
    private func setupMediaRemote() {
        if let bundle = Bundle(path: "/System/Library/PrivateFrameworks/MediaRemote.framework") {
            bundle.load()
            isMediaRemoteLoaded = true
            print("[MR] Native MediaRemote framework loaded successfully")
        } else {
            print("[MR] Failed to load MediaRemote framework bundle")
        }
    }
    
    public func start() {
        pollTimer?.invalidate()
        // Fast 0.25s poll for instant response
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.checkCurrentState()
        }
        checkCurrentState()
    }
    
    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
    
    public func sendPauseCommand() {
        typealias MRSendCommandFunc = @convention(c) (Int32, AnyObject?) -> Bool
        if let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
           let sym = dlsym(handle, "MRMediaRemoteSendCommand") {
            let sendCmd = unsafeBitCast(sym, to: MRSendCommandFunc.self)
            _ = sendCmd(1, NSDictionary()) // 1 = kMRPause
        }
        _ = runAppleScript(source: "if application \"Music\" is running then tell application \"Music\" to pause")
        _ = runAppleScript(source: "if application \"Spotify\" is running then tell application \"Spotify\" to pause")
    }
    
    public func checkCurrentState() {
        let isAudioHardwareRunning = checkCoreAudioOutputRunning()
        let mrInfo = queryMediaRemote()
        let appInfo = queryKnownApps()
        
        let isMrPlaying = (mrInfo?.rate ?? 0.0) > 0.0
        let isAppPlaying = appInfo?.isPlaying ?? false
        
        let isPlaying = isAudioHardwareRunning || isMrPlaying || isAppPlaying
        
        var detectedApp = mrInfo?.app ?? appInfo?.app
        if detectedApp == nil && isPlaying {
            detectedApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? "Media"
        }
        
        let detectedTrack = mrInfo?.track ?? appInfo?.track
        
        if isPlaying {
            updateState(newState: .playing, app: detectedApp ?? "Media", track: detectedTrack)
        } else if detectedApp != nil || detectedTrack != nil {
            updateState(newState: .paused, app: detectedApp, track: detectedTrack)
        } else {
            updateState(newState: .idle, app: nil, track: nil)
        }
    }
    
    private func checkCoreAudioOutputRunning() -> Bool {
        var defaultOutputDeviceID = AudioDeviceID(0)
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &defaultOutputDeviceID
        )
        guard status == noErr, defaultOutputDeviceID != 0 else { return false }
        
        var isRunning: UInt32 = 0
        var isRunningAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        dataSize = UInt32(MemoryLayout<UInt32>.size)
        let runStatus = AudioObjectGetPropertyData(
            defaultOutputDeviceID,
            &isRunningAddress,
            0,
            nil,
            &dataSize,
            &isRunning
        )
        return runStatus == noErr && isRunning != 0
    }
    
    private func queryMediaRemote() -> (rate: Double, app: String?, track: String?)? {
        guard isMediaRemoteLoaded,
              let reqClass = NSClassFromString("MRNowPlayingRequest") as? NSObject.Type else {
            return nil
        }
        
        var appName: String? = nil
        if let playerPath = reqClass.perform(NSSelectorFromString("localNowPlayingPlayerPath"))?.takeUnretainedValue() as? NSObject {
            if let client = playerPath.perform(NSSelectorFromString("client"))?.takeUnretainedValue() as? NSObject {
                if let disp = client.perform(NSSelectorFromString("displayName"))?.takeUnretainedValue() as? String, !disp.isEmpty {
                    appName = disp
                } else if let bundleId = client.perform(NSSelectorFromString("bundleIdentifier"))?.takeUnretainedValue() as? String, !bundleId.isEmpty {
                    appName = bundleId
                }
            }
        }
        
        if let item = reqClass.perform(NSSelectorFromString("localNowPlayingItem"))?.takeUnretainedValue() as? NSObject,
           let info = item.perform(NSSelectorFromString("nowPlayingInfo"))?.takeUnretainedValue() as? NSDictionary {
            let title = (info["kMRMediaRemoteNowPlayingInfoTitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let artist = (info["kMRMediaRemoteNowPlayingInfoArtist"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rate = (info["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber)?.doubleValue ?? 0.0
            
            var fullDesc = title
            if !artist.isEmpty {
                fullDesc = fullDesc.isEmpty ? artist : "\(fullDesc) - \(artist)"
            }
            let trackInfo = fullDesc.isEmpty ? nil : fullDesc
            
            return (rate, appName, trackInfo)
        }
        
        return nil
    }
    
    private func queryKnownApps() -> (isPlaying: Bool, app: String?, track: String?)? {
        let running = NSWorkspace.shared.runningApplications
        
        if running.contains(where: { $0.bundleIdentifier == "com.apple.Music" }) {
            if let res = runAppleScript(source: "tell application \"Music\" to if player state is playing then return (name of current track) & \" - \" & (artist of current track) else if player state is paused then return \"__PAUSED__\"") {
                if res == "__PAUSED__" {
                    return (false, "Music", nil)
                } else if !res.isEmpty {
                    return (true, "Music", res)
                }
            }
        }
        
        if running.contains(where: { $0.bundleIdentifier == "com.spotify.client" }) {
            if let res = runAppleScript(source: "tell application \"Spotify\" to if player state is playing then return (name of current track) & \" - \" & (artist of current track) else if player state is paused then return \"__PAUSED__\"") {
                if res == "__PAUSED__" {
                    return (false, "Spotify", nil)
                } else if !res.isEmpty {
                    return (true, "Spotify", res)
                }
            }
        }
        
        return nil
    }
    
    private func runAppleScript(source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let result = script.executeAndReturnError(&error)
        return result.stringValue
    }
    
    private func updateState(newState: PlaybackState, app: String?, track: String?) {
        guard newState != currentState || app != currentApp || track != currentTrack else { return }
        let oldState = currentState
        currentState = newState
        currentApp = app
        currentTrack = track
        
        print("[MR] Playback changed: \(oldState.rawValue) -> \(newState.rawValue) (\(app ?? "unknown")) [\(track ?? "No Title")]")
        fflush(stdout)
        delegate?.playbackStateDidChange(state: newState, appBundleId: app, title: track)
    }
}
