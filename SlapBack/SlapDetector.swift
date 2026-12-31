import Foundation

enum SlapIntensity: Int, Comparable, CaseIterable, Codable, Sendable {
    case light = 1
    case medium = 2
    case hard = 3
    case extreme = 4

    static func < (lhs: SlapIntensity, rhs: SlapIntensity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var label: String {
        switch self {
        case .light: return "Light"
        case .medium: return "Medium"
        case .hard: return "Hard"
        case .extreme: return "Extreme"
        }
    }

    var simulatedMagnitude: Double {
        switch self {
        case .light: return 0.12
        case .medium: return 0.28
        case .hard: return 0.62
        case .extreme: return 1.15
        }
    }
}

struct SlapEvent: Sendable {
    let intensity: SlapIntensity
    let magnitude: Double
    let timestamp: TimeInterval
    let isSimulated: Bool

    init(intensity: SlapIntensity, magnitude: Double, timestamp: TimeInterval, isSimulated: Bool = false) {
        self.intensity = intensity
        self.magnitude = magnitude
        self.timestamp = timestamp
        self.isSimulated = isSimulated
    }
}

struct DetectorSnapshot: Sendable {
    let ratio: Double
    let deviation: Double
    let threshold: Double
    let baseline: Double
    let isArmed: Bool
}

/// Fixed-capacity ring buffer with exact sum computation (zero floating-point drift, O(1) push).
private struct FixedRingBuffer {
    private var storage: [Double]
    private var writeIndex: Int = 0
    private(set) var count: Int = 0
    let capacity: Int

    init(capacity: Int) {
        self.capacity = max(1, capacity)
        self.storage = [Double](repeating: 0, count: max(1, capacity))
    }

    mutating func append(_ value: Double) {
        storage[writeIndex] = value
        writeIndex = (writeIndex + 1) % capacity
        if count < capacity {
            count += 1
        }
    }

    mutating func removeAll() {
        writeIndex = 0
        count = 0
    }

    var mean: Double {
        guard count > 0 else { return 0 }
        var sum = 0.0
        for i in 0..<count {
            sum += storage[i]
        }
        return sum / Double(count)
    }
}

/// STA/LTA impact detector with hysteresis arming, drift-free ring buffers, and full lock safety.
final class SlapDetector {
    private let lock = NSLock()

    private var _sensitivity: Double = 0.2
    private var _cooldown: TimeInterval = 0.7
    private var _autoCalibrate: Bool = false
    private var _onSlap: ((SlapEvent) -> Void)?
    private var _onAutoCalibrated: ((Double) -> Void)?

    private var recentMagnitudes: [Double] = []
    private let autoCalWindow = 50

    private var _currentRatio: Double = 0
    private var _currentDeviation: Double = 0
    private var _currentThreshold: Double = 10.2

    private let staWindowSize: Int = 5
    private let ltaWindowSize: Int = 75
    private var staBuffer: FixedRingBuffer
    private var ltaBuffer: FixedRingBuffer
    private var baselineMag: Double = 1.0
    private var hasSeededBaseline: Bool = false
    private let baselineAlpha: Double = 0.002

    private var staLtaThreshold: Double = 10.2
    private var offThreshold: Double = 1.5
    private var minDeviation: Double = 0.21
    private var lastDetectionTime: TimeInterval = -Double.greatestFiniteMagnitude
    private var sampleCount: Int = 0
    private let minLtaFill: Int = 37
    private var isArmed: Bool = true

    private let lightThreshold: Double = 0.15
    private let mediumThreshold: Double = 0.40
    private let hardThreshold: Double = 0.80

    var sensitivity: Double {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _sensitivity
        }
        set {
            lock.lock()
            _sensitivity = max(0.0, min(1.0, newValue))
            updateThresholdsLocked()
            lock.unlock()
        }
    }

    var cooldown: TimeInterval {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _cooldown
        }
        set {
            lock.lock()
            _cooldown = max(0.05, newValue)
            lock.unlock()
        }
    }

    var autoCalibrate: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _autoCalibrate
        }
        set {
            lock.lock()
            _autoCalibrate = newValue
            if !newValue {
                recentMagnitudes.removeAll(keepingCapacity: true)
            }
            lock.unlock()
        }
    }

    var onSlap: ((SlapEvent) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onSlap
        }
        set {
            lock.lock()
            _onSlap = newValue
            lock.unlock()
        }
    }

    var onAutoCalibrated: ((Double) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onAutoCalibrated
        }
        set {
            lock.lock()
            _onAutoCalibrated = newValue
            lock.unlock()
        }
    }

    var currentRatio: Double {
        lock.lock()
        defer { lock.unlock() }
        return _currentRatio
    }

    var currentDeviation: Double {
        lock.lock()
        defer { lock.unlock() }
        return _currentDeviation
    }

    var currentThreshold: Double {
        lock.lock()
        defer { lock.unlock() }
        return _currentThreshold
    }

    init() {
        self.staBuffer = FixedRingBuffer(capacity: staWindowSize)
        self.ltaBuffer = FixedRingBuffer(capacity: ltaWindowSize)
        updateThresholdsLocked()
    }

    func snapshot() -> DetectorSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return DetectorSnapshot(
            ratio: _currentRatio,
            deviation: _currentDeviation,
            threshold: _currentThreshold,
            baseline: baselineMag,
            isArmed: isArmed
        )
    }

    func processSample(_ sample: AccelerometerSample) {
        var detectedEvent: SlapEvent?
        var slapCallback: ((SlapEvent) -> Void)?
        var adaptedSensitivity: Double?
        var adaptedCallback: ((Double) -> Void)?

        lock.lock()
        sampleCount += 1
        let mag = sample.magnitude

        if !hasSeededBaseline {
            baselineMag = mag
            hasSeededBaseline = true
        }

        let deviation = abs(mag - baselineMag)

        if deviation < 0.15 {
            baselineMag = baselineMag * (1.0 - baselineAlpha) + mag * baselineAlpha
        }

        let squaredDev = deviation * deviation
        staBuffer.append(squaredDev)
        ltaBuffer.append(squaredDev)

        _currentDeviation = deviation
        _currentThreshold = staLtaThreshold

        if ltaBuffer.count >= minLtaFill && staBuffer.count >= staWindowSize {
            let sta = staBuffer.mean
            let lta = ltaBuffer.mean

            if lta > 1e-12 {
                let ratio = sta / lta
                _currentRatio = ratio

                if !isArmed {
                    if ratio < offThreshold {
                        isArmed = true
                    }
                } else if ratio > staLtaThreshold && deviation > minDeviation {
                    let now = sample.timestamp
                    if now - lastDetectionTime >= _cooldown {
                        lastDetectionTime = now
                        isArmed = false

                        if _autoCalibrate {
                            recentMagnitudes.append(deviation)
                            if recentMagnitudes.count > autoCalWindow {
                                recentMagnitudes.removeFirst()
                            }
                            if recentMagnitudes.count >= 10 {
                                let avg = recentMagnitudes.reduce(0, +) / Double(recentMagnitudes.count)
                                let targetMin = avg * 0.5
                                let newSens = max(0.05, min(0.95, (0.25 - targetMin) / 0.20))
                                _sensitivity = newSens
                                updateThresholdsLocked()
                                adaptedSensitivity = newSens
                                adaptedCallback = _onAutoCalibrated
                            }
                        }

                        let intensity = classifyIntensity(deviation: deviation)
                        detectedEvent = SlapEvent(intensity: intensity, magnitude: deviation, timestamp: now)
                        slapCallback = _onSlap

                        // Clear STA after impact so trailing energy decays cleanly.
                        staBuffer.removeAll()
                    }
                }
            }
        }
        lock.unlock()

        if let sens = adaptedSensitivity {
            adaptedCallback?(sens)
        }
        if let event = detectedEvent {
            slapCallback?(event)
        }
    }

    func reset() {
        lock.lock()
        staBuffer.removeAll()
        ltaBuffer.removeAll()
        sampleCount = 0
        lastDetectionTime = -Double.greatestFiniteMagnitude
        baselineMag = 1.0
        hasSeededBaseline = false
        isArmed = true
        _currentRatio = 0
        _currentDeviation = 0
        recentMagnitudes.removeAll(keepingCapacity: true)
        updateThresholdsLocked()
        lock.unlock()
    }

    func classifyIntensity(deviation: Double) -> SlapIntensity {
        if deviation > hardThreshold { return .extreme }
        if deviation > mediumThreshold { return .hard }
        if deviation > lightThreshold { return .medium }
        return .light
    }

    private func updateThresholdsLocked() {
        staLtaThreshold = 12.0 - (_sensitivity * 9.0)
        minDeviation = 0.25 - (_sensitivity * 0.20)
        _currentThreshold = staLtaThreshold
    }
}
