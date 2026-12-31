import SwiftUI

/// Real-time visualizer for accelerometer deviation, STA/LTA ratio, and detection threshold.
struct DebugVisualizerView: View {
    @ObservedObject var engine: SlapEngine
    @StateObject private var sampler = DebugSampler()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Accelerometer Debug")
                    .font(.headline)
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(sampler.isArmed ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(sampler.isArmed ? "Armed" : "Cooldown")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 18) {
                StatBox(
                    title: "STA/LTA",
                    value: String(format: "%.1f", sampler.ratio),
                    color: sampler.ratio > sampler.threshold ? .red : .green
                )
                StatBox(
                    title: "Deviation",
                    value: String(format: "%.4fg", sampler.deviation),
                    color: .primary
                )
                StatBox(
                    title: "Threshold",
                    value: String(format: "%.1f", sampler.threshold),
                    color: .orange
                )
                StatBox(
                    title: "Baseline",
                    value: String(format: "%.3fg", sampler.baseline),
                    color: .secondary
                )
            }

            Text("Deviation Magnitude").font(.caption).foregroundStyle(.secondary)
            GraphView(data: sampler.magnitudeHistory, color: .blue, maxPoints: sampler.maxPoints)
                .frame(height: 82)
                .background(Color.black.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 6))

            Text("STA/LTA Ratio (dashed red = trigger threshold)").font(.caption).foregroundStyle(.secondary)
            ZStack {
                let ratioCeiling = max(sampler.ratioHistory.max() ?? 1, sampler.threshold * 1.25, 1.0)
                GraphView(
                    data: sampler.ratioHistory,
                    color: .green,
                    maxPoints: sampler.maxPoints,
                    fixedMax: ratioCeiling
                )
                if !sampler.ratioHistory.isEmpty {
                    let thresholdY = min(1.0, max(0.0, sampler.threshold / ratioCeiling))
                    GeometryReader { geo in
                        Path { path in
                            let y = geo.size.height * (1 - CGFloat(thresholdY))
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: geo.size.width, y: y))
                        }
                        .stroke(.red.opacity(0.75), style: StrokeStyle(lineWidth: 1.2, dash: [4]))
                    }
                }
            }
            .frame(height: 82)
            .background(Color.black.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            Divider()

            HStack(spacing: 8) {
                Text("Simulate:")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(SlapIntensity.allCases, id: \.self) { level in
                    Button(level.label) {
                        engine.simulateSlap(intensity: level)
                    }
                    .controlSize(.mini)
                }
                Spacer()
            }
        }
        .padding()
        .frame(minWidth: 440, minHeight: 380)
        .tint(SperixBrand.accent)
        .onAppear { sampler.start(detector: engine.detector) }
        .onDisappear { sampler.stop() }
    }
}

private struct StatBox: View {
    let title: String
    let value: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(color)
        }
    }
}

@MainActor
final class DebugSampler: ObservableObject {
    @Published var magnitudeHistory: [Double] = []
    @Published var ratioHistory: [Double] = []
    @Published var ratio: Double = 0
    @Published var deviation: Double = 0
    @Published var threshold: Double = 0
    @Published var baseline: Double = 1.0
    @Published var isArmed: Bool = true
    let maxPoints = 200

    private var timer: Timer?
    private weak var detector: SlapDetector?

    func start(detector: SlapDetector) {
        self.detector = detector
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let det = self.detector else { return }
                let snap = det.snapshot()
                self.ratio = snap.ratio
                self.deviation = snap.deviation
                self.threshold = snap.threshold
                self.baseline = snap.baseline
                self.isArmed = snap.isArmed
                self.magnitudeHistory.append(snap.deviation)
                self.ratioHistory.append(snap.ratio)
                if self.magnitudeHistory.count > self.maxPoints { self.magnitudeHistory.removeFirst() }
                if self.ratioHistory.count > self.maxPoints { self.ratioHistory.removeFirst() }
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        detector = nil
    }

    deinit {
        timer?.invalidate()
    }
}

struct GraphView: View {
    let data: [Double]
    let color: Color
    let maxPoints: Int
    var fixedMax: Double? = nil

    var body: some View {
        GeometryReader { geo in
            if data.count >= 2 {
                let maxVal = max(fixedMax ?? (data.max() ?? 1), 0.01)
                Path { path in
                    for (i, val) in data.enumerated() {
                        let x = geo.size.width * CGFloat(i) / CGFloat(max(1, maxPoints - 1))
                        let normalized = min(1.0, max(0.0, val / maxVal))
                        let y = geo.size.height * (1 - CGFloat(normalized))
                        if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(color, lineWidth: 1.5)
            }
        }
    }
}

enum DebugWindow {
    @MainActor
    static func open(engine: SlapEngine) {
        WindowManager.shared.openSwiftUI(
            id: "debug",
            title: "Accelerometer Debug",
            width: 460,
            height: 400,
            resizable: true,
            minSize: NSSize(width: 420, height: 360),
            view: DebugVisualizerView(engine: engine)
        )
    }
}
