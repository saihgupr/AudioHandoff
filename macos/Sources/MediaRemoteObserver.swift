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
    
    private override init() {
        super.init()
    }
    
    public func start() {
        pollTimer?.invalidate()
        // Fast 0.5s polling loop
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.checkCurrentState()
        }
        checkCurrentState()
    }
    
    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
    
    public func sendPauseCommand() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            typealias MRSendCommandFunc = @convention(c) (Int32, AnyObject?) -> Bool
            if let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY),
               let sym = dlsym(handle, "MRMediaRemoteSendCommand") {
                let sendCmd = unsafeBitCast(sym, to: MRSendCommandFunc.self)
                _ = sendCmd(1, NSDictionary()) // 1 = kMRPause
            }
            _ = self?.runAppleScript(source: "if application \"Music\" is running then tell application \"Music\" to pause")
            _ = self?.runAppleScript(source: "if application \"Spotify\" is running then tell application \"Spotify\" to pause")
        }
    }
    
    public func checkCurrentState() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            
            var scriptPath = Bundle.main.path(forResource: "getMediaInfo", ofType: "scpt")
            if scriptPath == nil || !FileManager.default.fileExists(atPath: scriptPath!) {
                scriptPath = "/Applications/AudioHandoff.app/Contents/Resources/getMediaInfo.scpt"
            }
            guard let path = scriptPath, FileManager.default.fileExists(atPath: path) else { return }
            
            let p = Process()
            p.launchPath = "/usr/bin/osascript"
            p.arguments = [path]
            let pipe = Pipe()
            p.standardOutput = pipe
            try? p.run()
            p.waitUntilExit()
            
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let result = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            
            DispatchQueue.main.async {
                if result.hasPrefix("Playing:") {
                    let content = result.replacingOccurrences(of: "Playing: ", with: "")
                    let parts = content.components(separatedBy: " | ")
                    let track = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let app = (parts.count > 1) ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : "Media"
                    self.updateState(newState: .playing, app: app, track: track)
                } else if result.hasPrefix("Paused:") {
                    let content = result.replacingOccurrences(of: "Paused: ", with: "")
                    let parts = content.components(separatedBy: " | ")
                    let track = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let app = (parts.count > 1) ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : "Media"
                    self.updateState(newState: .paused, app: app, track: track)
                } else {
                    self.updateState(newState: .idle, app: nil, track: nil)
                }
            }
        }
    }
    
    private func updateState(newState: PlaybackState, app: String?, track: String?) {
        if newState == currentState && app == currentApp && track == currentTrack {
            return
        }
        
        currentState = newState
        currentApp = app
        currentTrack = track
        
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.delegate?.playbackStateDidChange(state: newState, appBundleId: app, title: track)
        }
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
