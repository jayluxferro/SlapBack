import Foundation

struct ComboState: Equatable, Sendable {
    let count: Int
    let tier: ComboTier

    static let none = ComboState(count: 0, tier: .none)
}

enum ComboTier: String, Equatable, Sendable {
    case none = ""
    case double = "Double!"
    case triple = "Triple!"
    case mega = "Mega!"
    case ultra = "Ultra!"
    case godlike = "GODLIKE!"

    static func from(count: Int) -> ComboTier {
        switch count {
        case ...1: return .none
        case 2: return .double
        case 3: return .triple
        case 4...6: return .mega
        case 7...9: return .ultra
        default: return .godlike
        }
    }
}

@MainActor
final class ComboTracker {
    /// Time window for consecutive hits to count as a combo.
    var comboWindow: TimeInterval = 2.0

    var onComboUpdated: ((ComboState) -> Void)?

    private var hitCount: Int = 0
    private var lastHitTime: TimeInterval?
    private var comboResetTimer: Timer?

    var currentCombo: ComboState {
        ComboState(count: hitCount, tier: ComboTier.from(count: hitCount))
    }

    func registerHit(at timestamp: TimeInterval) {
        comboResetTimer?.invalidate()

        if let last = lastHitTime, timestamp - last > comboWindow {
            hitCount = 0
        }

        hitCount += 1
        lastHitTime = timestamp

        let state = currentCombo
        onComboUpdated?(state)

        comboResetTimer = Timer.scheduledTimer(withTimeInterval: comboWindow, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.hitCount = 0
                self.lastHitTime = nil
                self.onComboUpdated?(ComboState.none)
            }
        }
    }

    func reset() {
        comboResetTimer?.invalidate()
        comboResetTimer = nil
        hitCount = 0
        lastHitTime = nil
        onComboUpdated?(ComboState.none)
    }

    deinit {
        comboResetTimer?.invalidate()
    }
}
