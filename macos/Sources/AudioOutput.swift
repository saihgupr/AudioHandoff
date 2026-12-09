import CoreAudio
import Foundation

/// CoreAudio truth for the Mac's output.
///
/// Bluetooth "connected" and "this is the speaker you hear" are different facts.
/// A headphone can be linked while the system output stays on the Mac's speakers,
/// which is exactly what made the popover claim a route that did not exist.
enum AudioOutput {
    struct Device: Equatable {
        let id: AudioDeviceID
        let name: String
    }

    static func defaultDevice() -> Device? {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = property(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil, &size, &device
        )
        guard status == noErr, device != kAudioObjectUnknown else { return nil }
        return Device(id: device, name: name(of: device) ?? "Unknown Output")
    }

    static func devices() -> [Device] {
        var size = UInt32(0)
        var address = property(kAudioHardwarePropertyDevices)
        guard AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil, &size
        ) == noErr, size > 0 else { return [] }

        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: kAudioObjectUnknown, count: count)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil, &size, &ids
        ) == noErr else { return [] }

        return ids.compactMap { id in
            guard hasOutput(id), let name = name(of: id) else { return nil }
            return Device(id: id, name: name)
        }
    }

    /// True when the system is actually playing through a device matching `name`.
    static func isDefault(_ name: String) -> Bool {
        guard let current = defaultDevice() else { return false }
        return matches(current.name, name)
    }

    /// True when CoreAudio exposes at least one output device matching `name`.
    static func hasDevice(matching name: String) -> Bool {
        return devices().contains { matches($0.name, name) }
    }

    /// Routes system audio to the output whose name matches. Returns false when no
    /// such output exists (the headphone is linked but not an audio device yet).
    @discardableResult
    static func setDefault(matching name: String) -> Bool {
        guard let match = devices().first(where: { matches($0.name, name) }) else {
            AHLogMac("[AudioOutput] No output device matches '\(name)' (have: \(devices().map(\.name)))")
            return false
        }
        return setDefault(match)
    }

    private static var pendingTargetName: String?
    private static var pendingCompletion: ((Bool) -> Void)?
    private static var pendingRetryWork: DispatchWorkItem?

    /// The audio endpoint can appear a beat after the Bluetooth link. React immediately
    /// when CoreAudio announces new devices via `kAudioHardwarePropertyDevices`, with a
    /// brief fallback timer in case the notification coalesces or was missed.
    static func setDefaultWhenAvailable(
        _ name: String,
        attempts: Int = 24,
        delay: TimeInterval = 0.15,
        completion: ((Bool) -> Void)? = nil
    ) {
        let runOnMain = {
            cancelPendingRouteWaiter()
            if setDefault(matching: name) {
                completion?(true)
                return
            }
            guard attempts > 1 else {
                AHLogMac("[AudioOutput] No audio endpoint ever appeared for '\(name)'")
                completion?(false)
                return
            }
            pendingTargetName = name
            pendingCompletion = completion
            scheduleRouteWaiterRetry(name: name, remainingAttempts: attempts - 1, delay: delay)
        }
        if Thread.isMainThread {
            runOnMain()
        } else {
            DispatchQueue.main.async(execute: runOnMain)
        }
    }

    private static func cancelPendingRouteWaiter() {
        pendingRetryWork?.cancel()
        pendingRetryWork = nil
        let oldComp = pendingCompletion
        pendingTargetName = nil
        pendingCompletion = nil
        oldComp?(false)
    }

    private static func scheduleRouteWaiterRetry(name: String, remainingAttempts: Int, delay: TimeInterval) {
        let work = DispatchWorkItem {
            guard pendingTargetName == name else { return }
            pendingRetryWork = nil
            if setDefault(matching: name) {
                let comp = pendingCompletion
                pendingTargetName = nil
                pendingCompletion = nil
                comp?(true)
                return
            }
            guard remainingAttempts > 1 else {
                AHLogMac("[AudioOutput] No audio endpoint ever appeared for '\(name)'")
                let comp = pendingCompletion
                pendingTargetName = nil
                pendingCompletion = nil
                comp?(false)
                return
            }
            scheduleRouteWaiterRetry(name: name, remainingAttempts: remainingAttempts - 1, delay: delay)
        }
        pendingRetryWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private static func checkPendingRouteWaiter() {
        guard let target = pendingTargetName else { return }
        if setDefault(matching: target) {
            pendingRetryWork?.cancel()
            pendingRetryWork = nil
            let comp = pendingCompletion
            pendingTargetName = nil
            pendingCompletion = nil
            comp?(true)
        }
    }

    @discardableResult
    static func setDefault(_ device: Device) -> Bool {
        var target = device.id
        var address = property(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address, 0, nil,
            UInt32(MemoryLayout<AudioDeviceID>.size),
            &target
        )
        let ok = status == noErr
        AHLogMac("[AudioOutput] Set default output to '\(device.name)' -> \(ok ? "ok" : "error \(status)")")
        return ok
    }

    // MARK: - Observers

    private static let observerQueue = DispatchQueue(label: "com.audiohandoff.audiooutput.observer", qos: .utility)
    private static var observersInstalled = false

    static func startObservingDefaultOutputChanges(_ handler: @escaping () -> Void) {
        guard !observersInstalled else { return }
        observersInstalled = true
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var addr = property(selector)
            AudioObjectAddPropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                observerQueue
            ) { _, _ in
                DispatchQueue.main.async {
                    checkPendingRouteWaiter()
                    handler()
                }
            }
        }
    }

    // MARK: - Helpers

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func name(of device: AudioDeviceID) -> String? {
        var name: CFString = "" as CFString
        var size = UInt32(MemoryLayout<CFString>.size)
        var address = property(kAudioObjectPropertyName)
        let status = withUnsafeMutablePointer(to: &name) { pointer in
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, pointer)
        }
        guard status == noErr else { return nil }
        let resolved = name as String
        return resolved.isEmpty ? nil : resolved
    }

    private static func hasOutput(_ device: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size = UInt32(0)
        let status = AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size)
        return status == noErr && size > 0
    }

    private static func matches(_ candidate: String, _ target: String) -> Bool {
        let candidateNorm = BluetoothController.normalizeIdentifier(candidate)
        let targetNorm = BluetoothController.normalizeIdentifier(target)
        guard !candidateNorm.isEmpty, !targetNorm.isEmpty else { return false }
        return candidateNorm == targetNorm
            || candidateNorm.contains(targetNorm)
            || targetNorm.contains(candidateNorm)
    }
}
