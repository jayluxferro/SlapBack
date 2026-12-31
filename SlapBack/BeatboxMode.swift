import Foundation

struct BeatEvent: Equatable, Sendable {
    let timeOffset: TimeInterval
    let intensity: SlapIntensity
    let magnitude: Double
}

/// Records a slap rhythm and loops it cleanly with normalized timing and cancellable playback.
@MainActor
final class BeatboxMode: ObservableObject {
    @Published var isRecordingPattern = false
    @Published var isPlaying = false
    @Published var patternLength: Int = 0
    @Published var speedMultiplier: Double = 1.0

    private(set) var pattern: [BeatEvent] = []
    private var firstBeatTimestamp: TimeInterval?
    private var recordedLoopDuration: TimeInterval = 1.0
    private var loopTimer: Timer?
    private var pendingBeatItems: [DispatchWorkItem] = []
    private var playbackGeneration: UInt64 = 0
    private weak var soundPlayer: SoundPlayer?

    func setSoundPlayer(_ player: SoundPlayer) {
        self.soundPlayer = player
    }

    func startRecording() {
        stopPlayback()
        pattern.removeAll()
        firstBeatTimestamp = nil
        recordedLoopDuration = 1.0
        isRecordingPattern = true
        patternLength = 0
    }

    func stopRecording(at timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard isRecordingPattern else { return }
        isRecordingPattern = false
        patternLength = pattern.count

        if let first = firstBeatTimestamp, let last = pattern.last {
            let stopSpan = max(0, timestamp - first)
            let lastOffset = last.timeOffset
            // Give a natural tail equal to average beat spacing (clamped) or time until Stop was clicked.
            let avgGap: TimeInterval
            if pattern.count >= 2 {
                avgGap = lastOffset / Double(pattern.count - 1)
            } else {
                avgGap = 0.5
            }
            let naturalTail = max(0.25, min(1.5, avgGap))
            recordedLoopDuration = max(0.3, min(stopSpan, lastOffset + naturalTail))
            if recordedLoopDuration <= lastOffset {
                recordedLoopDuration = lastOffset + naturalTail
            }
        }
    }

    func recordBeat(intensity: SlapIntensity, magnitude: Double, timestamp: TimeInterval) {
        guard isRecordingPattern else { return }
        if firstBeatTimestamp == nil {
            firstBeatTimestamp = timestamp
        }
        let offset = max(0, timestamp - (firstBeatTimestamp ?? timestamp))
        pattern.append(BeatEvent(timeOffset: offset, intensity: intensity, magnitude: magnitude))
        patternLength = pattern.count
    }

    func clearPattern() {
        stopPlayback()
        isRecordingPattern = false
        pattern.removeAll()
        firstBeatTimestamp = nil
        patternLength = 0
    }

    func startPlayback() {
        guard !pattern.isEmpty else { return }
        if isRecordingPattern {
            stopRecording()
        }
        stopPlayback()
        isPlaying = true
        playbackGeneration &+= 1
        scheduleLoop(generation: playbackGeneration)
    }

    func stopPlayback() {
        playbackGeneration &+= 1
        isPlaying = false
        loopTimer?.invalidate()
        loopTimer = nil
        pendingBeatItems.forEach { $0.cancel() }
        pendingBeatItems.removeAll()
    }

    var effectiveLoopDuration: TimeInterval {
        let speed = max(0.5, min(2.0, speedMultiplier))
        return max(0.25, recordedLoopDuration / speed)
    }

    private func scheduleLoop(generation: UInt64) {
        guard isPlaying, playbackGeneration == generation, !pattern.isEmpty else { return }

        pendingBeatItems.forEach { $0.cancel() }
        pendingBeatItems.removeAll()

        let speed = max(0.5, min(2.0, speedMultiplier))
        let loopDuration = effectiveLoopDuration

        for beat in pattern {
            let scaledOffset = beat.timeOffset / speed
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isPlaying, self.playbackGeneration == generation else { return }
                let event = SlapEvent(
                    intensity: beat.intensity,
                    magnitude: beat.magnitude,
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    isSimulated: true
                )
                self.soundPlayer?.play(for: event, combo: .none)
            }
            pendingBeatItems.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + scaledOffset, execute: work)
        }

        loopTimer?.invalidate()
        loopTimer = Timer.scheduledTimer(withTimeInterval: loopDuration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.scheduleLoop(generation: generation)
            }
        }
    }

    deinit {
        loopTimer?.invalidate()
        pendingBeatItems.forEach { $0.cancel() }
    }
}
