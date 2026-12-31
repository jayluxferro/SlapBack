import Foundation
import AppKit
import IOKit
import IOKit.hid

struct AccelerometerSample: Sendable {
    let x: Double
    let y: Double
    let z: Double
    let timestamp: TimeInterval

    var magnitude: Double {
        sqrt(x * x + y * y + z * z)
    }
}

/// Reads raw accelerometer HID reports from Apple Silicon's AppleSPUHIDDevice.
/// Thread-safe across main thread lifecycle controls and the dedicated HID run-loop thread.
final class AccelerometerReader {
    private final class CallbackContext {
        weak var reader: AccelerometerReader?
        let sessionID: UInt64

        init(reader: AccelerometerReader, sessionID: UInt64) {
            self.reader = reader
            self.sessionID = sessionID
        }
    }

    private let stateLock = NSLock()
    private var _isRunning = false
    private var _paused = false
    private var _decimation: UInt64 = 8
    private var _sessionID: UInt64 = 0
    private var _runLoop: CFRunLoop?
    private var _thread: Thread?
    private var _onSample: ((AccelerometerSample) -> Void)?
    private var _onError: ((String) -> Void)?

    private var sampleCount: UInt64 = 0
    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var wakeReactivationWorkItem: DispatchWorkItem?

    /// Scale factor for AppleSPU accelerometer fixed-point 16.16 format (1/65536).
    private static let scale: Double = 1.0 / 65536.0

    var isRunning: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRunning
    }

    /// Decimation factor: emit every Nth sample (~125Hz / 8 = ~15.6Hz).
    var decimation: UInt64 {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _decimation
        }
        set {
            stateLock.lock()
            _decimation = max(1, newValue)
            stateLock.unlock()
        }
    }

    var onSample: ((AccelerometerSample) -> Void)? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _onSample
        }
        set {
            stateLock.lock()
            _onSample = newValue
            stateLock.unlock()
        }
    }

    var onError: ((String) -> Void)? {
        get {
            stateLock.lock()
            defer { stateLock.unlock() }
            return _onError
        }
        set {
            stateLock.lock()
            _onError = newValue
            stateLock.unlock()
        }
    }

    func start() {
        stateLock.lock()
        guard !_isRunning else {
            stateLock.unlock()
            return
        }
        _isRunning = true
        _paused = false
        _sessionID &+= 1
        let session = _sessionID
        stateLock.unlock()

        sampleCount = 0
        installWorkspaceObservers()

        let worker = Thread { [weak self] in
            self?.runHIDManager(sessionID: session)
        }
        worker.name = "com.slapback.accelerometer"
        worker.qualityOfService = .userInteractive

        stateLock.lock()
        if _sessionID == session && _isRunning {
            _thread = worker
            stateLock.unlock()
            worker.start()
        } else {
            stateLock.unlock()
        }
    }

    func stop() {
        stateLock.lock()
        let wasRunning = _isRunning
        _isRunning = false
        _paused = false
        _sessionID &+= 1
        let rl = _runLoop
        let worker = _thread
        _runLoop = nil
        _thread = nil
        stateLock.unlock()

        removeWorkspaceObservers()

        if wasRunning {
            worker?.cancel()
            if let rl {
                CFRunLoopStop(rl)
            }
        }
    }

    // MARK: - Sleep / Wake

    private func installWorkspaceObservers() {
        let install = { [weak self] in
            guard let self else { return }
            self.removeWorkspaceObserversOnMain()
            let wsnc = NSWorkspace.shared.notificationCenter
            self.sleepObserver = wsnc.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleWillSleep()
            }
            self.wakeObserver = wsnc.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.handleDidWake()
            }
        }
        if Thread.isMainThread {
            install()
        } else {
            DispatchQueue.main.async(execute: install)
        }
    }

    private func removeWorkspaceObservers() {
        if Thread.isMainThread {
            removeWorkspaceObserversOnMain()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.removeWorkspaceObserversOnMain()
            }
        }
    }

    private func removeWorkspaceObserversOnMain() {
        wakeReactivationWorkItem?.cancel()
        wakeReactivationWorkItem = nil
        let wsnc = NSWorkspace.shared.notificationCenter
        if let obs = sleepObserver {
            wsnc.removeObserver(obs)
            sleepObserver = nil
        }
        if let obs = wakeObserver {
            wsnc.removeObserver(obs)
            wakeObserver = nil
        }
    }

    private func handleWillSleep() {
        wakeReactivationWorkItem?.cancel()
        wakeReactivationWorkItem = nil
        stateLock.lock()
        _paused = true
        stateLock.unlock()
    }

    private func handleDidWake() {
        wakeReactivationWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.isRunning else { return }
            // AppleSPU frequently powers down across sleep; re-enable reporting before resuming.
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self, self.isRunning else { return }
                self.activateSensor()
                self.stateLock.lock()
                self._paused = false
                self.stateLock.unlock()
            }
        }
        wakeReactivationWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: item)
    }

    // MARK: - IOKit Sensor Activation & HID Loop

    /// Power on and enable reporting on AppleSPUHIDDriver before opening IOHIDManager.
    private func activateSensor() {
        guard let matching = IOServiceMatching("AppleSPUHIDDriver") else { return }
        var iterator: io_iterator_t = 0
        let result = IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator)
        guard result == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            IORegistryEntrySetCFProperty(service, "SensorPropertyReportingState" as CFString, 1 as CFNumber)
            IORegistryEntrySetCFProperty(service, "SensorPropertyPowerState" as CFString, 1 as CFNumber)
            IORegistryEntrySetCFProperty(service, "ReportInterval" as CFString, 1000 as CFNumber)
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
    }

    private func isSessionActive(_ sessionID: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _isRunning && _sessionID == sessionID
    }

    private func runHIDManager(sessionID: UInt64) {
        guard isSessionActive(sessionID) else { return }

        activateSensor()

        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))

        guard let rawMatching = IOServiceMatching("AppleSPUHIDDevice") else {
            failSession(sessionID, message: "Failed to create IOService matching dictionary.")
            return
        }
        let matching: NSMutableDictionary = rawMatching
        matching["PrimaryUsagePage"] = 0xFF00 as UInt32
        matching["PrimaryUsage"] = 3 as UInt32
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)

        guard let currentRunLoop = CFRunLoopGetCurrent() else {
            failSession(sessionID, message: "Failed to acquire accelerometer run loop.")
            return
        }
        let mode = CFRunLoopMode.defaultMode.rawValue

        stateLock.lock()
        guard _isRunning && _sessionID == sessionID else {
            stateLock.unlock()
            return
        }
        _runLoop = currentRunLoop
        stateLock.unlock()

        IOHIDManagerScheduleWithRunLoop(manager, currentRunLoop, mode)

        let openStatus = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if openStatus != kIOReturnSuccess {
            IOHIDManagerUnscheduleFromRunLoop(manager, currentRunLoop, mode)
            failSession(sessionID, message: "Failed to open accelerometer HID manager (status: \(openStatus)).")
            return
        }

        guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>,
              !devices.isEmpty else {
            IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
            IOHIDManagerUnscheduleFromRunLoop(manager, currentRunLoop, mode)
            failSession(sessionID, message: "No built-in accelerometer found. Use Test Slap to preview effects.")
            return
        }

        // Retain a lightweight context box for the duration of callback registration.
        let box = CallbackContext(reader: self, sessionID: sessionID)
        let contextPtr = Unmanaged.passRetained(box).toOpaque()

        IOHIDManagerRegisterInputReportCallback(
            manager,
            { context, _, _, _, _, report, reportLength in
                guard let context else { return }
                let box = Unmanaged<CallbackContext>.fromOpaque(context).takeUnretainedValue()
                guard let reader = box.reader else { return }
                reader.handleReport(report: report, length: reportLength, sessionID: box.sessionID)
            },
            contextPtr
        )

        while isSessionActive(sessionID) && !Thread.current.isCancelled {
            let result = CFRunLoopRunInMode(.defaultMode, 0.25, true)
            if result == .finished || result == .stopped {
                break
            }
        }

        // Unregister callback and close HID manager before releasing the retained context box.
        IOHIDManagerRegisterInputReportCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, currentRunLoop, mode)
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        Unmanaged<CallbackContext>.fromOpaque(contextPtr).release()

        stateLock.lock()
        if _sessionID == sessionID {
            _runLoop = nil
            _thread = nil
        }
        stateLock.unlock()
    }

    private func handleReport(report: UnsafeMutablePointer<UInt8>, length: Int, sessionID: UInt64) {
        guard length >= 18 else { return }

        stateLock.lock()
        let active = _isRunning && _sessionID == sessionID && !_paused
        let dec = _decimation
        let callback = _onSample
        stateLock.unlock()

        guard active else { return }

        sampleCount &+= 1
        guard sampleCount % dec == 0 else { return }

        let x = Double(readInt32(report, offset: 6)) * Self.scale
        let y = Double(readInt32(report, offset: 10)) * Self.scale
        let z = Double(readInt32(report, offset: 14)) * Self.scale

        let sample = AccelerometerSample(
            x: x,
            y: y,
            z: z,
            timestamp: ProcessInfo.processInfo.systemUptime
        )

        callback?(sample)
    }

    private func readInt32(_ buffer: UnsafeMutablePointer<UInt8>, offset: Int) -> Int32 {
        let b0 = UInt32(buffer[offset])
        let b1 = UInt32(buffer[offset + 1])
        let b2 = UInt32(buffer[offset + 2])
        let b3 = UInt32(buffer[offset + 3])
        return Int32(bitPattern: (b3 << 24) | (b2 << 16) | (b1 << 8) | b0)
    }

    private func failSession(_ sessionID: UInt64, message: String) {
        var shouldNotify = false
        var errorHandler: ((String) -> Void)?

        stateLock.lock()
        if _sessionID == sessionID {
            _isRunning = false
            _paused = false
            _runLoop = nil
            _thread = nil
            shouldNotify = true
            errorHandler = _onError
        }
        stateLock.unlock()

        if shouldNotify {
            removeWorkspaceObservers()
            DispatchQueue.main.async {
                errorHandler?(message)
            }
        }
    }

    deinit {
        stop()
    }
}
