import AudioToolbox
import CoreAudio
import Foundation

/// CoreAudio tap that reports whether the default output device is currently
/// producing non-silent audio.
///
/// MediaRemoteObserver cannot see every sound source on the Mac (notably
/// AirPlay-receiver audio and untracked players). When such audio is flowing,
/// the Mac must defend its headphones instead of yielding them to a
/// REQUEST_AUDIO peer. This monitor attaches a lightweight observer IOProc
/// to the current default output device, measures RMS on the IO thread, and
/// remembers the last time audible (non-silent) output was observed.
///
/// Defensive by design: any failure to attach, start, or interpret the
/// device format degrades to "inactive" (never crashes, never blocks audio).
public final class AudioActivityMonitor {
    public static let shared = AudioActivityMonitor()

    private enum SampleFormat {
        case float32
        case int16
    }

    /// Audio observed more recently than this counts as "active".
    private static let activityWindow: TimeInterval = 2.0
    /// RMS below this counts as silence (~-80 dBFS for float samples).
    private static let floatSilenceThreshold = 1e-4
    /// Float-threshold equivalent for 16-bit samples (1e-4 * 32768).
    private static let int16SilenceThreshold = 3.0
    /// Upper bound on samples examined per IO cycle (stride the rest).
    private static let maxSamplesPerCycle = 2048
    private static let sampleStride = 4

    private let lock = NSLock()
    private var firstAudibleUptime: TimeInterval = 0
    private var lastAudibleUptime: TimeInterval = 0
    private var hasNotifiedActive: Bool = false
    private var lastRMSLogUptime: TimeInterval = 0
    private var deviceID: AudioDeviceID = kAudioObjectUnknown
    private var ioProcID: AudioDeviceIOProcID?
    private var format: SampleFormat = .float32
    private var running = false
    private var listenerInstalled = false
    private let listenerQueue = DispatchQueue(label: "com.audiohandoff.audioactivity", qos: .utility)

    /// Callback fired when non-silent audio transitions from idle to sustained active (>= 0.4s)
    public var onAudioBecameSustainedActive: (() -> Void)?

    private init() {}

    /// Non-capturing IOProc trampoline; the monitor is recovered via clientData.
    private static let ioProc: AudioDeviceIOProc = { _, _, _, _, outputData, _, clientData in
        guard let clientData = clientData else { return noErr }
        let monitor = Unmanaged<AudioActivityMonitor>.fromOpaque(clientData).takeUnretainedValue()
        monitor.handleOutputData(outputData)
        return noErr
    }

    /// True when non-silent audio was observed on the default output within
    /// the last ~2 seconds.
    public var isActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard lastAudibleUptime > 0 else { return false }
        return (ProcessInfo.processInfo.systemUptime - lastAudibleUptime) < Self.activityWindow
    }

    /// True when non-silent audio was observed within the activity window,
    /// and has been sustained for at least `minDuration` seconds (to filter short UI alert chimes).
    public func isSustainedActive(minDuration: TimeInterval = 0.4) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard lastAudibleUptime > 0, firstAudibleUptime > 0 else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        guard (now - lastAudibleUptime) < Self.activityWindow else { return false }
        return (lastAudibleUptime - firstAudibleUptime) >= minDuration
    }

    /// Seconds since non-silent audio was last observed; nil if never seen.
    public var secondsSinceLastAudio: Double? {
        lock.lock()
        defer { lock.unlock() }
        guard lastAudibleUptime > 0 else { return nil }
        return ProcessInfo.processInfo.systemUptime - lastAudibleUptime
    }

    public func start() {
        lock.lock()
        guard !running else { lock.unlock(); return }
        running = true
        lock.unlock()
        installDefaultDeviceListener()
        attach()
    }

    public func stop() {
        lock.lock()
        running = false
        lock.unlock()
        removeDefaultDeviceListener()
        detach()
    }

    // MARK: - Attach / detach

    private func attach() {
        lock.lock()
        defer { lock.unlock() }
        detachLocked()
        guard let device = Self.defaultOutputDeviceID() else {
            AHLogMac("[AudioActivity] No default output device; staying inactive")
            return
        }
        let (devName, devUID) = Self.deviceIdentity(of: device)
        AHLogMac("[AudioActivity] attached to \(devName) (UID: \(devUID), id: \(device))")
        Self.logStreamFormat(of: device)
        guard let fmt = Self.sampleFormat(of: device) else {
            AHLogMac("[AudioActivity] Unsupported IOProc format on default output; staying inactive")
            return
        }
        var procID: AudioDeviceIOProcID?
        let clientData = Unmanaged.passUnretained(self).toOpaque()
        var status = AudioDeviceCreateIOProcID(device, Self.ioProc, clientData, &procID)
        guard status == noErr, let created = procID else {
            AHLogMac("[AudioActivity] AudioDeviceCreateIOProcID failed: \(status)")
            return
        }
        status = AudioDeviceStart(device, created)
        guard status == noErr else {
            AHLogMac("[AudioActivity] AudioDeviceStart failed: \(status)")
            AudioDeviceDestroyIOProcID(device, created)
            return
        }
        deviceID = device
        ioProcID = created
        format = fmt
    }

    private func detach() {
        lock.lock()
        defer { lock.unlock() }
        detachLocked()
    }

    private func detachLocked() {
        if let procID = ioProcID, deviceID != kAudioObjectUnknown {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        ioProcID = nil
        deviceID = kAudioObjectUnknown
        firstAudibleUptime = 0
        lastAudibleUptime = 0
        hasNotifiedActive = false
        lastRMSLogUptime = 0
    }

    private func handleDefaultDeviceChanged() {
        lock.lock()
        let shouldRun = running
        lock.unlock()
        guard shouldRun else { return }
        AHLogMac("[AudioActivity] Default output changed; re-attaching")
        attach()
    }

    private func installDefaultDeviceListener() {
        lock.lock()
        guard !listenerInstalled else { lock.unlock(); return }
        listenerInstalled = true
        lock.unlock()
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &addr, listenerQueue
        ) { [weak self] _, _ in
            self?.handleDefaultDeviceChanged()
        }
        if status != noErr {
            AHLogMac("[AudioActivity] Default-output listener install failed: \(status)")
            lock.lock()
            listenerInstalled = false
            lock.unlock()
        }
    }

    private func removeDefaultDeviceListener() {
        lock.lock()
        guard listenerInstalled else { lock.unlock(); return }
        listenerInstalled = false
        lock.unlock()
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject), &addr, listenerQueue
        ) { _, _ in }
    }

    // MARK: - IO thread

    fileprivate func handleOutputData(_ outputData: UnsafeMutablePointer<AudioBufferList>?) {
        guard let outputData = outputData else { return }
        // Snapshot the format without blocking; attach/detach serializes
        // real changes, so a transient mismatch at worst costs one cycle.
        var fmt: SampleFormat = .float32
        if lock.try() {
            fmt = format
            lock.unlock()
        }
        let abl = UnsafeMutableAudioBufferListPointer(outputData)
        switch fmt {
        case .float32:
            scanFloatBuffers(abl)
        case .int16:
            scanInt16Buffers(abl)
        }
    }

    private func scanFloatBuffers(_ abl: UnsafeMutableAudioBufferListPointer) {
        // Covers both layouts generically: interleaved arrives as one buffer
        // holding all channels, non-interleaved as one buffer per channel.
        // Per-buffer mDataByteSize keeps each count exact (no mChannels[0]
        // size lottery). Strided sampling bounds IO-thread work.
        var sum = 0.0
        var n = 0
        for buffer in abl {
            guard let raw = buffer.mData, buffer.mDataByteSize > 0 else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float32>.size
            guard count > 0 else { continue }
            let ptr = raw.assumingMemoryBound(to: Float32.self)
            var i = 0
            while i < count {
                let s = ptr[i]
                if s.isFinite {
                    let d = Double(s)
                    sum += d * d
                    n += 1
                    if n >= Self.maxSamplesPerCycle { break }
                }
                i += Self.sampleStride
            }
            if n >= Self.maxSamplesPerCycle { break }
        }
        guard n > 0 else { return }
        noteIfAudible(rms: (sum / Double(n)).squareRoot(), threshold: Self.floatSilenceThreshold)
    }

    private func scanInt16Buffers(_ abl: UnsafeMutableAudioBufferListPointer) {
        // Same generic multi-buffer coverage as the float32 path: packed
        // interleaved (single buffer) and split non-interleaved (buffer per
        // channel) both reduce to per-buffer sample counts.
        var sum = 0.0
        var n = 0
        for buffer in abl {
            guard let raw = buffer.mData, buffer.mDataByteSize > 0 else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Int16>.size
            guard count > 0 else { continue }
            let ptr = raw.assumingMemoryBound(to: Int16.self)
            var i = 0
            while i < count {
                let d = Double(ptr[i])
                sum += d * d
                n += 1
                if n >= Self.maxSamplesPerCycle { break }
                i += Self.sampleStride
            }
            if n >= Self.maxSamplesPerCycle { break }
        }
        guard n > 0 else { return }
        noteIfAudible(rms: (sum / Double(n)).squareRoot(), threshold: Self.int16SilenceThreshold)
    }

    /// Realtime path: never block; a missed timestamp just costs one cycle.
    private func noteIfAudible(rms: Double, threshold: Double) {
        guard rms > threshold else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var shouldLog = false
        var shouldNotify = false
        if lock.try() {
            if lastAudibleUptime == 0 || (now - lastAudibleUptime) > Self.activityWindow {
                firstAudibleUptime = now
                hasNotifiedActive = false
            }
            lastAudibleUptime = now

            if !hasNotifiedActive && firstAudibleUptime > 0 && (now - firstAudibleUptime) >= 0.4 {
                hasNotifiedActive = true
                shouldNotify = true
            }

            if now - lastRMSLogUptime >= 2.0 {
                lastRMSLogUptime = now
                shouldLog = true
            }
            lock.unlock()
        }
        // Log outside the lock; throttled to at most once per 2s so the
        // IO thread never spams.
        if shouldLog {
            AHLogMac("[AudioActivity] RMS=\(String(format: "%.4f", rms))")
        }
        if shouldNotify {
            DispatchQueue.main.async { [weak self] in
                self?.onAudioBecameSustainedActive?()
            }
        }
    }

    // MARK: - Device queries

    /// Best-effort device name/UID for attach logging; never fails attach.
    private static func deviceIdentity(of device: AudioDeviceID) -> (String, String) {
        var name: CFString = "" as CFString
        var nameSize = UInt32(MemoryLayout<CFString>.size)
        var nameAddr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let nameStatus = withUnsafeMutablePointer(to: &name) { ptr in
            AudioObjectGetPropertyData(device, &nameAddr, 0, nil, &nameSize, ptr)
        }
        let resolvedName: String = (nameStatus == noErr) ? (name as String) : "<unknown>"

        var uid: CFString = "" as CFString
        var uidSize = UInt32(MemoryLayout<CFString>.size)
        var uidAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let uidStatus = withUnsafeMutablePointer(to: &uid) { ptr in
            AudioObjectGetPropertyData(device, &uidAddr, 0, nil, &uidSize, ptr)
        }
        let resolvedUID: String = (uidStatus == noErr) ? (uid as String) : "<unknown uid \(uidStatus)>"
        if nameStatus != noErr {
            AHLogMac("[AudioActivity] Device name query failed: \(nameStatus)")
        }
        return (resolvedName, resolvedUID)
    }

    /// One-time (per attach) compact dump of the device stream format so logs
    /// show whether the RMS path matches the real buffer layout.
    private static func logStreamFormat(of device: AudioDeviceID) {
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &asbd)
        guard status == noErr else {
            AHLogMac("[AudioActivity] Stream format query failed: \(status)")
            return
        }
        // mFormatID is a big-endian FourCC; render byte-wise for readability.
        let fid = asbd.mFormatID
        let bytes: [UInt8] = [
            UInt8((fid >> 24) & 0xFF),
            UInt8((fid >> 16) & 0xFF),
            UInt8((fid >> 8) & 0xFF),
            UInt8(fid & 0xFF),
        ]
        let fidStr = String(bytes: bytes, encoding: .ascii) ?? String(format: "0x%08x", fid)
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isSignedInt = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
        let isNonPCM = asbd.mFormatID != kAudioFormatLinearPCM
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
        var line = "[AudioActivity] format mFormatID='\(fidStr)' flags=0x\(String(asbd.mFormatFlags, radix: 16)) bits=\(asbd.mBitsPerChannel) float=\(isFloat) signedInt=\(isSignedInt) nonInterleaved=\(isNonInterleaved) chans=\(asbd.mChannelsPerFrame)"
        if isNonPCM {
            line += " UNEXPECTED Non-PCM"
        }
        AHLogMac(line)
    }

    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        var device: AudioDeviceID = kAudioObjectUnknown
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device
        )
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private static func sampleFormat(of device: AudioDeviceID) -> SampleFormat? {
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &asbd)
        guard status == noErr else { return nil }
        guard asbd.mFormatID == kAudioFormatLinearPCM else { return nil }
        if (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0, asbd.mBitsPerChannel == 32 {
            return .float32
        }
        if (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0, asbd.mBitsPerChannel == 16 {
            return .int16
        }
        return nil
    }
}
