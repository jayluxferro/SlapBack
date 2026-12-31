import XCTest
@testable import SlapBack

final class SlapBackTests: XCTestCase {

    // MARK: - SlapDetector Tests

    func testDetectorFiresOnSpikeAndRespectsCooldown() {
        let detector = SlapDetector()
        detector.sensitivity = 0.5
        detector.cooldown = 0.7

        var events: [SlapEvent] = []
        detector.onSlap = { events.append($0) }

        var t: TimeInterval = 10.0
        // Feed 45 steady baseline samples (slightly tilted laptop at 1.02g) with minor realistic noise.
        for i in 0..<45 {
            let noise = (i % 2 == 0) ? 0.002 : -0.002
            detector.processSample(AccelerometerSample(x: 0.0, y: 0.2, z: 1.0 + noise, timestamp: t))
            t += 0.064
        }
        XCTAssertEqual(events.count, 0, "Steady baseline must not trigger a slap")

        // Inject a sharp slap impulse (+0.65g)
        detector.processSample(AccelerometerSample(x: 0.0, y: 0.2, z: 1.65, timestamp: t))
        XCTAssertEqual(events.count, 1, "Sharp spike should trigger slap detection")
        XCTAssertEqual(events.first?.intensity, .hard)

        // Immediate second spike within cooldown must be ignored
        t += 0.1
        detector.processSample(AccelerometerSample(x: 0.0, y: 0.2, z: 1.75, timestamp: t))
        XCTAssertEqual(events.count, 1, "Impact within cooldown must be suppressed")

        // Settle back to baseline until re-armed and past cooldown
        for i in 0..<25 {
            t += 0.064
            let noise = (i % 2 == 0) ? 0.002 : -0.002
            detector.processSample(AccelerometerSample(x: 0.0, y: 0.2, z: 1.0 + noise, timestamp: t))
        }

        // Second slap after re-arming + cooldown
        t += 0.064
        detector.processSample(AccelerometerSample(x: 0.0, y: 0.2, z: 2.05, timestamp: t))
        XCTAssertEqual(events.count, 2, "Second slap after cooldown and re-arm must trigger")
        XCTAssertEqual(events.last?.intensity, .extreme)
    }

    func testDetectorSensitivityUpdateNeverDropsUnderConcurrency() {
        let detector = SlapDetector()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global().async {
            for i in 0..<500 {
                detector.processSample(AccelerometerSample(x: 0, y: 0, z: 1.0 + Double(i % 3) * 0.001, timestamp: Double(i) * 0.064))
            }
            group.leave()
        }

        group.enter()
        DispatchQueue.global().async {
            for i in 0..<200 {
                detector.sensitivity = Double(i % 10) / 10.0
            }
            detector.sensitivity = 0.85
            group.leave()
        }

        group.wait()
        XCTAssertEqual(detector.sensitivity, 0.85, accuracy: 0.0001)
        let expectedThreshold = 12.0 - (0.85 * 9.0)
        XCTAssertEqual(detector.currentThreshold, expectedThreshold, accuracy: 0.0001)
    }

    func testDetectorClassifyIntensityLevels() {
        let detector = SlapDetector()
        XCTAssertEqual(detector.classifyIntensity(deviation: 0.10), .light)
        XCTAssertEqual(detector.classifyIntensity(deviation: 0.25), .medium)
        XCTAssertEqual(detector.classifyIntensity(deviation: 0.60), .hard)
        XCTAssertEqual(detector.classifyIntensity(deviation: 1.10), .extreme)
    }

    // MARK: - ComboTracker Tests

    @MainActor
    func testComboTrackerTiersAndWindowReset() {
        let tracker = ComboTracker()
        tracker.comboWindow = 2.0

        tracker.registerHit(at: 100.0)
        XCTAssertEqual(tracker.currentCombo, ComboState(count: 1, tier: .none))

        tracker.registerHit(at: 100.5)
        XCTAssertEqual(tracker.currentCombo, ComboState(count: 2, tier: .double))

        tracker.registerHit(at: 101.0)
        XCTAssertEqual(tracker.currentCombo, ComboState(count: 3, tier: .triple))

        tracker.registerHit(at: 101.5)
        XCTAssertEqual(tracker.currentCombo, ComboState(count: 4, tier: .mega))

        // Gap larger than comboWindow resets back to 1
        tracker.registerHit(at: 105.0)
        XCTAssertEqual(tracker.currentCombo, ComboState(count: 1, tier: .none))

        tracker.reset()
        XCTAssertEqual(tracker.currentCombo, .none)
    }

    // MARK: - GestureDetector Tests

    @MainActor
    func testGestureDetectorDoubleAndTripleTap() {
        let detector = GestureDetector()
        detector.enabled = true
        detector.tapWindow = 1.0

        var detected: [GestureType] = []
        detector.onGesture = { detected.append($0) }

        // Triple tap emits immediately on 3rd tap within window
        detector.recordTap(at: 10.0)
        detector.recordTap(at: 10.4)
        detector.recordTap(at: 10.8)
        XCTAssertEqual(detected, [.tripleTap])

        // Double tap evaluated explicitly
        detector.recordTap(at: 20.0)
        detector.recordTap(at: 20.5)
        detector.evaluateNow()
        XCTAssertEqual(detected, [.tripleTap, .doubleTap])

        // Single tap
        detector.recordTap(at: 30.0)
        detector.evaluateNow()
        XCTAssertEqual(detected, [.tripleTap, .doubleTap, .single])
    }

    // MARK: - SlapChallengeManager Tests

    @MainActor
    func testChallengeWinAndDismissAndRetry() {
        let suiteName = "com.slapback.tests.challenge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let manager = SlapChallengeManager(defaults: defaults)
        let ch = Challenge(id: "test_ch", name: "Test", description: "3 slaps", targetSlaps: 3, targetCombo: 0, timeLimit: 10)

        manager.start(challenge: ch)
        XCTAssertTrue(manager.isRunning)
        manager.recordSlap()
        manager.recordSlap()
        XCTAssertTrue(manager.isRunning)
        XCTAssertEqual(manager.progressText, "2 / 3 slaps")

        manager.recordSlap()
        XCTAssertFalse(manager.isRunning)
        XCTAssertEqual(manager.result, .success)
        XCTAssertTrue(manager.completedChallengeIDs.contains("test_ch"))

        // Retry works cleanly
        manager.retryLast()
        XCTAssertTrue(manager.isRunning)
        XCTAssertNil(manager.result)
        XCTAssertEqual(manager.currentSlaps, 0)

        // Dismiss clears state so user is never stuck
        manager.cancel()
        manager.dismissResult()
        XCTAssertNil(manager.result)
        XCTAssertNil(manager.activeChallenge)
    }

    // MARK: - BeatboxMode Tests

    @MainActor
    func testBeatboxNormalizesTimestampsAndClearsCleanly() {
        let beatbox = BeatboxMode()
        beatbox.startRecording()

        // First beat occurs 3 seconds after clicking Record — should normalize to 0.0
        beatbox.recordBeat(intensity: .medium, magnitude: 0.3, timestamp: 103.0)
        beatbox.recordBeat(intensity: .hard, magnitude: 0.6, timestamp: 103.5)
        beatbox.stopRecording(at: 104.0)

        XCTAssertEqual(beatbox.patternLength, 2)
        XCTAssertEqual(beatbox.pattern[0].timeOffset, 0.0, accuracy: 0.0001)
        XCTAssertEqual(beatbox.pattern[1].timeOffset, 0.5, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(beatbox.effectiveLoopDuration, 0.5)

        beatbox.speedMultiplier = 2.0
        XCTAssertLessThan(beatbox.effectiveLoopDuration, 0.7)

        beatbox.clearPattern()
        XCTAssertEqual(beatbox.patternLength, 0)
        XCTAssertFalse(beatbox.isPlaying)
    }

    // MARK: - SoundPackImporter Tests

    func testSoundPackNameSanitizationAndImportSafety() throws {
        XCTAssertEqual(SoundPackImporter.sanitizePackName("My Cool Pack!"), "my_cool_pack")
        XCTAssertEqual(SoundPackImporter.sanitizePackName("../../../etc"), "etc")
        XCTAssertEqual(SoundPackImporter.sanitizePackName("Light"), "light_pack")
        XCTAssertEqual(SoundPackImporter.sanitizePackName("   "), "custom_pack")

        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("slapback_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        // Create a test zip with one valid .wav, one __MACOSX/._junk.mp3, and one unsupported .ogg
        let srcDir = tempRoot.appendingPathComponent("src", isDirectory: true)
        let macosxDir = srcDir.appendingPathComponent("__MACOSX", isDirectory: true)
        try fm.createDirectory(at: macosxDir, withIntermediateDirectories: true)
        try Data("RIFF".utf8).write(to: srcDir.appendingPathComponent("slap1.wav"))
        try Data("junk".utf8).write(to: macosxDir.appendingPathComponent("._slap1.mp3"))
        try Data("ogg".utf8).write(to: srcDir.appendingPathComponent("ignored.ogg"))

        let zipURL = tempRoot.appendingPathComponent("Anime Pack.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", srcDir.path, zipURL.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0)

        let soundsRoot = tempRoot.appendingPathComponent("Sounds", isDirectory: true)
        let result = SoundPackImporter.importZip(from: zipURL, soundsRoot: soundsRoot)
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.packName, "anime_pack")
        XCTAssertEqual(result.importedCount, 1, "Must ignore __MACOSX dotfiles and unsupported .ogg")

        // Importing an empty zip with the same name must NOT delete the existing pack
        let emptyDir = tempRoot.appendingPathComponent("empty", isDirectory: true)
        try fm.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        try Data("readme".utf8).write(to: emptyDir.appendingPathComponent("notes.txt"))
        let emptyZipURL = tempRoot.appendingPathComponent("Anime Pack.zip")
        try fm.removeItem(at: emptyZipURL)
        let dittoEmpty = Process()
        dittoEmpty.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        dittoEmpty.arguments = ["-c", "-k", emptyDir.path, emptyZipURL.path]
        try dittoEmpty.run()
        dittoEmpty.waitUntilExit()

        let emptyResult = SoundPackImporter.importZip(from: emptyZipURL, soundsRoot: soundsRoot)
        XCTAssertFalse(emptyResult.success)
        let existingFile = soundsRoot.appendingPathComponent("anime_pack/slap1.wav")
        XCTAssertTrue(fm.fileExists(atPath: existingFile.path), "Failed import must never delete an existing pack")
    }

    // MARK: - SlapStats Tests

    @MainActor
    func testSlapStatsTracksIntensityBreakdownAndReset() {
        let suiteName = "com.slapback.tests.stats.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let stats = SlapStats(defaults: defaults)
        stats.notificationsEnabled = false

        stats.recordSlap(magnitude: 0.12, intensity: .light)
        stats.recordSlap(magnitude: 0.65, intensity: .hard)
        stats.recordSlap(magnitude: 1.25, intensity: .extreme)
        stats.recordCombo(4)

        XCTAssertEqual(stats.sessionSlaps, 3)
        XCTAssertEqual(stats.allTimeSlaps, 3)
        XCTAssertEqual(stats.allTimeSessions, 1)
        XCTAssertEqual(stats.allTimeLight, 1)
        XCTAssertEqual(stats.allTimeHard, 1)
        XCTAssertEqual(stats.allTimeExtreme, 1)
        XCTAssertEqual(stats.allTimeHardestHit, 1.25, accuracy: 0.0001)
        XCTAssertEqual(stats.allTimeMaxCombo, 4)

        stats.resetAllTime()
        XCTAssertEqual(stats.allTimeSlaps, 0)
        XCTAssertEqual(stats.allTimeSessions, 0)
        XCTAssertEqual(stats.allTimeHard, 0)
    }

    // MARK: - Notch / Dynamic Island HUD Geometry Tests

    func testNotchGeometryCentersAroundHardwareNotchAndFallback() {
        // Simulated 14" MacBook Pro display (1512x982) with centered 186pt camera notch
        let screenFrame = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let visibleFrame = NSRect(x: 0, y: 0, width: 1512, height: 944)
        let auxLeft = NSRect(x: 0, y: 944, width: 663, height: 38)
        let auxRight = NSRect(x: 849, y: 944, width: 663, height: 38)

        let notched = NotchGeometry.compute(
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            safeTopInset: 38,
            auxLeft: auxLeft,
            auxRight: auxRight
        )
        XCTAssertTrue(notched.hasNotch)
        XCTAssertEqual(notched.notchWidth, 186, accuracy: 0.5)
        XCTAssertEqual(notched.notchHeight, 38, accuracy: 0.5)
        XCTAssertEqual(notched.panelFrame.midX, 756, accuracy: 0.5, "HUD must be centered on exact notch center")
        XCTAssertEqual(notched.panelFrame.maxY, screenFrame.maxY, accuracy: 0.5, "Notch HUD must sit flush with top screen bezel")
        XCTAssertGreaterThan(notched.panelFrame.width, notched.islandWidth, "Panel must include unclipped halo padding")
        XCTAssertGreaterThan(notched.panelFrame.height, notched.islandHeight, "Panel must include bottom halo padding for recoil and glow")

        // Non-notched external monitor fallback
        let flat = NotchGeometry.compute(
            screenFrame: NSRect(x: 0, y: 0, width: 2560, height: 1440),
            visibleFrame: NSRect(x: 0, y: 0, width: 2560, height: 1415),
            safeTopInset: 0,
            auxLeft: nil,
            auxRight: nil
        )
        XCTAssertFalse(flat.hasNotch)
        XCTAssertEqual(flat.notchWidth, 0)
        XCTAssertEqual(flat.panelFrame.midX, 1280, accuracy: 0.5)
        XCTAssertLessThanOrEqual(flat.panelFrame.maxY, 1415)
    }
}
