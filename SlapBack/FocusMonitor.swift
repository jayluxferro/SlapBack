import AppKit
import AudioToolbox
import CoreAudio

/// Monitors macOS Focus/DND state with async caching and provides race-free CoreAudio volume ducking.
@MainActor
final class FocusMonitor {
    var respectFocus: Bool = true
    private var cachedFocusActive: Bool = false
    private var cacheTimer: Timer?

    // Serialized audio ducking state (prevents overlapping slaps from permanently lowering volume)
    private var preDuckVolume: Float32?
    private var duckDeviceID: AudioDeviceID?
    private var duckRestoreWorkItem: DispatchWorkItem?

    var isFocusActive: Bool {
        guard respectFocus else { return false }
        return cachedFocusActive
    }

    func startMonitoring() {
        cacheTimer?.invalidate()
        updateCache()
        cacheTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateCache()
            }
        }
    }

    func stopMonitoring() {
        cacheTimer?.invalidate()
        cacheTimer = nil
        restoreDuckedVolumeImmediately()
    }

    private func updateCache() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let active = Self.checkFocusState()
            DispatchQueue.main.async {
                self?.cachedFocusActive = active
            }
        }
    }

    /// Reads macOS DoNotDisturb Assertions.json when readable; falls back to ControlCenter state.
    nonisolated private static func checkFocusState() -> Bool {
        let assertionsURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/DoNotDisturb/DB/Assertions.json")

        if let data = try? Data(contentsOf: assertionsURL),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let entries = root["data"] as? [[String: Any]] {
            for entry in entries {
                if let records = entry["storeAssertionRecords"] as? [Any], !records.isEmpty {
                    return true
                }
            }
            return false
        }

        // Fallback when Assertions.json is unreadable
        let defaults = UserDefaults(suiteName: "com.apple.controlcenter")
        return defaults?.bool(forKey: "NSStatusItem Visible FocusModes") == true
    }

    // MARK: - Zero-Latency CoreAudio Ducking

    /// Briefly duck system output volume using CoreAudio, extending restore deadline on overlapping slaps.
    func duckSystemAudio(duration: TimeInterval = 0.5) {
        guard let deviceID = defaultOutputDeviceID() else { return }

        if preDuckVolume == nil {
            guard let current = getVirtualMainVolume(deviceID: deviceID), current > 0.05 else { return }
            preDuckVolume = current
            duckDeviceID = deviceID
            setVirtualMainVolume(deviceID: deviceID, volume: current * 0.35)
        }

        duckRestoreWorkItem?.cancel()
        let restore = DispatchWorkItem { [weak self] in
            self?.restoreDuckedVolumeImmediately()
        }
        duckRestoreWorkItem = restore
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: restore)
    }

    func restoreDuckedVolumeImmediately() {
        duckRestoreWorkItem?.cancel()
        duckRestoreWorkItem = nil
        if let saved = preDuckVolume, let deviceID = duckDeviceID {
            setVirtualMainVolume(deviceID: deviceID, volume: saved)
        }
        preDuckVolume = nil
        duckDeviceID = nil
    }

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
        return (status == noErr && deviceID != kAudioObjectUnknown) ? deviceID : nil
    }

    private func getVirtualMainVolume(deviceID: AudioDeviceID) -> Float32? {
        var volume: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        return status == noErr ? volume : nil
    }

    private func setVirtualMainVolume(deviceID: AudioDeviceID, volume: Float32) {
        var clamped = max(0.0, min(1.0, volume))
        let size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return }
        _ = AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &clamped)
    }

    deinit {
        cacheTimer?.invalidate()
        duckRestoreWorkItem?.cancel()
    }
}
