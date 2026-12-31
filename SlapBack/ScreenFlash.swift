import AppKit

@MainActor
final class ScreenFlash {
    var enabled: Bool = true
    private var panels: [NSPanel] = []
    private var generation: UInt64 = 0

    func flash(intensity: SlapIntensity) {
        guard enabled else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
        showFlash(intensity: intensity)
    }

    func stop() {
        generation &+= 1
        cleanupPanels(panels)
        panels.removeAll()
    }

    private func showFlash(intensity: SlapIntensity) {
        generation &+= 1
        let currentGen = generation

        cleanupPanels(panels)
        panels.removeAll()

        let color: NSColor
        let alpha: CGFloat
        let borderWidth: CGFloat
        switch intensity {
        case .light:   color = .systemYellow; alpha = 0.20; borderWidth = 4
        case .medium:  color = .systemOrange; alpha = 0.28; borderWidth = 6
        case .hard:    color = .systemRed;    alpha = 0.36; borderWidth = 9
        case .extreme: color = .systemRed;    alpha = 0.48; borderWidth = 12
        }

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
            panel.alphaValue = 1

            let view = FlashBorderView(color: color.withAlphaComponent(alpha), borderWidth: borderWidth)
            view.frame = NSRect(origin: .zero, size: screen.frame.size)
            panel.contentView = view
            panel.orderFrontRegardless()
            panels.append(panel)
        }

        let capturedPanels = panels
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.26
            for p in capturedPanels {
                p.animator().alphaValue = 0
            }
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.generation == currentGen else { return }
                self.cleanupPanels(capturedPanels)
                self.panels.removeAll()
            }
        })
    }

    private func cleanupPanels(_ targetPanels: [NSPanel]) {
        for p in targetPanels {
            p.orderOut(nil)
            p.contentView = nil
        }
    }
}

private final class FlashBorderView: NSView {
    let color: NSColor
    let borderWidth: CGFloat

    init(color: NSColor, borderWidth: CGFloat) {
        self.color = color
        self.borderWidth = borderWidth
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let outer = NSBezierPath(rect: bounds)
        let inner = NSBezierPath(rect: bounds.insetBy(dx: borderWidth, dy: borderWidth))
        outer.append(inner.reversed)
        color.setFill()
        outer.fill()
    }
}
