import Foundation

enum GestureType: String, CaseIterable, Equatable, Sendable {
    case single = "Single Tap"
    case doubleTap = "Double Tap"
    case tripleTap = "Triple Tap"
}

/// Detects tap gesture patterns (single, double, triple tap) with a cooldown-aware window.
@MainActor
final class GestureDetector {
    var enabled: Bool = false
    var onGesture: ((GestureType) -> Void)?

    /// Dynamically synced with detector cooldown so double/triple taps remain reachable.
    var tapWindow: TimeInterval = 1.05
    private var recentTaps: [TimeInterval] = []
    private var evaluationTimer: Timer?

    func recordTap(at timestamp: TimeInterval) {
        guard enabled else { return }

        // Drop stale taps older than tapWindow relative to the newest tap.
        recentTaps = recentTaps.filter { timestamp - $0 <= tapWindow }
        recentTaps.append(timestamp)
        evaluationTimer?.invalidate()

        // Immediately emit triple tap once 3 taps are recorded in window.
        if recentTaps.count >= 3 {
            recentTaps.removeAll()
            onGesture?(.tripleTap)
            return
        }

        evaluationTimer = Timer.scheduledTimer(withTimeInterval: tapWindow, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.evaluate()
            }
        }
    }

    func evaluateNow() {
        evaluationTimer?.invalidate()
        evaluationTimer = nil
        evaluate()
    }

    private func evaluate() {
        guard !recentTaps.isEmpty else { return }

        let type: GestureType
        switch recentTaps.count {
        case 3...: type = .tripleTap
        case 2:    type = .doubleTap
        default:   type = .single
        }

        recentTaps.removeAll()
        onGesture?(type)
    }

    func reset() {
        evaluationTimer?.invalidate()
        evaluationTimer = nil
        recentTaps.removeAll()
    }

    deinit {
        evaluationTimer?.invalidate()
    }
}
