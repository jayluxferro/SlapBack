import Foundation

/// Timed slap challenge definition.
struct Challenge: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let description: String
    let targetSlaps: Int
    let targetCombo: Int
    let timeLimit: TimeInterval // seconds

    static let presets: [Challenge] = [
        Challenge(id: "warmup", name: "Warmup", description: "10 slaps in 30 seconds", targetSlaps: 10, targetCombo: 0, timeLimit: 30),
        Challenge(id: "combo_king", name: "Combo King", description: "Hit a 5x combo in 60 seconds", targetSlaps: 0, targetCombo: 5, timeLimit: 60),
        Challenge(id: "speed_demon", name: "Speed Demon", description: "20 slaps in 15 seconds", targetSlaps: 20, targetCombo: 0, timeLimit: 15),
        Challenge(id: "berserker", name: "Berserker", description: "50 slaps in 60 seconds", targetSlaps: 50, targetCombo: 0, timeLimit: 60),
        Challenge(id: "combo_master", name: "Combo Master", description: "Hit a 10x combo in 120 seconds", targetSlaps: 0, targetCombo: 10, timeLimit: 120),
        Challenge(id: "lightning", name: "Lightning", description: "30 slaps in 10 seconds", targetSlaps: 30, targetCombo: 0, timeLimit: 10),
    ]
}

@MainActor
final class SlapChallengeManager: ObservableObject {
    @Published var activeChallenge: Challenge?
    @Published var isRunning = false
    @Published var timeRemaining: TimeInterval = 0
    @Published var currentSlaps: Int = 0
    @Published var currentMaxCombo: Int = 0
    @Published var result: ChallengeResult?
    @Published var completedChallengeIDs: Set<String>

    enum ChallengeResult: Equatable {
        case success
        case failure
    }

    private let defaults: UserDefaults
    private var timer: Timer?
    private var deadlineUptime: TimeInterval = 0
    private static let completedKey = "challenges.completedIDs"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.stringArray(forKey: Self.completedKey) ?? []
        self.completedChallengeIDs = Set(saved)
    }

    var progressText: String {
        guard let ch = activeChallenge else { return "" }
        if ch.targetSlaps > 0 && ch.targetCombo > 0 {
            return "\(currentSlaps)/\(ch.targetSlaps) slaps — \(currentMaxCombo)x/\(ch.targetCombo)x combo"
        } else if ch.targetSlaps > 0 {
            return "\(currentSlaps) / \(ch.targetSlaps) slaps"
        } else {
            return "\(currentMaxCombo)x / \(ch.targetCombo)x combo"
        }
    }

    var progressFraction: Double {
        guard let ch = activeChallenge else { return 0 }
        if ch.targetSlaps > 0 {
            return min(1.0, Double(currentSlaps) / Double(ch.targetSlaps))
        } else if ch.targetCombo > 0 {
            return min(1.0, Double(currentMaxCombo) / Double(ch.targetCombo))
        }
        return 0
    }

    func start(challenge: Challenge) {
        timer?.invalidate()
        timer = nil

        activeChallenge = challenge
        isRunning = true
        currentSlaps = 0
        currentMaxCombo = 0
        timeRemaining = challenge.timeLimit
        deadlineUptime = ProcessInfo.processInfo.systemUptime + challenge.timeLimit
        result = nil

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                let remaining = self.deadlineUptime - ProcessInfo.processInfo.systemUptime
                self.timeRemaining = max(0, remaining)
                if remaining <= 0 {
                    self.finish(success: false)
                }
            }
        }
    }

    func recordSlap() {
        guard isRunning else { return }
        currentSlaps += 1
        checkWin()
    }

    func recordCombo(_ count: Int) {
        guard isRunning else { return }
        if count > currentMaxCombo {
            currentMaxCombo = count
        }
        checkWin()
    }

    func dismissResult() {
        result = nil
        activeChallenge = nil
    }

    func retryLast() {
        guard let ch = activeChallenge else { return }
        start(challenge: ch)
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        isRunning = false
        activeChallenge = nil
        result = nil
        timeRemaining = 0
    }

    private func checkWin() {
        guard let challenge = activeChallenge else { return }
        var won = true
        if challenge.targetSlaps > 0 && currentSlaps < challenge.targetSlaps { won = false }
        if challenge.targetCombo > 0 && currentMaxCombo < challenge.targetCombo { won = false }
        if won {
            finish(success: true)
        }
    }

    private func finish(success: Bool) {
        timer?.invalidate()
        timer = nil
        isRunning = false
        result = success ? .success : .failure

        if success, let id = activeChallenge?.id {
            completedChallengeIDs.insert(id)
            defaults.set(Array(completedChallengeIDs).sorted(), forKey: Self.completedKey)
        }
    }

    deinit {
        timer?.invalidate()
    }
}
