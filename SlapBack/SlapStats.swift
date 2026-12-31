import Foundation
import UserNotifications

@MainActor
final class SlapStats: ObservableObject {
    @Published var sessionSlaps: Int = 0
    @Published var sessionMaxCombo: Int = 0
    @Published var sessionHardestHit: Double = 0
    @Published var sessionIntensityCounts: [SlapIntensity: Int] = [:]

    @Published var allTimeSlaps: Int {
        didSet { defaults.set(allTimeSlaps, forKey: "stats.allTimeSlaps") }
    }
    @Published var allTimeMaxCombo: Int {
        didSet { defaults.set(allTimeMaxCombo, forKey: "stats.allTimeMaxCombo") }
    }
    @Published var allTimeHardestHit: Double {
        didSet { defaults.set(allTimeHardestHit, forKey: "stats.allTimeHardestHit") }
    }
    @Published var allTimeSessions: Int {
        didSet { defaults.set(allTimeSessions, forKey: "stats.allTimeSessions") }
    }
    @Published var allTimeLight: Int {
        didSet { defaults.set(allTimeLight, forKey: "stats.allTimeLight") }
    }
    @Published var allTimeMedium: Int {
        didSet { defaults.set(allTimeMedium, forKey: "stats.allTimeMedium") }
    }
    @Published var allTimeHard: Int {
        didSet { defaults.set(allTimeHard, forKey: "stats.allTimeHard") }
    }
    @Published var allTimeExtreme: Int {
        didSet { defaults.set(allTimeExtreme, forKey: "stats.allTimeExtreme") }
    }

    var notificationsEnabled: Bool = true

    private let defaults: UserDefaults
    private let slapMilestones: Set<Int> = [10, 50, 100, 250, 500, 1000, 5000, 10000]
    private var notifiedCurrentComboStreak = false
    private var sessionCounted = false
    private var hasRequestedNotificationAuth = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        allTimeSlaps = defaults.integer(forKey: "stats.allTimeSlaps")
        allTimeMaxCombo = defaults.integer(forKey: "stats.allTimeMaxCombo")
        allTimeHardestHit = defaults.double(forKey: "stats.allTimeHardestHit")
        allTimeSessions = defaults.integer(forKey: "stats.allTimeSessions")
        allTimeLight = defaults.integer(forKey: "stats.allTimeLight")
        allTimeMedium = defaults.integer(forKey: "stats.allTimeMedium")
        allTimeHard = defaults.integer(forKey: "stats.allTimeHard")
        allTimeExtreme = defaults.integer(forKey: "stats.allTimeExtreme")
    }

    func allTimeCount(for intensity: SlapIntensity) -> Int {
        switch intensity {
        case .light: return allTimeLight
        case .medium: return allTimeMedium
        case .hard: return allTimeHard
        case .extreme: return allTimeExtreme
        }
    }

    func recordSlap(magnitude: Double, intensity: SlapIntensity = .medium) {
        if !sessionCounted {
            sessionCounted = true
            allTimeSessions += 1
        }
        sessionSlaps += 1
        allTimeSlaps += 1
        sessionIntensityCounts[intensity, default: 0] += 1

        switch intensity {
        case .light:   allTimeLight += 1
        case .medium:  allTimeMedium += 1
        case .hard:    allTimeHard += 1
        case .extreme: allTimeExtreme += 1
        }

        if magnitude > sessionHardestHit { sessionHardestHit = magnitude }
        if magnitude > allTimeHardestHit { allTimeHardestHit = magnitude }

        if notificationsEnabled && slapMilestones.contains(allTimeSlaps) {
            sendNotification(title: "Milestone!", body: "\(allTimeSlaps) total slaps! Keep it up.")
        }
    }

    func recordCombo(_ count: Int) {
        if count > sessionMaxCombo { sessionMaxCombo = count }
        if count > allTimeMaxCombo {
            allTimeMaxCombo = count
            if notificationsEnabled && !notifiedCurrentComboStreak && count >= 3 {
                notifiedCurrentComboStreak = true
                sendNotification(title: "New Combo Record!", body: "\(count)x combo — your best ever!")
            }
        }
    }

    /// Reset per-streak notification flag once a combo window ends so future records notify again.
    func comboEnded() {
        notifiedCurrentComboStreak = false
    }

    func resetAllTime() {
        allTimeSlaps = 0
        allTimeMaxCombo = 0
        allTimeHardestHit = 0
        allTimeSessions = 0
        allTimeLight = 0
        allTimeMedium = 0
        allTimeHard = 0
        allTimeExtreme = 0
        sessionCounted = false
        notifiedCurrentComboStreak = false
    }

    func exportText() -> String {
        """
        SlapBack Stats
        ==============
        Session: \(sessionSlaps) slaps, \(sessionMaxCombo)x max combo, \(String(format: "%.2fg", sessionHardestHit)) hardest
        All-Time: \(allTimeSlaps) slaps, \(allTimeMaxCombo)x best combo, \(String(format: "%.2fg", allTimeHardestHit)) hardest, \(allTimeSessions) sessions
        Breakdown: Light \(allTimeLight) | Medium \(allTimeMedium) | Hard \(allTimeHard) | Extreme \(allTimeExtreme)
        """
    }

    func requestNotificationPermissionIfNeeded() {
        guard !hasRequestedNotificationAuth, canUseUserNotifications else { return }
        hasRequestedNotificationAuth = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private var canUseUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private func sendNotification(title: String, body: String) {
        guard canUseUserNotifications else { return }
        requestNotificationPermissionIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
