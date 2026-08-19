import Foundation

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
    private var isRegisteredWithPrivateMR = false
    
    // Function pointers for private MediaRemote APIs
    private typealias MRRegisterFunc = @convention(c) (DispatchQueue) -> Void
    private typealias MRGetStateFunc = @convention(c) (DispatchQueue, @escaping (UInt32) -> Void) -> Void
    private var mrGetState: MRGetStateFunc?
    
    private override init() {
        super.init()
        setupMediaRemoteBridge()
        setupDistributedNotifications()
    }
    
    public func start() {
        // Poll every 1.5s as fallback verification
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.checkCurrentState()
        }
        checkCurrentState()
    }
    
    public func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
    
    private func setupMediaRemoteBridge() {
        let path = "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote"
        guard let handle = dlopen(path, RTLD_NOW) else {
            print("[MR] Could not dlopen MediaRemote.framework")
            return
        }
        
        if let regSym = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
            let regFunc = unsafeBitCast(regSym, to: MRRegisterFunc.self)
            regFunc(DispatchQueue.main)
            isRegisteredWithPrivateMR = true
        }
        
        if let stateSym = dlsym(handle, "MRMediaRemoteGetNowPlayingApplicationPlaybackState") {
            mrGetState = unsafeBitCast(stateSym, to: MRGetStateFunc.self)
        }
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMediaRemoteNotification(_:)),
            name: NSNotification.Name("kMRMediaRemoteNowPlayingApplicationPlaybackStateDidChangeNotification"),
            object: nil
        )
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleMediaRemoteNotification(_:)),
            name: NSNotification.Name("kMRMediaRemoteNowPlayingInfoDidChangeNotification"),
            object: nil
        )
    }
    
    private func setupDistributedNotifications() {
        let dnc = DistributedNotificationCenter.default()
        
        // Apple Music
        dnc.addObserver(
            self,
            selector: #selector(handleAppleMusicNotification(_:)),
            name: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil
        )
        
        // Spotify
        dnc.addObserver(
            self,
            selector: #selector(handleSpotifyNotification(_:)),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil
        )
    }
    
    @objc private func handleMediaRemoteNotification(_ note: Notification) {
        checkCurrentState()
    }
    
    @objc private func handleAppleMusicNotification(_ note: Notification) {
        guard let userInfo = note.userInfo else { return }
        let stateStr = userInfo["Player State"] as? String ?? ""
        let title = userInfo["Name"] as? String
        let state: PlaybackState = (stateStr.lowercased() == "playing") ? .playing : .paused
        updateState(newState: state, app: "com.apple.Music", track: title)
    }
    
    @objc private func handleSpotifyNotification(_ note: Notification) {
        guard let userInfo = note.userInfo else { return }
        let stateStr = userInfo["Player State"] as? String ?? ""
        let title = userInfo["Name"] as? String
        let state: PlaybackState = (stateStr.lowercased() == "playing") ? .playing : .paused
        updateState(newState: state, app: "com.spotify.client", track: title)
    }
    
    public func checkCurrentState() {
        if let mrGetState = mrGetState {
            mrGetState(DispatchQueue.main) { [weak self] rawState in
                // 1: Playing, 2: Paused, 3: Stopped, 4: Interrupted
                let state: PlaybackState
                switch rawState {
                case 1: state = .playing
                case 2: state = .paused
                case 3: state = .stopped
                default: state = .idle
                }
                self?.updateState(newState: state, app: self?.currentApp ?? "system", track: self?.currentTrack)
            }
        }
    }
    
    private func updateState(newState: PlaybackState, app: String?, track: String?) {
        guard newState != currentState || app != currentApp else { return }
        let oldState = currentState
        currentState = newState
        currentApp = app
        currentTrack = track
        
        print("[MR] Playback changed: \(oldState.rawValue) -> \(newState.rawValue) (\(app ?? "unknown"))")
        delegate?.playbackStateDidChange(state: newState, appBundleId: app, title: track)
    }
}
