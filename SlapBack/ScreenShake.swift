import AppKit

/// Triggers an impact shockwave jolt overlay across all displays and gently shakes visible SlapBack windows.
@MainActor
final class ScreenShake {
    var enabled: Bool = false
    private var isShaking = false
    private var shockwavePanels: [NSPanel] = []
    private var pendingWorkItems: [DispatchWorkItem] = []

    func shake(intensity: SlapIntensity) {
        guard enabled, intensity >= .hard else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
        performShake(intensity: intensity)
    }

    func stop() {
        pendingWorkItems.forEach { $0.cancel() }
        pendingWorkItems.removeAll()
        teardownShockwavePanels()
        isShaking = false
    }

    private func performShake(intensity: SlapIntensity) {
        stop()
        isShaking = true

        // 1. Multi-monitor visual shockwave + jitter overlay (works even when no SlapBack windows are open).
        showShockwave(intensity: intensity)

        // 2. Also gently shake any open normal SlapBack windows.
        let amplitude: CGFloat = intensity == .extreme ? 11 : 6
        let shakeCount = intensity == .extreme ? 4 : 2
        let stepDuration: TimeInterval = 0.045

        let windows = NSApplication.shared.windows.filter {
            $0.isVisible && $0.level == .normal && !($0 is NSPanel)
        }

        guard !windows.isEmpty else {
            let finish = DispatchWorkItem { [weak self] in
                self?.isShaking = false
            }
            pendingWorkItems.append(finish)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: finish)
            return
        }

        let captured: [(window: NSWindow, origin: NSPoint)] = windows.map { ($0, $0.frame.origin) }

        for i in 0..<shakeCount {
            let delay = stepDuration * Double(i * 2)
            let dx = (i % 2 == 0) ? amplitude : -amplitude
            let dy = (i % 2 == 0) ? amplitude * 0.5 : -amplitude * 0.5

            let offsetWork = DispatchWorkItem {
                for entry in captured where entry.window.isVisible {
                    var frame = entry.window.frame
                    frame.origin.x = entry.origin.x + dx
                    frame.origin.y = entry.origin.y + dy
                    entry.window.setFrame(frame, display: false)
                }
            }
            let restoreWork = DispatchWorkItem { [weak self] in
                for entry in captured where entry.window.isVisible {
                    var frame = entry.window.frame
                    frame.origin = entry.origin
                    entry.window.setFrame(frame, display: false)
                }
                if i == shakeCount - 1 {
                    self?.isShaking = false
                }
            }
            pendingWorkItems.append(offsetWork)
            pendingWorkItems.append(restoreWork)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: offsetWork)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay + stepDuration, execute: restoreWork)
        }
    }

    private func showShockwave(intensity: SlapIntensity) {
        for screen in NSScreen.screens {
            let panel = NSPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .popUpMenu
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

            let view = ShockwaveView(
                frame: NSRect(origin: .zero, size: screen.frame.size),
                isExtreme: intensity == .extreme
            )
            panel.contentView = view
            panel.orderFrontRegardless()
            shockwavePanels.append(panel)
            view.startAnimation()
        }

        let cleanup = DispatchWorkItem { [weak self] in
            self?.teardownShockwavePanels()
        }
        pendingWorkItems.append(cleanup)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: cleanup)
    }

    private func teardownShockwavePanels() {
        for panel in shockwavePanels {
            if let view = panel.contentView as? ShockwaveView {
                view.stopAnimation()
            }
            panel.orderOut(nil)
            panel.contentView = nil
        }
        shockwavePanels.removeAll()
    }
}

private final class ShockwaveView: NSView {
    private let isExtreme: Bool
    private var progress: CGFloat = 0
    private var timer: Timer?

    init(frame: NSRect, isExtreme: Bool) {
        self.isExtreme = isExtreme
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func startAnimation() {
        stopAnimation()
        progress = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] t in
            guard let self else {
                t.invalidate()
                return
            }
            self.progress += 0.065
            if self.progress >= 1.0 {
                self.stopAnimation()
            }
            self.needsDisplay = true
        }
    }

    func stopAnimation() {
        timer?.invalidate()
        timer = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard progress < 1.0, let ctx = NSGraphicsContext.current?.cgContext else { return }

        let fade = max(0, 1.0 - progress)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let maxRadius = hypot(bounds.width, bounds.height) * 0.55
        let radius = maxRadius * (0.12 + progress * 0.88)
        let ringColor: NSColor = isExtreme ? .systemRed : .systemOrange

        ctx.saveGState()
        // Impact shockwave ring
        ctx.setStrokeColor(ringColor.withAlphaComponent(fade * (isExtreme ? 0.55 : 0.35)).cgColor)
        ctx.setLineWidth((isExtreme ? 10 : 6) * fade + 1.5)
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        // Brief radial edge jolt
        let inset = (isExtreme ? 16 : 10) * fade
        let outer = NSBezierPath(rect: bounds)
        let inner = NSBezierPath(rect: bounds.insetBy(dx: inset, dy: inset))
        outer.append(inner.reversed)
        ringColor.withAlphaComponent(fade * (isExtreme ? 0.25 : 0.14)).setFill()
        outer.fill()
        ctx.restoreGState()
    }

    deinit {
        timer?.invalidate()
    }
}
