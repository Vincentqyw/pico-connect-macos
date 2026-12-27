import Foundation
import CoreAudio

/// Temporarily mutes the macOS default audio output device while streaming audio to a PICO headset
/// (so Mac speakers and headset audio do not echo/overlap), and restores the previous state when
/// streaming stops or the app exits.
///
/// ScreenCaptureKit captures system audio upstream of the output device's hardware mute/volume,
/// so muting the output device silences local speakers while keeping full-level headset audio.
public final class SystemAudioMuteController: @unchecked Sendable {
    private enum SavedState {
        case mute(deviceID: AudioDeviceID, element: AudioObjectPropertyElement, wasMuted: UInt32)
        case volume(deviceID: AudioDeviceID, element: AudioObjectPropertyElement, previousVolume: Float32)
    }

    private let lock = NSLock()
    private var savedState: SavedState?

    public init() {}

    deinit {
        restoreIfNeeded()
    }

    public func muteIfNeeded(onLog: ((String) -> Void)? = nil) {
        lock.lock()
        if savedState != nil {
            lock.unlock()
            return
        }
        lock.unlock()

        guard let deviceID = defaultOutputDeviceID() else {
            onLog?("[Audio] Could not query default macOS output device to auto-mute")
            return
        }

        // 1. Prefer hardware mute property (main element, then channel 1)
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1] {
            if let wasMuted = getMute(deviceID: deviceID, element: element),
               isPropertySettable(deviceID: deviceID, selector: kAudioDevicePropertyMute, element: element) {
                if wasMuted == 0 {
                    if setMute(deviceID: deviceID, element: element, muted: 1) {
                        lock.lock()
                        savedState = .mute(deviceID: deviceID, element: element, wasMuted: wasMuted)
                        lock.unlock()
                        onLog?("[Audio] Auto-muted Mac output device \(deviceID) for Headset-Only mode")
                    }
                } else {
                    // Already muted by the user; do not unmute later
                    onLog?("[Audio] Mac output device \(deviceID) is already muted")
                }
                return
            }
        }

        // 2. Fallback for external HDMI/USB DACs without a settable mute property: set volume to 0
        for element: AudioObjectPropertyElement in [kAudioObjectPropertyElementMain, 1] {
            if let prevVol = getVolume(deviceID: deviceID, element: element),
               isPropertySettable(deviceID: deviceID, selector: kAudioDevicePropertyVolumeScalar, element: element) {
                if prevVol > 0.001 {
                    if setVolume(deviceID: deviceID, element: element, volume: 0.0) {
                        lock.lock()
                        savedState = .volume(deviceID: deviceID, element: element, previousVolume: prevVol)
                        lock.unlock()
                        onLog?("[Audio] Auto-silenced Mac output device \(deviceID) via volume=0 (saved \(Int(prevVol * 100))%)")
                    }
                }
                return
            }
        }

        onLog?("[Audio] Mac output device \(deviceID) does not support software mute/volume control")
    }

    public func restoreIfNeeded(onLog: ((String) -> Void)? = nil) {
        lock.lock()
        let state = savedState
        savedState = nil
        lock.unlock()

        guard let state else { return }

        switch state {
        case .mute(let deviceID, let element, let wasMuted):
            if setMute(deviceID: deviceID, element: element, muted: wasMuted) {
                onLog?("[Audio] Restored Mac output device \(deviceID) mute state (\(wasMuted == 0 ? "unmuted" : "muted"))")
            }
        case .volume(let deviceID, let element, let previousVolume):
            if setVolume(deviceID: deviceID, element: element, volume: previousVolume) {
                onLog?("[Audio] Restored Mac output device \(deviceID) volume to \(Int(previousVolume * 100))%")
            }
        }
    }

    // MARK: - CoreAudio Helpers

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    private func isPropertySettable(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var settable = DarwinBoolean(false)
        let status = AudioObjectIsPropertySettable(deviceID, &address, &settable)
        return status == noErr && settable.boolValue
    }

    private func getMute(deviceID: AudioDeviceID, element: AudioObjectPropertyElement) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
        return status == noErr ? muted : nil
    }

    @discardableResult
    private func setMute(deviceID: AudioDeviceID, element: AudioObjectPropertyElement, muted: UInt32) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var value = muted
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value) == noErr
    }

    private func getVolume(deviceID: AudioDeviceID, element: AudioObjectPropertyElement) -> Float32? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        return status == noErr ? volume : nil
    }

    @discardableResult
    private func setVolume(deviceID: AudioDeviceID, element: AudioObjectPropertyElement, volume: Float32) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
        var value = volume
        let size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value) == noErr
    }
}
