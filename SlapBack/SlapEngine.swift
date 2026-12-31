import Foundation
import Combine
import AppKit

@MainActor
final class SlapEngine: ObservableObject {
    @Published var isRunning = false
    @Published var slapCount = 0
    @Published var currentCombo = ComboState.none
    @Published var lastIntensity: SlapIntensity?
    @Published var lastMagnitude: Double = 0
    @Published var errorMessage: String?
    @Published var lastGesture: GestureType?
    @Published var menuBarBounce = false
    @Published var isCalibrating = false

    let reader = AccelerometerReader()
    let detector = SlapDetector()
    let combo = ComboTracker()
    let sound = SoundPlayer()
    let flash = ScreenFlash()
    let confetti = ConfettiManager()
    let screenShake = ScreenShake()
    let hud = SlapHUD()
    let usb = USBMonitor()
    let hotkey = GlobalHotkey()
    let actions = SlapActions()
    let stats = SlapStats()
    let haptic = HapticManager()
    let focus = FocusMonitor()
    let idle = IdleTaunts()
    let gesture = GestureDetector()
    let beatbox = BeatboxMode()
    let challenge = SlapChallengeManager()

    var comboAnnouncerEnabled = true
    var audioDuckingEnabled = false
    var onAutoCalibratedSensitivity: ((Double) -> Void)?

    private var bounceWorkItem: DispatchWorkItem?
    private var comboAnnounceWorkItem: DispatchWorkItem?
    private var gestureClearWorkItem: DispatchWorkItem?
    private var lastUSBEventTime: TimeInterval = 0
    private var calibrationHandler: ((SlapEvent) -> Void)?
    private var wasRunningBeforeCalibration = false

    var availableBundledPacks: [String] { sound.availableBundledPacks }

    init() {
        beatbox.setSoundPlayer(sound)
        idle.focusMonitor = focus

        reader.onSample = { [weak self] sample in
            self?.detector.processSample(sample)
        }

        reader.onError = { [weak self] message in
            Task { @MainActor in
                guard let self else { return }
                self.errorMessage = message
                self.isRunning = false
            }
        }

        detector.onAutoCalibrated = { [weak self] newSens in
            Task { @MainActor in
                self?.onAutoCalibratedSensitivity?(newSens)
            }
        }

        detector.onSlap = { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                self?.handleSlapEvent(event)
            }
        }

        combo.onComboUpdated = { [weak self] state in
            guard let self else { return }
            let previousTier = self.currentCombo.tier
            self.currentCombo = state
            if state.count > 0 {
                self.stats.recordCombo(state.count)
                self.challenge.recordCombo(state.count)
            } else {
                self.stats.comboEnded()
            }

            // Announce on tier change (skip in Speech mode so voice combo phrases are not cut off)
            if self.comboAnnouncerEnabled &&
                self.sound.selectedPack != .speech &&
                state.tier != .none &&
                state.tier != previousTier {
                let tier = min(state.count, 9)
                self.comboAnnounceWorkItem?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, !self.focus.isFocusActive else { return }
                    self.sound.playComboAnnouncement(tier: tier)
                }
                self.comboAnnounceWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.28, execute: work)
            }
        }

        gesture.onGesture = { [weak self] type in
            guard let self else { return }
            self.lastGesture = type
            if type != .single {
                self.hud.showGesture(type)
            }
            self.gestureClearWorkItem?.cancel()
            let clear = DispatchWorkItem { [weak self] in
                self?.lastGesture = nil
            }
            self.gestureClearWorkItem = clear
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: clear)
        }

        usb.onDeviceEvent = { [weak self] event in
            guard let self else { return }
            guard !self.focus.isFocusActive else { return }
            let now = ProcessInfo.processInfo.systemUptime
            guard now - self.lastUSBEventTime > 0.5 else { return }
            self.lastUSBEventTime = now

            let name = event == "connected" ? "Blow" : "Basso"
            if let s = NSSound(named: NSSound.Name(name)) {
                s.volume = self.sound.volume
                s.play()
            }
        }

        hotkey.onToggle = { [weak self] in
            Task { @MainActor in self?.toggle() }
        }
        hotkey.register()
    }

    func start() {
        guard !isRunning else { return }
        errorMessage = nil
        detector.reset()
        combo.reset()
        gesture.reset()
        reader.start()
        usb.start()
        idle.start()
        focus.startMonitoring()
        isRunning = true
    }

    func stop() {
        bounceWorkItem?.cancel()
        bounceWorkItem = nil
        comboAnnounceWorkItem?.cancel()
        comboAnnounceWorkItem = nil
        gestureClearWorkItem?.cancel()
        gestureClearWorkItem = nil
        menuBarBounce = false

        reader.stop()
        usb.stop()
        sound.stop()
        flash.stop()
        confetti.stop()
        screenShake.stop()
        hud.hide()
        haptic.cancelPending()
        combo.reset()
        detector.reset()
        idle.stop()
        focus.stopMonitoring()
        beatbox.stopPlayback()
        beatbox.stopRecording()
        challenge.cancel()
        gesture.reset()
        isRunning = false
    }

    func toggle() {
        if isRunning { stop() } else { start() }
    }

    func resetCount() {
        slapCount = 0
        lastIntensity = nil
        lastMagnitude = 0
        lastGesture = nil
    }

    /// Trigger a simulated slap through the full audio/visual/haptic/script pipeline.
    /// When `intensity` is nil, escalates smoothly with active combo count for lively previews.
    func simulateSlap(intensity: SlapIntensity? = nil) {
        let chosen: SlapIntensity
        if let intensity {
            chosen = intensity
        } else {
            switch combo.currentCombo.count {
            case 0: chosen = .medium
            case 1: chosen = .hard
            default: chosen = .extreme
            }
        }
        let event = SlapEvent(
            intensity: chosen,
            magnitude: chosen.simulatedMagnitude,
            timestamp: ProcessInfo.processInfo.systemUptime,
            isSimulated: true
        )
        handleSlapEvent(event)
    }

    // MARK: - Calibration Lifecycle

    func beginCalibration(onEvent: @escaping (SlapEvent) -> Void) {
        wasRunningBeforeCalibration = isRunning
        calibrationHandler = onEvent
        isCalibrating = true
        detector.sensitivity = 0.9
        detector.cooldown = 0.2
        detector.reset()
        if !reader.isRunning {
            reader.start()
        }
    }

    func endCalibration(sensitivity: Double, cooldown: Double) {
        calibrationHandler = nil
        isCalibrating = false
        applySensitivity(sensitivity)
        applyCooldown(cooldown)
        detector.reset()
        if !wasRunningBeforeCalibration && !isRunning {
            reader.stop()
        }
    }

    // MARK: - Slap Processing

    private func handleSlapEvent(_ event: SlapEvent) {
        if let calibrationHandler {
            haptic.trigger(intensity: .light)
            calibrationHandler(event)
            return
        }

        if focus.isFocusActive && !event.isSimulated {
            return
        }

        slapCount += 1
        lastIntensity = event.intensity
        lastMagnitude = event.magnitude
        stats.recordSlap(magnitude: event.magnitude, intensity: event.intensity)
        challenge.recordSlap()
        gesture.recordTap(at: event.timestamp)

        menuBarBounce = true
        bounceWorkItem?.cancel()
        let bounceReset = DispatchWorkItem { [weak self] in
            self?.menuBarBounce = false
        }
        bounceWorkItem = bounceReset
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: bounceReset)

        if audioDuckingEnabled {
            focus.duckSystemAudio(duration: 0.5)
        }

        combo.registerHit(at: event.timestamp)
        let comboState = combo.currentCombo
        let effectiveCombo = comboAnnouncerEnabled ? comboState : .none

        let challengeHUDText: String? = challenge.isRunning
            ? "\(challenge.progressText)  (\(String(format: "%.1fs", challenge.timeRemaining)))"
            : nil

        sound.play(for: event, combo: effectiveCombo)
        flash.flash(intensity: event.intensity)
        confetti.trigger(intensity: event.intensity, comboCount: comboState.count)
        screenShake.shake(intensity: event.intensity)
        hud.show(intensity: event.intensity, magnitude: event.magnitude, combo: comboState, challengeStatus: challengeHUDText)
        haptic.trigger(intensity: event.intensity)
        actions.run(intensity: event.intensity, magnitude: event.magnitude, comboCount: comboState.count)
        idle.recordSlap()

        if beatbox.isRecordingPattern {
            beatbox.recordBeat(intensity: event.intensity, magnitude: event.magnitude, timestamp: event.timestamp)
        }

        if comboState.count >= 2 {
            haptic.triggerComboPattern(count: comboState.count)
        }
    }

    // MARK: - Apply Settings

    func applySensitivity(_ value: Double) { detector.sensitivity = value }
    func applyCooldown(_ value: Double) {
        detector.cooldown = value
        gesture.tapWindow = max(0.55, value + 0.35)
    }
    func applyVolume(_ value: Float) { sound.volume = value; idle.volume = value }
    func applySoundPack(_ pack: SoundPack) { sound.selectedPack = pack }
    func applyBundledPack(_ name: String) { sound.selectedBundledPack = name }
    func applyBundledFile(_ name: String) { sound.selectedBundledFile = name }
    func applyCustomPack(_ name: String) { sound.selectedCustomPack = name }
    func applyDynamicVolume(_ enabled: Bool) { sound.dynamicVolume = enabled }
    func applyScreenFlash(_ enabled: Bool) { flash.enabled = enabled }
    func applyConfetti(_ enabled: Bool) { confetti.enabled = enabled }
    func applyScreenShake(_ enabled: Bool) { screenShake.enabled = enabled }
    func applyHUD(_ enabled: Bool) { hud.enabled = enabled }
    func applyComboAnnouncer(_ enabled: Bool) { comboAnnouncerEnabled = enabled }
    func applyUSBSounds(_ enabled: Bool) { usb.enabled = enabled }
    func applyHaptic(_ enabled: Bool) { haptic.enabled = enabled }
    func applyHapticPatterns(_ enabled: Bool) { haptic.patternsEnabled = enabled }
    func applyIdleTaunts(_ enabled: Bool) { idle.enabled = enabled }
    func applyIdleMinutes(_ minutes: Double) { idle.idleMinutes = minutes }
    func applyGestureDetection(_ enabled: Bool) { gesture.enabled = enabled }
    func applyAudioDucking(_ enabled: Bool) { audioDuckingEnabled = enabled }
    func applyFocusAwareness(_ enabled: Bool) { focus.respectFocus = enabled }
    func applyNotifications(_ enabled: Bool) {
        stats.notificationsEnabled = enabled
        if enabled { stats.requestNotificationPermissionIfNeeded() }
    }
    func applyAutoCalibrate(_ enabled: Bool) { detector.autoCalibrate = enabled }
    func applySlapActions(enabled: Bool, script: String) {
        actions.enabled = enabled
        actions.scriptPath = script
    }
    func previewPack(_ name: String) { sound.previewPack(name) }
}
